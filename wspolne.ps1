# Funkcje wspólne: konfiguracja, SQL, pliki kopii, komplety, generowanie skryptów odtworzenia.
# Wczytywane przez backupall.ps1, gensql.ps1, archiwum.ps1 i import-mdf.ps1. Samo niczego nie uruchamia.
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$script:FolderUstawien = Join-Path $env:ProgramData 'mssql-kopie'
$script:Utf8 = New-Object Text.UTF8Encoding($true)

# ---------- konfiguracja ----------

function Read-Konfiguracja([string]$Nazwa) {
  $plik = if ($Nazwa -match '\.psd1$') { $Nazwa } else { Join-Path $script:FolderUstawien "$Nazwa.psd1" }
  if (-not (Test-Path -LiteralPath $plik)) { throw "Brak pliku konfiguracji: $plik" }
  $k = @{
    Instancja = ''; FolderKopii = ''; FolderProby = ''; Archiwum = ''; ArchiwumDrugie = ''
    Tryb = 'pelne-i-roznicowe'; PelnaDzien = 'Sunday'; PelnaMaxDni = 7; Komplety = 2; HistoriaDni = 7; Roznicowe = 0; KontrolaPelnejDni = 1
    Pomin = @(); BazySystemowe = $true; Dziennik = (Join-Path $script:FolderUstawien 'dziennik'); DziennikDni = 90
  }
  $z = Import-PowerShellDataFile -LiteralPath $plik
  foreach ($n in $z.Keys) {
    if (-not $k.ContainsKey($n)) { throw "Nieznane ustawienie '$n' w $plik" }
    $k[$n] = $z[$n]
  }
  if (-not $k.Instancja -or -not $k.FolderKopii) { throw "Instancja i FolderKopii są wymagane ($plik)" }
  if ($k.Tryb -notin 'pelne-i-roznicowe','tylko-pelne') { throw "Tryb: 'pelne-i-roznicowe' albo 'tylko-pelne', jest '$($k.Tryb)'" }
  if ($k.PelnaDzien -notin [Enum]::GetNames([DayOfWeek])) { throw "PelnaDzien: angielska nazwa dnia, jest '$($k.PelnaDzien)'" }
  if ([int]$k.Komplety -lt 1) { throw 'Komplety: co najmniej 1' }
  if ([int]$k.PelnaMaxDni -lt 1) { throw 'PelnaMaxDni: co najmniej 1' }
  foreach ($n in 'Roznicowe','HistoriaDni','KontrolaPelnejDni') { if ([int]$k[$n] -lt 0) { throw "${n}: 0 albo więcej" } }
  foreach ($n in 'FolderKopii','FolderProby','Archiwum','ArchiwumDrugie') {
    if ($k[$n]) {
      if (-not [IO.Path]::IsPathRooted($k[$n])) { throw "${n}: wymagana pełna ścieżka" }
      $k[$n] = $k[$n].TrimEnd('\')
      # Archiwum może leżeć na wspólnym dysku, więc zawsze ma własny folder
      if ($k[$n] -match '^[A-Za-z]:$' -or $k[$n] -match '^\\\\[^\\]+\\[^\\]+$') { throw "${n}: podaj folder, nie cały dysk ani udział ($($z[$n]))" }
    }
  }
  if ($k.Archiwum -and $k.ArchiwumDrugie -and ("$($k.Archiwum)\".StartsWith("$($k.ArchiwumDrugie)\", [StringComparison]::OrdinalIgnoreCase) -or "$($k.ArchiwumDrugie)\".StartsWith("$($k.Archiwum)\", [StringComparison]::OrdinalIgnoreCase))) { throw 'Archiwum i ArchiwumDrugie muszą być osobnymi folderami' }
  $k.Pomin = @($k.Pomin)
  $k
}

# .\INSERTGT -> INSERTGT; instancja domyślna -> MSSQLSERVER
function Get-NazwaInstancji([string]$Instancja) {
  $c = $Instancja.Split('\')
  if ($c.Count -gt 1) { $c[1].ToUpperInvariant() } else { 'MSSQLSERVER' }
}

# ---------- SQL ----------

# Zadanie SYSTEM z Harmonogramu bywa sysadmin przez grupę NT SERVICE\Winmgmt, której SQL nadaje tę rolę przy instalacji.
# Sesja kopii zrzeka się tego i działa tylko z prawami loginu SYSTEM (uprawnienia.sql).
function Limit-Sesja($Polaczenie) {
  $p = $Polaczenie.CreateCommand()
  $p.CommandText = "IF IS_SRVROLEMEMBER('sysadmin') = 1 BEGIN DECLARE @l sysname = SUSER_SNAME(); EXECUTE AS LOGIN = @l; END"
  try { [void]$p.ExecuteNonQuery() } finally { $p.Dispose() }
}
$script:Ogranicz = $false

function Connect-Sql([string]$Instancja) {
  $b = New-Object Data.SqlClient.SqlConnectionStringBuilder
  $b['Data Source'] = $Instancja; $b['Integrated Security'] = $true; $b['Initial Catalog'] = 'master'
  $b['Application Name'] = 'mssql-kopie'; $b['Connect Timeout'] = 30; $b['Pooling'] = $false
  $c = New-Object Data.SqlClient.SqlConnection $b.ConnectionString
  $c.Open()
  $c
}

# Zwraca wiersze pierwszego wyniku. Nazwy i ścieżki zawsze jako parametry, nigdy wklejane w tekst.
function Invoke-Sql($Polaczenie, [string]$Sql, [hashtable]$Parametry = @{}) {
  if ($Polaczenie.State -ne 'Open') { $Polaczenie.Open(); if ($script:Ogranicz) { Limit-Sesja $Polaczenie } }
  $p = $Polaczenie.CreateCommand()
  $p.CommandText = $Sql; $p.CommandTimeout = 0
  foreach ($n in $Parametry.Keys) {
    $w = $Parametry[$n]
    if ($w -is [string]) { $x = $p.Parameters.Add("@$n", [Data.SqlDbType]::NVarChar, 4000); $x.Value = $w }
    else { [void]$p.Parameters.AddWithValue("@$n", $w) }
  }
  $ds = New-Object Data.DataSet
  $a = New-Object Data.SqlClient.SqlDataAdapter $p
  try { [void]$a.Fill($ds) } finally { $a.Dispose(); $p.Dispose() }
  if ($ds.Tables.Count) { foreach ($r in $ds.Tables[0].Rows) { $r } }
}

function Get-BladSql($Blad) {
  $e = $Blad.Exception
  while ($e -and $e -isnot [Data.SqlClient.SqlException]) { $e = $e.InnerException }
  if ($e) { (@($e.Errors | Where-Object { $_.Class -gt 10 } | ForEach-Object { "[$($_.Number)] $($_.Message)" }) -join ' | ') }
  else { $Blad.Exception.Message }
}

function Format-Nazwa([string]$n) { '[' + $n.Replace(']', ']]') + ']' }
function Format-Tekst([string]$t) { "N'" + $t.Replace("'", "''") + "'" }
# Tekst do polecenia PowerShell pokazywanego człowiekowi. PowerShell traktuje jak apostrof także znaki typograficzne.
function Format-TekstPs([string]$t) { "'" + [Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($t) + "'" }

# ---------- nazwy folderów ----------

function Get-Skrot([string]$t) {
  $h = [Security.Cryptography.SHA256]::Create()
  try { ([BitConverter]::ToString($h.ComputeHash([Text.Encoding]::Unicode.GetBytes($t))) -replace '-').Substring(0, 8).ToLowerInvariant() } finally { $h.Dispose() }
}

# Nazwa bazy -> nazwa folderu dozwolona w Windows. Odwracać nie trzeba: prawdziwa nazwa jest w komplet.json.
function Get-NazwaFolderu([string]$Baza) {
  $s = New-Object Text.StringBuilder
  foreach ($z in $Baza.ToCharArray()) {
    if ([int]$z -lt 32 -or '%\/:*?"<>|'.IndexOf($z) -ge 0) { [void]$s.AppendFormat('%{0:X2}', [int]$z) } else { [void]$s.Append($z) }
  }
  $n = $s.ToString()
  if ($n -match '[. ]$') { $n = $n.Substring(0, $n.Length - 1) + ('%{0:X2}' -f [int]$n[$n.Length - 1]) }
  if ($n -match '^ ') { $n = '%20' + $n.Substring(1) }
  if ($n -match '^(CON|PRN|AUX|NUL|COM\d|LPT\d)(\.|$)' -or $n -in 'restoreall.sql','restoreall-brakujace.sql','STAN.json','spis.csv','.blokada','ODTWORZ-WSZYSTKO.bat','odtworz.ps1','CZYTAJ-TO.txt') {
    $n = ('%{0:X2}' -f [int]$n[0]) + $n.Substring(1)
  }
  if ($n.Length -gt 80) { $n = $n.Substring(0, 70).TrimEnd(' ', '.') + '~' + (Get-Skrot $Baza) }
  $n
}

# Mapa nazwa -> folder dla całej listy; na serwerze rozróżniającym wielkość liter dwie bazy mogłyby trafić w jeden folder.
function Get-MapaFolderow([string[]]$Bazy) {
  $m = New-Object 'Collections.Generic.Dictionary[string,string]' ([StringComparer]::Ordinal)
  foreach ($g in ($Bazy | Group-Object { (Get-NazwaFolderu $_).ToUpperInvariant() })) {
    foreach ($b in $g.Group) { $m[$b] = (Get-NazwaFolderu $b) + $(if ($g.Count -gt 1) { '~' + (Get-Skrot $b) }) }
  }
  $m
}

# ---------- pliki ----------

function Write-Plik([string]$Sciezka, [string]$Tekst, $Kodowanie = $script:Utf8) {
  $t = "$Sciezka.nowy"
  # Zapis aż na dysk przed podmianą: po zaniku zasilania zostaje stary albo nowy plik, nie pusty
  $s = New-Object IO.FileStream($t, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
  try {
    $b = $Kodowanie.GetPreamble(); $s.Write($b, 0, $b.Length)
    $b = $Kodowanie.GetBytes($Tekst); $s.Write($b, 0, $b.Length)
    $s.Flush($true)
  } finally { $s.Dispose() }
  if ([IO.File]::Exists($Sciezka)) { [IO.File]::Replace($t, $Sciezka, [NullString]::Value) } else { [IO.File]::Move($t, $Sciezka) }
}
function Write-Json([string]$Sciezka, $Dane) { Write-Plik $Sciezka (ConvertTo-Json -InputObject $Dane -Depth 6) }
# UTF-16 z BOM: rozpoznają go i SSMS, i sqlcmd, bez dodatkowych opcji.
function Write-Sql([string]$Sciezka, [string]$Tekst) { Write-Plik $Sciezka $Tekst ([Text.Encoding]::Unicode) }
function Read-Json([string]$Sciezka) { ConvertFrom-Json ([IO.File]::ReadAllText($Sciezka)) }

if (-not ('MssqlKopie.Dysk' -as [type])) {
  Add-Type -Namespace MssqlKopie -Name Dysk -MemberDefinition @'
[DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
public static extern bool GetDiskFreeSpaceEx(string folder, out ulong wolneDlaMnie, out ulong razem, out ulong wolne);
'@
}
# Działa też dla woluminu podpiętego jako folder i dla udziału sieciowego.
function Get-WolneMiejsce([string]$Folder) {
  [uint64]$a = 0; [uint64]$b = 0; [uint64]$c = 0
  if (-not [MssqlKopie.Dysk]::GetDiskFreeSpaceEx($Folder, [ref]$a, [ref]$b, [ref]$c)) { throw "Nie można odczytać wolnego miejsca: $Folder" }
  $a
}

function Open-Blokada([string]$Folder) {
  try { New-Object IO.FileStream((Join-Path $Folder '.blokada'), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None) }
  catch [IO.IOException] { throw "Inny bieg kopii tej instancji jeszcze trwa ($Folder\.blokada)" }
}

# ---------- kopia jednego pliku ----------

# Robi kopię do <Plik>.tmp, sprawdza ją i dopiero wtedy nadaje nazwę <Plik>.
# Różnicowa musi mieć za podstawę $Podstawa; w przeciwnym razie wynik ma ZlaPodstawa i plik znika.
function New-Kopia($Polaczenie, [string]$Baza, [string]$Plik, [ValidateSet('pelna','roznicowa','archiwalna')][string]$Rodzaj, [string]$Podstawa) {
  $tmp = "$Plik.tmp"
  $opcje = @{ pelna = 'CHECKSUM, FORMAT, INIT'; roznicowa = 'DIFFERENTIAL, CHECKSUM, FORMAT, INIT'; archiwalna = 'COPY_ONLY, CHECKSUM, FORMAT, INIT' }[$Rodzaj]
  $start = [DateTime]::UtcNow
  try {
    [void](Invoke-Sql $Polaczenie "BACKUP DATABASE @b TO DISK = @p WITH $opcje" @{ b = $Baza; p = $tmp })
    [void](Invoke-Sql $Polaczenie 'RESTORE VERIFYONLY FROM DISK = @p WITH CHECKSUM' @{ p = $tmp })
    $k = Get-OpisKopii $Polaczenie $tmp
    $k.Rodzaj = $Rodzaj; $k.Plik = [IO.Path]::GetFileName($Plik); $k.Start = $start.ToString('o')
    if ($k.NazwaBazy -cne $Baza) { throw "Nagłówek kopii opisuje inną bazę: $($k.NazwaBazy)" }
    if ($Rodzaj -eq 'roznicowa' -and $k.Podstawa -ne $Podstawa) {
      [IO.File]::Delete($tmp)
      return @{ ZlaPodstawa = $true }
    }
    [IO.File]::Move($tmp, $Plik)
    $k
  } catch {
    if ([IO.File]::Exists($tmp)) { try { [IO.File]::Delete($tmp) } catch { } }
    throw
  }
}

function Get-OpisKopii($Polaczenie, [string]$Plik) {
  $n = @(Invoke-Sql $Polaczenie 'RESTORE HEADERONLY FROM DISK = @p' @{ p = $Plik })
  if ($n.Count -ne 1) { throw "Oczekiwano jednej kopii w pliku, jest $($n.Count): $Plik" }
  $n = $n[0]
  if ($n.IsDamaged -or -not $n.HasBackupChecksums) { throw "Kopia uszkodzona albo bez sum kontrolnych: $Plik" }
  $f = @(Invoke-Sql $Polaczenie 'RESTORE FILELISTONLY FROM DISK = @p' @{ p = $Plik } | ForEach-Object {
      [ordered]@{ Id = [int64]$_.FileId; Logiczna = [string]$_.LogicalName; Fizyczna = [string]$_.PhysicalName; Typ = [string]$_.Type; Rozmiar = [int64]$_.Size } })
  @{
    NazwaBazy = [string]$n.DatabaseName; Guid = [string]$n.BackupSetGUID; Podstawa = [string]$n.DifferentialBaseGUID
    Rodzina = [string]$n.FamilyGUID; WersjaSql = "$($n.SoftwareVersionMajor).$($n.SoftwareVersionMinor).$($n.SoftwareVersionBuild)"
    Rozmiar = ([IO.FileInfo]$Plik).Length; Pliki = $f; ZlaPodstawa = $false
  }
}

# ---------- komplety (pełna i jej różnicowe) ----------

# Uszkodzony komplet.json nie przerywa biegu: komplet jest pomijany i trafia na tę listę, żeby go zgłosić.
$script:Nieczytelne = New-Object Collections.Generic.List[string]
function Get-Komplety([string]$FolderBazy) {
  if (-not [IO.Directory]::Exists($FolderBazy)) { return }
  foreach ($d in [IO.Directory]::GetDirectories($FolderBazy)) {
    $j = Join-Path $d 'komplet.json'
    if (-not [IO.File]::Exists($j)) { continue }
    try {
      $k = Read-Json $j
      foreach ($n in 'Stan','Baza','Rodowod','Zarchiwizowany') { if ($k.$n -isnot [string]) { throw "pole $n" } }
      $k.Kopie = @($k.Kopie)
      foreach ($c in $k.Kopie) {
        # Nazwa pliku z json nie może wyprowadzić poza folder kompletu
        if ($c.Plik -notmatch '^(pelna|roznicowa_[\d_-]+)\.bak$') { throw "nazwa pliku $($c.Plik)" }
        if (-not $c.PSObject.Properties['Nr']) { $c | Add-Member Nr 0 }
      }
      foreach ($n in 'Rodzina','Utworzona','Sprawdzono','BladKontroli') { if (-not $k.PSObject.Properties[$n]) { $k | Add-Member $n '' } }
    } catch { if (-not $script:Nieczytelne.Contains($d)) { $script:Nieczytelne.Add($d) }; continue }
    $k | Add-Member Folder $d -Force
    $k | Add-Member Brakuje @() -Force
    # Gotowy, gdy pełna istnieje, ma zapisany rozmiar i nie oblała późniejszej kontroli
    $dobry = $k.Stan -eq 'gotowy' -and -not $k.BladKontroli
    if ($k.Stan -eq 'gotowy') {
      $sa = @($k.Kopie | Where-Object { $i = [IO.FileInfo](Join-Path $d $_.Plik); $i.Exists -and $i.Length -eq $_.Rozmiar })
      $k.Brakuje = @($k.Kopie | Where-Object { $_.Plik -notin @($sa | ForEach-Object { $_.Plik }) } | ForEach-Object { $_.Plik })
      $k.Kopie = $sa
      if (@($sa | Where-Object Rodzaj -eq 'pelna').Count -ne 1) { $dobry = $false }
    }
    $k | Add-Member Dobry $dobry -Force
    $k
  }
}

function Save-Komplet($Komplet) {
  Write-Json (Join-Path $Komplet.Folder 'komplet.json') ($Komplet | Select-Object * -ExcludeProperty Folder, Dobry, Brakuje)
}

# Kolejność kopii wyznacza numer, nie zegar: zegar serwera można cofnąć
function Get-Kolejnosc($Komplet) { $p = Get-Pelna $Komplet; '{0:D10}|{1}' -f [int]$p.Nr, $p.Start }
function Get-Pelna($Komplet) { $Komplet.Kopie | Where-Object Rodzaj -eq 'pelna' | Select-Object -First 1 }
function Get-Roznicowa($Komplet, [DateTime]$Do = [DateTime]::MaxValue) {
  $g = $Do.ToUniversalTime().ToString('o')
  if ($Do -eq [DateTime]::MaxValue) { $g = '9999' }
  $Komplet.Kopie | Where-Object { $_.Rodzaj -eq 'roznicowa' -and [string]::CompareOrdinal($_.Start, $g) -le 0 } | Sort-Object Nr, Start | Select-Object -Last 1
}

# Własne pliki pomocnicze: skrypty i tymczasowe. Gotowa kopia .bak jest nasza tylko wtedy, gdy wymienia ją opis kompletu.
function Test-Pomocniczy([string]$Plik) { [IO.Path]::GetFileName($Plik) -match '^((pelna|roznicowa_[\d_-]+)\.bak\.tmp|(restore(-proba)?\.sql|ODTWORZ\.bat|odtworz\.ps1|CZYTAJ-TO\.txt)(\.nowy)?)$' }
# Kopie, których nie ma w opisie, np. po biegu przerwanym tuż przed zapisem opisu. Każda może być jedynym takim punktem.
function Get-NieznaneKopie($Komplet) {
  $znane = @($Komplet.Kopie | ForEach-Object { $_.Plik })
  [IO.Directory]::GetFiles($Komplet.Folder) | Where-Object { $_ -match '\.bak$' -and [IO.Path]::GetFileName($_) -notin $znane }
}

# Kasuje tylko kopie z opisu i własne pliki pomocnicze, tak samo w pierwszym przebiegu i po wznowieniu.
# Nieznana kopia zostaje razem z opisem, żeby każdy bieg o niej przypominał. Gdy leży coś innego obcego, zostaje sam folder.
function Remove-Komplet($Komplet) {
  $d = $Komplet.Folder; $znane = @($Komplet.Kopie | ForEach-Object { $_.Plik })
  if (-not [IO.File]::Exists((Join-Path $d 'komplet.json'))) { throw "To nie jest komplet kopii: $d" }
  # Przerwane kasowanie dokończy następny bieg
  $Komplet.Stan = 'usuwany'; Save-Komplet $Komplet
  foreach ($f in [IO.Directory]::GetFiles($d)) {
    if ([IO.Path]::GetFileName($f) -in $znane -or (Test-Pomocniczy $f)) { [IO.File]::Delete($f) }
  }
  if (@(Get-NieznaneKopie $Komplet).Count) { return }
  $obce = @([IO.Directory]::GetFileSystemEntries($d) | Where-Object { [IO.Path]::GetFileName($_) -notin 'komplet.json','komplet.json.nowy' })
  [IO.File]::Delete((Join-Path $d 'komplet.json.nowy'))
  [IO.File]::Delete((Join-Path $d 'komplet.json'))
  if (-not $obce.Count) { [IO.Directory]::Delete($d) }
}

# ---------- skrypty odtworzenia ----------

# Fragment T-SQL odtwarzający jedną bazę. Zmienne @nadpisz, @folder, @blad, @dostep, @zle, @p1..@pN deklaruje wołający.
# RECOVERY jest tylko tutaj, po udanej pełnej i różnicowej tej samej bazy. Po błędzie baza zostaje w RESTORING, a nie w starszym stanie.
# $Kopie: tablica obiektów { Wyrazenie = 'N''ścieżka''' ; Pliki = ... } - pełna, opcjonalnie różnicowa.
function Get-BlokRestore([string]$Cel, $Kopie) {
  $nz = Format-Nazwa $Cel; $tx = Format-Tekst $Cel; $kod = Get-NazwaFolderu $Cel
  $s = New-Object Collections.Generic.List[string]
  $s.Add("SET @blad = 0; SET @dostep = NULL;")
  $s.Add("IF DB_ID($tx) IS NOT NULL AND @nadpisz = 0")
  $s.Add("BEGIN SET @blad = 1; RAISERROR(N'Baza %s istnieje. Zeby ja nadpisac, zmien na gorze @nadpisz = 0 na 1.', 16, 1, $tx); END")
  $s.Add("ELSE IF DB_ID($tx) IS NOT NULL AND EXISTS (SELECT 1 FROM sys.databases WHERE name = $tx AND state = 0)")
  # Tryb dostępu zmieniany jest i cofany tylko wtedy, gdy zmienił go ten skrypt
  $s.Add("BEGIN")
  $s.Add("  SELECT @dostep = user_access FROM sys.databases WHERE name = $tx;")
  $s.Add("  IF @dostep <> 1 BEGIN EXEC(" + (Format-Tekst "ALTER DATABASE $nz SET SINGLE_USER WITH ROLLBACK IMMEDIATE;") + "); IF @@ERROR <> 0 SET @blad = 1; END")
  $s.Add("END")
  $znane = @(); $nr = 0
  foreach ($k in $Kopie) {
    $nr++
    # MOVE przy różnicowej tylko dla plików dodanych po pełnej
    $nowe = @($k.Pliki | Where-Object { $_.Id -notin $znane }); $znane += @($nowe | ForEach-Object { $_.Id })
    $s.Add("IF @blad = 0"); $s.Add('BEGIN')
    $i = 0; $m = @()
    foreach ($f in $nowe) {
      $i++
      $e = switch ($f.Typ) { 'L' { '.ldf' } 'D' { if ($f.Id -eq 1) { '.mdf' } else { '.ndf' } } default { '' } }
      $s.Add("  SET @p$i = COALESCE(@folder + " + (Format-Tekst "\${kod}_$($f.Id)$e") + ", " + (Format-Tekst $f.Fizyczna) + ");")
      $m += "    MOVE " + (Format-Tekst $f.Logiczna) + " TO @p$i,"
    }
    $s.Add("  SET @plik = $($k.Wyrazenie);")
    # REPLACE tylko na wyraźne życzenie: bez niego SQL nie nadpisze plików, które leżą na miejscu, np. odłączonej bazy
    foreach ($wariant in $(if ($nr -eq 1) { 'nadpisz', 'zwykly' } else { 'zwykly' })) {
      if ($nr -eq 1) { $s.Add($(if ($wariant -eq 'nadpisz') { '  IF @nadpisz = 1' } else { '  ELSE' })) }
      $s.Add("  RESTORE DATABASE $nz FROM DISK = @plik WITH FILE = 1, CHECKSUM,")
      foreach ($x in $m) { $s.Add($x) }
      if ($wariant -eq 'nadpisz') { $s.Add('    REPLACE,') }
      $s.Add("    NORECOVERY, STATS = 10;")
    }
    $s.Add("  IF @@ERROR <> 0 SET @blad = 1;"); $s.Add('END')
  }
  $s.Add("IF @blad = 0 BEGIN RESTORE DATABASE $nz WITH RECOVERY; IF @@ERROR <> 0 SET @blad = 1; END")
  $s.Add("IF @blad = 1")
  $s.Add("BEGIN")
  $s.Add("  SET @zle = @zle + $tx + N'; ';")
  $s.Add("  IF @dostep <> 1 AND EXISTS (SELECT 1 FROM sys.databases WHERE name = $tx AND state = 0 AND user_access = 1)")
  $s.Add("  BEGIN IF @dostep = 0 EXEC(" + (Format-Tekst "ALTER DATABASE $nz SET MULTI_USER;") + ") ELSE EXEC(" + (Format-Tekst "ALTER DATABASE $nz SET RESTRICTED_USER;") + "); END")
  $s.Add("END")
  $s.Add('')
  $s -join "`r`n"
}

# Cały skrypt. $Pozycje: { Cel; Opis; Kopie }
function Get-SkryptRestore($Pozycje, [string]$Naglowek, [string]$Folder, [string]$Dodatek = '') {
  $ile = 1; foreach ($p in $Pozycje) { foreach ($k in $p.Kopie) { $ile = [Math]::Max($ile, @($k.Pliki).Count) } }
  $s = New-Object Collections.Generic.List[string]
  foreach ($l in $Naglowek -split "`r?`n") { $s.Add('-- ' + $l) }
  $s.Add('-- Uruchamia administrator SQL. Caly plik to jeden wsad: nie dziel go i nie dodawaj GO.')
  $s.Add('SET NOCOUNT ON; SET XACT_ABORT OFF;')
  $s.Add('DECLARE @nadpisz bit = 0;                -- 1 = nadpisz istniejaca baze i pliki lezace na jej miejscu')
  $f = if ($Folder) { Format-Tekst $Folder } else { 'NULL' }
  $s.Add("DECLARE @folder nvarchar(260) = $f;    -- folder plikow bazy; NULL = miejsca oryginalne")
  if ($Dodatek) { $s.Add($Dodatek) }
  $s.Add("DECLARE @blad bit, @dostep tinyint, @zle nvarchar(max) = N'', @plik nvarchar(400);")
  $s.Add('DECLARE ' + ((1..$ile | ForEach-Object { "@p$_ nvarchar(400)" }) -join ', ') + ';')
  $s.Add('')
  foreach ($p in $Pozycje) {
    foreach ($l in $p.Opis -split "`r?`n") { $s.Add('-- ' + $l) }
    $s.Add((Get-BlokRestore $p.Cel $p.Kopie))
  }
  $s.Add("IF @zle <> N'' RAISERROR(N'NIEODTWORZONE: %s', 16, 1, @zle);")
  $s.Add("ELSE PRINT N'GOTOWE.';")
  $s -join "`r`n"
}

function Get-Lokalnie([string]$Utc) { [DateTime]::Parse($Utc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToLocalTime() }

# Nazwa bazy w komentarzu nie może przerwać linii
function Format-Komentarz([string]$t) { $t -replace '[\x00-\x1f\u0085\u2028\u2029]', '?' }

function Get-Pozycja($Komplet, [string]$Cel, [DateTime]$Do = [DateTime]::MaxValue) {
  $kopie = @(Get-Pelna $Komplet) + @(Get-Roznicowa $Komplet $Do | Where-Object { $_ })
  $opis = "$(Format-Komentarz $Komplet.Baza): stan z $((Get-Lokalnie $kopie[-1].Start).ToString('yyyy-MM-dd HH:mm:ss')) ($(($kopie | ForEach-Object { $_.Rodzaj }) -join ' + '))"
  [pscustomobject]@{
    Cel = $Cel; Opis = $opis
    Kopie = @($kopie | ForEach-Object { [pscustomobject]@{ Wyrazenie = (Format-Tekst (Join-Path $Komplet.Folder $_.Plik)); Pliki = @($_.Pliki) } })
  }
}

function Get-NazwaProby([string]$Baza) { $(if ($Baza.Length -gt 122) { $Baza.Substring(0, 122) } else { $Baza }) + '_PROBA' }

# ---------- przywracanie jednym kliknięciem ----------

# odtworz.ps1 razem z funkcjami wspólnymi w jednym pliku: ma działać na nowym serwerze, gdzie pakietu nie ma
$script:FolderSkryptow = $PSScriptRoot
$script:AdresPakietu = 'https://github.com/AdalbertKing/mssql-windows-scripts-for-multiple-backup-and-restore-all-databases/releases'
$script:Program = ''
function Get-ProgramOdtworz {
  if (-not $script:Program) {
    $t = [IO.File]::ReadAllText((Join-Path $script:FolderSkryptow 'odtworz.ps1'))
    foreach ($n in 'wspolne.ps1','wspolne-archiwum.ps1') {
      $w = ". (Join-Path `$PSScriptRoot '$n')"
      if ($t.IndexOf($w) -lt 0) { throw "odtworz.ps1 nie wczytuje $n" }
      $t = $t.Replace($w, [IO.File]::ReadAllText((Join-Path $script:FolderSkryptow $n)))
    }
    $script:Program = $t
  }
  $script:Program
}

# $Lista: obiekty { Baza, Dane, Pliki }. Tekst dla kogoś, kto widzi ten zestaw pierwszy raz i się spieszy.
function Get-CzytajTo([string]$Bat, [string]$Folder, [string]$Instancja, [string]$WersjaSql, $Lista) {
  $jedna = $Bat -eq 'ODTWORZ.bat'
  $s = New-Object Collections.Generic.List[string]
  $dodaj = { param([string[]]$l) foreach ($x in $l) { $s.Add($x) } }
  & $dodaj @("PRZYWRACANIE $(if ($jedna) { 'BAZY ' + (Format-Komentarz $Lista[0].Baza) } else { 'BAZ SQL' })", '',
    'PO ATAKU WIRUSA',
    '  Odłącz serwer od sieci. Dysku z kopiami nie podłączaj do zarażonego komputera. Pracuj na drugiej kopii tego folderu.',
    '  Pliki .bat i .ps1 stąd uruchamiaj tylko wtedy, gdy dysk z nimi był odłączony, zanim zaczął się atak.',
    '  Gdy nie masz pewności, nie uruchamiaj stąd niczego: wirus mógł je podmienić. Na czystym komputerze pobierz pakiet:',
    "  $script:AdresPakietu",
    '  Rozpakuj go na serwerze i przeciągnij ten folder na ODTWORZ-Z-FOLDERU.bat z pakietu. Dalsze kroki są takie same.', '',
    'CO ZROBIĆ',
    "  1. Na serwerze musi działać SQL Server w wersji co najmniej $WersjaSql.$(if ($Instancja) { " Dawna instancja: $Instancja." })",
    '  2. Ten folder musi leżeć na dysku lokalnym serwera SQL. Jeśli leży gdzie indziej, skopiuj go cały.',
    "  3. Kliknij dwa razy $Bat i zatwierdź okno Windows.",
    '  4. Odpowiadaj na pytania. Istniejącej bazy program nie nadpisze bez potwierdzenia.', '',
    'GDZIE MUSZĄ LEŻEĆ KOPIE',
    "  Dawne miejsce: $Folder",
    '  Może być inny folder i inny dysk, ale lokalny na serwerze SQL, nie udział sieciowy.')
  & $dodaj $(if ($jedna) { @("  Razem muszą być: $Bat, odtworz.ps1, komplet.json i wszystkie pliki .bak.") } else { @("  Razem muszą być: $Bat, odtworz.ps1 i wszystkie podfoldery z bazami, bez zmiany ich nazw i układu.") })
  & $dodaj @('', 'GDZIE TRAFIĄ BAZY')
  $m = @($Lista | ForEach-Object { $b = $_.Baza; $_.Pliki | ForEach-Object { [pscustomobject]@{ F = [IO.Path]::GetDirectoryName($_.Fizyczna); B = $b } } })
  foreach ($g in @($m | Group-Object F | Sort-Object Name)) {
    $n = @($g.Group | ForEach-Object { Format-Komentarz $_.B } | Sort-Object -Unique)
    $s.Add("  $($g.Name)"); if (-not $jedna) { $s.Add("      baz: $($n.Count)") }
  }
  & $dodaj @('  Utwórz te foldery przed kliknięciem. Usługa SQL musi mieć tam prawo zapisu.',
    '  Gdy folderu nie ma, program użyje domyślnego folderu baz SQL. Zawsze pokazuje, gdzie zapisuje pliki.',
    '  Plik, który już tam leży, zostaje. Baza dostaje wtedy pliki o nowych nazwach.', '',
    $(if ($jedna) { 'KOPIA Z' } else { 'BAZY I DATA OSTATNIEJ KOPII' }))
  foreach ($x in @($Lista | Sort-Object Baza)) { $s.Add("  $((Get-Lokalnie $x.Dane).ToString('yyyy-MM-dd HH:mm'))  $(Format-Komentarz $x.Baza)") }
  & $dodaj @('', 'PO PRZYWRÓCENIU',
    '  Loginy i hasła SQL nie są w kopiach baz. Na nowym serwerze trzeba je założyć; program wypisze, których brakuje.',
    '  Baz master i msdb ten program nie przywraca.')
  if ($jedna) { $s.Add('  Inny dzień: ODTWORZ.bat w sąsiednim folderze z inną datą. Wszystkie bazy naraz: ODTWORZ-WSZYSTKO.bat dwa foldery wyżej.') }
  $s -join "`r`n"
}

# Nie -File: PowerShell nie otwiera nim ścieżki z niesparowanym nawiasem [ ], a taki może być w nazwie bazy
$script:PolecenieOdtworz = '& ([Management.Automation.WildcardPattern]::Escape($env:MSSQL_KOPIE_ODTWORZ))'
function Write-Gotowce([string]$Folder, [string]$Bat, [string]$Instancja, [string]$WersjaSql, $Lista) {
  $p = @{ 'odtworz.ps1' = (Get-ProgramOdtworz); 'CZYTAJ-TO.txt' = (Get-CzytajTo $Bat $Folder $Instancja $WersjaSql $Lista)
    $Bat = "@echo off`r`ntitle Przywracanie baz SQL`r`nset `"MSSQL_KOPIE_ODTWORZ=%~dp0odtworz.ps1`"`r`npowershell.exe -NoProfile -ExecutionPolicy Bypass -Command `"$($script:PolecenieOdtworz); exit `$LASTEXITCODE`"`r`nexit /b %ERRORLEVEL%`r`n" }
  foreach ($n in $p.Keys) {
    $f = Join-Path $Folder $n
    if ([IO.File]::Exists($f) -and [IO.File]::ReadAllText($f) -ceq $p[$n]) { continue }
    if ($n -eq $Bat) { Write-Plik $f $p[$n] ([Text.Encoding]::ASCII) } else { Write-Plik $f $p[$n] }
  }
}
function Get-DoSpisu($Komplet) { $k = @(@(Get-Pelna $Komplet) + @(Get-Roznicowa $Komplet | Where-Object { $_ }))[-1]; [pscustomobject]@{ Baza = $Komplet.Baza; Dane = $k.Start; Pliki = @($k.Pliki) } }
function Write-GotowceKompletu($Komplet) { Write-Gotowce $Komplet.Folder 'ODTWORZ.bat' $Komplet.Instancja $Komplet.WersjaSql @(Get-DoSpisu $Komplet) }
