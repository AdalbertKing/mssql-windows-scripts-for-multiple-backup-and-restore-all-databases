#requires -Version 5.1
#requires -RunAsAdministrator
# Kopiuje skrypty do Program Files, nadaje prawa do folderów i zakłada zadanie w Harmonogramie. Praw w SQL nie nadaje (uprawnienia.sql).
param(
  [Parameter(Mandatory)][string]$Konfiguracja,   # nazwa, np. INSERTGT; plik .psd1 musi już leżeć w ProgramData\mssql-kopie
  [string]$Godzina = '20:00',
  [int]$CoIleGodzin = 0,                         # 0 = raz na dobę
  [int]$PrzezGodzin = 0,                         # np. co 2 przez 10: od 10:00 do 20:00
  [switch]$BezZadania,
  # Istniejący folder kopii z dostępem dla innych kont: Sprawdz = odmowa, Zabezpiecz = tylko administratorzy, SYSTEM i SQL, Zostaw = nikomu nie odbiera dostępu
  [ValidateSet('Sprawdz','Zabezpiecz','Zostaw')][string]$PrawaFolderow = 'Sprawdz',
  # Grupa albo konto, które może uruchomić zadanie kopii bez praw administratora. '' odbiera prawo; bez parametru zostaje, jak było.
  [string]$Uruchamiajacy
)
$ErrorActionPreference = 'Stop'
$cel = Join-Path $env:ProgramFiles 'mssql-kopie'
$ustF = Join-Path $env:ProgramData 'mssql-kopie'
$admin = '*S-1-5-32-544'; $system = '*S-1-5-18'
if ($Uruchamiajacy -and $BezZadania) { throw '-Uruchamiajacy dotyczy zadania, a podano -BezZadania' }
$sidUr = ''
if ($Uruchamiajacy) {
  try { $sidUr = (New-Object Security.Principal.NTAccount $Uruchamiajacy).Translate([Security.Principal.SecurityIdentifier]).Value }
  catch { throw "Windows nie zna konta ani grupy '$Uruchamiajacy'" }
}

# Członkowie grupy administratorów i uruchamiający: SQL sam nadaje kontu, które odtworzyło bazę próbną, prawo do jej plików
$zaufani = @('S-1-5-32-544', 'S-1-5-18', 'S-1-3-0', 'S-1-3-4', [Security.Principal.WindowsIdentity]::GetCurrent().User.Value)
$grupa = (New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544').Translate([Security.Principal.NTAccount]).Value.Split('\')[-1]
$zaufani += @(([ADSI]"WinNT://$env:COMPUTERNAME/$grupa,group").Invoke('Members') | ForEach-Object { (New-Object Security.Principal.SecurityIdentifier ([byte[]]$_.GetType().InvokeMember('objectSid', 'GetProperty', $null, $_, $null)), 0).Value })
# Kto poza administratorami, SYSTEM i usługami SQL ma tu dostęp. W środku folderu liczą się tylko prawa nadane osobno,
# ale właściciel zawsze: nie dziedziczy się po folderze, a może sam przywrócić sobie dostęp.
function Get-ObcyDostep([string]$Sciezka, [bool]$Dziedziczone, [string]$KontoSql) {
  $z = if ([IO.Directory]::Exists($Sciezka)) { [IO.Directory]::GetAccessControl($Sciezka) } else { [IO.File]::GetAccessControl($Sciezka) }
  $sid = [Security.Principal.SecurityIdentifier]
  $kto = @($z.GetAccessRules($true, $Dziedziczone, $sid) | Where-Object { $_.AccessControlType -eq 'Allow' } | ForEach-Object { $_.IdentityReference.Value })
  $wl = $z.GetOwner($sid); if (-not $wl) { throw "Nie da się ustalić właściciela: $Sciezka" }
  $kto + $wl.Value | Where-Object { $_ -notin $zaufani -and $_ -ne $KontoSql -and $_ -notmatch '^S-1-5-80-' }
}
# Wszystko w folderze. Podfolder będący dowiązaniem prowadzi do cudzych plików, więc zatrzymuje instalację.
function Get-Zawartosc([string]$Folder) {
  foreach ($d in [IO.Directory]::GetDirectories($Folder)) {
    if ([IO.File]::GetAttributes($d) -band [IO.FileAttributes]::ReparsePoint) { throw "$d jest dowiązaniem. Usuń je albo wskaż osobny, pusty folder" }
    $d; Get-Zawartosc $d
  }
  [IO.Directory]::GetFiles($Folder)
}
function Icacls([string[]]$a) { & icacls.exe @a | Out-Null; if ($LASTEXITCODE) { throw "icacls: $LASTEXITCODE ($($a[0])). Prawa nie są ustawione, instalacja przerwana" } }
function Set-Prawa([string]$Folder, [string[]]$Dodatkowe, [string]$Tryb = $PrawaFolderow, [string]$KontoSql) {
  $nowy = -not (Test-Path -LiteralPath $Folder)
  if (-not $nowy -and ((Get-Item -LiteralPath $Folder -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "$Folder jest dowiązaniem" }
  [void][IO.Directory]::CreateDirectory($Folder)
  # Nowy folder: tylko administratorzy, SYSTEM i wskazane konta. Istniejący: zależnie od trybu.
  if (-not $nowy -and $Tryb -eq 'Sprawdz') {
    $kto = @(@(Get-ObcyDostep $Folder $true $KontoSql) + @(Get-Zawartosc $Folder | ForEach-Object { Get-ObcyDostep $_ $false $KontoSql }) | Sort-Object -Unique)
    if ($kto.Count) {
      $kto = @($kto | ForEach-Object { try { (New-Object Security.Principal.SecurityIdentifier $_).Translate([Security.Principal.NTAccount]).Value } catch { $_ } })
      throw "Folder $Folder albo coś w nim jest dostępne dla innych kont lub do nich należy ($($kto -join ', ')), a będą tam dane z baz. Uruchom z -PrawaFolderow Zabezpiecz (ograniczy dostęp także do tego, co już tam leży) albo Zostaw."
    }
  }
  if (-not $nowy -and $Tryb -eq 'Zabezpiecz') {
    # Najpierw sam folder: od tej chwili nikt obcy nic w nim nie zmieni
    $s = New-Object Security.AccessControl.DirectorySecurity
    $s.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)')
    [IO.Directory]::SetAccessControl($Folder, $s)
  }
  $a = @($Folder); if ($nowy) { $a += '/inheritance:r' }
  Icacls ($a + @('/grant', "${admin}:(OI)(CI)F", "${system}:(OI)(CI)F") + $Dodatkowe)
  if (-not $nowy -and $Tryb -eq 'Zabezpiecz') {
    # Prawa nadane osobno plikom w środku działają mimo zamkniętego folderu, więc wszystko wraca do dziedziczenia
    if (@(Get-Zawartosc $Folder).Count) {
      Icacls "$Folder\*", '/setowner', $admin, '/T', '/L', '/Q'
      Icacls "$Folder\*", '/reset', '/T', '/L', '/Q'
    }
    if (@(Get-ObcyDostep $Folder $true $KontoSql).Count) { throw "Nie udało się ograniczyć praw: $Folder" }
    foreach ($x in Get-Zawartosc $Folder) { if (@(Get-ObcyDostep $x $false $KontoSql).Count) { throw "Nie udało się ograniczyć praw: $x" } }
  }
}

# Zadanie działa jako SYSTEM, więc skryptów i ustawień nie może zmieniać zwykły użytkownik.
# ProgramData pozwala każdemu założyć podfolder, a instrukcja każe utworzyć go przed instalacją, więc jest zabezpieczany zawsze.
Set-Prawa $ustF @() 'Zabezpiecz'
$plik = Join-Path $ustF "$Konfiguracja.psd1"
if (-not (Test-Path -LiteralPath $plik)) { throw "Najpierw utwórz $plik (wzór: przyklad.psd1), potem uruchom ponownie." }
[void][IO.Directory]::CreateDirectory($cel)
foreach ($f in 'wspolne.ps1','backupall.ps1','backupall.bat','gensql.ps1','archiwum.ps1','wspolne-archiwum.ps1','uprawnienia.sql','uruchom-kopie.ps1','uruchom-kopie.bat','sprawdz-prawa.ps1','odtworz.ps1','ODTWORZ-Z-FOLDERU.bat','INSTRUKCJA.md') { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) -Destination $cel -Force }

. (Join-Path $cel 'wspolne.ps1')
$ust = Read-Konfiguracja $Konfiguracja
$inst = Get-NazwaInstancji $ust.Instancja
$usl = if ($inst -eq 'MSSQLSERVER') { 'MSSQLSERVER' } else { "MSSQL`$$inst" }
if (-not (Get-Service $usl -ErrorAction SilentlyContinue)) { throw "Nie ma usługi $usl" }
# Pliki kopii należą do konta, na którym działa usługa SQL. Jest zaufane tylko w folderach kopii i prób; nieustalone nie jest wcale.
$kto = [string](Get-CimInstance Win32_Service -Filter "Name='$usl'").StartName; if ($kto.StartsWith('.\')) { $kto = $env:COMPUTERNAME + $kto.Substring(1) }
$sidSql = if ($kto -match '^NT AUTHORITY\\(NETWORK|LOCAL) ?SERVICE$') { if ($Matches[1] -eq 'LOCAL') { 'S-1-5-19' } else { 'S-1-5-20' } }
  else { try { (New-Object Security.Principal.NTAccount $kto).Translate([Security.Principal.SecurityIdentifier]).Value } catch { '' } }
foreach ($f in $ust.FolderKopii, $ust.FolderProby) { if ($f) { Set-Prawa $f @("NT SERVICE\${usl}:(OI)(CI)M") $PrawaFolderow $sidSql } }
if (-not $ust.Dziennik.StartsWith("$ustF\", [StringComparison]::OrdinalIgnoreCase)) { Set-Prawa $ust.Dziennik @() } else { [void][IO.Directory]::CreateDirectory($ust.Dziennik) }

if (-not [Diagnostics.EventLog]::SourceExists('mssql-kopie')) { New-EventLog -LogName Application -Source 'mssql-kopie' }

if (-not $BezZadania) {
  $kto = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
  $nast = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 12) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
  $w = New-ScheduledTaskTrigger -Daily -At $Godzina
  if ($CoIleGodzin -gt 0) { $w.Repetition = (New-ScheduledTaskTrigger -Once -At $Godzina -RepetitionInterval (New-TimeSpan -Hours $CoIleGodzin) -RepetitionDuration (New-TimeSpan -Hours $PrzezGodzin)).Repetition }
  # Ponowna instalacja bez podanych godzin zostawia dotychczasowe
  $jest = Get-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "kopia $Konfiguracja" -ErrorAction SilentlyContinue
  if ($jest -and -not ($PSBoundParameters.ContainsKey('Godzina') -or $PSBoundParameters.ContainsKey('CoIleGodzin') -or $PSBoundParameters.ContainsKey('PrzezGodzin'))) { $w = $jest.Triggers; 'Godziny zadania bez zmian.' }
  $c = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\cmd.exe" -Argument "/d /c `"`"$cel\backupall.bat`" `"$Konfiguracja`"`""
  Register-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "kopia $Konfiguracja" -Action $c -Trigger $w -Principal $kto -Settings $nast -Force | Out-Null
  if ($PSBoundParameters.ContainsKey('Uruchamiajacy')) {
    # Odczyt i uruchomienie, bez zmiany: treść zadania działającego jako SYSTEM zmienia tylko administrator
    $h = New-Object -ComObject Schedule.Service; $h.Connect()
    $sddl = 'D:(A;;FA;;;BA)(A;;FA;;;SY)'; if ($sidUr) { $sddl += "(A;;GRGX;;;$sidUr)" }
    $h.GetFolder('\mssql-kopie').GetTask("kopia $Konfiguracja").SetSecurityDescriptor($sddl, 0)
    if ($sidUr) { "Zadanie może uruchamiać ${Uruchamiajacy}: `"$cel\uruchom-kopie.bat`" `"$Konfiguracja`"" } else { 'Zadanie może uruchamiać tylko administrator.' }
  }
  if ($ust.Archiwum) {
    # Dysk archiwum może być teraz odłączony: to nie zatrzymuje instalacji kopii
    & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$cel\archiwum.ps1" -Konfiguracja $Konfiguracja -Zaloz
    if ($LASTEXITCODE -ge 2) { "UWAGA: archiwum nie założone. Po podłączeniu dysku: $cel\archiwum.ps1 -Konfiguracja $Konfiguracja -Zaloz" }
    $c = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$cel\archiwum.ps1`" -Konfiguracja `"$Konfiguracja`" -Okresowo"
    $w = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Saturday -At '12:00'
    Register-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "archiwum $Konfiguracja" -Action $c -Trigger $w -Principal $kto -Settings $nast -Force | Out-Null
  }
}
"Gotowe. Teraz administrator SQL uruchamia: $cel\uprawnienia.sql
Potem sprawdź prawa: powershell -ExecutionPolicy Bypass -File `"$cel\sprawdz-prawa.ps1`" -Konfiguracja `"$Konfiguracja`""
