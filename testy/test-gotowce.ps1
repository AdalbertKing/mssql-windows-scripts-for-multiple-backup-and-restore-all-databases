# ODTWORZ.bat i ODTWORZ-WSZYSTKO.bat: przywracanie z przeniesionego folderu, bez zainstalowanego pakietu.
# Rusza tylko bazy, które sam założył; pozostałe są w Pomin. Samo kliknięcie .bat sprawdza test-system.ps1 (potrzebne prawa administratora).
. (Join-Path $PSScriptRoot 'pomoc.ps1')
$tag = "gt_$(Get-Date -Format HHmmss)"; $f = "$T\kopie\$tag"; $P = "$T\nowy_$tag"; $stare = "$T\ndf_$tag"
$A = "$tag O'Brien & 100% `$(x)"; $B = "$tag na]wias[ żółć"; $C = "$tag trzecia"
$inne = @(Sql 'SELECT name FROM sys.databases WHERE database_id > 4' | ForEach-Object { [string]$_.name })
$przed = @(Sql 'SELECT name, state, create_date FROM sys.databases WHERE database_id > 4 ORDER BY name' | ForEach-Object { "$($_.name)|$($_.state)|$($_.create_date)" }) -join "`n"
$dom = ([string](@(Sql "SELECT CONVERT(nvarchar(260), SERVERPROPERTY('InstanceDefaultDataPath')) AS d")[0]).d).TrimEnd('\')
function Usun([string]$n) { if (@(Sql 'SELECT 1 AS x FROM sys.databases WHERE name = @n' @{ n = $n }).Count) { [void](Sql "DROP DATABASE $(Format-Nazwa $n)") } }
function Moje { foreach ($n in $A, $B, $C) { Usun $n; Usun (Get-NazwaProby $n) } }
# Uruchamia program leżący obok kopii, dokładnie ten, który wywołuje .bat
function Klik([string]$Folder, [string]$Wybor, [string]$Bazy = '', [string]$Potw = '') {
  $a = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', "$Folder\odtworz.ps1", '-BezPytan', '-Instancja', $Inst, '-Wybor', $Wybor, '-FolderDziennika', "$T\dziennik\$tag")
  if ($Bazy) { $a += '-Bazy', $Bazy }; if ($Potw) { $a += '-Potwierdzenie', $Potw }
  $script:Wyjscie = & powershell.exe @a 2>&1 | Out-String; $LASTEXITCODE
}
function Nr([string]$n) { if ($script:Wyjscie -match "(?m)^\s+(\d+)\..*\S\s+$([regex]::Escape($n))\s*(STARSZA.*)?$") { $Matches[1] } else { "brak numeru $n" } }

try {
  foreach ($n in $A, $B) { Nowa-Baza $n }
  [void][IO.Directory]::CreateDirectory($stare)
  [void](Sql "CREATE DATABASE $(Format-Nazwa $C) ON (NAME = N'dane', FILENAME = N'$stare\c.mdf') LOG ON (NAME = N'log', FILENAME = N'$stare\c.ldf')")
  [void](Sql "ALTER DATABASE $(Format-Nazwa $C) SET RECOVERY SIMPLE; EXEC $(Format-Nazwa $C).sys.sp_executesql N'CREATE TABLE dbo.t (id int IDENTITY PRIMARY KEY, x nvarchar(200) NOT NULL, w uniqueidentifier NOT NULL DEFAULT NEWID())'"); Dopisz $C 100
  $konf = Nowa-Konfiguracja $tag @{ Pomin = $inne; Komplety = 1; HistoriaDni = 0; Archiwum = "$T\archiwum\$tag" }
  [void](& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\archiwum.ps1" -Konfiguracja $konf -Zaloz)
  $k1 = Bieg $konf; foreach ($n in $A, $B, $C) { Dopisz $n }; $k2 = Bieg $konf
  $wzor = @{}; foreach ($n in $A, $B, $C) { $wzor[$n] = Odcisk $n }
  $ki = "$f\KOPIETEST"; $ka = (Komplety $f $A)[-1].Folder
  Sprawdz "pełna i różnicowa: kod $k1, $k2, w komplecie pliki do kliknięcia" ($k1 -eq 0 -and $k2 -eq 0 -and -not @('ODTWORZ.bat','odtworz.ps1','CZYTAJ-TO.txt' | Where-Object { -not [IO.File]::Exists("$ka\$_") }).Count) $script:Wyjscie
  Sprawdz 'w folderze głównym pliki do kliknięcia' (-not @('ODTWORZ-WSZYSTKO.bat','odtworz.ps1','CZYTAJ-TO.txt' | Where-Object { -not [IO.File]::Exists("$ki\$_") }).Count)
  $c = [IO.File]::ReadAllText("$ki\CZYTAJ-TO.txt"); $c1 = [IO.File]::ReadAllText("$ka\CZYTAJ-TO.txt")
  Sprawdz 'CZYTAJ-TO podaje folder kopii, foldery baz i bazy' ($c.Contains($ki) -and $c.Contains($stare) -and $c.Contains("$T\dane") -and $c.Contains($A) -and $c.Contains($B) -and $c1.Contains($ka) -and $c1.Contains("$T\dane")) $c

  # Nowe miejsce: dawny folder kopii znika, pakiet nie jest potrzebny
  [IO.Directory]::Move($f, $P); $ki = "$P\KOPIETEST"; $ka = $ka.Replace($f, $P)
  $k = Klik $ki '2'
  Sprawdz "próba wszystkich z przeniesionego folderu: kod $k, dane zgodne" ($k -eq 0 -and -not @($A, $B, $C | Where-Object { (Odcisk (Get-NazwaProby $_)) -ne $wzor[$_] }).Count) $script:Wyjscie
  $k = Klik $ki '1'
  Sprawdz "wybór 1 przy istniejących bazach nic nie robi: kod $k" ($k -eq 3 -and $script:Wyjscie -match 'Nic nie zrobiono') $script:Wyjscie

  # Awaria: A znika, C traci folder, B działa dalej i ma nowsze dane
  foreach ($n in $A, $B, $C) { Usun (Get-NazwaProby $n) }
  Usun $A; Usun $C; [IO.Directory]::Delete($stare, $true); Dopisz $B 5; $nowsze = Odcisk $B
  $k = Klik $ki '1'
  $gdzie = [string](@(Sql 'SELECT physical_name AS p FROM sys.master_files WHERE database_id = DB_ID(@n) AND file_id = 1' @{ n = $C })[0]).p
  Sprawdz "wybór 1: brakujące wracają, kod $k, dane zgodne" ($k -eq 0 -and (Odcisk $A) -eq $wzor[$A] -and (Odcisk $C) -eq $wzor[$C]) $script:Wyjscie
  Sprawdz 'działająca baza nietknięta' ((Odcisk $B) -eq $nowsze)
  Sprawdz 'brakujący folder baz: ekran go nazywa, baza trafia do domyślnego' ($script:Wyjscie -match ([regex]::Escape($stare) + '\s+\[BRAK\]') -and $gdzie.StartsWith("$dom\")) "$gdzie $($script:Wyjscie)"

  $k = Klik $ki '4' (Nr $B) 'nadpisz'
  Sprawdz "nadpisanie bez dokładnego potwierdzenia: kod $k, baza bez zmian" ($k -eq 3 -and $script:Wyjscie -match 'Bez potwierdzenia' -and (Odcisk $B) -eq $nowsze) $script:Wyjscie
  $k = Klik $ki '4' (Nr $B) 'NADPISZ 1'
  Sprawdz "nadpisanie po potwierdzeniu, tylko wybranej: kod $k" ($k -eq 0 -and (Odcisk $B) -eq $wzor[$B] -and $script:Wyjscie -match 'Przywrócone: 1 z 1') $script:Wyjscie

  # Baza, która nie działa: plik zepsuty, jak po zaszyfrowaniu
  $mdf = [string](@(Sql 'SELECT physical_name AS p FROM sys.master_files WHERE database_id = DB_ID(@n) AND file_id = 1' @{ n = $A })[0]).p
  [void](Sql "ALTER DATABASE $(Format-Nazwa $A) SET OFFLINE WITH ROLLBACK IMMEDIATE"); [IO.File]::WriteAllText($mdf, 'zaszyfrowane')
  try { [void](Sql "ALTER DATABASE $(Format-Nazwa $A) SET ONLINE") } catch { }
  $k = Klik $ki '3' '' 'NADPISZ 1'
  Sprawdz "wybór 3: tylko niedziałająca wraca, kod $k" ($k -eq 0 -and (Odcisk $A) -eq $wzor[$A] -and $script:Wyjscie -match 'NIE DZIAŁA') $script:Wyjscie

  # Na dawnym miejscu leży obcy plik: nie wolno go nadpisać
  $org = [string](@((Komplety $P $B)[-1].Kopie[0].Pliki | Where-Object { $_.Id -eq 1 })[0]).Fizyczna; Usun $B; [IO.File]::WriteAllText($org, 'cudzy plik')
  $k = Klik (Komplety $P $B)[-1].Folder '1'
  Sprawdz "ODTWORZ jednej bazy, plik na dawnym miejscu nietknięty: kod $k" ($k -eq 0 -and (Odcisk $B) -eq $wzor[$B] -and [IO.File]::ReadAllText($org) -eq 'cudzy plik') $script:Wyjscie
  [IO.File]::Delete($org)

  # Uszkodzona kopia jednej bazy nie zatrzymuje drugiej
  $bak = "$ka\pelna.bak"; $d = [IO.File]::ReadAllBytes($bak); $z = [byte[]]$d.Clone(); for ($i = 300000; $i -lt 900000; $i++) { $z[$i] = 7 }; [IO.File]::WriteAllBytes($bak, $z)
  Usun $A; Usun $C; $k = Klik $ki '1'
  Sprawdz "uszkodzona kopia: kod $k, ta baza na liście NIE, druga wróciła" ($k -eq 2 -and (Odcisk $C) -eq $wzor[$C] -and $script:Wyjscie -match 'Przywrócone: 1 z 2' -and $script:Wyjscie.Contains("NIE: $A")) $script:Wyjscie
  [IO.File]::WriteAllBytes($bak, $d); Usun $A
  $r = @([IO.Directory]::GetFiles($ka, 'roznicowa*.bak'))[0]; [IO.File]::Move($r, "$r.zaszyfrowany")
  $k = Klik $ka '1'
  Sprawdz "brak różnicowej: ostrzeżenie i sama pełna na ekranie, kod $k" ($k -eq 0 -and $script:Wyjscie -match 'UWAGA: brakuje' -and $script:Wyjscie -match '  pełna  ') $script:Wyjscie
  [IO.File]::Move("$r.zaszyfrowany", $r)

  # Archiwum: z dysku archiwalnego, bez bieżących kopii
  [IO.Directory]::Move($P, $f)
  $x = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Repo\archiwum.ps1" -Konfiguracja $konf -Dodaj $C 2>&1 | Out-String
  $wzor[$C] = Odcisk $C; $ar = "$T\archiwum\$tag"; Usun $C; $k = Klik $ar '1'
  Sprawdz "archiwum: kliknięcie na dysku archiwalnym przywraca, kod $k" ($k -eq 0 -and (Odcisk $C) -eq $wzor[$C] -and [IO.File]::Exists("$ar\ODTWORZ-WSZYSTKO.bat")) "$x $($script:Wyjscie)"
  Sprawdz 'po archiwum nie zostają rozpakowane pliki' (-not [IO.Directory]::GetDirectories($dom, 'odtworz_*').Count)

  # Retencja zna nowe pliki: po nowej pełnej stary komplet znika w całości
  $stary = (Komplety $f $B)[-1].Folder; $k = Bieg $konf
  Sprawdz "retencja usuwa stary komplet razem z plikami do kliknięcia (kod $k)" (-not [IO.Directory]::Exists($stary) -and [IO.File]::Exists("$((Komplety $f $B)[-1].Folder)\ODTWORZ.bat")) $script:Wyjscie
} finally { Moje }
Sprawdz 'pozostałe bazy na instancji bez zmian' ((@(Sql 'SELECT name, state, create_date FROM sys.databases WHERE database_id > 4 ORDER BY name' | ForEach-Object { "$($_.name)|$($_.state)|$($_.create_date)" }) -join "`n") -eq $przed)
Koniec
