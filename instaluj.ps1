#requires -Version 5.1
#requires -RunAsAdministrator
# Kopiuje skrypty do Program Files, nadaje prawa do folderów i zakłada zadanie w Harmonogramie. Praw w SQL nie nadaje (uprawnienia.sql).
param(
  [Parameter(Mandatory)][string]$Konfiguracja,   # nazwa, np. INSERTGT; plik .psd1 musi już leżeć w ProgramData\mssql-kopie
  [string]$Godzina = '20:00',
  [int]$CoIleGodzin = 0,                         # 0 = raz na dobę
  [int]$PrzezGodzin = 0,                         # np. co 2 przez 10: od 10:00 do 20:00
  [switch]$BezZadania,
  # Istniejący folder kopii z dostępem dla wszystkich: Sprawdz = odmowa, Zabezpiecz = tylko administratorzy, SYSTEM i SQL, Zostaw = bez zmian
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

# Grupy obejmujące zwykłych użytkowników: Wszyscy, Użytkownicy uwierzytelnieni, Interaktywni, Użytkownicy, Goście, Użytkownicy domeny
function Get-SzerokiDostep([string]$Folder) {
  foreach ($r in [IO.Directory]::GetAccessControl($Folder).GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
    if ($r.AccessControlType -eq 'Allow' -and ($r.IdentityReference.Value -in 'S-1-1-0','S-1-5-11','S-1-5-4','S-1-5-32-545','S-1-5-32-546' -or $r.IdentityReference.Value -match '^S-1-5-21-.*-51[34]$')) { $r.IdentityReference.Value }
  }
}
function Set-Prawa([string]$Folder, [string[]]$Dodatkowe, [string]$Tryb = $PrawaFolderow) {
  $nowy = -not (Test-Path -LiteralPath $Folder)
  if (-not $nowy -and ((Get-Item -LiteralPath $Folder -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "$Folder jest dowiązaniem" }
  [void][IO.Directory]::CreateDirectory($Folder)
  # Nowy folder: tylko administratorzy, SYSTEM i wskazane konta. Istniejący: zależnie od trybu.
  if (-not $nowy -and $Tryb -ne 'Zostaw') {
    $kto = @(Get-SzerokiDostep $Folder | Sort-Object -Unique)
    if ($kto.Count -and $Tryb -eq 'Sprawdz') { throw "Do folderu $Folder mają dostęp zwykli użytkownicy ($(@($kto | ForEach-Object { (New-Object Security.Principal.SecurityIdentifier $_).Translate([Security.Principal.NTAccount]).Value }) -join ', ')), a będą tam dane z baz. Uruchom z -PrawaFolderow Zabezpiecz (ograniczy dostęp także do tego, co już tam leży) albo Zostaw." }
    if ($Tryb -eq 'Zabezpiecz') {
      $s = New-Object Security.AccessControl.DirectorySecurity
      $s.SetSecurityDescriptorSddlForm('O:BAG:BAD:P(A;OICI;FA;;;BA)(A;OICI;FA;;;SY)')
      [IO.Directory]::SetAccessControl($Folder, $s)
    }
  }
  $a = @($Folder); if ($nowy) { $a += '/inheritance:r' }
  $a += '/grant', "${admin}:(OI)(CI)F", "${system}:(OI)(CI)F"; $a += $Dodatkowe
  & icacls.exe @a | Out-Null
  if ($LASTEXITCODE) { throw "icacls: $LASTEXITCODE ($Folder)" }
}

# Zadanie działa jako SYSTEM, więc skryptów i ustawień nie może zmieniać zwykły użytkownik.
# ProgramData pozwala każdemu założyć podfolder, a instrukcja każe utworzyć go przed instalacją, więc jest zabezpieczany zawsze.
Set-Prawa $ustF @() 'Zabezpiecz'
& icacls.exe "$ustF\*" /setowner $admin /T /C /Q | Out-Null
& icacls.exe "$ustF\*" /reset /T /C /Q | Out-Null
$plik = Join-Path $ustF "$Konfiguracja.psd1"
if (-not (Test-Path -LiteralPath $plik)) { throw "Najpierw utwórz $plik (wzór: przyklad.psd1), potem uruchom ponownie." }
[void][IO.Directory]::CreateDirectory($cel)
foreach ($f in 'wspolne.ps1','backupall.ps1','backupall.bat','gensql.ps1','archiwum.ps1','wspolne-archiwum.ps1','uprawnienia.sql','uruchom-kopie.ps1','uruchom-kopie.bat','sprawdz-prawa.ps1','INSTRUKCJA.md') { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) -Destination $cel -Force }

. (Join-Path $cel 'wspolne.ps1')
$ust = Read-Konfiguracja $Konfiguracja
$inst = Get-NazwaInstancji $ust.Instancja
$usl = if ($inst -eq 'MSSQLSERVER') { 'MSSQLSERVER' } else { "MSSQL`$$inst" }
if (-not (Get-Service $usl -ErrorAction SilentlyContinue)) { throw "Nie ma usługi $usl" }
foreach ($f in $ust.FolderKopii, $ust.FolderProby) { if ($f) { Set-Prawa $f @("NT SERVICE\${usl}:(OI)(CI)M") } }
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
