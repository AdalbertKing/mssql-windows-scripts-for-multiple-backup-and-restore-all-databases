# Archiwum nieużywanych baz i import surowych plików mdf/ldf.
param([int[]]$Czesc = @(1, 2))
. (Join-Path $PSScriptRoot 'pomoc.ps1')
$tag = "arch_$(Get-Date -Format HHmmss)"; $f = "$T\kopie\$tag"; $a1 = "$T\archiwum\$tag"; $a2 = "$T\archiwum2\$tag"
$konf = Nowa-Konfiguracja $tag @{ Archiwum = $a1; ArchiwumDrugie = $a2 }
function Arch { $script:Wyjscie = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$Repo\archiwum.ps1" -Konfiguracja $konf @args 2>&1 | Out-String; $LASTEXITCODE }
function Rozpakuj($Wpis, [string]$Dokad) { Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory("$($Wpis.Folder)\kopia.zip", $Dokad) }
. (Join-Path $Repo 'wspolne-archiwum.ps1')
[void](Arch -Zaloz)
if ($Czesc -contains 1) {
Usun-Bazy
Nowa-Baza "Zmarła & O'Brien]"; Nowa-Baza 'zywa'
[void](Bieg $konf); Dopisz "Zmarła & O'Brien]"; [void](Bieg $konf)
$wzor = Odcisk "Zmarła & O'Brien]"

"-- baza działająca"
$kod = Arch -Dodaj 'zywa' -Firma 'Firma Testowa'
Sprawdz 'dodanie działającej: kod 0' ($kod -eq 0) $script:Wyjscie
Dopisz 'zywa'; $kod = Bieg $konf
Sprawdz 'archiwizacja nie zepsuła różnicowych' ($kod -eq 0 -and (@((Stan $f).Bazy | Where-Object Baza -eq 'zywa')[0]).Rodzaj -eq 'roznicowa') $script:Wyjscie

"-- baza, która zniknęła"
[void](Sql "DROP DATABASE $(Format-Nazwa "Zmarła & O'Brien]")")
$kod = Bieg $konf
$o = @((Stan $f).Ostrzezenia)[0]
Sprawdz 'bieg podaje polecenie' ($kod -eq 1 -and $o -match "-DodajKomplet '(.+)'$") $o
$kod = Arch -DodajKomplet ($Matches[1].Replace("''", "'"))
Sprawdz 'polecenie działa: kod 0' ($kod -eq 0) $script:Wyjscie
Sprawdz 'następny bieg już nie ostrzega' ((Bieg $konf) -eq 0) $script:Wyjscie
$w = @(Get-WpisyArchiwum $a1 | Where-Object Baza -ne 'zywa')[0]
Sprawdz 'wpis ma pełną i różnicową' ($w.Kopie.Count -eq 2)
$x = "$T\proba\$tag"; Rozpakuj $w $x
$s = [IO.File]::ReadAllText("$($w.Folder)\restore.sql").Replace("@zrodlo nvarchar(260) = N''", "@zrodlo nvarchar(260) = N'$x'").Replace('@folder nvarchar(260) = NULL', "@folder nvarchar(260) = N'$T\proba'")
[IO.File]::WriteAllText("$T\arch.sql", $s, [Text.Encoding]::Unicode)
Sprawdz 'restore.sql z archiwum odtwarza te same dane' ((Uruchom-Sql "$T\arch.sql") -eq 0 -and (Odcisk "Zmarła & O'Brien]") -eq $wzor) $script:Wyjscie
Sprawdz 'restore.sql bez wpisanego folderu odmawia' ((Uruchom-Sql "$($w.Folder)\restore.sql") -ne 0 -and $script:Wyjscie -match 'Wpisz folder')

"-- kontrola i próba"
Sprawdz '-Proba: kod 0' ((Arch -Proba 'zywa') -eq 0) $script:Wyjscie
Sprawdz '-Okresowo: kod 0' ((Arch -Okresowo) -eq 0) $script:Wyjscie
Sprawdz 'wszystkie wpisy mają datę próby' (@(Get-WpisyArchiwum $a1 | Where-Object { -not $_.Proba }).Count -eq 0)
Sprawdz 'po próbach nie zostały bazy ani pliki' (@(Sql "SELECT 1 AS x FROM sys.databases WHERE name LIKE N'archiwum%'").Count -eq 0 -and @(Get-ChildItem "$T\proba" -Filter 'archiwum_*').Count -eq 0)
Sprawdz 'spis w obu miejscach' ((Get-FileHash "$a1\spis.csv").Hash -eq (Get-FileHash "$a2\spis.csv").Hash -and @(Import-Csv "$a1\spis.csv" -Delimiter ';').Count -eq 2)
$z2 = (Get-FolderDrugi (Read-Konfiguracja $konf) $w.Folder) + '\kopia.zip'
$b = [IO.File]::ReadAllBytes($z2); $b[[int]($b.Length / 2)] = $b[[int]($b.Length / 2)] -bxor 1; [IO.File]::WriteAllBytes($z2, $b)
Sprawdz 'jeden zmieniony bit w drugim miejscu wykryty: kod 2' ((Arch -Sprawdz) -eq 2 -and $script:Wyjscie -match 'archiwum2') $script:Wyjscie

}
if ($Czesc -contains 2) {
"-- import mdf/ldf"
Usun-Bazy
$zr = "$T\proba\zrodlo_$tag"; [void][IO.Directory]::CreateDirectory($zr)
$odc = @{}
foreach ($n in 'dobra','bezlogu','psuta','bzdura','zywa2') {
  Nowa-Baza $n; $odc[$n] = Odcisk $n
  $p = @(Sql "SELECT physical_name AS p, type FROM sys.master_files WHERE database_id = DB_ID(@n) ORDER BY type" @{ n = $n })
  if ($n -eq 'psuta') {
    $str = (@(Sql "SELECT TOP 1 allocated_page_page_id AS s FROM sys.dm_db_database_page_allocations(DB_ID(N'psuta'), OBJECT_ID(N'psuta.dbo.t'), NULL, NULL, 'DETAILED') WHERE page_type = 1")[0]).s
    [void](Sql "ALTER DATABASE [psuta] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DBCC WRITEPAGE (N'psuta', 1, $str, 4000, 4, 0xDEADBEEF, 1) WITH NO_INFOMSGS; ALTER DATABASE [psuta] SET MULTI_USER")
  }
  # Po sp_detach_db pliki dostaje konto, które odłączyło bazę
  [void](Sql "ALTER DATABASE [$n] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; EXEC sys.sp_detach_db @dbname = N'$n'")
  foreach ($q in $p) { [IO.File]::Move($q.p, $(if ($q.type -eq 0) { "$zr\$n.mdf" } else { "$zr\${n}_log.ldf" })) }
}
[IO.File]::Delete("$zr\bezlogu_log.ldf"); [IO.File]::WriteAllText("$zr\bzdura.mdf", 'to nie jest baza')
$przed = (Get-ChildItem $zr | Get-FileHash | ForEach-Object Hash) -join ','
$out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& '$Repo\import-mdf.ps1' -Konfiguracja '$konf' -Zrodlo '$zr' -Raport '$T\raport.csv' -Pomin 'zywa2' -Firma 'Import'; exit `$LASTEXITCODE" 2>&1 | Out-String
$kod = $LASTEXITCODE
$r = @{}; if (Test-Path "$T\raport.csv") { Import-Csv "$T\raport.csv" -Delimiter ';' | ForEach-Object { $r[$_.baza] = $_.wynik; if ($_.wynik -eq "BLAD") { "   $($_.baza): $($_.komunikat)" } } }
Sprawdz 'import: dobra i bez logu zaliczone' ($r['dobra'] -eq 'ZALICZONA' -and $r['bezlogu'] -eq 'ZALICZONA') $out
Sprawdz 'import: uszkodzona i bzdura odrzucone, żywa pominięta, kod 2' ($kod -eq 2 -and $r['psuta'] -eq 'BLAD' -and $r['bzdura'] -eq 'BLAD' -and $r['zywa2'] -eq 'POMINIETA') $out
Sprawdz 'pliki źródłowe nietknięte' ($przed -eq ((Get-ChildItem $zr | Get-FileHash | ForEach-Object Hash) -join ','))
$w = @(Get-WpisyArchiwum $a1 | Where-Object Baza -eq 'dobra')
if ($w.Count) {
  $x = "$T\proba\${tag}_i"; Rozpakuj $w[0] $x
  $s = [IO.File]::ReadAllText("$($w[0].Folder)\restore.sql").Replace("@zrodlo nvarchar(260) = N''", "@zrodlo nvarchar(260) = N'$x'").Replace('@folder nvarchar(260) = NULL', "@folder nvarchar(260) = N'$T\proba'")
  [IO.File]::WriteAllText("$T\arch.sql", $s, [Text.Encoding]::Unicode)
  Sprawdz 'import: dane po odtworzeniu z archiwum takie same' ((Uruchom-Sql "$T\arch.sql") -eq 0 -and (Odcisk 'dobra') -eq $odc['dobra']) $script:Wyjscie
}
Usun-Bazy
}
Koniec
