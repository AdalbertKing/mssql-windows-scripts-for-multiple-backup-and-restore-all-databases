# Pełna, różnicowe, odtworzenie wygenerowanymi skryptami przez sqlcmd, porównanie danych, retencja.
. (Join-Path $PSScriptRoot 'pomoc.ps1')
$tag = "glowny_$(Get-Date -Format HHmmss)"; $f = "$T\kopie\$tag"
$konf = Nowa-Konfiguracja $tag
$bazy = 'Baza ze spacją','Zażółć gęślą jaźń','A & B',"O'Brien",'na]wias[','x:y*?|','100% $(x)','kropka.','zwykla', ('d' * 125)
Usun-Bazy
foreach ($b in $bazy) { Nowa-Baza $b }

$kod = Bieg $konf
Sprawdz 'bieg 1: kod 0' ($kod -eq 0) $script:Wyjscie
$s = Stan $f
Sprawdz 'bieg 1: same pełne' (@($s.Bazy | Where-Object { $_.Rodzaj -eq 'pelna' -and $_.Wynik -eq 'OK' }).Count -eq $bazy.Count)

foreach ($n in 2..4) {
  foreach ($b in $bazy) { Dopisz $b }
  if ($n -eq 3) {
    [void](Sql "ALTER DATABASE [zwykla] ADD FILE (NAME = N'dodatkowy', FILENAME = N'$T\dane\zwykla_$tag.ndf')")
    Nowa-Baza 'nowa w tygodniu'; $bazy += 'nowa w tygodniu'
  }
  $kod = Bieg $konf
  Sprawdz "bieg ${n}: kod 0" ($kod -eq 0) $script:Wyjscie
  $s = Stan $f
  $oczek = if ($n -eq 3) { 1 } else { 0 }
  Sprawdz "bieg ${n}: różnicowe, pełnych $oczek" (@($s.Bazy | Where-Object Rodzaj -eq 'pelna').Count -eq $oczek -and @($s.Bazy | Where-Object Wynik -ne 'OK').Count -eq 0)
}
$wzor = @{}; foreach ($b in $bazy) { $wzor[$b] = Odcisk $b }
foreach ($b in $bazy) { Dopisz $b 7 }   # zmiany po ostatniej kopii: nie mogą się pojawić po odtworzeniu
Sprawdz 'zmiana po kopii jest widoczna w odcisku' ((Odcisk 'zwykla') -ne $wzor['zwykla'])

foreach ($b in $bazy) {
  $k = (Komplety $f $b)[-1]
  $kod = Uruchom-Sql "$($k.Folder)\restore-proba.sql"
  $c = Get-NazwaProby $b
  Sprawdz "próba: $b" ($kod -eq 0 -and (Odcisk $c) -eq $wzor[$b]) $script:Wyjscie
  $x = try { [void](Sql "DBCC CHECKDB ($(Format-Tekst $c)) WITH NO_INFOMSGS"); '' } catch { Get-BladSql $_ }
  Sprawdz "CHECKDB: $b" ($x -eq '') $x
}
$kod = Bieg $konf
Sprawdz 'bazy _PROBA są pomijane z ostrzeżeniem, kod 1' ($kod -eq 1 -and $script:Wyjscie -match 'zwykla_PROBA: bez kopii' -and @((Stan $f).Bazy | Where-Object { $_.Baza -like '*_PROBA' -and $_.Wynik -eq 'POMINIETA' }).Count -eq $bazy.Count) $script:Wyjscie
foreach ($b in $bazy) { $wzor[$b] = Odcisk $b }
$dawna = (Komplety $f 'zwykla')[-1]

$przed = Odcisk 'zwykla'
$kod = Uruchom-Sql "$f\KOPIETEST\restoreall.sql"
Sprawdz 'restoreall.sql odmawia nadpisania' ($kod -ne 0 -and (Odcisk 'zwykla') -eq $przed -and $script:Wyjscie -match 'istnieje') $script:Wyjscie
foreach ($b in $bazy) { Dopisz $b 9 }
$kod = Uruchom-Sql "$f\KOPIETEST\restoreall.sql" -Nadpisz
Sprawdz 'restoreall.sql z @nadpisz = 1: kod 0' ($kod -eq 0) $script:Wyjscie
Sprawdz 'po restoreall.sql wszystkie bazy są otwarte, drugiego kroku nie ma' (@(Sql "SELECT 1 AS x FROM sys.databases WHERE state <> 0").Count -eq 0 -and -not (Test-Path "$f\KOPIETEST\setrecovery.sql"))
foreach ($b in $bazy) { Sprawdz "odtworzona w miejscu: $b" ((Odcisk $b) -eq $wzor[$b]) }
Sprawdz 'po odtworzeniu bazy są MULTI_USER' (@(Sql "SELECT 1 AS x FROM sys.databases WHERE database_id > 4 AND user_access <> 0").Count -eq 0)

# gensql: wcześniejszy stan, inna nazwa
$rz = @($dawna.Kopie | Where-Object Rodzaj -eq 'roznicowa' | Sort-Object Start)
$g = & "$Repo\gensql.ps1" -Konfiguracja $konf -Baza 'zwykla' -Data ((Get-Lokalnie $rz[0].Start).AddMilliseconds(5).ToString('yyyy-MM-dd HH:mm:ss.fff')) -JakoNazwa "inna 'nazwa']" -Folder "$T\proba" -Wyjscie "$T\gensql.sql" | Out-String
$kod = Uruchom-Sql "$T\gensql.sql"
Sprawdz 'gensql: starszy stan pod inną nazwą' ($kod -eq 0 -and (Odcisk "inna 'nazwa']") -match '^220:') "$g $($script:Wyjscie)"
$g = ''; try { [void](& "$Repo\gensql.ps1" -Konfiguracja $konf -Baza 'zwykla' -JakoNazwa 'inna' -Wyjscie "$T\gensql_odmowa.sql") } catch { $g = "$_" }
Sprawdz 'gensql: inna nazwa bez folderu: odmowa, brak pliku' ($g -match '-Folder' -and -not (Test-Path "$T\gensql_odmowa.sql")) $g
[void](Sql "DROP DATABASE [inna 'nazwa']]]")
foreach ($b in $bazy) { [void](Sql "DROP DATABASE $(Format-Nazwa (Get-NazwaProby $b))") }

# retencja (dwie bazy, żeby było szybciej)
foreach ($b in $bazy | Where-Object { $_ -notin "zwykla","O'Brien" }) { [void](Sql "DROP DATABASE $(Format-Nazwa $b)") }
$bazy = "zwykla","O'Brien"
$pierwszy = (Komplety $f 'zwykla')[0].Folder
foreach ($n in 1..3) {
  foreach ($b in $bazy) { Postarz $f $b 8; Dopisz $b 3 }
  $kod = Bieg $konf
  $k = Komplety $f 'zwykla'
  Sprawdz "retencja, pełna nr $($n + 1): kod $kod, kompletów $($k.Count)" ($kod -le 1 -and $k.Count -eq 2 -and (Get-Pelna $k[-1])) $script:Wyjscie
}
Sprawdz 'retencja usunęła cały pierwszy folder' (-not (Test-Path -LiteralPath $pierwszy))
$k = (Komplety $f 'zwykla')[0]
[void](Sql 'ALTER DATABASE [zwykla] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; ALTER DATABASE [zwykla] SET MULTI_USER')
Sprawdz 'starszy zachowany komplet nadal się odtwarza' ((Uruchom-Sql "$($k.Folder)\restore-proba.sql") -eq 0) $script:Wyjscie
[void](Sql 'DROP DATABASE [zwykla_PROBA]')
Koniec
