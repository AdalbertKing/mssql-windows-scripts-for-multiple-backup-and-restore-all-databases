#requires -Version 5.1
#requires -RunAsAdministrator
# Kopiuje skrypty do Program Files, nadaje prawa do folderów i zakłada zadanie w Harmonogramie. Praw w SQL nie nadaje (uprawnienia.sql).
param(
  [Parameter(Mandatory)][string]$Konfiguracja,   # nazwa, np. INSERTGT; plik .psd1 musi już leżeć w ProgramData\mssql-kopie
  [string]$Godzina = '20:00',
  [int]$CoIleGodzin = 0,                         # 0 = raz na dobę
  [int]$PrzezGodzin = 0,                         # np. co 2 przez 10: od 10:00 do 20:00
  [switch]$BezZadania
)
$ErrorActionPreference = 'Stop'
$cel = Join-Path $env:ProgramFiles 'mssql-kopie'
$ustF = Join-Path $env:ProgramData 'mssql-kopie'
$admin = '*S-1-5-32-544'; $system = '*S-1-5-18'

function Set-Prawa([string]$Folder, [string[]]$Dodatkowe) {
  $nowy = -not (Test-Path -LiteralPath $Folder)
  [void][IO.Directory]::CreateDirectory($Folder)
  # Nowy folder: tylko administratorzy, SYSTEM i wskazane konta. Istniejący: prawa tylko dodajemy.
  $a = @($Folder); if ($nowy) { $a += '/inheritance:r' }
  $a += '/grant', "${admin}:(OI)(CI)F", "${system}:(OI)(CI)F"; $a += $Dodatkowe
  & icacls.exe @a | Out-Null
  if ($LASTEXITCODE) { throw "icacls: $LASTEXITCODE ($Folder)" }
}

# Zadanie działa jako SYSTEM, więc skryptów i ustawień nie może zmieniać zwykły użytkownik.
Set-Prawa $ustF @()
if ((Get-Item -LiteralPath $ustF).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "$ustF jest dowiązaniem" }
$plik = Join-Path $ustF "$Konfiguracja.psd1"
if (-not (Test-Path -LiteralPath $plik)) { throw "Najpierw utwórz $plik (wzór: przyklad.psd1), potem uruchom ponownie." }
[void][IO.Directory]::CreateDirectory($cel)
foreach ($f in 'wspolne.ps1','backupall.ps1','backupall.bat','gensql.ps1','archiwum.ps1','wspolne-archiwum.ps1','uprawnienia.sql','INSTRUKCJA.md') { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $f) -Destination $cel -Force }

. (Join-Path $cel 'wspolne.ps1')
$ust = Read-Konfiguracja $Konfiguracja
$inst = Get-NazwaInstancji $ust.Instancja
$usl = if ($inst -eq 'MSSQLSERVER') { 'MSSQLSERVER' } else { "MSSQL`$$inst" }
if (-not (Get-Service $usl -ErrorAction SilentlyContinue)) { throw "Nie ma usługi $usl" }
foreach ($f in $ust.FolderKopii, $ust.FolderProby) { if ($f) { Set-Prawa $f @("NT SERVICE\${usl}:(OI)(CI)M") } }
Set-Prawa $ust.Dziennik @()

if (-not [Diagnostics.EventLog]::SourceExists('mssql-kopie')) { New-EventLog -LogName Application -Source 'mssql-kopie' }

if (-not $BezZadania) {
  $kto = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
  $nast = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 12) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
  $w = New-ScheduledTaskTrigger -Daily -At $Godzina
  if ($CoIleGodzin -gt 0) { $w.Repetition = (New-ScheduledTaskTrigger -Once -At $Godzina -RepetitionInterval (New-TimeSpan -Hours $CoIleGodzin) -RepetitionDuration (New-TimeSpan -Hours $PrzezGodzin)).Repetition }
  $c = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\cmd.exe" -Argument "/d /c `"`"$cel\backupall.bat`" `"$Konfiguracja`"`""
  Register-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "kopia $Konfiguracja" -Action $c -Trigger $w -Principal $kto -Settings $nast -Force | Out-Null
  if ($ust.Archiwum) {
    # Dysk archiwum może być teraz odłączony: to nie zatrzymuje instalacji kopii
    & "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$cel\archiwum.ps1" -Konfiguracja $Konfiguracja -Zaloz
    if ($LASTEXITCODE -ge 2) { "UWAGA: archiwum nie założone. Po podłączeniu dysku: $cel\archiwum.ps1 -Konfiguracja $Konfiguracja -Zaloz" }
    $c = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$cel\archiwum.ps1`" -Konfiguracja `"$Konfiguracja`" -Okresowo"
    $w = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Saturday -At '12:00'
    Register-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "archiwum $Konfiguracja" -Action $c -Trigger $w -Principal $kto -Settings $nast -Force | Out-Null
  }
}
"Gotowe. Teraz administrator SQL uruchamia: $cel\uprawnienia.sql"
