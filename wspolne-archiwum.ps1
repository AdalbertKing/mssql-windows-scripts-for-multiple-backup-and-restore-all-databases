# Funkcje archiwum: ZIP z sumą kontrolną, wpis, kontrola, próbne odtworzenie. Wymaga wspolne.ps1.
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

function Copy-ZSuma([IO.Stream]$Z, $Do) {
  $h = [Security.Cryptography.SHA256]::Create()
  try {
    $b = New-Object byte[] 1048576; [int64]$n = 0
    while (($i = $Z.Read($b, 0, $b.Length)) -gt 0) { [void]$h.TransformBlock($b, 0, $i, $null, 0); if ($Do) { $Do.Write($b, 0, $i) }; $n += $i }
    [void]$h.TransformFinalBlock($b, 0, 0)
    [pscustomobject]@{ Suma = ([BitConverter]::ToString($h.Hash) -replace '-').ToLowerInvariant(); Bajtow = $n }
  } finally { $h.Dispose() }
}
function Get-SumaPliku([string]$Plik) {
  $s = [IO.File]::Open($Plik, 'Open', 'Read', 'Read')
  try { (Copy-ZSuma $s $null).Suma } finally { $s.Dispose() }
}

# Pakuje pliki i od razu czyta ZIP z powrotem. Zwraca sumy plików w środku.
function New-Zip([string]$Zip, [string[]]$Pliki, [string[]]$Nazwy) {
  $sumy = @()
  $s = [IO.File]::Open($Zip, 'CreateNew', 'ReadWrite', 'None')
  try {
    $z = New-Object IO.Compression.ZipArchive $s, ([IO.Compression.ZipArchiveMode]::Create), $true
    try {
      for ($i = 0; $i -lt $Pliki.Count; $i++) {
        $we = [IO.File]::Open($Pliki[$i], 'Open', 'Read', 'Read'); $wy = $z.CreateEntry($Nazwy[$i], [IO.Compression.CompressionLevel]::Optimal).Open()
        try { $r = Copy-ZSuma $we $wy } finally { $wy.Dispose(); $we.Dispose() }
        $sumy += [pscustomobject]@{ Plik = $Nazwy[$i]; Sha256 = $r.Suma; Rozmiar = $r.Bajtow }
      }
    } finally { $z.Dispose() }
    $s.Flush($true)
  } finally { $s.Dispose() }
  $x = Test-Zip $Zip $sumy
  if ($x) { throw "ZIP po zapisie: $x" }
  $sumy
}
function Test-Zip([string]$Zip, $Sumy) {
  try {
    $z = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
      foreach ($p in $Sumy) {
        $e = $z.GetEntry($p.Plik)
        if (-not $e) { return "brak $($p.Plik)" }
        $s = $e.Open(); try { $r = Copy-ZSuma $s $null } finally { $s.Dispose() }
        if ($r.Suma -ne $p.Sha256 -or $r.Bajtow -ne $p.Rozmiar) { return "inna zawartość $($p.Plik)" }
      }
    } finally { $z.Dispose() }
  } catch { return "nie da się odczytać: $($_.Exception.Message)" }
  ''
}

# Miejsce archiwum ma znacznik. Bez niego skrypt nic tam nie pisze: dysk jest odłączony, pod literą jest inny dysk
# albo pod pustym punktem podpięcia jest dysk systemowy. Zwraca powód albo pusty tekst.
# Path.Combine, nie Join-Path: Join-Path przerywa skrypt, gdy nie ma litery dysku
function Test-MiejsceArchiwum([string]$Folder) {
  if ([IO.File]::Exists(([IO.Path]::Combine($Folder, 'mssql-kopie-archiwum.json')))) { return '' }
  if ([IO.Directory]::Exists($Folder)) { return "w $Folder nie ma znacznika archiwum (inny dysk albo archiwum nie założone: -Zaloz)" }
  "nie ma $Folder (dysk odłączony albo archiwum nie założone: -Zaloz)"
}
function New-MiejsceArchiwum([string]$Folder) {
  if (-not (Test-MiejsceArchiwum $Folder)) { return "Już założone: $Folder" }
  $r = [IO.Path]::GetPathRoot($Folder)
  if (-not [IO.Directory]::Exists($r)) { throw "Nie ma dysku $r" }
  if ([IO.Directory]::Exists($Folder) -and [IO.Directory]::GetFileSystemEntries($Folder).Count) { throw "Folder nie jest pusty, wybierz własny folder archiwum: $Folder" }
  [void][IO.Directory]::CreateDirectory($Folder)
  # Kopie zawierają dane firm: na wspólnym dysku widzą je tylko administratorzy i SYSTEM
  $uwaga = ''
  if (([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    & icacls.exe $Folder /inheritance:r /grant '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' | Out-Null
    if ($LASTEXITCODE) { $uwaga = ' UWAGA: nie ograniczono praw do folderu (dysk bez NTFS?)' }
  } else { $uwaga = ' UWAGA: bez praw administratora folder ma prawa odziedziczone z dysku' }
  Write-Json (Join-Path $Folder 'mssql-kopie-archiwum.json') ([ordered]@{ Id = [guid]::NewGuid().ToString(); Zalozono = [DateTime]::UtcNow.ToString('o') })
  "Założone: $Folder$uwaga"
}

# Uszkodzony wpis nie zatrzymuje kontroli pozostałych: trafia na listę, którą zgłasza Write-Spis
$script:ZleWpisy = New-Object Collections.Generic.List[string]
function Get-WpisyArchiwum([string]$Archiwum) {
  foreach ($b in [IO.Directory]::GetDirectories($Archiwum)) {
    foreach ($d in [IO.Directory]::GetDirectories($b)) {
      if ($d.EndsWith(".w-toku")) { continue }   # przerwany zapis
      $j = Join-Path $d 'kopia.json'
      if (-not [IO.File]::Exists($j)) { continue }
      try {
        $w = Read-Json $j; $w | Add-Member Folder $d -Force; $w.Kopie = @($w.Kopie)
        if (-not $w.Kopie.Count) { throw 'brak listy kopii' }
        # Nazwa z json nie może wyprowadzić poza folder: dysk archiwum bywa przenoszony między komputerami
        foreach ($k in $w.Kopie) { if ($k.Plik -notmatch '^\d+_(pelna|roznicowa)\.bak$') { throw "nazwa pliku $($k.Plik)" } }
        [void](Get-Lokalnie $w.Dane)
      } catch { if (-not $script:ZleWpisy.Contains($d)) { $script:ZleWpisy.Add($d) }; continue }
      $w
    }
  }
}
function Get-FolderDrugi($Ust, [string]$Folder) { $Ust.ArchiwumDrugie + $Folder.Substring($Ust.Archiwum.Length) }

function Save-Wpis($Ust, $Wpis) {
  $d = $Wpis | Select-Object * -ExcludeProperty Folder
  Write-Json (Join-Path $Wpis.Folder 'kopia.json') $d
  if ($Ust.ArchiwumDrugie) {
    $f2 = Get-FolderDrugi $Ust $Wpis.Folder
    if ([IO.Directory]::Exists($f2)) { Write-Json (Join-Path $f2 'kopia.json') $d }
  }
}

# Zapisuje spis i zwraca listę braków: wpisy uszkodzone oraz te z poprzedniego spisu, których już nie ma w archiwum.
# Brakujący wiersz zostaje w spisie z dopiskiem BRAK, dopóki nie usunie go człowiek.
function Write-Spis($Ust) {
  $plik = Join-Path $Ust.Archiwum 'spis.csv'; $braki = @()
  $dawny = @(if ([IO.File]::Exists($plik)) { ConvertFrom-Csv ([IO.File]::ReadAllText($plik)) -Delimiter ';' })
  $w = @(Get-WpisyArchiwum $Ust.Archiwum | Sort-Object Baza, Dane | ForEach-Object {
      [pscustomobject][ordered]@{ firma = $_.Firma; baza = $_.Baza; dane_z = (Get-Lokalnie $_.Dane).ToString('yyyy-MM-dd HH:mm:ss'); wersja_sql = $_.WersjaSql; rozmiar_zip = $_.Rozmiar
        sha256_zip = $_.Sha256; sprawdzono = $_.Sprawdzono; proba = $_.Proba; zrodlo = $_.Zrodlo; folder = $_.Folder.Substring($Ust.Archiwum.Length + 1) } })
  $sa = @($w | ForEach-Object { $_.folder })
  foreach ($x in $dawny) { if ($x.folder -and $x.folder -notin $sa) { $x.sprawdzono = 'BRAK'; $w += $x; $braki += "W archiwum brakuje wpisu ze spisu: $($x.baza), $($x.folder)" } }
  foreach ($x in $script:ZleWpisy) { $braki += "Nieczytelny kopia.json: $x" }
  $braki
  if (-not $w.Count) { return }
  $t = ($w | ConvertTo-Csv -NoTypeInformation -Delimiter ';') -join "`r`n"
  Write-Plik $plik $t
  if ($Ust.ArchiwumDrugie -and [IO.Directory]::Exists($Ust.ArchiwumDrugie)) { Write-Plik (Join-Path $Ust.ArchiwumDrugie 'spis.csv') $t }
}

# Czy wpis w drugim miejscu jest pełny i ten sam. Zwraca powód albo pusty tekst.
function Test-Replika($Ust, $Wpis, [bool]$Suma) {
  $d2 = Get-FolderDrugi $Ust $Wpis.Folder
  foreach ($n in 'kopia.zip','restore.sql','kopia.json') { if (-not [IO.File]::Exists((Join-Path $d2 $n))) { return "brak $(Join-Path $d2 $n)" } }
  try { $o = Read-Json (Join-Path $d2 'kopia.json') } catch { return "nieczytelny $(Join-Path $d2 'kopia.json')" }
  if ($o.Baza -cne $Wpis.Baza -or $o.Dane -ne $Wpis.Dane -or $o.Sha256 -ne $Wpis.Sha256) { return "opis innej kopii w $d2" }
  if ((Get-SumaPliku (Join-Path $d2 'restore.sql')) -ne (Get-SumaPliku (Join-Path $Wpis.Folder 'restore.sql'))) { return "zmieniona zawartość $(Join-Path $d2 'restore.sql')" }
  $z = Join-Path $d2 'kopia.zip'
  if (([IO.FileInfo]$z).Length -ne $Wpis.Rozmiar -or ($Suma -and (Get-SumaPliku $z) -ne $Wpis.Sha256)) { return "zmieniona zawartość $z" }
  ''
}

# $Kopie: opisy (Plik, Rodzaj, Start, Guid, Podstawa, Pliki), $Pliki: ich pełne ścieżki
# Dopisuje wpis do drugiego miejsca, jeśli go tam nie ma. Zwraca $true, gdy coś skopiowała.
# Istniejący wpis musi się zgadzać: zawsze rozmiar i opis, a z $Suma także zawartość ZIP.
function Copy-DoDrugiego($Ust, $Wpis, [bool]$Suma = $false) {
  $d2 = Get-FolderDrugi $Ust $Wpis.Folder; $t2 = "$d2.w-toku"
  if ([IO.Directory]::Exists($d2)) {
    $x = Test-Replika $Ust $Wpis $Suma
    if ($x) { throw "$x. Przenieś ten folder w inne miejsce i uruchom -Uzupelnij: $d2" }
    return $false
  }
  if ((Get-WolneMiejsce $Ust.ArchiwumDrugie) -lt ($Wpis.Rozmiar + 2MB)) { throw "Za mało miejsca w $($Ust.ArchiwumDrugie)" }
  [void][IO.Directory]::CreateDirectory($t2)   # po przerwanym kopiowaniu nadpisuje własne pliki
  foreach ($n in 'kopia.zip','restore.sql','kopia.json') { [IO.File]::Copy((Join-Path $Wpis.Folder $n), (Join-Path $t2 $n), $true) }
  if ((Get-SumaPliku (Join-Path $t2 'kopia.zip')) -ne $Wpis.Sha256) { throw "Drugie miejsce: suma się nie zgadza ($t2)" }
  [IO.Directory]::Move($t2, $d2)
  $true
}

function Add-DoArchiwumZPlikow($Polaczenie, $Ust, [string]$Baza, [string]$Firma, $Kopie, [string[]]$Pliki, [string]$Zrodlo = 'kopie bieżące', [string]$Dane = '') {
  foreach ($p in $Pliki) { [void](Invoke-Sql $Polaczenie 'RESTORE VERIFYONLY FROM DISK = @p WITH CHECKSUM' @{ p = $p }) }
  $o = Get-OpisKopii $Polaczenie $Pliki[0]
  if (-not $Dane) { $Dane = $Kopie[-1].Start }
  $d = Join-Path (Join-Path $Ust.Archiwum (Get-NazwaFolderu $Baza)) (Get-Lokalnie $Dane).ToString('yyyy-MM-dd_HHmmss')
  if ([IO.Directory]::Exists($d)) { throw "Ta kopia jest już w archiwum: $d" }
  $potrzeba = [int64]((@($Pliki | ForEach-Object { ([IO.FileInfo]$_).Length }) | Measure-Object -Sum).Sum) + 2MB
  if ((Get-WolneMiejsce $Ust.Archiwum) -lt $potrzeba) { throw "Za mało miejsca w $($Ust.Archiwum)" }
  # Folder dostaje właściwą nazwę dopiero po sprawdzeniu, więc przerwany bieg nie zostawi pozornie dobrego wpisu
  $t = "$d.w-toku"
  if ([IO.Directory]::Exists($t)) { throw "Został przerwany zapis, sprawdź i usuń ręcznie: $t" }
  [void][IO.Directory]::CreateDirectory($t)
  $zip = Join-Path $t 'kopia.zip'
  $nazwy = @(); $i = 0
  foreach ($k in $Kopie) { $i++; $nazwy += "$i`_$(if ($k.Rodzaj -eq 'roznicowa') { 'roznicowa' } else { 'pelna' }).bak" }
  $sumy = @(New-Zip $zip $Pliki $nazwy)
  $w = [pscustomobject]@{
    Folder = $t; Baza = $Baza; Firma = $Firma; Dane = $Dane; WersjaSql = $o.WersjaSql; Zrodlo = $Zrodlo; Dodano = [DateTime]::UtcNow.ToString('o')
    Rozmiar = ([IO.FileInfo]$zip).Length; Sha256 = (Get-SumaPliku $zip); Sprawdzono = [DateTime]::UtcNow.ToString('o'); Proba = ''
    Kopie = @(for ($i = 0; $i -lt $Kopie.Count; $i++) { [pscustomobject]@{ Plik = $nazwy[$i]; Rodzaj = $Kopie[$i].Rodzaj; Sha256 = $sumy[$i].Sha256; Rozmiar = $sumy[$i].Rozmiar; Pliki = @($Kopie[$i].Pliki) } })
  }
  Write-Sql (Join-Path $t 'restore.sql') (Get-SkryptArchiwum $w $Baza '' '')
  Write-Json (Join-Path $t 'kopia.json') ($w | Select-Object * -ExcludeProperty Folder)
  [IO.Directory]::Move($t, $d)
  $w.Folder = $d
  $w
}

function Add-DoArchiwumZBazy($Polaczenie, $Ust, [string]$Baza, [string]$Firma, [string]$Zrodlo = 'działająca baza', [string]$Dane = '', [string]$NazwaWpisu = $Baza) {
  # Pełna przechodzi przez folder próby: usługa SQL ma tam prawo zapisu
  if (-not $Ust.FolderProby) { throw 'W konfiguracji brak ustawienia FolderProby' }
  $p = Join-Path $Ust.FolderProby "archiwum_$([guid]::NewGuid().ToString('N')).bak"
  try {
    $o = New-Kopia $Polaczenie $Baza $p 'archiwalna'
    Add-DoArchiwumZPlikow $Polaczenie $Ust $NazwaWpisu $Firma @([pscustomobject]$o) @($p) $Zrodlo $Dane
  } finally { if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) } }
}

function Get-SkryptArchiwum($Wpis, [string]$Cel, [string]$Zrodlo, [string]$Folder) {
  $kopie = @($Wpis.Kopie | ForEach-Object { [pscustomobject]@{ Wyrazenie = "@zrodlo + $(Format-Tekst "\$($_.Plik)")"; Pliki = @($_.Pliki) } })
  $poz = [pscustomobject]@{ Cel = $Cel; Opis = "$(Format-Komentarz $Wpis.Baza): stan z $((Get-Lokalnie $Wpis.Dane).ToString('yyyy-MM-dd HH:mm:ss'))"; Kopie = $kopie }
  $n = "ARCHIWUM. Baza $(Format-Komentarz $Wpis.Baza), kopia z SQL $($Wpis.WersjaSql). Potrzebny SQL w tej samej lub nowszej wersji.`n1. Rozpakuj kopia.zip do folderu na serwerze SQL i wpisz go w @zrodlo.`n2. Ustaw @folder na pliki bazy. Inna nazwa: zamien w calym pliku $(Format-Komentarz (Format-Nazwa $Cel)) i $(Format-Komentarz (Format-Tekst $Cel))."
  $d = "DECLARE @zrodlo nvarchar(260) = $(Format-Tekst $Zrodlo);    -- folder z rozpakowanymi plikami .bak`r`nIF @zrodlo = N'' BEGIN RAISERROR(N'Wpisz folder w @zrodlo.', 16, 1); RETURN; END"
  Get-SkryptRestore @($poz) $n $Folder $true $d
}

function Test-WpisArchiwum($Ust, $Wpis, [bool]$ZapiszDate = $true) {
  $z = Join-Path $Wpis.Folder 'kopia.zip'
  if (-not [IO.File]::Exists($z)) { return "brak $z" }
  if ((Get-SumaPliku $z) -ne $Wpis.Sha256) { return "zmieniona zawartość $z" }
  if ($Ust.ArchiwumDrugie) { $x = Test-Replika $Ust $Wpis $true; if ($x) { return $x } }
  if (-not $ZapiszDate) { return '' }
  $Wpis.Sprawdzono = [DateTime]::UtcNow.ToString('o')
  Save-Wpis $Ust $Wpis
  ''
}

# Rozpakowuje do folderu próby, odtwarza pod jednorazową nazwą, robi CHECKDB i usuwa to, co sama utworzyła.
function Test-AdminSql($Polaczenie) { (@(Invoke-Sql $Polaczenie "SELECT IS_SRVROLEMEMBER('sysadmin') AS a")[0]).a -eq 1 }
function Invoke-ProbaArchiwum($Polaczenie, $Ust, $Wpis) {
  # Bez sysadmin SQL pozwala odtworzyć, ale odmawia CHECKDB i usunięcia, więc baza próbna by została
  if (-not (Test-AdminSql $Polaczenie)) { throw 'Próbę odtworzenia uruchamia administrator SQL (sysadmin)' }
  if (-not $Ust.FolderProby) { throw 'W konfiguracji brak ustawienia FolderProby' }
  $id = [guid]::NewGuid().ToString('N').Substring(0, 12); $cel = "archiwum_${id}_PROBA"
  $f = Join-Path $Ust.FolderProby "archiwum_$id"
  $potrzeba = [int64](($Wpis.Kopie | Measure-Object Rozmiar -Sum).Sum) + [int64](($Wpis.Kopie[-1].Pliki | ForEach-Object { $_.Rozmiar } | Measure-Object -Sum).Sum) + 10MB
  if ((Get-WolneMiejsce $Ust.FolderProby) -lt $potrzeba) { throw ('Za mało miejsca na próbę: {0:N0} MB' -f ($potrzeba / 1MB)) }
  [void][IO.Directory]::CreateDirectory($f)
  try {
    $z = [IO.Compression.ZipFile]::OpenRead((Join-Path $Wpis.Folder 'kopia.zip'))
    try { foreach ($k in $Wpis.Kopie) { [IO.Compression.ZipFileExtensions]::ExtractToFile($z.GetEntry($k.Plik), (Join-Path $f $k.Plik)) } } finally { $z.Dispose() }
    foreach ($k in $Wpis.Kopie) { if ((Get-SumaPliku (Join-Path $f $k.Plik)) -ne $k.Sha256) { throw "Suma $($k.Plik) się nie zgadza" } }
    [void](Invoke-Sql $Polaczenie (Get-SkryptArchiwum $Wpis $cel $f $Ust.FolderProby))
    [void](Invoke-Sql $Polaczenie "DBCC CHECKDB ($(Format-Tekst $cel)) WITH NO_INFOMSGS")
    $Wpis.Proba = [DateTime]::UtcNow.ToString('o')
    Save-Wpis $Ust $Wpis
  } finally {
    if ($Polaczenie.State -ne 'Open') { $Polaczenie.Open() }
    [void](Invoke-Sql $Polaczenie "IF DB_ID($(Format-Tekst $cel)) IS NOT NULL DROP DATABASE $(Format-Nazwa $cel)")
    foreach ($k in $Wpis.Kopie) { [IO.File]::Delete((Join-Path $f $k.Plik)) }
    [IO.Directory]::Delete($f)
  }
}
