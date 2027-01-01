#requires -Version 5.1
#requires -RunAsAdministrator
# Prawdziwa instalacja (instaluj.ps1 + uprawnienia.sql) na instancji testowej i biegi z Harmonogramu jako SYSTEM.
# Na końcu usuwa własne bazy i zadania. Wynik: D:\sqltest\system.txt. Kod: 0 wszystko dobrze, 1 zła próba, 3 test przerwany albo nieposprzątany.
param([Parameter(Mandatory)][string]$Uzytkownik)   # sysadmin instancji testowej, np. KOMPUTER\nazwa
$ErrorActionPreference = 'Stop'
function Zewn([scriptblock]$b) { $ErrorActionPreference = 'Continue'; & $b | Out-String }   # stderr programu to nie wyjątek
Start-Transcript 'D:\sqltest\system.txt' -Force | Out-Null
$script:Dobre = 0; $script:Zle = 0; $koniec = 3
$nazwa = 'KOPIETEST'; $cel = "$env:ProgramFiles\mssql-kopie"; $ustF = "$env:ProgramData\mssql-kopie"
$czysto = @(Get-ChildItem "$ustF\*.psd1" -ErrorAction SilentlyContinue | Where-Object Name -ne "$nazwa.psd1").Count -eq 0
try {
  if (-not $czysto) { throw "W $ustF są inne konfiguracje; to nie jest komputer testowy" }
  . (Join-Path $PSScriptRoot 'pomoc.ps1')
  $tag = "system_$(Get-Date -Format HHmmss)"; $f = "$T\kopie\$tag"
  Usun-Bazy
  Nowa-Baza 'przed nadaniem'
  $u = "NT AUTHORITY\SYSTEM"; $u = (New-Object Security.Principal.SecurityIdentifier 'S-1-5-18').Translate([Security.Principal.NTAccount]).Value
  # Cofnij prawa po poprzednim teście
  if (@(Sql 'SELECT 1 AS x FROM sys.server_principals WHERE name = @u' @{ u = $u }).Count) { [void](Sql "REVOKE CREATE ANY DATABASE FROM $(Format-Nazwa $u)") }
  foreach ($b in 'model','master','msdb') { [void](Sql "EXEC $b.sys.sp_executesql N'IF USER_ID(@u) IS NOT NULL EXEC(''DROP USER [''+@u+'']'')', N'@u sysname', @u" @{ u = $u }) }
  [void](Sql 'DROP DATABASE [przed nadaniem]'); Nowa-Baza 'przed nadaniem'
  "Rola sysadmin konta ${u}: " + (@(Sql 'SELECT IS_SRVROLEMEMBER(N''sysadmin'', @u) AS r' @{ u = $u })[0]).r
  $p = Nowa-Konfiguracja $tag @{ BazySystemowe = $true; Archiwum = "$T\archiwum\$tag"; ArchiwumDrugie = "$T\archiwum2\$tag"; Dziennik = "$ustF\dziennik" }
  if (Test-Path "$ustF\$nazwa.psd1") { Remove-Item "$ustF\$nazwa.psd1" }   # ślad poprzedniego testu
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\instaluj.ps1" -Konfiguracja $nazwa 2>&1 }
  Sprawdz 'instalacja bez pliku ustawień mówi, co zrobić' ($LASTEXITCODE -ne 0 -and $w -match 'Najpierw') $w
  Copy-Item $p "$ustF\$nazwa.psd1"
  # Zwykły proces użytkownika, bez podniesienia: uruchamia zadanie SYSTEM dopiero po nadaniu prawa
  function Zwykly([string]$polecenie) {
    $wy = "$T\zwykly_$tag.txt"; Remove-Item $wy, "$wy.kod" -ErrorAction SilentlyContinue
    $bat = "$T\zwykly_$tag.cmd"; [IO.File]::WriteAllText($bat, "@echo off`r`nwhoami /groups > `"$wy`"`r`n$polecenie >> `"$wy`" 2>&1`r`necho %ERRORLEVEL% > `"$wy.kod`"`r`n", [Text.Encoding]::ASCII)
    Register-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName 'zwykly' -Action (New-ScheduledTaskAction -Execute cmd.exe -Argument "/c `"$bat`"") -Principal (New-ScheduledTaskPrincipal -UserId $Uzytkownik -LogonType Interactive -RunLevel Limited) -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries) -Force | Out-Null
    Start-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName 'zwykly'; $do = (Get-Date).AddSeconds(120)
    while (-not (Test-Path "$wy.kod") -and (Get-Date) -lt $do) { Start-Sleep -Milliseconds 500 }
    Start-Sleep -Milliseconds 300
    $script:Wyjscie = Get-Content $wy -Raw; if (Test-Path "$wy.kod") { [int](Get-Content "$wy.kod" -Raw) } else { -1 }
  }
  # Odczyt i zapis jak z programu. Polecenie type przegląda też folder, więc pokazałoby odmowę mimo dostępu do samego pliku
  function Zwykly-Czyta([string]$p) { Zwykly "powershell.exe -NoProfile -Command [IO.File]::ReadAllText('$p')" }
  function Zwykly-Pisze([string]$p) { Zwykly "powershell.exe -NoProfile -Command [IO.File]::AppendAllText('$p','x')" }
  # Folder prób otwarty dla wszystkich: domyślnie odmowa, z Zabezpiecz prawa zawężone
  $szeroki = "$T\proba\szeroki_$tag"; [void][IO.Directory]::CreateDirectory($szeroki); & icacls.exe $szeroki /grant '*S-1-5-32-545:(OI)(CI)M' | Out-Null
  [IO.File]::WriteAllText("$szeroki\jest.txt", 'x'); $ps = "$ustF\$nazwa.psd1"
  $tresc = [IO.File]::ReadAllText($ps); if (-not $tresc.Contains("$T\proba")) { throw 'brak FolderProby w ustawieniach testu' }
  function Folder-Prob([string]$d) { [IO.File]::WriteAllText($ps, $tresc.Replace("$T\proba", $d), (New-Object Text.UTF8Encoding $true)) }
  $bezZadania = { -not (Get-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "kopia $nazwa" -ErrorAction SilentlyContinue) }

  # Folder zamknięty, ale plik w środku ma prawo nadane osobno: zwykły użytkownik otwiera go po pełnej ścieżce
  $ukryty = "$T\proba\ukryty_$tag"; $plik = "$ukryty\pod\jest.txt"; [void][IO.Directory]::CreateDirectory("$ukryty\pod"); [IO.File]::WriteAllText($plik, 'tajne')
  & icacls.exe $ukryty /setowner '*S-1-5-32-544' /T | Out-Null; & icacls.exe $ukryty /inheritance:r /grant '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' | Out-Null; & icacls.exe $plik /grant '*S-1-5-32-545:(M)' | Out-Null
  $k1 = Zwykly "dir `"$ukryty\pod`""; $k2 = Zwykly-Czyta $plik
  Sprawdz "punkt wyjścia: folder zamknięty (kod $k1), plik w środku otwarty (kod $k2)" ($k1 -ne 0 -and $k2 -eq 0) $script:Wyjscie
  Folder-Prob $ukryty
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\instaluj.ps1" -Konfiguracja $nazwa 2>&1 }
  Sprawdz 'prawo ukryte w środku folderu: odmowa, bez zadania' ($LASTEXITCODE -ne 0 -and $w -match 'PrawaFolderow' -and (& $bezZadania)) $w
  $obcy = "$T\proba\obcy_$tag"; [void][IO.Directory]::CreateDirectory($obcy); [IO.File]::WriteAllText("$obcy\cudzy.txt", 'x'); $h = (Get-Acl "$obcy\cudzy.txt").Sddl
  & cmd.exe /c mklink /J "$ukryty\pod\lacze" $obcy | Out-Null
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\instaluj.ps1" -Konfiguracja $nazwa -PrawaFolderow Zabezpiecz 2>&1 }
  Sprawdz 'dowiązanie w środku: odmowa, cudzy folder bez zmian' ($LASTEXITCODE -ne 0 -and $w -match 'dowiązaniem' -and (Get-Acl "$obcy\cudzy.txt").Sddl -eq $h -and (& $bezZadania)) $w
  & cmd.exe /c rmdir "$ukryty\pod\lacze"
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "function icacls.exe { `$global:LASTEXITCODE = 5 }; & '$Repo\instaluj.ps1' -Konfiguracja $nazwa -PrawaFolderow Zabezpiecz" 2>&1 }
  Sprawdz 'błąd icacls: instalacja przerwana, bez zadania' ($LASTEXITCODE -ne 0 -and $w -match 'icacls: 5' -and (& $bezZadania)) $w
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\instaluj.ps1" -Konfiguracja $nazwa -PrawaFolderow Zabezpiecz -BezZadania 2>&1 }; $kod = $LASTEXITCODE
  $k1 = Zwykly-Czyta $plik; $k2 = Zwykly-Pisze $plik
  Sprawdz "Zabezpiecz: pliku w środku zwykły użytkownik nie przeczyta (kod $k1) i nie zmieni (kod $k2)" ($kod -eq 0 -and $k1 -gt 0 -and $k2 -gt 0 -and [IO.File]::ReadAllText($plik) -eq 'tajne') "$w $($script:Wyjscie)"

  # Obcy właściciel bez żadnego prawa. LOCAL SERVICE: prawdziwe konto bez praw administratora, bez zakładania nowego.
  # Rodzaj podany z góry: w zamkniętym folderze to konto nie odróżni pliku od podfolderu
  function Obcy-Wlasciciel([string]$p) {
    $typ = if ([IO.Directory]::Exists($p)) { 'DirectoryInfo' } else { 'FileInfo' }
    $ps1 = "try { `$i = [IO.$typ]'$p'; `$a = `$i.GetAccessControl('Access'); `$a.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier 'S-1-5-19'), 'FullControl', 'Allow'))); `$i.SetAccessControl(`$a); exit 0 } catch { exit 5 }"
    # Nowe zadanie za każdym razem, inaczej widać by wynik poprzedniego
    Get-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName 'obcy' -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false
    Register-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName 'obcy' -Action (New-ScheduledTaskAction -Execute powershell.exe -Argument "-NoProfile -EncodedCommand $([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($ps1)))") -Principal (New-ScheduledTaskPrincipal -UserId 'S-1-5-19' -LogonType ServiceAccount) -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries) -Force | Out-Null
    Start-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName 'obcy'; $do = (Get-Date).AddSeconds(60)
    do { Start-Sleep -Milliseconds 500; $x = (Get-ScheduledTaskInfo -TaskPath '\mssql-kopie\' -TaskName 'obcy').LastTaskResult } while ((Get-Date) -lt $do -and $x -notin 0, 5)
    $x
  }
  function Usun-Zadanie { Get-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "*$nazwa" -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false }
  $sidW = { param($p) $a = if ([IO.Directory]::Exists($p)) { [IO.Directory]::GetAccessControl($p, 'Owner') } else { [IO.File]::GetAccessControl($p, 'Owner') }; $a.GetOwner([Security.Principal.SecurityIdentifier]).Value }
  # Wzory leżą osobno i zostają: zmiana praw przez obcego odcina też administratorów
  $wl = "$T\proba\wlasciciel_$tag"; $wz = "$T\proba\wzor_$tag"
  foreach ($d in $wl, $wz) {
    [void][IO.Directory]::CreateDirectory("$d\kat"); [IO.File]::WriteAllText("$d\plik.txt", 'tajne')
    & icacls.exe $d /setowner '*S-1-5-32-544' /T | Out-Null; & icacls.exe $d /inheritance:r /grant '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' | Out-Null
  }
  $k1 = Obcy-Wlasciciel "$wz\plik.txt"; foreach ($x in 'plik.txt', 'kat') { & icacls.exe "$wz\$x" /setowner '*S-1-5-19' | Out-Null }
  $k2 = Obcy-Wlasciciel "$wz\plik.txt"; $k3 = Obcy-Wlasciciel "$wz\kat"
  Sprawdz "punkt wyjścia: obcy nie zmieni praw pliku (kod $k1), a jako właściciel zmieni prawa pliku (kod $k2) i podfolderu (kod $k3)" ($k1 -eq 5 -and $k2 -eq 0 -and $k3 -eq 0)
  Folder-Prob $wl; Usun-Zadanie
  foreach ($x in 'plik.txt', 'kat') {
    & icacls.exe "$wl\$x" /setowner '*S-1-5-19' | Out-Null
    $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\instaluj.ps1" -Konfiguracja $nazwa 2>&1 }
    Sprawdz "obcy właściciel ($x): odmowa, bez zadania" ($LASTEXITCODE -ne 0 -and $w -match 'PrawaFolderow' -and (& $bezZadania)) $w
    & icacls.exe "$wl\$x" /setowner '*S-1-5-32-544' | Out-Null; Usun-Zadanie
  }
  foreach ($x in 'plik.txt', 'kat') { & icacls.exe "$wl\$x" /setowner '*S-1-5-19' | Out-Null }
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\instaluj.ps1" -Konfiguracja $nazwa -PrawaFolderow Zabezpiecz -BezZadania 2>&1 }; $kod = $LASTEXITCODE
  $k1 = Obcy-Wlasciciel "$wl\plik.txt"; $k2 = Obcy-Wlasciciel "$wl\kat"
  Sprawdz "Zabezpiecz: dawny właściciel nie zmieni praw pliku (kod $k1) ani podfolderu (kod $k2)" ($kod -eq 0 -and $k1 -eq 5 -and $k2 -eq 5 -and (& $sidW "$wl\plik.txt") -eq 'S-1-5-32-544' -and (& $sidW "$wl\kat") -eq 'S-1-5-32-544') $w

  Folder-Prob $szeroki
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\instaluj.ps1" -Konfiguracja $nazwa 2>&1 }
  Sprawdz 'folder dostępny dla wszystkich: odmowa, bez zadania' ($LASTEXITCODE -ne 0 -and $w -match 'PrawaFolderow' -and (& $bezZadania)) $w
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\instaluj.ps1" -Konfiguracja $nazwa -Godzina 10:00 -CoIleGodzin 2 -PrzezGodzin 10 -PrawaFolderow Zabezpiecz 2>&1 }
  Sprawdz 'instalacja' ($LASTEXITCODE -eq 0) $w
  $sid = { param($x) (Get-Acl $x).Access | ForEach-Object { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } }
  Sprawdz 'Zabezpiecz: zwykli użytkownicy bez dostępu, także do plików w środku' (@(& $sid $szeroki; & $sid "$szeroki\jest.txt") -notcontains 'S-1-5-32-545' -and @(& $sid $szeroki) -notcontains 'S-1-5-11')
  $g = (Get-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "kopia $nazwa").Triggers[0]
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\instaluj.ps1" -Konfiguracja $nazwa 2>&1 }; $kod = $LASTEXITCODE
  $h = (Get-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "kopia $nazwa").Triggers[0]
  Sprawdz 'ponowna instalacja bez godzin nie zmienia harmonogramu' ($kod -eq 0 -and $h.StartBoundary -eq $g.StartBoundary -and $h.Repetition.Interval -eq 'PT2H') "$w $($h.StartBoundary) $($h.Repetition.Interval)"

  function Zadanie([string]$n) {
    $przed = (Get-ScheduledTaskInfo -TaskPath '\mssql-kopie\' -TaskName $n).LastRunTime
    Start-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName $n
    $do = (Get-Date).AddSeconds(90)
    do { Start-Sleep -Milliseconds 500; $s = (Get-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName $n).State } while ((Get-Date) -lt $do -and ($s -eq 'Running' -or (Get-ScheduledTaskInfo -TaskPath '\mssql-kopie\' -TaskName $n).LastRunTime -eq $przed))
    (Get-ScheduledTaskInfo -TaskPath '\mssql-kopie\' -TaskName $n).LastTaskResult
  }
  $k = Zadanie "kopia $nazwa"
  $s = if (Test-Path "$f\KOPIETEST\STAN.json") { Stan $f }
  Sprawdz "bez praw w SQL: kod $k" ($k -in 2, 3)
  if ($s) { "   komunikat: $((@($s.Bazy | Where-Object Baza -eq 'przed nadaniem')[0]).Komunikat)" }

  $kod = Uruchom-Sql "$cel\uprawnienia.sql"
  Sprawdz 'uprawnienia.sql' ($kod -eq 0) $script:Wyjscie
  $kod = Uruchom-Sql "$cel\uprawnienia.sql"
  Sprawdz 'uprawnienia.sql drugi raz' ($kod -eq 0) $script:Wyjscie
  Nowa-Baza 'po nadaniu'
  $k = Zadanie "kopia $nazwa"; $s = Stan $f
  Sprawdz "SYSTEM bez sysadmin: kod $k, z master, msdb i nową bazą" ($k -eq 0 -and @($s.Bazy | Where-Object Wynik -eq 'OK').Count -eq 4) ($s | ConvertTo-Json -Depth 5)
  foreach ($b in 'przed nadaniem','po nadaniu') { Dopisz $b }
  $wzor = Odcisk 'po nadaniu'
  $k = Zadanie "kopia $nazwa"; $s = Stan $f
  Sprawdz 'master i msdb: kopia bez skryptu, który by je zepsuł' (@(Get-ChildItem "$f\KOPIETEST\master", "$f\KOPIETEST\msdb" -Recurse -Filter *.sql).Count -eq 0 -and @(Get-ChildItem "$f\KOPIETEST\master" -Recurse -Filter pelna.bak).Count -ge 1)
  Sprawdz "SYSTEM: różnicowe, kod $k" ($k -eq 0 -and @($s.Bazy | Where-Object Rodzaj -eq 'roznicowa').Count -eq 2) ($s | ConvertTo-Json -Depth 5)
  Sprawdz 'odtworzenie kopii zrobionej przez SYSTEM' ((Uruchom-Sql "$((Komplety $f 'po nadaniu')[-1].Folder)\restore-proba.sql") -eq 0 -and (Odcisk 'po nadaniu_PROBA') -eq $wzor) $script:Wyjscie
  [void](Sql 'DROP DATABASE [po nadaniu_PROBA]')   # zostawiona próba daje ostrzeżenie i kod 1 (sprawdza to test-glowny)

  # Kliknięcie: prawdziwe pliki .bat, odpowiedzi jak z klawiatury. Folder przeniesiony, bez prawa odczytu dla usługi SQL
  function Klik([string]$bat, [string]$odp) {
    $s = New-Object Diagnostics.ProcessStartInfo $bat; $s.UseShellExecute = $false; $s.RedirectStandardInput = $true; $s.RedirectStandardOutput = $true
    $s.StandardOutputEncoding = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
    $p = [Diagnostics.Process]::Start($s); $p.StandardInput.Write($odp); $p.StandardInput.Close(); $script:Wyjscie = $p.StandardOutput.ReadToEnd(); $p.WaitForExit(); $p.ExitCode
  }
  $nowy = "$T\nowy_$tag"; [void][IO.Directory]::CreateDirectory($nowy); & icacls.exe $nowy /inheritance:r /grant '*S-1-5-32-544:(OI)(CI)F' | Out-Null
  Copy-Item "$f\KOPIETEST\*" $nowy -Recurse
  $wzor = Odcisk 'po nadaniu'; $w2 = Odcisk 'przed nadaniem'; [void](Sql 'DROP DATABASE [po nadaniu]')
  $k = Klik "$nowy\ODTWORZ-WSZYSTKO.bat" "`r`n1`r`n`r`n"
  Sprawdz "kliknięcie ODTWORZ-WSZYSTKO.bat, wybór 1: kod $k, brakująca baza wróciła, druga bez zmian" ($k -eq 0 -and (Odcisk 'po nadaniu') -eq $wzor -and (Odcisk 'przed nadaniem') -eq $w2 -and $script:Wyjscie -match 'jej prawo odczytu') $script:Wyjscie
  $k = Klik "$nowy\$((Komplety $f 'po nadaniu')[-1].Folder.Substring("$f\KOPIETEST\".Length))\ODTWORZ.bat" "2`r`n`r`n"
  Sprawdz "kliknięcie ODTWORZ.bat, wybór 2: kod $k, próba obok" ($k -eq 0 -and (Odcisk 'po nadaniu_PROBA') -eq $wzor) $script:Wyjscie
  [void](Sql 'DROP DATABASE [po nadaniu_PROBA]')
  $k = Klik "$nowy\ODTWORZ-WSZYSTKO.bat" "`r`n0`r`n`r`n"
  Sprawdz "kliknięcie i rezygnacja: .bat oddaje kod programu, kod $k" ($k -eq 3) $script:Wyjscie
  [void](Uruchom-Sql "$cel\uprawnienia.sql")   # baza wróciła z kopii, więc prawo SYSTEM nadaje się jak po każdym odtworzeniu

  $ur = "`"$cel\uruchom-kopie.bat`" $nazwa"
  $k = Zwykly "call $ur"
  Sprawdz 'próba biegnie bez praw administratora' ($script:Wyjscie -match 'S-1-16-8192' -and $script:Wyjscie -notmatch 'S-1-16-12288') $script:Wyjscie
  Sprawdz "przed nadaniem: zwykły użytkownik nie uruchomi, kod $k" ($k -eq 3) $script:Wyjscie
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\instaluj.ps1" -Konfiguracja $nazwa -Uruchamiajacy $Uzytkownik 2>&1 }
  Sprawdz 'instalacja z -Uruchamiajacy' ($LASTEXITCODE -eq 0 -and $w -match 'Zadanie może uruchamiać') $w
  $przed = (Stan $f).Start; $k = Zwykly "call $ur"
  Sprawdz "po nadaniu: zwykły użytkownik uruchamia, kopię robi SYSTEM, kod $k" ($k -eq 0 -and (Stan $f).Start -ne $przed) $script:Wyjscie; $script:Wyjscie -split "`r?`n" | Select-Object -Last 8
  Sprawdz 'pokazuje szczegóły własnego biegu' ($script:Wyjscie -match "Konfiguracja: $nazwa") $script:Wyjscie
  $k = Zwykly "schtasks /change /tn `"\mssql-kopie\kopia $nazwa`" /tr calc.exe < nul"
  Sprawdz "treści zadania nie zmieni, kod $k" ($k -gt 0 -and (Get-ScheduledTask -TaskPath '\mssql-kopie\' -TaskName "kopia $nazwa").Actions[0].Execute -match 'cmd\.exe$') $script:Wyjscie
  $k = Zwykly-Czyta "$f\KOPIETEST\STAN.json"; Sprawdz "folderu kopii nie przeczyta, kod $k" ($k -gt 0) $script:Wyjscie
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\instaluj.ps1" -Konfiguracja $nazwa 2>&1 }; $k = Zwykly "call $ur"
  Sprawdz "ponowna instalacja bez parametru zachowuje prawo, kod $k" ($k -eq 0) $script:Wyjscie
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& '$Repo\instaluj.ps1' -Konfiguracja $nazwa -Uruchamiajacy ''" 2>&1 }; $k = Zwykly "call $ur"
  Sprawdz "-Uruchamiajacy '' odbiera prawo, kod $k" ($k -eq 3) "$w $($script:Wyjscie)"
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$cel\sprawdz-prawa.ps1" -Konfiguracja $nazwa 2>&1 }
  Sprawdz 'sprawdz-prawa po instalacji: kod 0' ($LASTEXITCODE -eq 0) $w

  # Baza odtworzona z pliku, w którym SYSTEM nie miał użytkownika
  Nowa-Baza 'tymczasowa'; [void](Sql "EXEC [tymczasowa].sys.sp_executesql @s" @{ s = "DROP USER $(Format-Nazwa $u)" })
  [void](Sql "BACKUP DATABASE [tymczasowa] TO DISK = N'$T\kopie\tym_$tag.bak' WITH INIT, COPY_ONLY")
  [void](Sql "DROP DATABASE [tymczasowa]; RESTORE DATABASE [tymczasowa] FROM DISK = N'$T\kopie\tym_$tag.bak'")
  $k = Zadanie "kopia $nazwa"; $s = Stan $f; $m = (@($s.Bazy | Where-Object Baza -eq 'tymczasowa')[0]).Komunikat
  Sprawdz "odtworzona baza bez prawa: kod $k i podpowiedź" ($k -eq 2 -and $m -match 'uprawnienia\.sql') $m
  "   komunikat: $m"
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$cel\sprawdz-prawa.ps1" -Konfiguracja $nazwa 2>&1 }
  Sprawdz 'sprawdz-prawa wskazuje tę bazę: kod 2' ($LASTEXITCODE -eq 2 -and $w -match 'BRAK  tymczasowa') $w
  [void](Uruchom-Sql "$cel\uprawnienia.sql")
  $k = Zadanie "kopia $nazwa"
  Sprawdz "po ponownym uprawnienia.sql: kod $k" ($k -eq 0)

  # Archiwum jako SYSTEM: próba wymaga odtworzenia i usunięcia własnej bazy
  $w = Zewn { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$cel\archiwum.ps1" -Konfiguracja $nazwa -Dodaj 'po nadaniu' 2>&1 }
  Sprawdz 'archiwum: dodanie' ($LASTEXITCODE -eq 0) $w
  $k = Zadanie "archiwum $nazwa"
  . (Join-Path $Repo 'wspolne-archiwum.ps1')
  Sprawdz "archiwum z Harmonogramu jako SYSTEM: kod $k, próba zapisana" ($k -eq 0 -and (@(Get-WpisyArchiwum "$T\archiwum\$tag")[0]).Proba)
  Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'mssql-kopie' } -MaxEvents 20 | Select-Object Id, LevelDisplayName, @{ n = 'Tekst'; e = { ($_.Message -split "`r?`n")[0] } } | Format-Table -AutoSize -Wrap
  Sprawdz 'Dziennik zdarzeń: są wpisy biegu i archiwum' (@(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'mssql-kopie' } | Where-Object Id -ge 200).Count -ge 1)

  $a = (Get-Acl $ustF).Access | ForEach-Object { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } | Sort-Object -Unique
  Sprawdz 'folder ustawień: tylko administratorzy i SYSTEM' (("$a") -eq 'S-1-5-18 S-1-5-32-544') "$a"
  Usun-Bazy
  $koniec = [int]($script:Zle -gt 0)
} catch { "PRZERWANE: $_ $($_.InvocationInfo.PositionMessage)" }
finally {
  if ($czysto) {
    try { Get-ScheduledTask -TaskPath '\mssql-kopie\' -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false } catch { "PRZERWANE: zadania nie usunięte: $_"; $koniec = 3 }
    "Zostają do obejrzenia: $cel, $ustF (usuwa je człowiek)"
  }
  # Dopiero po sprzątaniu: przerwany test nie może wyglądać na zaliczony
  "WYNIK: $(if ($koniec -eq 3) { 'PRZERWANY, ' })dobre $script:Dobre, zle $script:Zle, kod $koniec"
  Stop-Transcript | Out-Null
}
exit $koniec
