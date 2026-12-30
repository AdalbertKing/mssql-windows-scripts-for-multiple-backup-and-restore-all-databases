# Błędy znalezione w audycie 30.12.2026: każdy ma tu próbę, która na wersji sprzed poprawek kończyła się źle.
. (Join-Path $PSScriptRoot 'pomoc.ps1')
$tag = "audyt_$(Get-Date -Format HHmmss)"; $ja = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$obca = "$T\kopie\obca_audyt.bak"
function Konf([string]$n, $z = @{}) { $script:f = "$T\kopie\${tag}_$n"; $script:konf = Nowa-Konfiguracja "${tag}_$n" $z }
function Obca-Pelna([string]$b) { [void](Sql "BACKUP DATABASE $(Format-Nazwa $b) TO DISK = '$obca' WITH INIT, FORMAT") }
function Zepsuj([string]$plik) {
  $b = [IO.File]::ReadAllBytes($plik); $l = New-Object byte[] 65536; (New-Object Random 5).NextBytes($l)
  [Array]::Copy($l, 0, $b, [int]($b.Length / 2), 65536); [IO.File]::WriteAllBytes($plik, $b)
}
function Skrypt([string]$plik, [Parameter(ValueFromRemainingArguments)]$a) {
  $ErrorActionPreference = 'Continue'
  $script:Wyjscie = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$Repo\$plik" @a 2>&1 | Out-String; $LASTEXITCODE
}
Usun-Bazy

"-- odtwarzanie nie rusza plików odłączonej bazy"
Konf 'a'; Nowa-Baza 'a' 100; [void](Bieg $konf); Dopisz 'a' 50; $nowszy = Odcisk 'a'
$p = @(Sql "SELECT physical_name AS p FROM sys.master_files WHERE database_id = DB_ID('a') ORDER BY type" | ForEach-Object { [string]$_.p })
[void](Sql "ALTER DATABASE a SET SINGLE_USER WITH ROLLBACK IMMEDIATE; EXEC sp_detach_db 'a'")
$skr = "$((Komplety $f 'a')[-1].Folder)\restore.sql"
Sprawdz 'restore.sql z @nadpisz = 0: odmowa' ((Uruchom-Sql $skr) -ne 0) $script:Wyjscie
[void](Sql "IF DB_ID('a') IS NULL CREATE DATABASE a ON (FILENAME = '$($p[0])'), (FILENAME = '$($p[1])') FOR ATTACH")
Sprawdz 'odłączona baza ma nowsze dane' ((Odcisk 'a') -eq $nowszy)
[void](Sql "ALTER DATABASE a SET SINGLE_USER WITH ROLLBACK IMMEDIATE; EXEC sp_detach_db 'a'")
Sprawdz 'z @nadpisz = 1 odtwarza' ((Uruchom-Sql $skr -Nadpisz) -eq 0 -and (Odcisk 'a') -match '^100:') $script:Wyjscie
Usun-Bazy

"-- uszkodzony komplet.json"
Konf 'b'; Nowa-Baza 'b'; Nowa-Baza 'b2'; [void](Bieg $konf); Start-Sleep 1
$j = "$((Komplety $f 'b')[-1].Folder)\komplet.json"; [IO.File]::WriteAllBytes($j, (New-Object byte[] 500))
$k = Bieg $konf; $s = Stan $f
Sprawdz 'obie bazy mają kopię, kod 1, komplet zgłoszony' ($k -eq 1 -and @($s.Bazy | Where-Object Wynik -eq 'OK').Count -eq 2 -and "$($s.Ostrzezenia)" -match 'Nieczytelny') $script:Wyjscie
Sprawdz 'uszkodzony komplet zostaje do obejrzenia' (Test-Path $j)
[IO.File]::WriteAllText($j, '{"Stan":"gotowy","Baza":"b","Rodowod":"x","Zarchiwizowany":"","Kopie":[{"Plik":"..\\..\\obcy.bak","Rodzaj":"pelna","Rozmiar":1,"Start":"","Guid":""}]}')
Start-Sleep 1; $k = Bieg $konf
Sprawdz 'nazwa pliku wychodząca poza folder: komplet odrzucony' ($k -eq 1 -and $script:Wyjscie -match 'Nieczytelny') $script:Wyjscie

"-- historia przy obcej pełnej co noc"
foreach ($i in 1..10) { Obca-Pelna 'b2'; $k = Bieg $konf; Postarz $f 'b2' 1 }
$q = @(Komplety $f 'b2'); $dni = ([DateTime]::UtcNow - (Get-Lokalnie (Get-Pelna $q[0]).Start).ToUniversalTime()).TotalDays
Sprawdz "zostaje co najmniej 7 dni, ale nie wszystko: $($q.Count) kompletów, $([Math]::Round($dni, 1)) dnia" ($dni -ge 7 -and $q.Count -le 9)
Usun-Bazy

"-- cofnięty zegar"
Konf 'd'; Nowa-Baza 'd' 100; [void](Bieg $konf); Postarz $f 'd' -30; Dopisz 'd' 70; Start-Sleep 1
$k = Bieg $konf; Start-Sleep 1; Dopisz 'd' 5; $k2 = Bieg $konf; $wz = Odcisk 'd'; Usun-Bazy
Sprawdz 'restoreall.sql bierze ostatnią kopię, nie tę z datą z przyszłości' ((Uruchom-Sql "$f\KOPIETEST\restoreall.sql") -eq 0 -and (Uruchom-Sql "$f\KOPIETEST\setrecovery.sql") -eq 0 -and (Odcisk 'd') -eq $wz) "kody $k $k2 $script:Wyjscie"
Usun-Bazy

"-- pliki kopii znikają albo się psują"
Konf 'e'; Nowa-Baza 'e'; foreach ($i in 1..3) { [void](Bieg $konf); Start-Sleep 1 }
$q = (Komplety $f 'e')[-1]; $r = @($q.Kopie | Where-Object Rodzaj -eq 'roznicowa')[0]; [IO.File]::Delete("$($q.Folder)\$($r.Plik)")
$k = Bieg $konf; Sprawdz 'brak różnicowej zgłoszony, kod 1' ($k -eq 1 -and $script:Wyjscie -match [regex]::Escape($r.Plik)) $script:Wyjscie
$q = (Komplety $f 'e')[-1]; Zepsuj "$($q.Folder)\pelna.bak"; $q.Sprawdzono = [DateTime]::UtcNow.AddDays(-1).ToString('o'); Save-Komplet $q; Start-Sleep 1
$k = Bieg $konf; $x = @((Stan $f).Bazy)[0]
Sprawdz 'uszkodzona pełna wykryta następnego dnia, od razu nowa pełna' ($k -eq 1 -and $x.Rodzaj -eq 'pelna' -and $x.Wynik -eq 'OK') $script:Wyjscie
Sprawdz 'nowy komplet się odtwarza' ((Uruchom-Sql "$(@(Komplety $f 'e' | Where-Object Dobry)[-1].Folder)\restore-proba.sql") -eq 0) $script:Wyjscie
Start-Sleep 1; [void](Bieg $konf); Sprawdz 'zły komplet zgłaszany dalej, kopia różnicowa do nowego' ($script:Wyjscie -match 'komplet bez dobrej pełnej' -and @((Stan $f).Bazy | Where-Object Baza -eq 'e')[0].Rodzaj -eq 'roznicowa') $script:Wyjscie
Usun-Bazy

"-- kod wyjścia i STAN.json"
$dz = "$T\dziennik\${tag}_zakaz"; [void][IO.Directory]::CreateDirectory($dz); & icacls.exe $dz /deny "${ja}:(OI)(CI)(WD,AD)" | Out-Null
Konf 'j' @{ Dziennik = $dz }; Nowa-Baza 'j'; $k = Bieg $konf
Sprawdz 'bez prawa do dziennika: kopia jest, kod 1' ($k -eq 1 -and @((Stan $f).Bazy)[0].Wynik -eq 'OK' -and $script:Wyjscie -match 'Dziennik nie jest zapisywany') $script:Wyjscie
& icacls.exe $dz /remove:d $ja | Out-Null
$k = Skrypt 'backupall.ps1' '-Konfiguracja' "$T\ustawienia\nie-ma.psd1"; Sprawdz 'brak konfiguracji: kod 3' ($k -eq 3) "kod $k"
$pr = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$Repo\backupall.ps1`" -Konfiguracja `"$konf`""
$t0 = Get-Date; $zlapany = $false
while (-not $pr.HasExited -and ((Get-Date) - $t0).TotalSeconds -lt 30) { try { if ((Stan $f).WToku) { Stop-Process -Id $pr.Id -Force; $zlapany = $true; break } } catch { }; Start-Sleep -Milliseconds 20 }
Start-Sleep 1; $s = Stan $f
Sprawdz 'zabity bieg: STAN.json ma kod 3 i WToku' ($zlapany -and $s.Kod -eq 3 -and $s.WToku) "złapany: $zlapany"
[void](Bieg $konf); Sprawdz 'następny bieg zamyka stan' (-not (Stan $f).WToku)
Usun-Bazy

"-- archiwum: znacznik tylko dla tego, co naprawdę tam jest"
Konf 'k'; Nowa-Baza 'k'; Nowa-Baza "K$([char]0x2019)s; x"; [void](Bieg $konf); $q = (Komplety $f 'k')[-1]; $q.Zarchiwizowany = [DateTime]::UtcNow.ToString('o'); Save-Komplet $q
Start-Sleep 1; Dopisz 'k' 500; [void](Bieg $konf); $wz = Odcisk 'k'; Usun-Bazy; $k = Bieg $konf
Sprawdz 'nowsza różnicowa po archiwizacji: baza znowu zgłoszona' ($k -eq 1 -and $script:Wyjscie -match 'k: nie ma jej już na serwerze\. Kopie zostają') $script:Wyjscie
$l = @((Stan $f).Ostrzezenia | Where-Object { $_ -match '^K.s; x' })[0]; $a = $l.Substring($l.IndexOf('-DodajKomplet'))
$e = $null; $drzewo = [Management.Automation.Language.Parser]::ParseInput("x $a", [ref]$null, [ref]$e)
Sprawdz 'podpowiadane polecenie przy apostrofie typograficznym to jedno polecenie' (@($drzewo.EndBlock.Statements).Count -eq 1 -and -not $e.Count) $a
Sprawdz 'restoreall-brakujace.sql odtwarza baz, których nie ma' ((Uruchom-Sql "$f\KOPIETEST\restoreall-brakujace.sql") -eq 0 -and (Odcisk 'k') -eq $wz) $script:Wyjscie
[void](Bieg $konf); Sprawdz 'gdy bazy wróciły, skrypt braków znika' (-not (Test-Path "$f\KOPIETEST\restoreall-brakujace.sql"))
Usun-Bazy; Nowa-Baza 'firma_PROBA'; $k = Bieg $konf
Sprawdz 'baza _PROBA bez bazy głównej: ostrzeżenie' ($k -eq 1 -and $script:Wyjscie -match 'firma_PROBA: bez kopii') $script:Wyjscie
Usun-Bazy

"-- archiwum: brakujący i uszkodzony wpis"
Konf 'm' @{ Archiwum = "$T\archiwum\$tag" }; Nowa-Baza 'm1'; Nowa-Baza 'm2'; [void](Skrypt 'archiwum.ps1' '-Konfiguracja' $konf '-Zaloz')
foreach ($b in 'm1','m2') { [void](Skrypt 'archiwum.ps1' '-Konfiguracja' $konf '-Dodaj' $b) }
$k0 = Skrypt 'archiwum.ps1' '-Konfiguracja' $konf '-Sprawdz'
$d = [IO.Directory]::GetDirectories("$T\archiwum\$tag\m1")[0]; [IO.Directory]::Move($d, "$T\archiwum\${tag}_zabrany")
$k1 = Skrypt 'archiwum.ps1' '-Konfiguracja' $konf '-Sprawdz'; $k2 = Skrypt 'archiwum.ps1' '-Konfiguracja' $konf '-Okresowo'
Sprawdz "zniknięty wpis zgłaszany za każdym razem: kody $k0 $k1 $k2" ($k0 -eq 0 -and $k1 -eq 2 -and $k2 -eq 2) $script:Wyjscie
[IO.Directory]::Move("$T\archiwum\${tag}_zabrany", $d); $k3 = Skrypt 'archiwum.ps1' '-Konfiguracja' $konf '-Sprawdz'
$j = "$d\kopia.json"; [IO.File]::WriteAllText($j, [IO.File]::ReadAllText($j).Replace('1_pelna.bak', '..\\\\..\\\\x.bak')); $k4 = Skrypt 'archiwum.ps1' '-Konfiguracja' $konf '-Sprawdz'
Sprawdz "wpis wrócił: kod $k3; podmieniona nazwa pliku: kod $k4" ($k3 -eq 0 -and $k4 -eq 2 -and $script:Wyjscie -match 'Nieczytelny kopia.json') $script:Wyjscie
Usun-Bazy

"-- import bazy z trzecim plikiem w oryginalnym miejscu"
$zr = "$T\ndf_$tag"; [void][IO.Directory]::CreateDirectory("$zr\import"); & icacls.exe $zr /grant 'NT SERVICE\MSSQL$KOPIETEST:(OI)(CI)F' "${ja}:(OI)(CI)F" | Out-Null
[void](Sql "CREATE DATABASE n ON (NAME = d, FILENAME = '$zr\n.mdf'), (NAME = d2, FILENAME = '$zr\n2.ndf') LOG ON (NAME = l, FILENAME = '$zr\n_log.ldf')")
[void](Sql "ALTER DATABASE n SET SINGLE_USER WITH ROLLBACK IMMEDIATE; EXEC sp_detach_db 'n'"); $h = (Get-FileHash "$zr\n2.ndf").Hash
foreach ($x in 'n.mdf','n_log.ldf') { [IO.File]::Copy("$zr\$x", "$zr\import\$x") }
$k = Skrypt 'import-mdf.ps1' '-Konfiguracja' $konf '-Zrodlo' "$zr\import" '-Raport' "$zr\r.csv"
Sprawdz 'odmowa, oryginalny plik nietknięty' ($k -eq 2 -and (Test-Path "$zr\n2.ndf") -and (Get-FileHash "$zr\n2.ndf").Hash -eq $h) $script:Wyjscie

"-- gensql: data tylko w jednym zapisie"
Konf 'g'; Nowa-Baza 'g'; [void](Bieg $konf)
$k = Skrypt 'gensql.ps1' '-Konfiguracja' $konf '-Baza' 'g' '-Data' '05.01.2027' '-Wyjscie' "$T\g_$tag.sql"
Sprawdz '05.01.2027: odmowa' ($k -ne 0 -and -not (Test-Path "$T\g_$tag.sql")) $script:Wyjscie
$k = Skrypt 'gensql.ps1' '-Konfiguracja' $konf '-Baza' 'g' '-Data' (Get-Date -Format 'yyyy-MM-dd') '-Wyjscie' "$T\g_$tag.sql"
Sprawdz 'rok-miesiąc-dzień: działa' ($k -eq 0 -and (Test-Path "$T\g_$tag.sql")) $script:Wyjscie
Usun-Bazy
Koniec
