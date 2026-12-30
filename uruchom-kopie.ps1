#requires -Version 5.1
# Uruchamia zadanie kopii i czeka na wynik. Kopię robi SYSTEM, więc uruchamiający nie potrzebuje praw w SQL ani w folderach.
# Prawo do uruchomienia nadaje: instaluj.ps1 -Konfiguracja NAZWA -Uruchamiajacy 'DOMENA\grupa'
# Kod wyjścia: 0 dobrze, 1 ostrzeżenie, 2 błąd bazy, 3 bieg się nie odbył albo wynik nieznany
param(
  [Parameter(Mandatory)][ValidatePattern('^[^\\/:*?"<>|]+$')][string]$Konfiguracja,
  [ValidateRange(1, 1440)][int]$Minut = 720     # tyle najdłużej czeka; bieg trwa dalej
)
$ErrorActionPreference = 'Stop'
trap { "BŁĄD: $_" | Out-Host; exit 3 }
$ja = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$h = New-Object -ComObject Schedule.Service; $h.Connect()
try { $z = $h.GetFolder('\').GetTask("mssql-kopie\kopia $Konfiguracja") }
catch { throw "Nie ma zadania '\mssql-kopie\kopia $Konfiguracja' albo $ja nie ma do niego prawa. Administrator uruchamia: instaluj.ps1 -Konfiguracja '$($Konfiguracja.Replace("'", "''"))' -Uruchamiajacy '$($ja.Replace("'", "''"))'" }
$trwa = 4   # TASK_STATE_RUNNING
$od = Get-Date; $dawny = $z.LastRunTime
if ($z.State -eq $trwa) { "Kopia już trwa (od $dawny). Czekam na jej wynik."; $od = $dawny }
else {
  try { [void]$z.Run($null) } catch { throw "$ja widzi zadanie, ale nie może go uruchomić: $($_.Exception.Message)" }
  "Uruchomiono kopię $Konfiguracja. Czekam na wynik."
  while ($z.State -ne $trwa -and $z.LastRunTime -eq $dawny) {
    if (((Get-Date) - $od).TotalSeconds -gt 60) { throw 'Zadanie nie ruszyło przez 60 s. Sprawdź Harmonogram zadań.' }
    Start-Sleep -Milliseconds 300
  }
}
$koniec = (Get-Date).AddMinutes($Minut)
while ($z.State -eq $trwa) {
  if ((Get-Date) -gt $koniec) { throw "Po $Minut min kopia nadal trwa. Wynik nieznany, bieg nie został przerwany." }
  Start-Sleep -Seconds 1
}
$kod = [int]$z.LastTaskResult
# Szczegóły z Dziennika zdarzeń, jeśli to konto może go czytać
try {
  $w = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'mssql-kopie'; Id = 100, 101, 102, 103; StartTime = $od.AddSeconds(-2) } -ErrorAction Stop | Where-Object { $_.Message -match "(?m)^Konfiguracja: $([regex]::Escape($Konfiguracja))\s*$" })
  if ($w.Count) { $w[0].Message }
} catch { }
$opis = 'wszystkie bazy mają nową kopię', 'kopie są, ale są ostrzeżenia', 'co najmniej jedna baza bez nowej kopii', 'bieg się nie odbył albo został przerwany'
if ($kod -ge 0 -and $kod -le 3) { "WYNIK: kod $kod, $($opis[$kod])"; exit $kod }
"WYNIK: zadanie przerwane, kod Windows $kod"; exit 3
