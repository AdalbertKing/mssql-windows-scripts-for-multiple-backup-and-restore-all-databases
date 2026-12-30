# Sytuacje błędne: obca pełna, brak miejsca, uszkodzenia, dwa biegi naraz, przerwany bieg, znikające bazy.
param([int[]]$Czesc = @(1, 2))   # część 2 da się uruchomić osobno
. (Join-Path $PSScriptRoot 'pomoc.ps1')
$tag = "bledy_$(Get-Date -Format HHmmss)"; $f = "$T\kopie\$tag"
$konf = Nowa-Konfiguracja $tag
Usun-Bazy
foreach ($b in 'obca','zdrowa','zepsuta','stara','odczyt','poza') { Nowa-Baza $b }
[void](Sql 'ALTER DATABASE [odczyt] SET READ_ONLY')
$kod = Bieg $konf
Sprawdz 'pierwszy bieg: kod 0' ($kod -eq 0) $script:Wyjscie

if ($Czesc -contains 1) {
"-- obca pełna kopia między biegami"
[void](Sql "BACKUP DATABASE [obca] TO DISK = N'$T\kopie\obca_$tag.bak' WITH INIT")
$kod = Bieg $konf; $s = Stan $f
Sprawdz 'obca pełna: kod 1 i ostrzeżenie' ($kod -eq 1 -and "$($s.Ostrzezenia)" -match 'obca: punkt odniesienia') $script:Wyjscie
Sprawdz 'obca pełna: nowa nasza pełna' ((@($s.Bazy | Where-Object Baza -eq 'obca')[0]).Rodzaj -eq 'pelna' -and @(Komplety $f 'obca').Count -eq 2)
Sprawdz 'pozostałe: różnicowa' ((@($s.Bazy | Where-Object Baza -eq 'zdrowa')[0]).Rodzaj -eq 'roznicowa')
Sprawdz 'baza tylko do odczytu: pełna bez ostrzeżenia' ((@($s.Bazy | Where-Object Baza -eq 'odczyt')[0]).Rodzaj -eq 'pelna' -and "$($s.Ostrzezenia)" -notmatch 'odczyt')
$kod = Bieg $konf
Sprawdz 'następny bieg znów czysty' ($kod -eq 0 -and (@((Stan $f).Bazy | Where-Object Baza -eq 'obca')[0]).Rodzaj -eq 'roznicowa') $script:Wyjscie
[void](Sql "BACKUP DATABASE [obca] TO DISK = N'$T\kopie\obca_$tag.bak' WITH INIT, COPY_ONLY")
Sprawdz 'obca pełna COPY_ONLY nie przeszkadza' ((Bieg $konf) -eq 0) $script:Wyjscie

"-- obca pełna w trakcie biegu (po sprawdzeniu punktu odniesienia)"
$g = (Get-Pelna (Komplety $f 'obca')[-1]).Guid
[void](Sql "BACKUP DATABASE [obca] TO DISK = N'$T\kopie\obca_$tag.bak' WITH INIT")
$o = New-Kopia $pol 'obca' "$f\proba.bak" 'roznicowa' $g
Sprawdz 'różnicowa z cudzą podstawą odrzucona i skasowana' ($o.ZlaPodstawa -and -not (Test-Path "$f\proba.bak*"))
[void](Bieg $konf)

"-- dwa biegi naraz"
$przed = (Get-Item "$f\KOPIETEST\STAN.json").LastWriteTimeUtc
$bl = Open-Blokada "$f\KOPIETEST"
$kod = Bieg $konf
$bl.Dispose()
Sprawdz 'drugi bieg: kod 3, STAN.json nietknięty' ($kod -eq 3 -and $przed -eq (Get-Item "$f\KOPIETEST\STAN.json").LastWriteTimeUtc) $script:Wyjscie

"-- przerwany bieg"
$d = "$f\KOPIETEST\zdrowa\2020-01-01_000000"; [void][IO.Directory]::CreateDirectory($d)
Write-Json "$d\komplet.json" ([pscustomobject]@{ Stan = 'w toku'; Baza = 'zdrowa'; Rodowod = ''; Zarchiwizowany = ''; Kopie = @() })
[IO.File]::WriteAllText("$d\pelna.bak.tmp", 'x')
$ost = (Komplety $f 'zdrowa' | Where-Object Dobry)[-1].Folder
[IO.File]::WriteAllText("$ost\roznicowa_2020-01-01_000000.bak.tmp", 'x')
$kod = Bieg $konf
Sprawdz 'resztki posprzątane, bieg dobry' ($kod -eq 0 -and -not (Test-Path $d) -and -not (Test-Path "$ost\*.tmp")) $script:Wyjscie

"-- obcy plik w kasowanym komplecie"
Postarz $f 'zdrowa' 8; [IO.File]::WriteAllText("$ost\moje notatki.txt", 'x')
[void](Bieg $konf); Postarz $f 'zdrowa' 8; [void](Bieg $konf)
Sprawdz 'obcy plik zostaje, kopie znikają' ((Test-Path "$ost\moje notatki.txt") -and -not (Test-Path "$ost\pelna.bak"))

"-- uszkodzony plik kopii"
$k = (Komplety $f 'zdrowa')[-1]; $plik = "$($k.Folder)\pelna.bak"
$b = [IO.File]::ReadAllBytes($plik); $m = [int]($b.Length / 2)
# Losowe bajty: odwrócenie wszystkich bitów potrafi się znieść w sumie kontrolnej SQL
$los = New-Object byte[] 4096; (New-Object Random).NextBytes($los); [Array]::Copy($los, 0, $b, $m, 4096)
[IO.File]::WriteAllBytes($plik, $b)
$kod = Uruchom-Sql "$($k.Folder)\restore-proba.sql"
Sprawdz 'odtworzenie uszkodzonej kopii kończy się błędem' ($kod -ne 0 -and $script:Wyjscie -match 'NIEODTWORZONE') $script:Wyjscie
if (@(Sql "SELECT 1 AS x FROM sys.databases WHERE name = N'zdrowa_PROBA'").Count) { [void](Sql 'DROP DATABASE [zdrowa_PROBA]') }
[IO.File]::WriteAllBytes($plik, $b[0..1000])
$kod = Bieg $konf
Sprawdz 'plik o złym rozmiarze: ostrzeżenie i nowa pełna' ($kod -eq 1 -and "$((Stan $f).Ostrzezenia)" -match 'komplet bez dobrej') $script:Wyjscie

"-- uszkodzona strona w bazie"
$mdf = (@(Sql "SELECT physical_name AS p FROM sys.master_files WHERE database_id = DB_ID(N'zepsuta') AND type = 0")[0]).p
$str = (@(Sql "SELECT TOP 1 allocated_page_page_id AS s FROM sys.dm_db_database_page_allocations(DB_ID(N'zepsuta'), OBJECT_ID(N'zepsuta.dbo.t'), NULL, NULL, 'DETAILED') WHERE page_type = 1")[0]).s
Dopisz 'zepsuta' 5
$dobrych = @(Komplety $f 'zepsuta' | Where-Object Dobry).Count
Postarz $f 'zepsuta' 8
[void](Sql 'ALTER DATABASE [zepsuta] SET OFFLINE WITH ROLLBACK IMMEDIATE')
$kod = Bieg $konf
Sprawdz 'baza OFFLINE: ostrzeżenie, kopie zostają' ($kod -eq 1 -and @(Komplety $f 'zepsuta' | Where-Object Dobry).Count -eq $dobrych)
# Plik należy do usługi SQL, więc psuje go sam SQL Server (DBCC WRITEPAGE, tylko test)
[void](Sql "ALTER DATABASE [zepsuta] SET ONLINE; ALTER DATABASE [zepsuta] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DBCC WRITEPAGE (N'zepsuta', 1, $str, 4000, 4, 0xDEADBEEF, 1) WITH NO_INFOMSGS; ALTER DATABASE [zepsuta] SET MULTI_USER")
$kod = Bieg $konf; $s = Stan $f
Sprawdz 'uszkodzona baza: kod 2, stare komplety zostają' ($kod -eq 2 -and (@($s.Bazy | Where-Object Baza -eq 'zepsuta')[0]).Wynik -eq 'BLAD' -and @(Komplety $f 'zepsuta' | Where-Object Dobry).Count -eq $dobrych) $script:Wyjscie
Sprawdz 'błąd jednej bazy nie zatrzymał reszty' (@($s.Bazy | Where-Object { $_.Wynik -eq 'OK' }).Count -eq 5)
Sprawdz 'restoreall.sql nadal zawiera ostatnią dobrą kopię uszkodzonej bazy' ([IO.File]::ReadAllText("$f\KOPIETEST\restoreall.sql") -match 'RESTORE DATABASE \[zepsuta\]')
[void](Sql 'DROP DATABASE [zepsuta]')

} else { [void](Sql "DROP DATABASE [zepsuta]") }
if ($Czesc -contains 2) {
"-- baza znika; inna baza pod tą samą nazwą"
$wzor = Odcisk 'stara'; $stary = (Komplety $f 'stara')[-1].Folder
[void](Sql 'DROP DATABASE [stara]; DROP DATABASE [poza]')
Nowa-Baza 'stara' 11
foreach ($n in 1..3) { $kod = Bieg $konf; Postarz $f 'stara' 8 }
$o = "$((Stan $f).Ostrzezenia)"
Sprawdz 'zniknięta baza zgłoszona do archiwum, kopie zostają' ($o -match 'poza: nie ma jej już' -and @(Komplety $f 'poza').Count -ge 1) $o
Sprawdz 'inna baza o tej nazwie: stare kopie nietknięte przez retencję' ($o -match 'stara: inna baza o tej samej nazwie' -and (Test-Path "$stary\pelna.bak")) $o
[void](Uruchom-Sql "$stary\restore-proba.sql")
Sprawdz 'dawna baza odtwarza się z zachowanej kopii' ((Odcisk 'stara_PROBA') -eq $wzor) $script:Wyjscie
[void](Sql 'DROP DATABASE [stara_PROBA]')

"-- brak miejsca"
Usun-Bazy
Nowa-Baza 'mala'; Nowa-Baza 'duza'
$g2 = "maly_$(Get-Date -Format HHmmss)"; $fm = "$T\maly\$g2"
$km = Nowa-Konfiguracja $g2 @{ FolderKopii = $fm }
$kod = Bieg $km
Sprawdz 'mały wolumin: pierwsze pełne' ($kod -eq 0) $script:Wyjscie
[void](Sql "EXEC [duza].sys.sp_executesql N'CREATE TABLE dbo.d (x char(8000) NOT NULL); INSERT dbo.d SELECT TOP (10000) ''x'' FROM sys.all_objects a CROSS JOIN sys.all_objects b'")
Postarz $fm 'duza' 8
$kod = Bieg $km; $s = Stan $fm
Sprawdz 'kontrola z góry: kod 2, stary komplet zostaje' ($kod -eq 2 -and "$($s.Bazy.Komunikat)" -match 'Za mało miejsca' -and @(Komplety $fm 'duza' | Where-Object Dobry).Count -eq 1) $script:Wyjscie
Sprawdz 'mała baza mimo to skopiowana' ((@($s.Bazy | Where-Object Baza -eq 'mala')[0]).Wynik -eq 'OK')
# Różnicowa: szacunek z poprzedniej różnicowej jest za mały, więc miejsce kończy się w trakcie zapisu
Postarz $fm 'duza' -8
$kod = Bieg $km; $s = Stan $fm
Sprawdz 'miejsce kończy się w trakcie: kod 2, bez resztek' ($kod -eq 2 -and @(Get-ChildItem $fm -Recurse -Filter *.tmp).Count -eq 0 -and @(Komplety $fm 'duza' | Where-Object Dobry).Count -eq 1) $script:Wyjscie
"   komunikat: $((@($s.Bazy | Where-Object Baza -eq 'duza')[0]).Komunikat)"
[IO.Directory]::Delete($fm, $true)   # inaczej kolejne biegi zapełniają mały wolumin
Usun-Bazy
}
Koniec
