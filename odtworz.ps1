#requires -Version 5.1
# Przywracanie baz po kliknięciu ODTWORZ.bat albo ODTWORZ-WSZYSTKO.bat. Prowadzi krok po kroku i niczego nie nadpisuje bez potwierdzenia.
# Bieg kopii zapisuje ten plik obok kopii razem z funkcjami wspólnymi, więc działa też na serwerze bez zainstalowanego pakietu.
# Kopii szuka w swoim folderze, nie pod dawną ścieżką. Kod: 0 wszystko przywrócone, 2 coś się nie udało, 3 nic nie zrobiono.
param(
  [string]$Folder = $PSScriptRoot,
  # Parametry niżej są dla testów i skryptów; po kliknięciu program o wszystko pyta
  [switch]$BezPytan, [string]$Instancja, [string]$Bazy, [string]$Wybor, [string]$Potwierdzenie, [string]$FolderDziennika, [string]$FolderDanych
)
. (Join-Path $PSScriptRoot 'wspolne.ps1')
. (Join-Path $PSScriptRoot 'wspolne-archiwum.ps1')

$Folder = [IO.Path]::GetFullPath($Folder).TrimEnd('\')
$script:Zapis = New-Object Collections.Generic.List[string]
function Pisz([string]$t = '', [string]$Kolor = 'Gray') { $script:Zapis.Add($t); Write-Host $t -ForegroundColor $Kolor }
function Pytaj([string]$t, [string]$Gotowa) { if ($BezPytan) { $o = $Gotowa } else { $o = Read-Host $t }; $script:Zapis.Add("${t}: $o"); "$o".Trim() }

# Jedna kopia do przywrócenia, z bieżących kopii albo z archiwum
function Get-Zrodla([string]$F) {
  $nowa = { param($k) $w = @(Get-Pelna $k) + @(Get-Roznicowa $k | Where-Object { $_ })
    [pscustomobject]@{ Baza = $k.Baza; Dane = $w[-1].Start; Rodzaj = $(if ($w.Count -gt 1) { 'pełna + różnicowa' } else { 'pełna' }); WersjaSql = $k.WersjaSql; Pliki = @($w[-1].Pliki); Komplet = $k; Wpis = $null } }
  if ([IO.File]::Exists("$F\komplet.json")) {
    foreach ($k in @(Get-Komplety ([IO.Path]::GetDirectoryName($F)) | Where-Object { $_.Folder -eq $F })) {
      if ($k.Brakuje.Count) { Pisz "UWAGA: brakuje albo zmieniły rozmiar: $($k.Brakuje -join ', ')" Yellow }
      if ($k.Dobry) { & $nowa $k }
    }
    return
  }
  if ([IO.File]::Exists("$F\mssql-kopie-archiwum.json")) {
    foreach ($g in @(Get-WpisyArchiwum $F | Group-Object Baza -CaseSensitive)) {
      $w = @($g.Group | Sort-Object Dane)[-1]
      [pscustomobject]@{ Baza = $w.Baza; Dane = $w.Dane; Rodzaj = 'archiwum'; WersjaSql = $w.WersjaSql; Pliki = @($w.Kopie[-1].Pliki); Komplet = $null; Wpis = $w }
    }
    foreach ($x in $script:ZleWpisy) { Pisz "UWAGA: uszkodzony opis, pomijam: $x" Yellow }
    return
  }
  foreach ($d in [IO.Directory]::GetDirectories($F)) {
    $wsz = @(Get-Komplety $d | Where-Object { $_.Stan -eq 'gotowy' -and $_.Baza -notin 'master','msdb' })
    foreach ($g in @($wsz | Group-Object Baza -CaseSensitive)) {
      $r = @($g.Group | Sort-Object { Get-Kolejnosc $_ }); $dobre = @($r | Where-Object Dobry)
      if (-not $dobre.Count) { Pisz "UWAGA: $($g.Name) nie ma ani jednej dobrej kopii" Yellow; continue }
      if ($r[-1].Brakuje.Count -or -not $r[-1].Dobry) { Pisz "UWAGA: najnowsza kopia $($g.Name) jest niepełna albo uszkodzona, biorę to, co z niej zostało, albo starszą" Yellow }
      & $nowa $dobre[-1]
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

function Get-StanBazy($Pol, [string]$Nazwa) {
  $w = @(Invoke-Sql $Pol 'SELECT state_desc FROM sys.databases WHERE name = @n' @{ n = $Nazwa })
  if (-not $w.Count) { 'BRAK' } elseif ($w[0].state_desc -eq 'ONLINE') { 'DZIAŁA' } else { "NIE DZIAŁA ($($w[0].state_desc))" }
}

# Dawne miejsce, gdy foldery są, a pliki nie leżą tam już po czymś innym. W pozostałych przypadkach folder domyślny SQL.
# $Wlasne: pliki, których baza używa teraz. Tylko te wolno zastąpić, bo przy nadpisywaniu SQL nie pyta, czyj jest plik.
function Get-Miejsce($Z, [string]$Cel, [string[]]$Wlasne, [string]$Domyslny) {
  $obcy = { param($p) [IO.File]::Exists($p) -and $Wlasne -notcontains $p }
  if ($Cel -ceq $Z.Baza) {
    $zle = @($Z.Pliki | Where-Object { -not [IO.Directory]::Exists([IO.Path]::GetDirectoryName($_.Fizyczna)) -or (& $obcy $_.Fizyczna) })
    if (-not $zle.Count) { return '' }
  }
  if ($Wlasne.Count -and [IO.Directory]::Exists($Domyslny)) {   # nowej bazy pilnuje sam SQL: bez REPLACE nie ruszy istniejącego pliku
    $kod = Get-NazwaFolderu $Cel; $id = @($Z.Pliki | ForEach-Object { [string]$_.Id })
    foreach ($p in [IO.Directory]::GetFiles($Domyslny)) {
      $n = [IO.Path]::GetFileNameWithoutExtension($p)
      if ($n.StartsWith("${kod}_", 'OrdinalIgnoreCase') -and $id -contains $n.Substring($kod.Length + 1) -and (& $obcy $p)) { throw "Leży tam plik, który nie należy do tej bazy: $p. Przenieś go i spróbuj ponownie." }
    }
  }
  $Domyslny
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

function Restore-Zrodlo($Pol, $Z, [string]$Cel, [bool]$Nadpisz, [string]$Domyslny, [string]$Usluga) {
  $wlasne = @(Invoke-Sql $Pol 'SELECT physical_name FROM sys.master_files WHERE database_id = DB_ID(@n)' @{ n = $Cel } | ForEach-Object { [string]$_.physical_name })
  $miejsce = Get-Miejsce $Z $Cel $wlasne $Domyslny; $tymcz = $null
  $gdzie = if ($miejsce) { $miejsce } else { [IO.Path]::GetDirectoryName($Z.Pliki[0].Fizyczna) }
  try {
    if ((Get-StanBazy $Pol $Cel) -eq 'BRAK') {
      $trzeba = [int64](@($Z.Pliki | ForEach-Object { [int64]$_.Rozmiar }) | Measure-Object -Sum).Sum
      $x = Test-Miejsce $gdzie $trzeba; if ($x) { return $x }
    }
    if ($Z.Wpis) {
      $x = Test-Wpis $Z.Wpis $Z.Wpis.Folder $true; if ($x) { return $x }
      $tymcz = Join-Path $Domyslny "odtworz_$([guid]::NewGuid().ToString('N'))"
      $ile = [int64](@($Z.Wpis.Kopie | ForEach-Object { [int64]$_.Rozmiar }) | Measure-Object -Sum).Sum
      $x = Test-Miejsce $Domyslny $ile; if ($x) { return $x }
      Pisz '  rozpakowuję kopię z archiwum...'
      [void][IO.Directory]::CreateDirectory($tymcz); [IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $Z.Wpis.Folder 'kopia.zip'), $tymcz)
      $sql = Get-SkryptArchiwum $Z.Wpis $Cel $tymcz $miejsce
    } else {
      foreach ($k in $Z.Komplet.Kopie) { $x = Test-Odczyt $Pol (Join-Path $Z.Komplet.Folder $k.Plik) $Usluga; if ($x) { return $x } }
      $sql = Get-SkryptRestore @(Get-Pozycja $Z.Komplet $Cel) 'odtworz.ps1' $miejsce
    }
    $sql = $sql.Replace('DECLARE @nadpisz bit = 0;', "DECLARE @nadpisz bit = $([int]$Nadpisz);")
    Pisz "  pliki bazy: $gdzie"
    $p = $Pol.CreateCommand(); $p.CommandText = $sql; $p.CommandTimeout = 0
    try { [void]$p.ExecuteNonQuery() } catch { return (Get-BladSql $_) } finally { $p.Dispose() }
    $s = Get-StanBazy $Pol $Cel
    if ($s -ne 'DZIAŁA') { return "baza jest w stanie: $s" }
    if ($Cel -cne $Z.Baza) {
      Pisz '  sprawdzam spójność (CHECKDB)...'
      try { [void](Invoke-Sql $Pol "DBCC CHECKDB ($(Format-Tekst $Cel)) WITH NO_INFOMSGS") } catch { return "baza odtworzona, ale CHECKDB zgłasza: $(Get-BladSql $_)" }
    }
    ''
  } finally { if ($tymcz -and [IO.Directory]::Exists($tymcz)) { [IO.Directory]::Delete($tymcz, $true) } }
}

function Start-Odtwarzanie {
  Pisz ''; Pisz 'PRZYWRACANIE BAZ SQL' Cyan; Pisz "Folder kopii: $Folder"; Pisz ''
  if ($Folder.StartsWith('\\')) { throw 'Folder leży na udziale sieciowym. Skopiuj go cały na dysk lokalny serwera SQL, np. C:\kopie-sql, i kliknij plik tam.' }
  $z = @(Get-Zrodla $Folder | Sort-Object Baza)
  foreach ($x in $script:Nieczytelne) { Pisz "UWAGA: nieczytelny opis kopii, pomijam: $x" Yellow }
  if (-not $z.Count) { throw 'W tym folderze nie ma dobrych kopii. Plik ODTWORZ.bat musi leżeć obok pelna.bak i komplet.json, a ODTWORZ-WSZYSTKO.bat w folderze, w którym są podfoldery baz.' }

  # --- serwer SQL
  $sa = @(Get-Instancje)
  if (-not $sa.Count) { throw "Na tym komputerze nie ma SQL Servera. Zainstaluj wersję co najmniej $($z[0].WersjaSql) (wymagania są w CZYTAJ-TO.txt) i kliknij ponownie." }
  $dawna = if ($z[0].Komplet) { Get-NazwaInstancji $z[0].Komplet.Instancja } else { '' }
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
    $s = @(Invoke-Sql $pol "SELECT CONVERT(nvarchar(128), SERVERPROPERTY('ProductVersion')) AS w, CONVERT(nvarchar(260), SERVERPROPERTY('InstanceDefaultDataPath')) AS d")[0]
    $dom = $(if ($FolderDanych) { $FolderDanych } else { [string]$s.d }).TrimEnd('\'); $wer = [int]("$($s.w)".Split('.')[0])
    Pisz "Serwer SQL: $adres, wersja $($s.w)"; Pisz ''

    # --- co jest, a czego brakuje
    Pisz 'GDZIE CO POWINNO LEŻEĆ' Cyan
    Pisz "  kopie : $Folder   [jest]"
    foreach ($g in @($z | ForEach-Object { $_.Pliki } | ForEach-Object { [IO.Path]::GetDirectoryName($_.Fizyczna) } | Sort-Object -Unique)) {
      if ([IO.Directory]::Exists($g)) { Pisz "  bazy  : $g   [jest]" } else { Pisz "  bazy  : $g   [BRAK]" Yellow; $inny = $true }
    }
    if (Test-Path variable:inny) { Pisz "  Bazy z brakujących folderów trafią do: $dom"; Pisz '  Jeśli mają wrócić na dawne miejsce, wybierz 0, utwórz te foldery i kliknij ponownie.' }
    Pisz ''
    Pisz 'KOPIE' Cyan
    $najn = (@($z | ForEach-Object { Get-Lokalnie $_.Dane }) | Measure-Object -Maximum).Maximum; $i = 0
    foreach ($x in $z) {
      $i++; $d = Get-Lokalnie $x.Dane
      $x | Add-Member Stan (Get-StanBazy $pol $x.Baza)
      $u = if (($najn - $d).TotalDays -gt 2) { '  STARSZA KOPIA' } else { '' }
      if ([int]("$($x.WersjaSql)".Split('.')[0]) -gt $wer) { $u += "  KOPIA Z NOWSZEGO SQL ($($x.WersjaSql))" }
      Pisz ('  {0,3}. {1:yyyy-MM-dd HH:mm}  {2,-18} na serwerze: {3,-10} {4}{5}' -f $i, $d, $x.Rodzaj, $x.Stan, $x.Baza, $u) $(if ($u) { 'Yellow' } else { 'Gray' })
    }
    Pisz ''
    $wyb = $z
    while ($z.Count -gt 1) {
      $o = @((Pytaj 'Które bazy? Enter = wszystkie, albo numery, np. 1,3,5' $Bazy) -split '[,; ]+' | Where-Object { $_ })
      $obce = @($o | Where-Object { $_ -notmatch '^\d{1,5}$' -or [int]$_ -lt 1 -or [int]$_ -gt $z.Count })
      if (-not $obce.Count) { if ($o.Count) { $wyb = @($o | ForEach-Object { [int]$_ } | Sort-Object -Unique | ForEach-Object { $z[$_ - 1] }) }; break }
      if ($BezPytan) { throw "Nie ma numeru: $($obce -join ', ')" }
      Pisz "Nie ma numeru: $($obce -join ', '). Spróbuj jeszcze raz." Yellow
    }
    $brak = @($wyb | Where-Object Stan -eq 'BRAK'); $chore = @($wyb | Where-Object { $_.Stan -like 'NIE DZIAŁA*' })
    Pisz ''; Pisz 'CO ZROBIĆ?' Cyan
    Pisz "  1  Przywróć bazy, których nie ma na serwerze ($($brak.Count)). Istniejących nie rusza."
    Pisz "  2  Próba: przywróć obok, z końcówką _PROBA ($($wyb.Count)). Istniejących nie rusza."
    if ($chore.Count) { Pisz "  3  Nadpisz bazy, które nie działają ($($chore.Count))." }
    if ($wyb.Count -gt $brak.Count) { Pisz "  4  Nadpisz wszystkie wybrane ($($wyb.Count)). Dane wpisane po tej kopii przepadną." }
    Pisz '  0  Nic nie rób'
    do { $co = Pytaj 'Wybór' $Wybor } until ($co -in '0','1','2','3','4' -or $BezPytan)
    $cele = @(switch ($co) { '1' { $brak } '2' { $wyb } '3' { $chore } '4' { $wyb } '0' { } default { throw "Nie ma takiego wyboru: '$co'" } })
    if (-not $cele.Count) { Pisz 'Nic nie zrobiono.' Yellow; return 3 }
    $nadpisz = $co -in '3','4'
    if ($nadpisz) {
      $slowo = "NADPISZ $($cele.Count)"
      Pisz "Zostaną nadpisane: $(($cele | ForEach-Object { $_.Baza }) -join ', ')" Yellow
      if ((Pytaj "Żeby potwierdzić, wpisz: $slowo" $Potwierdzenie) -cne $slowo) { Pisz 'Bez potwierdzenia. Nic nie zrobiono.' Yellow; return 3 }
    }

    # --- praca; błąd jednej bazy nie zatrzymuje pozostałych
    $zle = @(); $dobre = @(); $i = 0
    foreach ($x in $cele) {
      $i++; $cel = if ($co -eq '2') { Get-NazwaProby $x.Baza } else { $x.Baza }
      Pisz ''; Pisz "[$i z $($cele.Count)] $cel" Cyan
      $b = if ([int]("$($x.WersjaSql)".Split('.')[0]) -gt $wer) { "kopia jest z nowszego SQL ($($x.WersjaSql)), zainstaluj co najmniej tę wersję" }
        else { try { Restore-Zrodlo $pol $x $cel $nadpisz $dom $usl } catch { Get-BladSql $_ } }
      if ($b) { $zle += "${cel}: $b"; Pisz "  NIE UDAŁO SIĘ: $b" Red } else { $dobre += $cel; Pisz '  GOTOWE' Green }
    }
    Pisz ''; Pisz 'PODSUMOWANIE' Cyan
    Pisz "  Przywrócone: $($dobre.Count) z $($cele.Count)" $(if ($zle.Count) { 'Yellow' } else { 'Green' })
    foreach ($x in $zle) { Pisz "  NIE: $x" Red }
    # Baza z innego serwera: użytkownik jest w bazie, ale login SQL, którym się loguje, był w master
    $sieroty = @()
    foreach ($n in $dobre) {
      try { $sieroty += @(Invoke-Sql $pol "SELECT p.name FROM $(Format-Nazwa $n).sys.database_principals p WHERE p.type = 'S' AND p.authentication_type = 1 AND p.principal_id > 4 AND NOT EXISTS (SELECT 1 FROM sys.server_principals l WHERE l.sid = p.sid)" | ForEach-Object { [string]$_.name }) } catch { }
    }
    if ($sieroty.Count) { Pisz "  Na serwerze brakuje loginów SQL: $(($sieroty | Sort-Object -Unique) -join ', '). Programy, które ich używają, się nie połączą, dopóki administrator ich nie założy." Yellow }
    if ($co -eq '2') { Pisz '  Obejrzyj bazy _PROBA, a potem je usuń. Nocna kopia ich nie obejmuje.' }
    if ($zle.Count) { 2 } else { 0 }
  } finally { $pol.Dispose() }
}

$kod = 3
try {
  $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  if (-not $admin -and -not $BezPytan) {
    # Po podniesieniu uprawnień dysk podłączony z sieci byłby niewidoczny
    if (([IO.DriveInfo][IO.Path]::GetPathRoot($PSCommandPath)).DriveType -eq 'Network') { throw 'Folder leży na dysku sieciowym. Skopiuj go cały na dysk lokalny serwera SQL, np. C:\kopie-sql, i kliknij plik tam.' }
    try { Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"& ([Management.Automation.WildcardPattern]::Escape($(Format-TekstPs $PSCommandPath)))`""; exit 0 }
    catch { throw 'Potrzebne są prawa administratora. Kliknij plik ponownie i zatwierdź okno Windows.' }
  }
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
