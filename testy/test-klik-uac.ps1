# Prawdziwe kliknięcie z konta bez podniesionych praw. Potrzebny człowiek: raz zatwierdza okno Windows i odpowiada programowi, raz odmawia.
. (Join-Path $PSScriptRoot 'pomoc.ps1')
$tag = "ku_$(Get-Date -Format HHmmss)"; $f = "$T\kopie\$tag"; $A = "$tag O'Brien"
$inne = @(Sql 'SELECT name FROM sys.databases WHERE database_id > 4' | ForEach-Object { [string]$_.name })
function Klik([string]$bat, [string]$arg = '') {
  $s = New-Object Diagnostics.ProcessStartInfo $bat, $arg; $s.UseShellExecute = $false; $s.RedirectStandardInput = $true
  $p = [Diagnostics.Process]::Start($s); $p.StandardInput.Write("`r`n`r`n"); $p.StandardInput.Close(); $p.WaitForExit(); $p.ExitCode
}
$adm = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
try {
  Nowa-Baza $A; [void](Bieg (Nowa-Konfiguracja $tag @{ Pomin = $inne; HistoriaDni = 0 })); $wzor = Odcisk $A; $set = (Komplety $f $A)[-1].Folder
  Write-Host "`n1 z 2: ZATWIERDŹ okno Windows. W nowym oknie wpisz 2 i Enter, a na końcu jeszcze raz Enter." -ForegroundColor Cyan
  $k = Klik "$set\ODTWORZ.bat"
  Sprawdz "kliknięcie, zgoda, próba: kod $k, dane zgodne" (-not $adm -and $k -eq 0 -and (Odcisk (Get-NazwaProby $A)) -eq $wzor)
  Write-Host "`n2 z 2: w oknie Windows wybierz NIE." -ForegroundColor Cyan
  $k = Klik "$Repo\ODTWORZ-Z-FOLDERU.bat" "`"$set`""
  Sprawdz "odmowa w oknie Windows: kod $k, nie 0" ($k -eq 3)
} finally { foreach ($n in $A, (Get-NazwaProby $A)) { if (@(Sql 'SELECT 1 AS x FROM sys.databases WHERE name = @n' @{ n = $n }).Count) { [void](Sql "DROP DATABASE $(Format-Nazwa $n)") } } }
Koniec
