# Retencja, odtwarzanie, wybór bazy, import i przerwane kasowanie: przypadki z recenzji REV-20261230-002 (F1-F5, F8).
# Zakłada i usuwa tylko własne bazy, innych nie rusza.
param([string[]]$Czesc = @('f1', 'f2', 'f3', 'f4', 'f5', 'f8'))
. (Join-Path $PSScriptRoot 'pomoc.ps1')
. (Join-Path $Repo 'wspolne-archiwum.ps1')
$tag = "r2_$(Get-Date -Format HHmmss)"; $cudze = @(Sql 'SELECT name FROM sys.databases WHERE database_id > 4' | ForEach-Object { [string]$_.name }); $ja = [Security.Principal.WindowsIdentity]::GetCurrent().Name
function Konf([string]$n, [hashtable]$z = @{}) { $script:n = "${tag}_$n"; $script:f = "$T\kopie\$script:n"; $z.Pomin = $cudze; $script:konf = Nowa-Konfiguracja $script:n $z }
function Skrypt([string]$plik, [Parameter(ValueFromRemainingArguments)]$a) {
  $ErrorActionPreference = 'Continue'
  $script:Wyjscie = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $plik @a 2>&1 | Out-String -Width 4000; $LASTEXITCODE
}
function Zepsuj([string]$plik) {
  $b = [IO.File]::ReadAllBytes($plik); $l = New-Object byte[] 65536; (New-Object Random 5).NextBytes($l)
  [Array]::Copy($l, 0, $b, [int]($b.Length / 2), 65536); [IO.File]::WriteAllBytes($plik, $b)
}
function Czytelny([string]$plik) { try { [void](Sql 'RESTORE VERIFYONLY FROM DISK = @p WITH CHECKSUM' @{ p = $plik }); $true } catch { $false } }
function Stan-Bazy([string]$b) { $x = @(Sql 'SELECT state, user_access FROM sys.databases WHERE name = @b' @{ b = $b }); if ($x.Count) { "$($x[0].state)/$($x[0].user_access)" } else { 'brak' } }
function Drop([string]$b) { [void](Sql "IF DB_ID(@b) IS NOT NULL DROP DATABASE $(Format-Nazwa $b)" @{ b = $b }) }
function Odlacz([string]$b) { [void](Sql "ALTER DATABASE $(Format-Nazwa $b) SET SINGLE_USER WITH ROLLBACK IMMEDIATE; EXEC sys.sp_detach_db @b" @{ b = $b }) }
function Ile { Start-Sleep 1; $k = Bieg $konf; $script:q = @(Komplety $f $n); $k }

try {
  if ($Czesc -contains 'f1') {
    '-- F1: uszkodzony nowszy komplet nie pozwala skasować dobrego starszego'
    Konf 'ret' @{ Tryb = 'tylko-pelne'; HistoriaDni = 0 }; Nowa-Baza $n; [void](Ile); [void](Ile)
    $A = $q[0].Folder; $B = $q[1].Folder; Zepsuj "$B\pelna.bak"
    Sprawdz 'B jest nieczytelna, A dobra' (-not (Czytelny "$B\pelna.bak") -and (Czytelny "$A\pelna.bak"))
    $k = Ile
    Sprawdz "A zostaje, bieg ostrzega, kod $k" ($k -eq 1 -and (Test-Path "$A\pelna.bak") -and $script:Wyjscie -match 'nie przeszedł kontroli') $script:Wyjscie
    $k = Ile
    Sprawdz 'są dwa dobre nowsze: retencja znowu działa, A znika, zła B zostaje do obejrzenia' (-not (Test-Path $A) -and (Test-Path "$B\pelna.bak") -and @($q | Where-Object Dobry).Count -eq 2) $script:Wyjscie
    $k = Ile
    Sprawdz 'kolejny bieg: nadal dwa dobre' (@($q | Where-Object Dobry).Count -eq 2) $script:Wyjscie
    Drop $n
    Konf 'nieznany' @{ Tryb = 'tylko-pelne'; HistoriaDni = 0; Komplety = 1 }; Nowa-Baza $n; [void](Ile); $A = $q[0].Folder
    [IO.File]::Copy("$A\pelna.bak", "$A\roznicowa_2099-01-01_000000.bak"); [void](Ile)
    Sprawdz 'kopia spoza opisu zostaje, własna pełna skasowana' ((Test-Path "$A\roznicowa_2099-01-01_000000.bak") -and -not (Test-Path "$A\pelna.bak")) $script:Wyjscie
    Drop $n
  }

  if ($Czesc -contains 'f8') {
    '-- F8: nieznana kopia przeżywa przerwane kasowanie, wznowienie i zniknięcie bazy'
    Konf 'wlasne' @{ Tryb = 'tylko-pelne'; HistoriaDni = 0; Komplety = 1 }; Nowa-Baza $n; [void](Ile); $A = $q[0].Folder
    $obca = "$A\roznicowa_2099-01-01_000000.bak"; [IO.File]::Copy("$A\pelna.bak", $obca); $h = (Get-FileHash $obca).Hash
    # Bieg przerwany tuż po zapisie Stan=usuwany, przed pierwszym skasowanym plikiem
    $j = Read-Json "$A\komplet.json"; $j.Stan = 'usuwany'; Write-Json "$A\komplet.json" $j
    $cala = { (Test-Path $obca) -and (Get-FileHash $obca).Hash -eq $h -and (Test-Path "$A\komplet.json") }
    $k = Ile
    Sprawdz "wznowione kasowanie: znana znika, nieznana i opis zostają, ostrzeżenie, kod $k" ($k -eq 1 -and (& $cala) -and -not (Test-Path "$A\pelna.bak") -and $script:Wyjscie.Contains($obca)) $script:Wyjscie
    $k = Ile
    Sprawdz "kolejny bieg: bez zmian, znów ostrzega, kod $k" ($k -eq 1 -and (& $cala) -and $script:Wyjscie.Contains($obca)) $script:Wyjscie
    $B = $q[-1].Folder; $duza = "$B\roznicowa_2099-01-01_000000.BAK"; [IO.File]::Copy("$B\pelna.bak", $duza); [void](Ile)
    Sprawdz 'zwykła retencja: nieznana .BAK zostaje, znana znika' ((Test-Path $duza) -and -not (Test-Path "$B\pelna.bak") -and $script:Wyjscie.Contains($duza)) $script:Wyjscie
    $C = $q[-1].Folder; [IO.File]::WriteAllText("$C\cudzy.tmp", 'x'); [IO.File]::WriteAllText("$C\pelna.bak.tmp", 'x')
    $d = "$(Split-Path $A)\2020-01-01_000000"; $e = "$(Split-Path $A)\2020-01-02_000000"
    foreach ($x in $d, $e) { [void][IO.Directory]::CreateDirectory($x); $j.Stan = 'w toku'; $j.Kopie = @(); Write-Json "$x\komplet.json" $j; [IO.File]::WriteAllText("$x\pelna.bak.tmp", 'x') }
    [IO.File]::Copy("$C\pelna.bak", "$d\pelna.bak"); [void](Ile)
    Sprawdz 'przerwana pełna: gotowy plik bez opisu zostaje, tymczasowy znika' ((Test-Path "$d\pelna.bak") -and (Test-Path "$d\komplet.json") -and -not (Test-Path "$d\pelna.bak.tmp") -and $script:Wyjscie.Contains("$d\pelna.bak")) $script:Wyjscie
    Sprawdz 'przerwana pełna z samym plikiem tymczasowym: posprzątana w całości' (-not (Test-Path $e)) $script:Wyjscie
    Sprawdz 'ostatni komplet: własny .tmp znika, cudzy zostaje' ((Test-Path "$C\cudzy.tmp") -and -not (Test-Path "$C\pelna.bak.tmp")) $script:Wyjscie
    $wz = Odcisk $n; [IO.File]::Copy("$($q[-1].Folder)\restore-proba.sql", "$T\r2_f8.sql", $true); $k = Uruchom-Sql "$T\r2_f8.sql"
    [void](Sql "DBCC CHECKDB($(Format-Tekst "${n}_PROBA")) WITH NO_INFOMSGS")
    Sprawdz "najnowszy komplet odtwarza się, CHECKDB czysty, dane zgodne, kod $k" ($k -eq 0 -and (Odcisk "${n}_PROBA") -eq $wz) $script:Wyjscie
    Drop "${n}_PROBA"; Drop $n; $k = Ile
    Sprawdz "bazy nie ma już na serwerze: nieznana kopia zostaje, nadal ostrzega, kod $k" ($k -eq 1 -and (& $cala) -and $script:Wyjscie.Contains($obca)) $script:Wyjscie
  }

  if ($Czesc -contains 'f2') {
    '-- F2: niepełne odtworzenie nie otwiera bazy, odmowa niczego nie zmienia'
    Konf 'odt'; $n2 = "${n}_druga"; Nowa-Baza $n; Nowa-Baza $n2; [void](Bieg $konf); $A = Odcisk $n; Start-Sleep 1; Dopisz $n; Dopisz $n2; [void](Ile); $wz = Odcisk $n2
    $ra = "$f\KOPIETEST\restoreall.sql"; $rj = "$($q[-1].Folder)\restore.sql"; $r = "$($q[-1].Folder)\$($q[-1].Kopie[-1].Plik)"; [IO.File]::Move($r, "$r.zabrany")
    # Stary zestaw miał drugi krok; jeśli jest, administrator go uruchamia
    function Drugi-Krok { if (Test-Path "$f\KOPIETEST\setrecovery.sql") { [void](Uruchom-Sql "$f\KOPIETEST\setrecovery.sql") } }
    $k = Uruchom-Sql $ra -Nadpisz; $w = $script:Wyjscie; Drugi-Krok
    Sprawdz "brak różnicowej: kod $k, baza nieotwarta w starszym stanie" ($k -ne 0 -and $w -match "NIEODTWORZONE: $n;" -and (Stan-Bazy $n) -like '1/*') "$(Stan-Bazy $n) $w"
    Sprawdz 'druga baza z tego samego skryptu odtworzona i otwarta' ((Stan-Bazy $n2) -eq '0/0' -and (Odcisk $n2) -eq $wz) (Stan-Bazy $n2)
    $k = Uruchom-Sql $ra; Drugi-Krok
    Sprawdz "cudze odtwarzanie w toku: odmowa, kod $k, nadal RESTORING" ($k -ne 0 -and (Stan-Bazy $n) -like '1/*') (Stan-Bazy $n)
    [IO.File]::Move("$r.zabrany", $r); $k = Uruchom-Sql $rj -Nadpisz
    Sprawdz "po oddaniu pliku ten sam skrypt odtwarza, kod $k" ($k -eq 0 -and (Stan-Bazy $n) -eq '0/0' -and (Odcisk $n) -ne $A) $script:Wyjscie
    foreach ($para in @('SINGLE_USER', '0/1'), @('RESTRICTED_USER', '0/2')) {
      # Osobny proces: połączenie, które włączyło SINGLE_USER, zajmuje jedyne miejsce i ukryłoby zmianę trybu przez skrypt
      & sqlcmd.exe -S $Inst -E -b -Q "ALTER DATABASE $(Format-Nazwa $n) SET $($para[0]) WITH ROLLBACK IMMEDIATE" | Out-Null; if ($LASTEXITCODE) { throw 'zmiana trybu nieudana' }
      $k = Uruchom-Sql $rj
      Sprawdz "odmowa przy $($para[0]): kod $k, tryb bez zmian" ($k -ne 0 -and (Stan-Bazy $n) -eq $para[1]) (Stan-Bazy $n)
    }
    $p = "$($q[-1].Folder)\pelna.bak"; [IO.File]::Move($p, "$p.zabrany"); $k = Uruchom-Sql $rj -Nadpisz; [IO.File]::Move("$p.zabrany", $p)
    Sprawdz "nieudane nadpisanie: kod $k, wraca RESTRICTED_USER" ($k -ne 0 -and (Stan-Bazy $n) -eq '0/2') (Stan-Bazy $n)
    Drop $n; Drop $n2
  }

  if ($Czesc -contains 'f3') {
    '-- F3: nazwy różniące się wielkością liter'
    Konf 'litery'; $n = "${n}_FirmA"; $m = $n.ToLower(); Nowa-Baza $n; [void](Bieg $konf); $k1 = @(Komplety $f $n)[-1].Folder
    # Instancja testowa nie rozróżnia liter, więc drugą bazę udaje komplet z nowszą datą
    $d = "$(Split-Path $k1)~x\2099-01-01_000000"; [void][IO.Directory]::CreateDirectory($d); foreach ($x in 'pelna.bak','komplet.json') { [IO.File]::Copy("$k1\$x", "$d\$x") }
    $j = [IO.File]::ReadAllText("$d\komplet.json"); [IO.File]::WriteAllText("$d\komplet.json", $j.Replace($n, $m).Replace('"Nr":  1', '"Nr":  9').Replace('"Nr": 1', '"Nr": 9'), $script:Utf8)
    $wy = "$T\r2_gensql.sql"
    foreach ($para in @($n, $k1), @($m, $d)) {
      if (Test-Path $wy) { [IO.File]::Delete($wy) }; $k = Skrypt "$Repo\gensql.ps1" '-Konfiguracja' $konf '-Baza' $para[0] '-Wyjscie' $wy
      $s = if (Test-Path $wy) { [IO.File]::ReadAllText($wy) } else { '' }
      Sprawdz "gensql $($para[0]): właściwa baza i jej plik" ($k -eq 0 -and $s.Contains("$($para[1])\pelna.bak") -and $s -cmatch "RESTORE DATABASE \[$($para[0])\]") $script:Wyjscie
    }
    [IO.File]::Delete($wy); $k = Skrypt "$Repo\gensql.ps1" '-Konfiguracja' $konf '-Baza' $n.ToUpper() '-Wyjscie' $wy
    Sprawdz "niejednoznaczna nazwa: odmowa, kod $k" ($k -ne 0 -and -not (Test-Path $wy) -and $script:Wyjscie -match 'kilku baz') $script:Wyjscie
    [IO.Directory]::Delete((Split-Path $d), $true); $k = Skrypt "$Repo\gensql.ps1" '-Konfiguracja' $konf '-Baza' $n.ToUpper() '-Wyjscie' $wy
    Sprawdz "jedna pasująca baza: inna wielkość liter wystarcza, kod $k" ($k -eq 0 -and [IO.File]::ReadAllText($wy) -cmatch "RESTORE DATABASE \[$n\]") $script:Wyjscie
    Drop $n
  }

  # Źródło importu: baza z dziennikiem o obcym rozszerzeniu, odłączona, oryginały zostają na miejscu. Prawa dostaje usługa SQL i to konto.
  function Zrodlo([string]$nazwa, [bool]$Log) {
    $script:or = "$T\ndf_${tag}_$nazwa"; $script:zr = "$or\import"; [void][IO.Directory]::CreateDirectory($zr); & icacls.exe $or /grant 'NT SERVICE\MSSQL$KOPIETEST:(OI)(CI)F' "${ja}:(OI)(CI)F" | Out-Null
    $b = "${tag}_$nazwa"; [void](Sql "CREATE DATABASE [$b] ON (NAME = d, FILENAME = '$or\oryg.mdf') LOG ON (NAME = l, FILENAME = '$or\oryginalny.txlog')"); Odlacz $b
    [IO.File]::Copy("$or\oryg.mdf", "$zr\$b.mdf"); if ($Log) { [IO.File]::Copy("$or\oryginalny.txlog", "$zr\${b}_log.ldf") }
    $script:suma = Oryginaly
  }
  function Oryginaly { (@('oryg.mdf', 'oryginalny.txlog' | ForEach-Object { if (Test-Path "$or\$_") { (Get-FileHash "$or\$_").Hash } else { 'BRAK' } }) -join ',') }
  function Import([string]$repo = $Repo) { $k = Skrypt "$repo\import-mdf.ps1" '-Konfiguracja' $konf '-Zrodlo' $zr '-Raport' "$or\r.csv"; $script:rap = @(Import-Csv "$or\r.csv" -Delimiter ';')[0]; $k }
  function Miejsca([string]$x, [bool]$Dwa) {
    $script:a1 = "$T\archiwum\${tag}_$x"; $script:a2 = "$T\archiwum2\${tag}_$x"; Konf $x @{ Archiwum = $a1; ArchiwumDrugie = $(if ($Dwa) { $a2 } else { '' }) }
    if ((Skrypt "$Repo\archiwum.ps1" '-Konfiguracja' $konf '-Zaloz') -ne 0) { throw $script:Wyjscie }
  }

  if ($Czesc -contains 'f4') {
    '-- F4: import nie dotyka oryginałów'
    Miejsca 'imp' $false
    Zrodlo 'bezlogu' $false; $k = Import
    Sprawdz "brak kopii dziennika, oryginał .txlog na miejscu: odmowa, kod $k" ($k -eq 2 -and $rap.wynik -eq 'BLAD' -and $rap.komunikat -match 'oryginalny\.txlog') "$($rap.komunikat)"
    Sprawdz 'oryginalne pliki nietknięte' ((Oryginaly) -eq $suma) "$suma $(Oryginaly)"
    [IO.File]::Move("$or\oryginalny.txlog", "$or\zabrany.txlog"); $k = Import
    Sprawdz "dziennika nie ma nigdzie: import działa, kod $k" ($k -eq 0 -and $rap.wynik -eq 'ZALICZONA') "$($rap.komunikat) $script:Wyjscie"
    Zrodlo 'zlogiem' $true; $k = Import
    Sprawdz "obie kopie, oryginały obok: import działa, oryginały nietknięte, kod $k" ($k -eq 0 -and (Oryginaly) -eq $suma) "$($rap.komunikat) $script:Wyjscie"
    $obcy = "$zr\${tag}_zlogiem_log.ldf"; Zrodlo 'obcylog' $false; [IO.File]::Copy($obcy, "$zr\${tag}_obcylog_log.ldf"); $k = Import
    Sprawdz "podany dziennik innej bazy: błąd, oryginały nietknięte, kod $k" ($k -eq 2 -and (Oryginaly) -eq $suma) "$($rap.komunikat)"

    # Awaria wstrzyknięta w kopię skryptów: kontrola przed podłączeniem nic nie widzi, a odłączenie się nie udaje
    Zrodlo 'awaria' $false; $kr = "$or\repo"; [void][IO.Directory]::CreateDirectory($kr); foreach ($x in 'wspolne.ps1','wspolne-archiwum.ps1','import-mdf.ps1') { [IO.File]::Copy("$Repo\$x", "$kr\$x") }
    [IO.File]::AppendAllText("$kr\wspolne-archiwum.ps1", @'

$script:Prawdziwe = ${function:Invoke-Sql}
function Invoke-Sql($Polaczenie, [string]$Sql, [hashtable]$Parametry = @{}) {
  if ($Sql -match 'xp_fileexist') { return , @(0) }
  if ($Sql -match 'CHECKPRIMARYFILE') { return @([pscustomobject]@{ fileid = 1; filename = 'x' }, [pscustomobject]@{ fileid = 2; filename = 'Q:\nie\ma.txlog' }) }
  if ($Sql -match 'sp_detach_db') { throw 'wstrzyknięta awaria odłączenia' }
  & $script:Prawdziwe $Polaczenie $Sql $Parametry
}
'@, $script:Utf8)
    $k = Import $kr
    Sprawdz "SQL otworzył oryginał, odłączenie padło: kod $k, oryginalne pliki istnieją" ($k -eq 2 -and (Test-Path "$or\oryg.mdf") -and (Test-Path "$or\oryginalny.txlog")) "$($rap.komunikat)"
    $tym = @(Sql "SELECT DISTINCT d.name FROM sys.databases d JOIN sys.master_files m ON m.database_id = d.database_id WHERE m.physical_name LIKE @p" @{ p = "$or\%" } | ForEach-Object { [string]$_.name })
    Sprawdz 'baza robocza i jej folder zostają, raport o tym mówi' ($tym.Count -eq 1 -and $rap.komunikat -match 'sprawdź ręcznie' -and (Test-Path "$T\proba\$($tym[0] -replace '_PROBA$')")) "$($rap.komunikat)"
    foreach ($x in $tym) { Odlacz $x }
  }

  if ($Czesc -contains 'f5') {
    '-- F5: import przy dwóch miejscach archiwum'
    Miejsca 'dwa' $true; Zrodlo 'dwa' $true; $b = "${tag}_dwa"; $k = Import
    $w1 = @(Get-WpisyArchiwum $a1); $w2 = @(Get-WpisyArchiwum $a2)
    Sprawdz "oba miejsca: kod $k, ZALICZONA, ta sama kopia w obu" ($k -eq 0 -and $rap.wynik -eq 'ZALICZONA' -and $w1.Count -eq 1 -and $w2.Count -eq 1 -and (Get-FileHash "$($w1[0].Folder)\kopia.zip").Hash -eq (Get-FileHash "$($w2[0].Folder)\kopia.zip").Hash) "$($rap.komunikat) $script:Wyjscie"
    Sprawdz 'w drugim miejscu jest też wynik próby' ($w2.Count -and $w2[0].Proba -and $w2[0].Proba -eq $w1[0].Proba)
    Miejsca 'odl' $true; Zrodlo 'odl' $true; [IO.Directory]::Move($a2, "${a2}_odlaczony"); $k = Import
    Sprawdz "drugi dysk odłączony: kod $k, jawnie niepełny wynik" ($k -eq 1 -and $rap.wynik -eq 'BEZ DRUGIEGO' -and $script:Wyjscie -match 'Nie usuwaj plików źródłowych') $script:Wyjscie
    [IO.Directory]::Move("${a2}_odlaczony", $a2); $k = Skrypt "$Repo\archiwum.ps1" '-Konfiguracja' $konf '-Uzupelnij'
    Sprawdz "po podłączeniu -Uzupelnij: kod $k, kopia w drugim miejscu" ($k -eq 0 -and @(Get-WpisyArchiwum $a2).Count -eq 1) $script:Wyjscie
    Miejsca 'obcy' $true; Zrodlo 'obcy' $true; [IO.File]::Delete("$a2\mssql-kopie-archiwum.json"); [IO.File]::WriteAllText("$a2\cudzy.txt", 'x'); $k = Import
    Sprawdz "dysk bez znacznika: kod $k, nic na nim nie zapisane" ($k -eq 1 -and (@([IO.Directory]::GetFileSystemEntries($a2)) -join ',') -eq "$a2\cudzy.txt") "$(@([IO.Directory]::GetFileSystemEntries($a2)) -join ',') $script:Wyjscie"
  }
}
finally { foreach ($x in @(Sql "SELECT name FROM sys.databases WHERE database_id > 4 AND name LIKE @t" @{ t = "$($tag.Replace('_', '[_]'))%" } | ForEach-Object { [string]$_.name })) { Drop $x } }
Sprawdz 'cudze bazy nadal ONLINE' (@($cudze | Where-Object { $_ -notmatch '^(r2|import|archiwum)_' -and (Stan-Bazy $_) -notlike '0/*' }).Count -eq 0)
Koniec
