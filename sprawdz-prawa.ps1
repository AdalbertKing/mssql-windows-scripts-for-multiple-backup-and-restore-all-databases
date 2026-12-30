#requires -Version 5.1
# Sprawdza, czy kopia ma wszystkie potrzebne prawa w SQL i w folderach, i podaje polecenia naprawy. Praw nie zmienia.
#   -Dla System  nocne zadanie (domyślnie); część SQL może sprawdzić tylko administrator SQL
#   -Dla Ja      konto, które uruchamia ten skrypt i chce samo uruchamiać backupall.bat
# Ślad: krótki plik próbny w folderze kopii, zaraz kasowany, i wpis o kopii bazy model w historii msdb.
# Kod wyjścia: 0 prawa są, 2 czegoś brakuje, 3 czegoś nie dało się sprawdzić
param([Parameter(Mandatory)][string]$Konfiguracja, [ValidateSet('System','Ja')][string]$Dla = 'System')
trap { "BŁĄD: $_" | Out-Host; exit 3 }
. (Join-Path $PSScriptRoot 'wspolne.ps1')
$script:Braki = 0; $script:Nieznane = 0
function Dobrze([string]$t) { "  OK    $t" }
function Brak([string]$t, [string]$Naprawa) { $script:Braki++; "  BRAK  $t"; if ($Naprawa) { "        naprawa: $Naprawa" } }
function Nieznane([string]$t) { $script:Nieznane++; "  ?     $t" }

$ja = [Security.Principal.WindowsIdentity]::GetCurrent()
$sidSystem = New-Object Security.Principal.SecurityIdentifier 'S-1-5-18'
$system = $sidSystem.Translate([Security.Principal.NTAccount]).Value
$konto = if ($Dla -eq 'System') { $system } else { $ja.Name }
try { $ust = Read-Konfiguracja $Konfiguracja } catch { throw "$_. Ustawienia czyta tylko administrator Windows: uruchom PowerShell jako administrator." }
$inst = Get-NazwaInstancji $ust.Instancja
"Sprawdzam prawa konta $konto, instancja $($ust.Instancja)"

# ---- SQL
''; 'SQL'
$pol = $null; $mogeKopie = $false; $admin = $false
try { $pol = Connect-Sql $ust.Instancja }
catch {
  $t = Get-BladSql $_
  if ($t -match '\[(18456|4060)\]') {
    if ($Dla -eq 'Ja') { Brak "$konto nie może się zalogować: $t" "CREATE LOGIN $(Format-Nazwa $konto) FROM WINDOWS;" }
    else { Nieznane "$($ja.Name) nie może się zalogować, więc praw konta $system nie da się sprawdzić: $t" }
  } else { Nieznane "brak połączenia: $t" }
}
if ($pol) {
  $admin = @(Invoke-Sql $pol "SELECT IS_SRVROLEMEMBER('sysadmin') AS a")[0].a -eq 1
  $mogeKopie = @(Invoke-Sql $pol "SELECT HAS_PERMS_BY_NAME(N'model', 'DATABASE', 'BACKUP DATABASE') AS a")[0].a -eq 1
  $bazy = @(Invoke-Sql $pol 'SELECT database_id AS id, name, state, is_in_standby, is_read_only FROM sys.databases WHERE source_database_id IS NULL AND name <> N''tempdb'' ORDER BY name' |
    Where-Object { $ust.Pomin -notcontains $_.name -and $_.name -notlike '*_PROBA' -and ($_.id -gt 4 -or $ust.BazySystemowe -or $_.name -eq 'model') })
  $s = $null
  $skrypt = "administrator SQL: sqlcmd -S `"$($ust.Instancja)`" -E -x -i `"$(Join-Path $PSScriptRoot 'uprawnienia.sql')`""
  if ($Dla -eq 'Ja') { $s = $pol }
  elseif (-not $admin -and $ja.User -ne $sidSystem) { Nieznane "prawa konta $system może sprawdzić tylko administrator SQL (sysadmin), a $($ja.Name) nim nie jest" }
  elseif (-not @(Invoke-Sql $pol 'SELECT 1 AS x FROM sys.server_principals WHERE sid = 0x010100000000000512000000').Count) { Brak "$system nie ma loginu" $skrypt }
  else {
    # Te same prawa, z którymi działa nocny bieg: sam login, bez grup
    $s = Connect-Sql $ust.Instancja
    [void](Invoke-Sql $s "EXECUTE AS LOGIN = $(Format-Tekst $system)")
  }
  if ($s) {
    if (@(Invoke-Sql $s "SELECT HAS_PERMS_BY_NAME(NULL, NULL, 'CREATE ANY DATABASE') AS a")[0].a -eq 1) { Dobrze 'CREATE ANY DATABASE (sprawdzanie gotowych kopii)' }
    else { Brak 'CREATE ANY DATABASE: bez tego nie da się sprawdzić gotowej kopii' $(if ($Dla -eq 'System') { $skrypt } else { "GRANT CREATE ANY DATABASE TO $(Format-Nazwa $konto);" }) }
    $ile = 0
    foreach ($b in $bazy) {
      $nazwa = [string]$b.name
      if ($b.state -ne 0) { "  -     ${nazwa}: baza nie jest ONLINE, pominięta"; continue }
      if ($nazwa -eq 'model' -and $Dla -eq 'Ja') { continue }
      if (@(Invoke-Sql $s "SELECT HAS_PERMS_BY_NAME(QUOTENAME(@b), 'DATABASE', 'BACKUP DATABASE') AS a" @{ b = $nazwa })[0].a -eq 1) { $ile++; continue }
      $co = if ($nazwa -eq 'model') { 'model: nowe bazy nie dostaną prawa do kopii' } else { "${nazwa}: brak prawa do kopii" }
      if ($b.is_read_only) { Brak "$co, baza jest tylko do odczytu" 'prawo można dopisać dopiero po czasowym ALTER DATABASE ... SET READ_WRITE' }
      elseif ($Dla -eq 'System') { Brak $co $skrypt }
      else { $k = Format-Nazwa $konto; Brak $co "USE $(Format-Nazwa $nazwa); CREATE USER $k FOR LOGIN $k; EXEC sp_addrolemember N'db_backupoperator', $(Format-Tekst $konto);" }
    }
    Dobrze "prawo do kopii: $ile baz"
    if ($s -ne $pol) { $s.Dispose() }
  }
}

# ---- foldery
$usl = if ($inst -eq 'MSSQLSERVER') { 'MSSQLSERVER' } else { "MSSQL`$$inst" }
$kontoSql = ''; try { $kontoSql = [string](Get-CimInstance Win32_Service -Filter "Name='$usl'" -ErrorAction Stop).StartName } catch { }
if ($kontoSql.StartsWith('.\')) { $kontoSql = $env:COMPUTERNAME + $kontoSql.Substring(1) }
$wbudowane = $kontoSql -match '^(LocalSystem|NT SERVICE\\.*|NT AUTHORITY\\NETWORK ?SERVICE)$'
function Get-Sid([string]$n) { try { (New-Object Security.Principal.NTAccount $n).Translate([Security.Principal.SecurityIdentifier]).Value } catch { } }
$wszyscy = 'S-1-1-0', 'S-1-5-11', 'S-1-5-32-545'
$sidySystem = @('S-1-5-18', 'S-1-5-32-544') + $wszyscy
$sidySql = @(if ($kontoSql -eq 'LocalSystem') { $sidySystem } else { Get-Sid $kontoSql; $wszyscy }) + @(Get-Sid "NT SERVICE\$usl") + 'S-1-5-6', 'S-1-5-80-0'

# Prawa zapisane na folderze (NTFS) dla podanych kont: do samego folderu i dziedziczone przez podfoldery. $null = nie da się odczytać.
function Test-Zapis([string]$Folder, [string[]]$Sidy) {
  try { $reguly = [IO.Directory]::GetAccessControl($Folder, 'Access').GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) } catch { return $null }
  $tu = 0; $wGlab = 0; $nieTu = 0; $nieWGlab = 0
  foreach ($r in $reguly) {
    if ($r.IdentityReference.Value -notin $Sidy) { continue }
    $p = [int]$r.FileSystemRights; $sam = -not ($r.PropagationFlags -band 2); $dalej = [bool]($r.InheritanceFlags -band 1)
    if ($r.AccessControlType -eq 'Allow') { if ($sam) { $tu = $tu -bor $p }; if ($dalej) { $wGlab = $wGlab -bor $p } }
    else { if ($sam) { $nieTu = $nieTu -bor $p }; if ($dalej) { $nieWGlab = $nieWGlab -bor $p } }
  }
  $trzeba = [int][Security.AccessControl.FileSystemRights]'ReadAndExecute, Write'
  (($tu -band (-bnot $nieTu)) -band $trzeba) -eq $trzeba -and (($wGlab -band (-bnot $nieWGlab)) -band $trzeba) -eq $trzeba
}
foreach ($pole in 'FolderKopii', 'FolderProby') {
  $f = $ust[$pole]; if (-not $f) { continue }
  ''; "${pole}: $f"
  # Podfolder instancji może mieć inne prawa niż folder nad nim
  if ($pole -eq 'FolderKopii' -and [IO.Directory]::Exists([IO.Path]::Combine($f, $inst))) { $f = [IO.Path]::Combine($f, $inst) }
  if (-not [IO.Directory]::Exists($f)) { Brak "folder nie istnieje albo $($ja.Name) go nie widzi" "administrator Windows: instaluj.ps1 -Konfiguracja $(Format-TekstPs $Konfiguracja)"; continue }
  $siec = $f.StartsWith('\\')
  $kto = if ($siec -and $wbudowane) { 'DOMENA\' + $env:COMPUTERNAME + '$' } else { $kontoSql }

  # Moje prawo: prawdziwy plik, zmiana nazwy, skasowanie
  $p = [IO.Path]::Combine($f, '.sprawdzenie_' + [guid]::NewGuid().ToString('N')); $moge = ''
  try { [IO.File]::WriteAllText("$p.tmp", 'x'); [IO.File]::Move("$p.tmp", "$p.bak"); [IO.File]::Delete("$p.bak") } catch { $moge = $_.Exception.GetBaseException().Message }
  if ($pole -eq 'FolderKopii') {
    if ($Dla -eq 'Ja' -or $ja.User -eq $sidSystem) {
      if (-not $moge) { Dobrze "$konto zapisuje, zmienia nazwę i kasuje" }
      else { Brak "$konto nie może zapisywać: $moge" "icacls $(Format-TekstPs $f) /grant $(Format-TekstPs "${konto}:(OI)(CI)M")" }
    } elseif ($siec) { Nieznane "udział sieciowy: SYSTEM wchodzi tam jako konto komputera; próbę zrobi tylko samo zadanie" }
    else {
      $x = Test-Zapis $f $sidySystem
      if ($null -eq $x) { Nieznane "$($ja.Name) nie może odczytać praw folderu; uruchom jako administrator" }
      elseif ($x) { Dobrze "$system ma prawo zapisu" }
      else { Brak "$system nie ma pełnego prawa zapisu" "icacls $(Format-TekstPs $f) /grant '*S-1-5-18:(OI)(CI)F'" }
    }
  }

  # Prawo usługi SQL: plik kopii zapisuje ona, nie uruchamiający. Najpewniej prawdziwą kopią małej bazy model.
  $naprawa = if ($siec) { "prawo zapisu na udziale i w folderze dla $kto" } else { "icacls $(Format-TekstPs $f) /grant $(Format-TekstPs "${kto}:(OI)(CI)M")" }
  $sprawdzone = $false
  if ($pol -and $mogeKopie -and -not $moge) {
    $sprawdzone = $true
    try { [void](Invoke-Sql $pol "BACKUP DATABASE [model] TO DISK = $(Format-Tekst "$p.bak") WITH COPY_ONLY, INIT, CHECKSUM"); Dobrze "usługa SQL ($kontoSql) zapisuje: próbna kopia bazy model" }
    catch {
      $t = Get-BladSql $_
      if ($t -match '\[3201\]') { Brak "usługa SQL ($kontoSql) nie może zapisywać: $t" $naprawa } else { Nieznane "próbna kopia nie powiodła się z innego powodu: $t" }
    }
    finally { if ([IO.File]::Exists("$p.bak")) { try { [IO.File]::Delete("$p.bak") } catch { "  uwaga: został plik próbny $p.bak" } } }
  }
  if (-not $sprawdzone) {
    if ($siec -or -not $kontoSql) { Nieznane "prawa usługi SQL ($kto) sprawdzi tylko próbna kopia; uruchom jako administrator SQL z prawem zapisu do folderu" }
    else {
      $x = Test-Zapis $f $sidySql
      if ($null -eq $x) { Nieznane "$($ja.Name) nie może odczytać praw folderu; uruchom jako administrator" }
      elseif ($x) { Dobrze "usługa SQL ($kontoSql) ma prawo zapisu (według praw folderu, bez próbnej kopii)" }
      elseif ($wbudowane) { Brak "usługa SQL ($kontoSql) nie ma prawa zapisu" $naprawa }
      else { Nieznane "prawa dla $kontoSql mogą wynikać z grupy; sprawdzi to tylko próbna kopia" }
    }
  }
}
if ($pol) { $pol.Dispose() }
''
if ($script:Braki) { "WYNIK: braków $script:Braki, niesprawdzonych $script:Nieznane"; exit 2 }
if ($script:Nieznane) { "WYNIK: braków nie znaleziono, ale $script:Nieznane rzeczy nie dało się sprawdzić"; exit 3 }
'WYNIK: wszystkie prawa są'; exit 0
