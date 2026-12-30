# sprawdz-prawa.ps1 i uruchom-kopie.ps1 bez praw administratora Windows. Zakłada i usuwa tylko własne bazy, innych nie rusza.
# Wymaga, żeby uprawnienia.sql było wcześniej uruchomione na KOPIETEST (robi to test-prawa.ps1).
. (Join-Path $PSScriptRoot 'pomoc.ps1')
$tag = "upr_$(Get-Date -Format HHmmss)"; $f = "$T\kopie\$tag"; $ja = [Security.Principal.WindowsIdentity]::GetCurrent()
$u = (New-Object Security.Principal.SecurityIdentifier 'S-1-5-18').Translate([Security.Principal.NTAccount]).Value
$usl = 'NT SERVICE\MSSQL$KOPIETEST'
function Skrypt([string]$plik, [Parameter(ValueFromRemainingArguments)]$a) {
  $ErrorActionPreference = 'Continue'
  $script:Wyjscie = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$Repo\$plik" @a 2>&1 | Out-String -Width 4000; $LASTEXITCODE
}
function Folder([string]$d, [string[]]$kto) { [void][IO.Directory]::CreateDirectory($d); & icacls.exe $d /inheritance:r /grant $kto | Out-Null; if ($LASTEXITCODE) { throw "icacls $d" } }
function Jako-System([scriptblock]$Co) { $script:s = Connect-Sql $Inst; try { [void](Invoke-Sql $s "EXECUTE AS LOGIN = $(Format-Tekst $u)"); [void](& $Co); '' } catch { Get-BladSql $_ } finally { $script:s.Dispose() } }
$cudze = @(Sql 'SELECT name FROM sys.databases WHERE database_id > 4' | ForEach-Object { [string]$_.name })
$a = "$tag'a"; $b = "$tag]b"; $zadanie = $null
try {
  Nowa-Baza $a; Nowa-Baza $b
  $moj = "$($ja.Name):(OI)(CI)F"; $sys = '*S-1-5-18:(OI)(CI)F'; $sql = "${usl}:(OI)(CI)M"
  Folder $f $moj, $sys, $sql
  $z = @{ Pomin = $cudze; BazySystemowe = $true; FolderProby = $f }
  $konf = Nowa-Konfiguracja $tag $z

  '-- sprawdz-prawa: nocne zadanie'
  $k = Skrypt 'sprawdz-prawa.ps1' '-Konfiguracja' $konf
  Sprawdz 'komplet praw: kod 0' ($k -eq 0) $script:Wyjscie; $script:Wyjscie
  Sprawdz 'nie zostawia plików próbnych' (@(Get-ChildItem -LiteralPath $f -Force).Count -eq 0)
  [void](Sql "EXEC $(Format-Nazwa $b).sys.sp_executesql @s" @{ s = "DROP USER $(Format-Nazwa $u)" })
  $k = Skrypt 'sprawdz-prawa.ps1' '-Konfiguracja' $konf
  Sprawdz 'jedna baza bez prawa: kod 2, tylko ona wymieniona' ($k -eq 2 -and $script:Wyjscie.Contains("BRAK  ${b}:") -and -not $script:Wyjscie.Contains("BRAK  ${a}:")) $script:Wyjscie
  Sprawdz 'zgadza się z prawdziwą kopią' ((Jako-System { New-Kopia $script:s $b "$f\b.bak" 'pelna' }) -ne '' -and (Jako-System { New-Kopia $script:s $a "$f\a.bak" 'pelna' }) -eq '')
  [void](Sql "EXEC $(Format-Nazwa $b).sys.sp_executesql @s" @{ s = "CREATE USER $(Format-Nazwa $u) FOR LOGIN $(Format-Nazwa $u); EXEC sp_addrolemember N'db_backupoperator', $(Format-Tekst $u)" })
  try { [void](Sql "REVOKE CREATE ANY DATABASE FROM $(Format-Nazwa $u)"); $k = Skrypt 'sprawdz-prawa.ps1' '-Konfiguracja' $konf } finally { [void](Sql "GRANT CREATE ANY DATABASE TO $(Format-Nazwa $u)") }
  Sprawdz 'bez CREATE ANY DATABASE: kod 2' ($k -eq 2 -and $script:Wyjscie -match 'BRAK  CREATE ANY DATABASE') $script:Wyjscie

  '-- sprawdz-prawa: foldery'
  $g = "$T\kopie\${tag}_bez sql'a"; Folder $g $moj, $sys
  $kg = Nowa-Konfiguracja "${tag}_g" @{ Pomin = $cudze; FolderKopii = $g; FolderProby = '' }
  $k = Skrypt 'sprawdz-prawa.ps1' '-Konfiguracja' $kg
  Sprawdz 'usługa SQL bez prawa: kod 2' ($k -eq 2 -and $script:Wyjscie -match 'BRAK  usługa SQL') $script:Wyjscie
  $n = [regex]::Match($script:Wyjscie, 'naprawa: (icacls .+?)\r?\n').Groups[1].Value; "   $n"
  if ($n) { & ([scriptblock]::Create($n)) | Out-Null }
  $k = Skrypt 'sprawdz-prawa.ps1' '-Konfiguracja' $kg; Sprawdz 'podane polecenie naprawia: kod 0' ($k -eq 0) $script:Wyjscie
  $g = "$T\kopie\${tag}_bez_system"; Folder $g $moj, $sql; $kg = Nowa-Konfiguracja "${tag}_s" @{ Pomin = $cudze; FolderKopii = $g; FolderProby = '' }
  $k = Skrypt 'sprawdz-prawa.ps1' '-Konfiguracja' $kg; Sprawdz 'SYSTEM bez prawa do folderu: kod 2' ($k -eq 2 -and $script:Wyjscie -match [regex]::Escape("BRAK  $u")) $script:Wyjscie
  $g = "$T\kopie\${tag}_nie_ja"; Folder $g "$($ja.Name):(OI)(CI)RX", $sys, $sql; $kg = Nowa-Konfiguracja "${tag}_j" @{ Pomin = $cudze; FolderKopii = $g; FolderProby = '' }
  $k = Skrypt 'sprawdz-prawa.ps1' '-Konfiguracja' $kg '-Dla' 'Ja'; Sprawdz '-Dla Ja, bez zapisu: kod 2' ($k -eq 2 -and $script:Wyjscie -match 'nie może zapisywać') $script:Wyjscie
  $k = Skrypt 'sprawdz-prawa.ps1' '-Konfiguracja' $kg; Sprawdz 'ten sam folder dla nocnego zadania: kod 0 z samych praw folderu' ($k -eq 0 -and $script:Wyjscie -match 'bez próbnej kopii') $script:Wyjscie
  $k = Skrypt 'sprawdz-prawa.ps1' '-Konfiguracja' $konf '-Dla' 'Ja'; Sprawdz '-Dla Ja, komplet: kod 0' ($k -eq 0) $script:Wyjscie
  $k = Skrypt 'sprawdz-prawa.ps1' '-Konfiguracja' (Nowa-Konfiguracja "${tag}_n" @{ FolderKopii = "$T\kopie\${tag}_brak" }); Sprawdz 'brak folderu: kod 2' ($k -eq 2 -and $script:Wyjscie -match 'folder nie istnieje') $script:Wyjscie
  $k = Skrypt 'sprawdz-prawa.ps1' '-Konfiguracja' "$T\nie-ma.psd1"; Sprawdz 'brak ustawień: kod 3' ($k -eq 3) $script:Wyjscie
  $k = Skrypt 'sprawdz-prawa.ps1' '-Konfiguracja' (Nowa-Konfiguracja "${tag}_i" @{ Instancja = '.\NIEMA' }); Sprawdz 'brak instancji: nie kończy się dobrze' ($k -in 2, 3 -and $script:Wyjscie -match 'brak połączenia') $script:Wyjscie

  '-- uruchom-kopie: zadanie tego konta zamiast zadania SYSTEM'
  function Zad([string]$cmd) { Register-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "kopia $tag" -Action (New-ScheduledTaskAction -Execute cmd.exe -Argument "/c $cmd") -Settings (New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -AllowStartIfOnBatteries) -Force | Out-Null; $script:zadanie = $true }
  foreach ($n in 0, 1, 2, 3) { Zad "exit $n"; $k = Skrypt 'uruchom-kopie.ps1' '-Konfiguracja' $tag; Sprawdz "zadanie z kodem ${n}: kod $k" ($k -eq $n -and $script:Wyjscie -match "WYNIK: kod $n") $script:Wyjscie }
  Zad 'exit 77'; $k = Skrypt 'uruchom-kopie.ps1' '-Konfiguracja' $tag; Sprawdz "obcy kod: kod $k" ($k -eq 3) $script:Wyjscie
  Zad 'ping -n 7 127.0.0.1 >nul & exit 2'; Start-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "kopia $tag"; Start-Sleep 1
  $k = Skrypt 'uruchom-kopie.ps1' '-Konfiguracja' $tag; Sprawdz "kopia już trwa: czeka na jej wynik, kod $k" ($k -eq 2 -and $script:Wyjscie -match 'już trwa') $script:Wyjscie
  $k = Skrypt 'uruchom-kopie.ps1' '-Konfiguracja' "${tag}_nie_ma"; Sprawdz 'brak zadania: kod 3 i podpowiedź' ($k -eq 3 -and $script:Wyjscie -match 'Uruchamiajacy') $script:Wyjscie
  $k = Skrypt 'uruchom-kopie.ps1' '-Konfiguracja' '..\x'; Sprawdz 'nazwa ze ścieżką: odmowa' ($k -ne 0) $script:Wyjscie
  & "$Repo\uruchom-kopie.bat" $tag | Out-Null; Sprawdz "przez .bat: kod $LASTEXITCODE" ($LASTEXITCODE -eq 2)
}
finally {
  if ($zadanie) { Unregister-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "kopia $tag" -Confirm:$false }
  foreach ($n in $a, $b) { [void](Sql "IF DB_ID(@n) IS NOT NULL DROP DATABASE $(Format-Nazwa $n)" @{ n = $n }) }
}
Sprawdz 'inne bazy nietknięte' (-not (Compare-Object @('-') (@('-') + $cudze | Where-Object { $_ -eq '-' -or -not @(Sql 'SELECT 1 AS x FROM sys.databases WHERE name = @n AND state = 0' @{ n = $_ }).Count })))
Koniec
