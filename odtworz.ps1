#requires -Version 5.1
# Przywracanie baz po kliknięciu ODTWORZ.bat albo ODTWORZ-WSZYSTKO.bat. Prowadzi krok po kroku i niczego nie nadpisuje bez potwierdzenia.
# Bieg kopii zapisuje ten plik obok kopii razem z funkcjami wspólnymi, więc działa też na serwerze bez zainstalowanego pakietu.
# Kopii szuka w swoim folderze, nie pod dawną ścieżką. Uruchomiony z pakietu (ODTWORZ-Z-FOLDERU.bat) pyta o folder i nie uruchamia
# z niego niczego: czyta tylko opisy i pliki .bak.
# Kod: 0 wszystko przywrócone, 1 przywrócone, ale coś w starszym stanie albo nie wiadomo, czy to wszystko, 2 czegoś nie przywrócono, 3 nic nie zrobiono.
param(
  [string]$Folder,
  # Parametry niżej są dla testów i skryptów; po kliknięciu program o wszystko pyta
  [switch]$BezPytan, [string]$Instancja, [string]$Bazy, [string]$Wybor, [string]$Potwierdzenie, [string]$FolderDziennika, [string]$FolderDanych
)
. (Join-Path $PSScriptRoot 'wspolne.ps1')
. (Join-Path $PSScriptRoot 'wspolne-archiwum.ps1')

$zPakietu = [IO.File]::Exists((Join-Path $PSScriptRoot 'wspolne.ps1'))
$script:Zapis = New-Object Collections.Generic.List[string]
function Pisz([string]$t = '', [string]$Kolor = 'Gray') { $script:Zapis.Add($t); Write-Host $t -ForegroundColor $Kolor }
function Pytaj([string]$t, [string]$Gotowa) { if ($BezPytan) { $o = $Gotowa } else { $o = Read-Host $t }; $script:Zapis.Add("${t}: $o"); "$o".Trim() }

# Czego nie da się przywrócić, bo nie ma dobrej kopii: nazwa bazy albo folder. Trafia do podsumowania, nie tylko na ekran.
$script:Problemy = New-Object Collections.Generic.List[string]
$script:BezSpisu = ''

# Czy obok wybranej kopii jest nowsza, której nie da się użyć. Foldery mają w nazwie datę, więc działa też, gdy zniknął opis.
function Test-Nowsze([string]$Folder, [string[]]$Znane) {
  $m = [IO.Path]::GetFileName($Folder)
  @([IO.Directory]::GetDirectories([IO.Path]::GetDirectoryName($Folder)) | Where-Object { -not $_.EndsWith('.w-toku') -and [string]::CompareOrdinal([IO.Path]::GetFileName($_), $m) -gt 0 -and $Znane -notcontains $_ }).Count -gt 0
}

# Kopie do przywrócenia, po jednej na bazę: najnowsza dobra, z bieżących kopii albo z archiwum
function Get-Zrodla([string]$F) {
  $nowa = { param($k, $starsza) $w = @(Get-Pelna $k) + @(Get-Roznicowa $k | Where-Object { $_ })
    [pscustomobject]@{ Baza = $k.Baza; Dane = $w[-1].Start; Rodzaj = $(if ($w.Count -gt 1) { 'pełna + różnicowa' } else { 'pełna' }); WersjaSql = $k.WersjaSql; Kopie = $w; Folder = $k.Folder; Wpis = $null; Starsza = ($starsza -or $k.Brakuje.Count -gt 0) } }
  if ([IO.File]::Exists("$F\komplet.json")) {
    foreach ($k in @(Get-Komplety ([IO.Path]::GetDirectoryName($F)) | Where-Object { $_.Folder -eq $F })) {
      if ($k.Baza -in 'master','msdb') { throw 'Baz master i msdb ten program nie przywraca.' }
      if ($k.Brakuje.Count) { Pisz "UWAGA: brakuje albo zmieniły rozmiar: $($k.Brakuje -join ', ')" Yellow }
      if ($k.Dobry) { & $nowa $k $false }
    }
    return
  }
  if ([IO.File]::Exists("$F\mssql-kopie-archiwum.json")) {
    $wszystkie = @(Get-WpisyArchiwum $F)
    # Spis mówi, czego się spodziewać. Służy tylko do porównania nazw: żadna ścieżka z niego nie jest otwierana.
    $spis = @(); $p = Join-Path $F 'spis.csv'
    try { $spis = @(ConvertFrom-Csv ([IO.File]::ReadAllText($p)) -Delimiter ';'); if (-not $spis.Count -or @($spis | Where-Object { -not $_.baza -or -not $_.folder }).Count) { throw 'zła treść' } }
    catch { $spis = @(); $script:BezSpisu = "nie mogę sprawdzić, czy to wszystkie bazy: spis.csv jest nieczytelny albo go nie ma" }
    foreach ($b in @($spis | Group-Object baza -CaseSensitive | ForEach-Object { $_.Name })) {
      if (-not @($wszystkie | Where-Object Baza -ceq $b).Count) { $script:Problemy.Add("${b}: jest w spisie archiwum, ale nie ma jej kopii") }
    }
    foreach ($d in [IO.Directory]::GetDirectories($F)) {
      $wsz = @($wszystkie | Where-Object { [IO.Path]::GetDirectoryName($_.Folder) -eq $d })
      if (-not $wsz.Count) { if ([IO.Directory]::GetDirectories($d).Count) { $script:Problemy.Add("${d}: brak czytelnego wpisu archiwum") }; continue }
      foreach ($g in @($wsz | Group-Object Baza -CaseSensitive)) {
        $w = @($g.Group | Sort-Object Dane)[-1]; $m = [IO.Path]::GetFileName($w.Folder)
        $spisane = @($spis | Where-Object { $_.baza -ceq $w.Baza -and [string]::CompareOrdinal(($_.folder -split '\\')[-1], $m) -gt 0 })
        [pscustomobject]@{ Baza = $w.Baza; Dane = $w.Dane; Rodzaj = 'archiwum'; WersjaSql = $w.WersjaSql; Kopie = @($w.Kopie); Folder = $w.Folder; Wpis = $w; Starsza = ((Test-Nowsze $w.Folder @($wsz | ForEach-Object { $_.Folder })) -or $spisane.Count -gt 0) }
      }
    }
    return
  }
  foreach ($d in [IO.Directory]::GetDirectories($F)) {
    if ([IO.Path]::GetFileName($d) -in 'master','msdb') { continue }
    $czytelne = @(Get-Komplety $d); $wsz = @($czytelne | Where-Object { $_.Stan -eq 'gotowy' })
    if (-not $wsz.Count) { $script:Problemy.Add("${d}: brak czytelnej kopii"); continue }
    foreach ($g in @($wsz | Group-Object Baza -CaseSensitive)) {
      $dobre = @($g.Group | Where-Object Dobry | Sort-Object { Get-Kolejnosc $_ })
      if (-not $dobre.Count) { $script:Problemy.Add("$($g.Name): żadna kopia nie jest cała"); continue }
      & $nowa $dobre[-1] (Test-Nowsze $dobre[-1].Folder @($czytelne | Where-Object { $_.Dobry -or $_.Stan -ne 'gotowy' -or $_.Baza -cne $g.Name } | ForEach-Object { $_.Folder }))
    }
  }
}

function Get-Instancje {
  $k = 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\Instance Names\SQL'
  if (Test-Path $k) { @((Get-Item $k).Property) }
}
function Get-Usluga([string]$Nazwa) { if ($Nazwa -eq 'MSSQLSERVER') { 'MSSQLSERVER' } else { "MSSQL`$$Nazwa" } }

function Open-Sql([string]$Adres, $Haslo) {
  $b = New-Object Data.SqlClient.SqlConnectionStringBuilder
  $b['Data Source'] = $Adres; $b['Initial Catalog'] = 'master'; $b['Application Name'] = 'mssql-kopie odtworz'; $b['Connect Timeout'] = 30; $b['Pooling'] = $false
  if (-not $Haslo) { $b['Integrated Security'] = $true }
  $c = New-Object Data.SqlClient.SqlConnection $b.ConnectionString
  if ($Haslo) { $Haslo.MakeReadOnly(); $c.Credential = New-Object Data.SqlClient.SqlCredential 'sa', $Haslo }
  $c.Open(); $c
}
# Najpierw konto Windows, a gdy nie jest administratorem SQL: hasło sa. Hasło nigdzie nie jest zapisywane.
function Connect-Admin([string]$Adres) {
  try { $c = Open-Sql $Adres $null; if (Test-AdminSql $c) { return $c }; $c.Dispose(); $x = 'Twoje konto Windows nie jest administratorem tego SQL.' }
  catch { $x = "Konto Windows: $(Get-BladSql $_)" }
  if ($BezPytan) { throw $x }
  Pisz $x
  for ($i = 1; $i -le 3; $i++) {
    try { $c = Open-Sql $Adres (Read-Host 'Hasło administratora SQL (sa)' -AsSecureString); if (Test-AdminSql $c) { return $c }; $c.Dispose() }
    catch { Pisz "Nie udało się zalogować: $(Get-BladSql $_)" Yellow }
  }
  throw 'Bez logowania administratora SQL nie da się przywrócić baz. Gdy sa jest wyłączone, zaloguj się do Windows kontem, które instalowało SQL.'
}

# Baza na serwerze pod tą nazwą, porównaną tak, jak robi to ten serwer. Numer i data utworzenia odróżniają ją od innej o tej samej nazwie.
function Get-NaSerwerze($Pol, [string]$Nazwa) {
  foreach ($w in @(Invoke-Sql $Pol 'SELECT name, database_id, create_date, state_desc, SUSER_SNAME(owner_sid) AS wlasciciel FROM sys.databases WHERE name = @n' @{ n = $Nazwa })) {
    [pscustomobject]@{ Nazwa = [string]$w.name; Id = [int]$w.database_id; Utworzona = [DateTime]$w.create_date; Stan = [string]$w.state_desc; Wlasciciel = [string]$w.wlasciciel }
  }
}
function Get-PlikiBazy($Pol, [int]$Id) { @(Invoke-Sql $Pol 'SELECT physical_name FROM sys.master_files WHERE database_id = @i' @{ i = $Id } | ForEach-Object { [string]$_.physical_name }) }

# Powód, dla którego tej kopii nie wolno użyć na tym serwerze, albo pusty tekst
function Get-Przeszkoda($Pol, $Z, $Wybrane) {
  if ($Z.NaSerwerze) {
    if ($Z.NaSerwerze.Id -le 4) { return "'$($Z.NaSerwerze.Nazwa)' to na tym serwerze baza systemowa" }
    if ($Z.NaSerwerze.Nazwa -cne $Z.Baza) { return "na serwerze jest baza '$($Z.NaSerwerze.Nazwa)', której nazwę ten serwer uznaje za tę samą. Nie ruszam jej" }
  }
  foreach ($x in $Wybrane) {
    if (-not [object]::ReferenceEquals($x, $Z) -and @(Invoke-Sql $Pol 'SELECT 1 AS t WHERE @a = @b' @{ a = $Z.Baza; b = $x.Baza }).Count) { return "ten serwer nie odróżnia jej od '$($x.Baza)' ($($x.Folder)). Przywróć je osobno, każdą z jej folderu" }
  }
  ''
}

# Jedyne miejsce, w którym powstają ścieżki plików. Jedna ścieżka na plik bazy, wspólna dla pełnej i różnicowej.
# Zajęta ścieżka dostaje nową nazwę. Nic tu nie zezwala na zastąpienie pliku: skrypt nie używa REPLACE, więc istniejącego pliku nie ruszy sam SQL.
function Get-Mapa($Opisy, [string]$Cel, [bool]$Dawne, [string]$Domyslny) {
  $znak = [guid]::NewGuid().ToString('N').Substring(0, 8); $kod = Get-NazwaFolderu $Cel; $m = @{}; $zajete = @()
  foreach ($o in $Opisy) { foreach ($p in $o.Pliki) { $m[[string]$p.Id] = $p } }
  foreach ($id in @($m.Keys)) {
    $p = [string]$m[$id].Fizyczna; $dir = [IO.Path]::GetDirectoryName($p)
    if (-not $Dawne -or -not [IO.Directory]::Exists($dir)) { $dir = $Domyslny }
    $n = Join-Path $dir ([IO.Path]::GetFileName($p))
    if (-not $Dawne -or $zajete -contains $n -or [IO.File]::Exists($n)) { $n = Join-Path $dir "${kod}_${id}_$znak$([IO.Path]::GetExtension($p))" }
    $zajete += $n; $m[$id] = [pscustomobject]@{ Sciezka = $n; Rozmiar = [int64]$m[$id].Rozmiar }
  }
  $m
}

# Usługa SQL musi umieć przeczytać kopie. Przeniesiony folder często ma prawa ze starego serwera.
function Test-Odczyt($Pol, [string]$Plik, [string]$Usluga) {
  $q = 'RESTORE HEADERONLY FROM DISK = @p'
  try { [void](Invoke-Sql $Pol $q @{ p = $Plik }); return '' } catch { $b = Get-BladSql $_ }
  if ($b -notmatch '\[3201\]') { return $b }
  Pisz "Usługa SQL nie ma dostępu do kopii. Nadaję jej prawo odczytu: $Folder"
  & "$env:SystemRoot\System32\icacls.exe" $Folder /grant "NT SERVICE\${Usluga}:(OI)(CI)RX" | Out-Null
  try { [void](Invoke-Sql $Pol $q @{ p = $Plik }); '' }
  catch { "$(Get-BladSql $_) | Skopiuj cały folder kopii na dysk lokalny tego serwera, np. C:\kopie-sql, i kliknij ponownie." }
}

# Folderu, do którego nie mamy wglądu, nie sprawdzamy: brak miejsca zgłosi wtedy sam SQL
function Test-Miejsce([string]$F, [int64]$Trzeba) {
  try { $w = Get-WolneMiejsce $F } catch { Pisz "  nie sprawdziłem wolnego miejsca w $F"; return '' }
  if ($w -lt $Trzeba + 100MB) { "za mało miejsca w ${F}: potrzeba $([Math]::Ceiling($Trzeba / 1MB)) MB" } else { '' }
}

# Odtwarza kopię jako nową bazę $Cel, której na serwerze nie ma. Po błędzie usuwa tylko to, co sama założyła.
function Restore-Nowa($Pol, $Pliki, $Opisy, [string]$Cel, $Mapa, [string]$Opis) {
  if (Get-NaSerwerze $Pol $Cel) { return "baza '$Cel' już istnieje" }
  $kopie = @(for ($i = 0; $i -lt $Pliki.Count; $i++) {
      [pscustomobject]@{ Wyrazenie = (Format-Tekst $Pliki[$i]); Pliki = @($Opisy[$i].Pliki | ForEach-Object { [pscustomobject]@{ Id = $_.Id; Logiczna = $_.Logiczna; Typ = $_.Typ; Fizyczna = $Mapa[[string]$_.Id].Sciezka } }) } })
  $p = $Pol.CreateCommand(); $p.CommandText = Get-SkryptRestore @([pscustomobject]@{ Cel = $Cel; Opis = $Opis; Kopie = $kopie }) 'odtworz.ps1' ''; $p.CommandTimeout = 0
  try { [void]$p.ExecuteNonQuery(); $b = '' } catch { $b = Get-BladSql $_ } finally { $p.Dispose() }
  $s = Get-NaSerwerze $Pol $Cel
  if (-not $b -and (-not $s -or $s.Stan -ne 'ONLINE')) { $b = "baza jest w stanie: $(if ($s) { $s.Stan } else { 'BRAK' })" }
  if ($b -and $s) { Remove-Nowa $Pol $Cel $Mapa }
  $b
}
# Usuwa bazę tylko wtedy, gdy wszystkie jej pliki są z tej mapy, czyli założył ją ten bieg
function Remove-Nowa($Pol, [string]$Cel, $Mapa) {
  $s = Get-NaSerwerze $Pol $Cel; if (-not $s) { return }
  $moje = @($Mapa.Values | ForEach-Object { $_.Sciezka })
  if (@(Get-PlikiBazy $Pol $s.Id | Where-Object { $moje -notcontains $_ }).Count) { return }
  try { [void](Invoke-Sql $Pol "DROP DATABASE $(Format-Nazwa $Cel)") } catch { Pisz "  Nie usunąłem niedokończonej bazy ${Cel}: $(Get-BladSql $_)" Yellow }
}

# Podmiana: stara baza znika dopiero, gdy nowa stoi obok sprawdzona. Cel jest rozpoznawany jeszcze raz w tym samym wsadzie co DROP.
function Switch-Baza($Pol, $Stara, [string]$Nowa, $Mapa, [bool]$TylkoChora) {
  $q = Format-Nazwa $Stara.Nazwa; $pliki = Get-PlikiBazy $Pol $Stara.Id
  $sql = @"
SET XACT_ABORT OFF;
DECLARE @dostep tinyint, @stan tinyint;
SELECT @dostep = user_access, @stan = state FROM sys.databases WHERE name = @n AND name = @n COLLATE Latin1_General_BIN2 AND database_id = @id AND database_id > 4 AND create_date = @kiedy;
IF @stan IS NULL BEGIN RAISERROR(N'Baza na serwerze zmienila sie od wyboru. Nie ruszam jej.', 16, 1); RETURN; END
IF @tylkoChora = 1 AND @stan = 0 BEGIN RAISERROR(N'Baza w miedzyczasie zaczela dzialac. Nie ruszam jej.', 16, 1); RETURN; END
IF @stan = 0 AND @dostep <> 1 BEGIN EXEC(N'ALTER DATABASE $($q.Replace("'", "''")) SET SINGLE_USER WITH ROLLBACK IMMEDIATE'); IF @@ERROR <> 0 RETURN; END
DROP DATABASE $q;
IF @@ERROR <> 0 AND @stan = 0 AND @dostep <> 1 AND DB_ID(@n) = @id EXEC(N'ALTER DATABASE $($q.Replace("'", "''")) SET MULTI_USER');
"@
  $b = ''
  try { [void](Invoke-Sql $Pol $sql @{ n = $Stara.Nazwa; id = $Stara.Id; kiedy = [Data.SqlTypes.SqlDateTime]$Stara.Utworzona; tylkoChora = [int]$TylkoChora }) } catch { $b = Get-BladSql $_ }
  # Błąd nie dowodzi, że serwer nie usunął dawnej bazy. Nową wolno skasować tylko wtedy, gdy na tym samym połączeniu widać, że dawna jest.
  $ciagle = $Pol.State -eq 'Open'; $teraz = $null; $wiem = $false
  try { if (-not $ciagle) { $Pol.Open() }; $teraz = Get-NaSerwerze $Pol $Stara.Nazwa; $wiem = $true } catch { $b += " | $(Get-BladSql $_)" }
  if ($b -or $teraz) {
    if ($ciagle -and $teraz -and $teraz.Id -eq $Stara.Id -and $teraz.Utworzona -eq $Stara.Utworzona) { Remove-Nowa $Pol $Nowa $Mapa; return "nie podmieniono, dawna baza została: $b" }
    $co = if (-not $wiem) { 'Nie wiem, czy dawna baza jeszcze jest' } elseif ($teraz) { "Pod nazwą '$($Stara.Nazwa)' jest teraz baza na serwerze" } else { "Dawnej bazy '$($Stara.Nazwa)' już nie ma" }
    return "podmiana przerwana. $co. Przywrócone i sprawdzone dane są w bazie '$Nowa'. Gdy dawnej nie ma, zmień nazwę: ALTER DATABASE $(Format-Nazwa $Nowa) MODIFY NAME = $q. Błąd: $b"
  }
  try { [void](Invoke-Sql $Pol "ALTER DATABASE $(Format-Nazwa $Nowa) MODIFY NAME = $q") }
  catch { return "dane są przywrócone i sprawdzone, ale baza nazywa się '$Nowa'. Zmień jej nazwę na '$($Stara.Nazwa)': $(Get-BladSql $_)" }
  if ($Stara.Wlasciciel) { try { [void](Invoke-Sql $Pol "ALTER AUTHORIZATION ON DATABASE::$q TO $(Format-Nazwa $Stara.Wlasciciel)") } catch { Pisz "  Nie ustawiłem dawnego właściciela bazy ($($Stara.Wlasciciel)): $(Get-BladSql $_)" Yellow } }
  # Po bazie, która nie działała, SQL zostawia pliki
  $reszta = @($pliki | Where-Object { [IO.File]::Exists($_) }); if ($reszta.Count) { Pisz "  Po dawnej bazie zostały pliki, usuń je sam, gdy będą zbędne: $($reszta -join ', ')" Yellow }
  ''
}

function Restore-Zrodlo($Pol, $Z, [string]$Co, [string]$Domyslny, [string]$Usluga) {
  $tymcz = $null; $nadpisz = $Co -in '3','4'
  $cel = if ($Co -eq '2') { Get-NazwaProby $Z.Baza } elseif ($nadpisz) { "$($Z.Baza.Substring(0, [Math]::Min(100, $Z.Baza.Length)))_NOWA_$([guid]::NewGuid().ToString('N').Substring(0, 8))" } else { $Z.Baza }
  try {
    if ($Z.Wpis) {
      $x = Test-Wpis $Z.Wpis $Z.Folder $true; if ($x) { return $x }
      $x = Test-Miejsce $Domyslny ([int64](@($Z.Kopie | ForEach-Object { [int64]$_.Rozmiar }) | Measure-Object -Sum).Sum); if ($x) { return $x }
      Pisz '  rozpakowuję kopię z archiwum...'
      $tymcz = Join-Path $Domyslny "odtworz_$([guid]::NewGuid().ToString('N'))"
      [void][IO.Directory]::CreateDirectory($tymcz); [IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $Z.Folder 'kopia.zip'), $tymcz)
    }
    $pliki = @($Z.Kopie | ForEach-Object { Join-Path $(if ($tymcz) { $tymcz } else { $Z.Folder }) $_.Plik })
    # Plik musi być tym, który wymienia opis, a różnicowa musi pasować do tej pełnej. Listę plików bazy podaje sama kopia, nie opis.
    $opisy = @()
    for ($i = 0; $i -lt $pliki.Count; $i++) {
      if (-not $tymcz) { $x = Test-Odczyt $Pol $pliki[$i] $Usluga; if ($x) { return $x } }
      $o = Get-OpisKopii $Pol $pliki[$i]; $k = $Z.Kopie[$i]
      # Archiwum rozpoznaje pliki po sumach SHA-256, sprawdzonych wyżej
      if (-not $Z.Wpis -and (-not $k.PSObject.Properties['Guid'] -or -not $k.Guid -or $o.Guid -ne $k.Guid)) { return "$($k.Plik) to inna kopia niż w opisie" }
      if (-not $Z.Wpis -and $o.NazwaBazy -cne $Z.Baza) { return "$($k.Plik) to kopia bazy '$($o.NazwaBazy)'" }
      if ($i -and $o.Podstawa -ne $opisy[0].Guid) { return "$($k.Plik) nie pasuje do pelna.bak" }
      $opisy += $o
    }
    $mapa = Get-Mapa $opisy $(if ($nadpisz) { $Z.Baza } else { $cel }) ($Co -ne '2') $Domyslny
    foreach ($g in @($mapa.Values | Group-Object { [IO.Path]::GetPathRoot($_.Sciezka) })) {
      $x = Test-Miejsce ([IO.Path]::GetDirectoryName($g.Group[0].Sciezka)) ([int64]($g.Group | Measure-Object Rozmiar -Sum).Sum)
      if ($x) { return "$x$(if ($nadpisz) { '. Nadpisywana baza zostaje do końca na miejscu, więc potrzeba miejsca na drugą.' })" }
    }
    Pisz "  pliki bazy: $((@($mapa.Values | ForEach-Object { [IO.Path]::GetDirectoryName($_.Sciezka) }) | Sort-Object -Unique) -join ', ')"
    $x = Restore-Nowa $Pol $pliki $opisy $cel $mapa "$(Format-Komentarz $Z.Baza), kopia $($Z.Dane)"; if ($x) { return $x }
    if ($Co -ne '1') {
      Pisz '  sprawdzam spójność (CHECKDB)...'
      try { [void](Invoke-Sql $Pol "DBCC CHECKDB ($(Format-Tekst $cel)) WITH NO_INFOMSGS") }
      catch { $b = Get-BladSql $_; if ($nadpisz) { Remove-Nowa $Pol $cel $mapa; return "kopia nie przeszła CHECKDB, dawna baza bez zmian: $b" }; return "baza odtworzona, ale CHECKDB zgłasza: $b" }
    }
    if ($nadpisz) { Switch-Baza $Pol $Z.NaSerwerze $cel $mapa ($Co -eq '3') } else { '' }
  } finally { if ($tymcz -and [IO.Directory]::Exists($tymcz)) { [IO.Directory]::Delete($tymcz, $true) } }
}

function Start-Odtwarzanie {
  try { $Host.UI.RawUI.WindowTitle = 'PRZYWRACANIE BAZ SQL' } catch { }
  Pisz ''; Pisz 'PRZYWRACANIE BAZ SQL' Cyan; Pisz "Folder kopii: $Folder"; Pisz ''
  if ($Folder.StartsWith('\\')) { throw 'Folder leży na udziale sieciowym. Skopiuj go cały na dysk lokalny serwera SQL, np. C:\kopie-sql, i kliknij plik tam.' }
  $z = @(Get-Zrodla $Folder | Sort-Object Baza)
  foreach ($x in @($script:Nieczytelne) + @($script:ZleWpisy)) { Pisz "UWAGA: nieczytelny opis kopii: $x" Yellow }
  foreach ($x in $script:Problemy) { Pisz "BRAK KOPII: $x" Red }
  if ($script:BezSpisu) { Pisz "UWAGA: $($script:BezSpisu)" Yellow }
  if (-not $z.Count) { throw 'W tym folderze nie ma dobrych kopii. Plik ODTWORZ.bat musi leżeć obok pelna.bak i komplet.json, a ODTWORZ-WSZYSTKO.bat w folderze, w którym są podfoldery baz.' }

  # --- serwer SQL
  $sa = @(Get-Instancje)
  if (-not $sa.Count) { throw "Na tym komputerze nie ma SQL Servera. Zainstaluj wersję co najmniej $($z[0].WersjaSql) (wymagania są w CZYTAJ-TO.txt) i kliknij ponownie." }
  $dawna = if (-not $z[0].Wpis) { try { Get-NazwaInstancji (Read-Json (Join-Path $z[0].Folder 'komplet.json')).Instancja } catch { '' } } else { '' }
  $nazwa = if ($Instancja) { Get-NazwaInstancji $Instancja } elseif ($sa.Count -eq 1) { $sa[0] } elseif ($sa -contains $dawna) { $dawna } else { '' }
  if ($sa.Count -gt 1 -and -not $Instancja) {
    Pisz "Instancje SQL na tym komputerze: $($sa -join ', ')"
    $o = Pytaj "Do której przywrócić?$(if ($nazwa) { " Enter = $nazwa" })" $nazwa; if ($o) { $nazwa = $o }
  }
  if ($sa -notcontains $nazwa) { throw "Nie ma instancji '$nazwa'. Są: $($sa -join ', ')" }
  $usl = Get-Usluga $nazwa
  if ((Get-Service $usl).Status -ne 'Running') { Pisz "Uruchamiam usługę $usl..."; Start-Service $usl }
  $adres = if ($nazwa -eq 'MSSQLSERVER') { '.' } else { ".\$nazwa" }
  $pol = Connect-Admin $adres
  try {
    $s = @(Invoke-Sql $pol "SELECT CONVERT(nvarchar(128), SERVERPROPERTY('ProductVersion')) AS w, CONVERT(nvarchar(260), SERVERPROPERTY('InstanceDefaultDataPath')) AS d, CONVERT(nvarchar(128), SERVERPROPERTY('ComputerNamePhysicalNetBIOS')) AS k, ISNULL(CONVERT(nvarchar(128), SERVERPROPERTY('InstanceName')), N'MSSQLSERVER') AS i")[0]
    # Adres może prowadzić gdzie indziej (alias klienta SQL), więc pytamy sam serwer
    if ([string]$s.k -ne $env:COMPUTERNAME -or [string]$s.i -ne $nazwa) { throw "Pod adresem $adres odpowiada inny serwer: $($s.k)\$($s.i). Nic nie zrobiono." }
    $dom = $(if ($FolderDanych) { $FolderDanych } else { [string]$s.d }).TrimEnd('\'); $wer = [int]("$($s.w)".Split('.')[0])
    Pisz "Serwer SQL: $adres, wersja $($s.w)"; Pisz ''

    # --- co jest, a czego brakuje
    Pisz 'GDZIE CO POWINNO LEŻEĆ' Cyan
    Pisz "  kopie : $Folder   [jest]"
    foreach ($g in @($z | ForEach-Object { $_.Kopie[-1].Pliki } | ForEach-Object { [IO.Path]::GetDirectoryName($_.Fizyczna) } | Sort-Object -Unique)) {
      if ([IO.Directory]::Exists($g)) { Pisz "  bazy  : $g   [jest]" } else { Pisz "  bazy  : $g   [BRAK]" Yellow; $inny = $true }
    }
    if (Test-Path variable:inny) { Pisz "  Bazy z brakujących folderów trafią do: $dom"; Pisz '  Jeśli mają wrócić na dawne miejsce, wybierz 0, utwórz te foldery i kliknij ponownie.' }
    Pisz ''
    Pisz 'KOPIE' Cyan
    $najn = (@($z | ForEach-Object { Get-Lokalnie $_.Dane }) | Measure-Object -Maximum).Maximum; $i = 0
    foreach ($x in $z) {
      $i++; $d = Get-Lokalnie $x.Dane
      $n = Get-NaSerwerze $pol $x.Baza; $x | Add-Member NaSerwerze $n
      $x | Add-Member Stan $(if (-not $n) { 'BRAK' } elseif ($n.Stan -eq 'ONLINE') { 'DZIAŁA' } else { "NIE DZIAŁA ($($n.Stan))" })
      $u = if ($x.Starsza) { '  NOWSZA KOPIA JEST USZKODZONA ALBO ZNIKŁA, TO STARSZY STAN' } elseif (($najn - $d).TotalDays -gt 2) { '  STARSZA KOPIA' } else { '' }
      if ([int]("$($x.WersjaSql)".Split('.')[0]) -gt $wer) { $u += "  KOPIA Z NOWSZEGO SQL ($($x.WersjaSql))" }
      Pisz ('  {0,3}. {1:yyyy-MM-dd HH:mm}  {2,-18} na serwerze: {3,-10} {4}{5}' -f $i, $d, $x.Rodzaj, $x.Stan, $x.Baza, $u) $(if ($u) { 'Yellow' } else { 'Gray' })
    }
    Pisz ''
    $wyb = $z; $wszystkie = $true
    while ($z.Count -gt 1) {
      $o = @((Pytaj 'Które bazy? Enter = wszystkie, albo numery, np. 1,3,5' $Bazy) -split '[,; ]+' | Where-Object { $_ })
      $obce = @($o | Where-Object { $_ -notmatch '^\d{1,5}$' -or [int]$_ -lt 1 -or [int]$_ -gt $z.Count })
      if (-not $obce.Count) { if ($o.Count) { $wszystkie = $false; $wyb = @($o | ForEach-Object { [int]$_ } | Sort-Object -Unique | ForEach-Object { $z[$_ - 1] }) }; break }
      if ($BezPytan) { throw "Nie ma numeru: $($obce -join ', ')" }
      Pisz "Nie ma numeru: $($obce -join ', '). Spróbuj jeszcze raz." Yellow
    }
    $brak = @($wyb | Where-Object Stan -eq 'BRAK'); $chore = @($wyb | Where-Object { $_.Stan -like 'NIE DZIAŁA*' })
    Pisz ''; Pisz 'CO ZROBIĆ?' Cyan
    Pisz "  1  Przywróć bazy, których nie ma na serwerze ($($brak.Count)). Istniejących nie rusza."
    Pisz "  2  Próba: przywróć obok, z końcówką _PROBA ($($wyb.Count)). Istniejących nie rusza."
    if ($chore.Count) { Pisz "  3  Nadpisz bazy, które nie działają ($($chore.Count)). Dawna znika dopiero, gdy nowa jest sprawdzona." }
    if ($wyb.Count -gt $brak.Count) { Pisz "  4  Nadpisz wybrane, które są na serwerze ($($wyb.Count - $brak.Count)). Dane wpisane po tej kopii przepadną. Dawna znika dopiero, gdy nowa jest sprawdzona." }
    Pisz '  0  Nic nie rób'
    do { $co = Pytaj 'Wybór' $Wybor } until ($co -in '0','1','2','3','4' -or $BezPytan)
    # Czego nie ma w kopiach, tego nie da się zaznaczyć; przy "wszystkie" to też niepowodzenie, a nie pominięcie
    $zle = @(if ($wszystkie) { $script:Problemy })
    $cele = @(switch ($co) { '1' { $brak } '2' { $wyb } '3' { $chore } '4' { @($wyb | Where-Object Stan -ne 'BRAK') } '0' { } default { throw "Nie ma takiego wyboru: '$co'" } })
    if ($co -eq '4') { $zle += @($brak | ForEach-Object { "$($_.Baza): nie ma jej na serwerze, użyj wyboru 1" }) }
    if ($co -eq '1') { $zle += @($chore | ForEach-Object { "$($_.Baza): jest na serwerze, ale nie działa; użyj wyboru 3" }) }
    if ($zle.Count -and -not $cele.Count -and $co -ne '0') { foreach ($x in $zle) { Pisz "  NIE: $x" Red } }
    if (-not $cele.Count) { Pisz 'Nic nie zrobiono.' Yellow; return 3 }
    $nadpisz = $co -in '3','4'
    if ($nadpisz) {
      $slowo = "NADPISZ $($cele.Count)"
      Pisz "Zostaną nadpisane: $(($cele | ForEach-Object { $_.Baza }) -join ', ')" Yellow
      if ((Pytaj "Żeby potwierdzić, wpisz: $slowo" $Potwierdzenie) -cne $slowo) { Pisz 'Bez potwierdzenia. Nic nie zrobiono.' Yellow; return 3 }
    }

    # --- praca; błąd jednej bazy nie zatrzymuje pozostałych
    $dobre = @(); $stare = @(); $i = 0
    foreach ($x in $cele) {
      $i++; $cel = if ($co -eq '2') { Get-NazwaProby $x.Baza } else { $x.Baza }
      Pisz ''; Pisz "[$i z $($cele.Count)] $cel" Cyan
      $b = if ([int]("$($x.WersjaSql)".Split('.')[0]) -gt $wer) { "kopia jest z nowszego SQL ($($x.WersjaSql)), zainstaluj co najmniej tę wersję" }
        else { try { $p = Get-Przeszkoda $pol $x $cele; if ($p) { $p } else { Restore-Zrodlo $pol $x $co $dom $usl } } catch { Get-BladSql $_ } }
      if ($b) { $zle += "${cel}: $b"; Pisz "  NIE UDAŁO SIĘ: $b" Red } else { $dobre += $cel; if ($x.Starsza) { $stare += "${cel}: stan z $((Get-Lokalnie $x.Dane).ToString('yyyy-MM-dd HH:mm'))" }; Pisz '  GOTOWE' Green }
    }
    Pisz ''; Pisz 'PODSUMOWANIE' Cyan
    Pisz "  Przywrócone: $($dobre.Count) z $($cele.Count)" $(if ($zle.Count) { 'Yellow' } else { 'Green' })
    foreach ($x in $zle) { Pisz "  NIE: $x" Red }
    foreach ($x in $stare) { Pisz "  STARSZY STAN, bo nowsza kopia jest uszkodzona albo znikła: $x" Yellow }
    if ($wszystkie -and $script:BezSpisu) { Pisz "  UWAGA: $($script:BezSpisu)" Yellow }
    if (-not $wszystkie -and $script:Problemy.Count) { Pisz "  Poza wyborem, bez dobrej kopii: $($script:Problemy -join '; ')" Yellow }
    # Baza z innego serwera: użytkownik jest w bazie, ale login SQL, którym się loguje, był w master
    $sieroty = @()
    foreach ($n in $dobre) {
      try { $sieroty += @(Invoke-Sql $pol "SELECT p.name FROM $(Format-Nazwa $n).sys.database_principals p WHERE p.type = 'S' AND p.authentication_type = 1 AND p.principal_id > 4 AND NOT EXISTS (SELECT 1 FROM sys.server_principals l WHERE l.sid = p.sid)" | ForEach-Object { [string]$_.name }) } catch { }
    }
    if ($sieroty.Count) { Pisz "  Na serwerze brakuje loginów SQL: $(($sieroty | Sort-Object -Unique) -join ', '). Programy, które ich używają, się nie połączą, dopóki administrator ich nie założy." Yellow }
    if ($co -eq '2') { Pisz '  Obejrzyj bazy _PROBA, a potem je usuń. Nocna kopia ich nie obejmuje.' }
    if ($zle.Count) { 2 } elseif ($stare.Count -or ($wszystkie -and $script:BezSpisu)) { 1 } else { 0 }
  } finally { $pol.Dispose() }
}

$kod = 3
try {
  if (-not $Folder) {
    if (-not $zPakietu) { $Folder = $PSScriptRoot } elseif ($BezPytan) { throw 'Podaj -Folder.' }
    else { $Folder = (Pytaj 'Folder z kopiami (wklej ścieżkę)').Trim('"') }
  }
  $Folder = [IO.Path]::GetFullPath($Folder).TrimEnd('\')
  $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  if (-not $admin -and -not $BezPytan) {
    # Po podniesieniu uprawnień dysk podłączony z sieci byłby niewidoczny
    foreach ($x in $PSCommandPath, $Folder) { if (-not $x.StartsWith('\\') -and ([IO.DriveInfo][IO.Path]::GetPathRoot($x)).DriveType -eq 'Network') { throw 'Folder leży na dysku sieciowym. Skopiuj go cały na dysk lokalny serwera SQL, np. C:\kopie-sql.' } }
    Write-Host 'Zatwierdź okno Windows. Przywracanie otworzy się w nowym oknie o tytule PRZYWRACANIE BAZ SQL; gdy go nie widać, Alt+Tab. Tego okna nie zamykaj.'
    try { $p = Start-Process powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"& ([Management.Automation.WildcardPattern]::Escape($(Format-TekstPs $PSCommandPath))) -Folder $(Format-TekstPs $Folder); exit `$LASTEXITCODE`"" }
    catch { throw 'Potrzebne są prawa administratora. Kliknij plik ponownie i zatwierdź okno Windows.' }
    exit $p.ExitCode   # wynik przywracania, nie samego otwarcia okna
  }
  # Dopiero tutaj: bez praw administratora chroniony folder kopii wygląda, jakby go nie było
  if (-not [IO.Directory]::Exists($Folder)) { throw "Nie ma folderu: $Folder" }
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $kod = Start-Odtwarzanie
} catch { Pisz ''; Pisz "PRZERWANE: $(Get-BladSql $_)" Red }
try {
  $dz = if ($FolderDziennika) { $FolderDziennika } else { Join-Path $script:FolderUstawien 'dziennik' }
  [void][IO.Directory]::CreateDirectory($dz); $plik = Join-Path $dz "odtworzenie_$(Get-Date -Format 'yyyy-MM-dd_HHmmss')_$PID.txt"
  [IO.File]::WriteAllLines($plik, $script:Zapis, $script:Utf8); Pisz "Zapis przebiegu: $plik"
} catch { Pisz "Nie zapisano przebiegu: $($_.Exception.Message)" Yellow }
if (-not $BezPytan) { [void](Read-Host 'Koniec. Naciśnij Enter, żeby zamknąć okno') }
exit $kod
