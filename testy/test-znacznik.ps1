# Zgoda na ręczne usunięcie kompletu: tylko z bieżącej kontroli archiwum we wszystkich skonfigurowanych miejscach.
# Zakłada i usuwa tylko własne bazy, innych nie rusza. Kompletów nie kasuje.
param([string[]]$Czesc = @('zgoda', 'granice'))
. (Join-Path $PSScriptRoot 'pomoc.ps1')
. (Join-Path $Repo 'wspolne-archiwum.ps1')
$tag = "zn_$(Get-Date -Format HHmmss)"; $cudze = @(Sql 'SELECT name FROM sys.databases WHERE database_id > 4' | ForEach-Object { [string]$_.name })
$zgoda = '[Mm]ożna (teraz )?usunąć ręcznie'; $moje = New-Object Collections.Generic.List[string]; $lit = ''
function Arch { $ErrorActionPreference = 'Continue'; $script:Wyjscie = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$Repo\archiwum.ps1" -Konfiguracja $konf @args 2>&1 | Out-String -Width 4000; $LASTEXITCODE }
# Zakłada bazę, robi pełną i $Roznic różnicowych, usuwa bazę. Zostawia $f, $konf, $a1, $a2, $folder kompletu i $wzor danych
function Znikajaca([string]$n, [bool]$Drugie, [int]$Roznic = 1) {
  $script:n = "${tag}_$n"; $script:f = "$T\kopie\$script:n"; $script:a1 = "$T\archiwum\$script:n"; $script:a2 = "$T\archiwum2\$script:n"
  $script:konf = Nowa-Konfiguracja $script:n @{ Pomin = $cudze; Archiwum = $a1; ArchiwumDrugie = $(if ($Drugie) { $a2 } else { '' }) }
  if ((Arch -Zaloz) -ne 0) { throw $script:Wyjscie }
  $moje.Add($script:n); Nowa-Baza $script:n; [void](Bieg $konf)
  for ($i = 0; $i -lt $Roznic; $i++) { Dopisz $script:n; Start-Sleep 1; [void](Bieg $konf) }
  $script:wzor = Odcisk $script:n
  [void](Sql "DROP DATABASE $(Format-Nazwa $script:n)")
  $script:folder = (Komplety $f $script:n)[-1].Folder
}
function Noc([string]$Opis, [int]$Ma = 0) {
  $k = Bieg $konf
  Sprawdz "noc, ${Opis}: kod $k, bez zgody, z poleceniem kontroli" ($k -eq $Ma -and $script:Wyjscie -notmatch $zgoda -and $script:Wyjscie -match '-SprawdzKomplet') $script:Wyjscie
}
function Odmowa([string]$Opis, [string]$Powod = '.') {
  $k = Arch -SprawdzKomplet $folder
  Sprawdz "-SprawdzKomplet, ${Opis}: kod $k, odmowa" ($k -eq 2 -and $script:Wyjscie -notmatch $zgoda -and $script:Wyjscie -match $Powod) $script:Wyjscie
}
function Wolno([string]$Opis) {
  $k = Arch -SprawdzKomplet $folder
  Sprawdz "-SprawdzKomplet, ${Opis}: kod $k, zgoda" ($k -eq 0 -and $script:Wyjscie -match $zgoda -and $script:Wyjscie.Contains($folder)) $script:Wyjscie
}
function Kontrola([string]$Tryb, [string]$Opis, [int]$Ma) {
  $k = if ($Tryb -eq 'Sprawdz') { Arch -Sprawdz } else { Arch -Uzupelnij }
  Sprawdz "-${Tryb}, ${Opis}: kod $k" ($k -eq $Ma -and $script:Wyjscie -notmatch $zgoda) $script:Wyjscie
}
function Bit([string]$p) { $b = [IO.File]::ReadAllBytes($p); $i = [int]($b.Length / 2); $b[$i] = $b[$i] -bxor 1; [IO.File]::WriteAllBytes($p, $b) }   # drugie wywołanie cofa
try {
  if ($Czesc -contains 'zgoda') {
  '-- drugie miejsce odłączone'
  Znikajaca 'dwa' $true 2
  [IO.Directory]::Move($a2, "${a2}_odlaczone")
  $k = Arch -DodajKomplet $folder
  Sprawdz "-DodajKomplet, zapis w głównym: kod $k, bez zgody" ($k -eq 1 -and $script:Wyjscie -match 'Zarchiwizowana' -and $script:Wyjscie -notmatch $zgoda) $script:Wyjscie
  Noc 'drugie miejsce odłączone'
  Odmowa 'drugie miejsce odłączone' 'niedostępne'
  [IO.Directory]::Move("${a2}_odlaczone", $a2)
  Odmowa 'dysk wrócił, jeszcze pusty' 'brak'
  Kontrola 'Uzupelnij' 'dopisuje' 0
  $blok = Open-Blokada "$f\KOPIETEST"; try { Odmowa 'w czasie nocnego biegu' 'jeszcze trwa' } finally { $blok.Dispose() }
  Wolno 'oba miejsca dobre'
  Sprawdz 'zgoda wymienia punkt, który przepadnie' ($script:Wyjscie -match 'przepadną wcześniejsze punkty odtworzenia.*: \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\. ') $script:Wyjscie
  Noc 'po udanej kontroli'

  '-- realne odtworzenie z drugiego miejsca'
  $w = @(Get-WpisyArchiwum $a2)[0]; Sprawdz 'wpis: pełna i różnicowa' ($w.Kopie.Count -eq 2)
  $x = "$T\proba\$n"; [IO.Compression.ZipFile]::ExtractToDirectory("$($w.Folder)\kopia.zip", $x)
  $s = [IO.File]::ReadAllText("$($w.Folder)\restore.sql").Replace("@zrodlo nvarchar(260) = N''", "@zrodlo nvarchar(260) = N'$x'").Replace('@folder nvarchar(260) = NULL', "@folder nvarchar(260) = N'$T\proba'")
  [IO.File]::WriteAllText("$T\$n.sql", $s, [Text.Encoding]::Unicode)
  Sprawdz 'te same dane' ((Uruchom-Sql "$T\$n.sql") -eq 0 -and (Odcisk $n) -eq $wzor) $script:Wyjscie
  $e = try { [void](Sql "DBCC CHECKDB ($(Format-Tekst $n)) WITH NO_INFOMSGS"); '' } catch { Get-BladSql $_ }
  Sprawdz 'CHECKDB czysty' ($e -eq '') $e
  [void](Sql "DROP DATABASE $(Format-Nazwa $n)")

  '-- F1: archiwum psuje się po zgodzie'
  $d2 = $w.Folder; $d1 = @(Get-WpisyArchiwum $a1)[0].Folder; $z1 = "$d1\kopia.zip"; $z2 = "$d2\kopia.zip"
  Bit $z2; Noc 'zmieniony bit w drugim'; Odmowa 'zmieniony bit w drugim' 'zmieniona zawartość'; Kontrola 'Uzupelnij' 'zmieniony bit w drugim' 2; Bit $z2
  [IO.File]::Move($z2, "$z2.x"); Odmowa 'brak ZIP w drugim' 'brak'; [IO.File]::Move("$z2.x", $z2)
  [IO.Directory]::Move($a2, "${a2}_odlaczone"); Noc 'drugie odłączone po zgodzie'; Odmowa 'drugie odłączone po zgodzie' 'niedostępne'; [IO.Directory]::Move("${a2}_odlaczone", $a2)

  '-- F2: psuje się główny ZIP'
  Bit $z1; Kontrola 'Uzupelnij' 'zmieniony bit w głównym' 2; Odmowa 'zmieniony bit w głównym' 'zmieniona zawartość'; Bit $z1

  '-- F3: opis w drugim miejscu niepełny albo inny'
  $j = "$d2\kopia.json"; $op = [IO.File]::ReadAllText($j)
  $zmiany = [ordered]@{
    'pusta lista kopii' = { param($o) $o.Kopie = @() }
    'zmieniona suma składowa' = { param($o) $o.Kopie[0].Sha256 = '0' * 64 }
    'brak listy plików bazy' = { param($o) $o.Kopie[0].Pliki = @() }
    'brak wersji SQL' = { param($o) $o.PSObject.Properties.Remove('WersjaSql') }
  }
  foreach ($x in $zmiany.Keys) {
    $o = ConvertFrom-Json $op; & $zmiany[$x] $o; Write-Json $j $o
    Kontrola 'Uzupelnij' $x 2; Kontrola 'Sprawdz' $x 2
  }
  Odmowa 'niepełny opis'
  [IO.File]::Delete($j); Kontrola 'Uzupelnij' 'brak kopia.json' 2
  [IO.File]::WriteAllText($j, $op); Bit "$d2\restore.sql"; Kontrola 'Uzupelnij' 'zmieniony restore.sql w drugim' 2; Bit "$d2\restore.sql"
  Kontrola 'Uzupelnij' 'wszystko przywrócone' 0; Wolno 'wszystko przywrócone'

  '-- zapis w drugim miejscu się nie udaje'
  Znikajaca 'zapis' $true
  $zly = "$a2\$(Get-NazwaFolderu $n)"; [IO.File]::WriteAllText($zly, 'plik w miejscu folderu')
  $k = Arch -DodajKomplet $folder
  Sprawdz "-DodajKomplet: kod $k, bez zgody" ($k -eq 2 -and $script:Wyjscie -match 'Zarchiwizowana' -and $script:Wyjscie -notmatch $zgoda) $script:Wyjscie
  [IO.File]::Delete($zly); Kontrola 'Uzupelnij' 'po naprawie' 0; Wolno 'po naprawie'

  '-- jedno miejsce'
  Znikajaca 'jedno' $false
  $k = Arch -DodajKomplet $folder
  Sprawdz "-DodajKomplet: kod $k, zgoda po kontroli" ($k -eq 0 -and $script:Wyjscie -match $zgoda) $script:Wyjscie
  $d1 = @(Get-WpisyArchiwum $a1)[0].Folder
  [IO.Directory]::Move($a1, "${a1}_odlaczone"); Noc 'jedyne archiwum zniknęło'; Odmowa 'jedyne archiwum zniknęło' 'niedostępne'; [IO.Directory]::Move("${a1}_odlaczone", $a1)
  Bit "$d1\restore.sql"; Odmowa 'zmieniony restore.sql' 'restore\.sql'; Kontrola 'Sprawdz' 'zmieniony restore.sql' 2; Bit "$d1\restore.sql"
  Bit "$folder\pelna.bak"; Odmowa 'plik źródłowy inny niż w archiwum' 'nie ma dokładnie tych plików'; Bit "$folder\pelna.bak"
  $r = (Komplety $f $n)[-1].Kopie[-1].Plik; [IO.File]::Move("$folder\$r", "$folder\$r.x"); Odmowa 'brak różnicowej w komplecie' 'brakuje plików'; [IO.File]::Move("$folder\$r.x", "$folder\$r")
  Copy-Item $d1 "${d1}_2" -Recurse; Odmowa 'dwa pasujące wpisy' 'kilka pasujących'; Remove-Item "${d1}_2" -Recurse
  # Prawdziwa zawartość ZIP inna niż w opisie, choć suma całego ZIP się zgadza
  $j = "$d1\kopia.json"; $op = [IO.File]::ReadAllText($j); Copy-Item "$d1\kopia.zip" "$T\$n.zip"
  $x = "$T\proba\$n"; [IO.Compression.ZipFile]::ExtractToDirectory("$d1\kopia.zip", $x); Bit "$x\1_pelna.bak"; [IO.File]::Delete("$d1\kopia.zip")
  [IO.Compression.ZipFile]::CreateFromDirectory($x, "$d1\kopia.zip"); $o = ConvertFrom-Json $op; $o.Rozmiar = ([IO.FileInfo]"$d1\kopia.zip").Length; $o.Sha256 = Get-SumaPliku "$d1\kopia.zip"; Write-Json $j $o
  Odmowa 'ZIP inny niż opis' 'nie zgadza się z opisem'; Kontrola 'Sprawdz' 'ZIP inny niż opis' 2
  [IO.File]::Delete("$d1\kopia.zip"); [IO.File]::Move("$T\$n.zip", "$d1\kopia.zip"); [IO.File]::WriteAllText($j, $op)
  Wolno 'wszystko przywrócone'

  '-- drugie miejsce dodane później, nowa baza o tej samej nazwie'
  $konf = Nowa-Konfiguracja $n @{ Pomin = $cudze; Archiwum = $a1; ArchiwumDrugie = $a2 }
  Odmowa 'drugie miejsce jeszcze nie założone' 'niedostępne'
  [void](Arch -Zaloz); Kontrola 'Uzupelnij' 'po -Zaloz' 0
  Nowa-Baza $n 50; Start-Sleep 1; Noc 'nowa baza o tej samej nazwie (ostrzega, że to inna baza)' 1
  Sprawdz 'to jedyne ostrzeżenie' (@((Stan $f).Ostrzezenia).Count -eq 1 -and @((Stan $f).Ostrzezenia)[0] -match 'nie nasza pełna') $script:Wyjscie
  $q = @(Komplety $f $n); $nowy = @($q | Where-Object Folder -ne $folder)[0].Folder
  Sprawdz 'dwa rodowody w jednym folderze' ($q.Count -eq 2 -and $q[0].Rodowod -ne $q[1].Rodowod)
  Wolno 'stara baza'
  Sprawdz 'zgoda wyłącza komplet nowej bazy' (($script:Wyjscie -replace '\r?\n', '').Contains("Zgoda nie obejmuje folderów obok: $(Split-Path $nowy -Leaf)")) $script:Wyjscie
  $folder = $nowy; Odmowa 'komplet nowej bazy' 'nie ma dokładnie tych plików'

  }
  if ($Czesc -contains 'granice') {
  '-- F4: archiwum wewnątrz usuwanego kompletu'
  Znikajaca 'wewn' $false
  $konf = Nowa-Konfiguracja $n @{ Pomin = $cudze; Archiwum = "$folder\archiwum" }; [void](Arch -Zaloz)
  $k = Arch -DodajKomplet $folder
  Sprawdz "-DodajKomplet, jedyne archiwum w środku: kod $k, nic nie zapisane" ($k -eq 2 -and $script:Wyjscie -notmatch $zgoda -and @(Get-ChildItem "$folder\archiwum" -Recurse -Filter kopia.zip).Count -eq 0) $script:Wyjscie
  Odmowa 'jedyne archiwum w środku' 'leży w tym komplecie'
  $konf = Nowa-Konfiguracja $n @{ Pomin = $cudze; Archiwum = "$($folder.ToUpper())\x\..\archiwum\" }
  Odmowa 'ta sama ścieżka inaczej zapisana' 'leży w tym komplecie'
  $konf = Nowa-Konfiguracja $n @{ Pomin = $cudze; Archiwum = $a1; ArchiwumDrugie = "$folder\archiwum" }
  Odmowa 'drugie miejsce w środku' 'leży w tym komplecie'
  $script:lit = @('R', 'S', 'U', 'V' | Where-Object { -not [IO.Directory]::Exists("${_}:\") })[0]; & subst.exe "${lit}:" $folder
  $konf = Nowa-Konfiguracja $n @{ Pomin = $cudze; Archiwum = "${lit}:\archiwum" }
  $k = Arch -DodajKomplet $folder
  Sprawdz "-DodajKomplet, archiwum w środku pod inną literą dysku: kod $k, bez zgody" ($k -eq 2 -and $script:Wyjscie -notmatch $zgoda) $script:Wyjscie
  Odmowa 'archiwum w środku pod inną literą dysku' 'czego nie ma w opisie'

  '-- F5: brakująca różnicowa przed pierwszym -DodajKomplet'
  Znikajaca 'brak' $false
  $r = (Komplety $f $n)[-1].Kopie[-1].Plik; $poza = "$T\$n.bak"; [IO.File]::Move("$folder\$r", $poza); $opis = (Get-FileHash "$folder\komplet.json").Hash
  $k = Arch -DodajKomplet $folder
  Sprawdz "-DodajKomplet: kod $k, odmowa przed archiwizacją" ($k -eq 2 -and $script:Wyjscie -match 'brakuje plików' -and @(Get-WpisyArchiwum $a1).Count -eq 0) $script:Wyjscie
  Sprawdz 'opis kompletu bez zmian' ((Get-FileHash "$folder\komplet.json").Hash -eq $opis)
  Odmowa 'nadal brakuje różnicowej' 'brakuje plików'
  [IO.File]::Move($poza, "$folder\$r"); Odmowa 'plik wrócił, archiwum jeszcze nie ma' 'nie ma dokładnie tych plików'
  $k = Arch -DodajKomplet $folder
  Sprawdz "po przywróceniu -DodajKomplet: kod $k, zgoda, w archiwum pełna i różnicowa" ($k -eq 0 -and $script:Wyjscie -match $zgoda -and @(Get-WpisyArchiwum $a1)[0].Kopie.Count -eq 2) $script:Wyjscie
  [IO.File]::Copy("$folder\$r", "$folder\roznicowa_2099-01-01_000000.bak"); Odmowa 'różnicowa, której nie ma w opisie' 'czego nie ma w opisie'
  }

  '-- ochrona cudzych baz'
  if ($cudze.Count) { $e = try { Usun-Bazy; '' } catch { "$($_.Exception.Message)" }; Sprawdz 'Usun-Bazy odmawia' ($e -match 'nic nie skasowano') $e }
  else { '  NOT RUN: na instancji nie ma cudzych baz' }
}
finally { if ($lit) { & subst.exe "${lit}:" /D }; foreach ($x in $moje) { [void](Sql "IF DB_ID(@n) IS NOT NULL DROP DATABASE $(Format-Nazwa $x)" @{ n = $x }) } }
Sprawdz 'cudze bazy nadal ONLINE' (@($cudze | Where-Object { -not @(Sql 'SELECT 1 AS x FROM sys.databases WHERE name = @n AND state = 0' @{ n = $_ }).Count }).Count -eq 0)
Koniec
