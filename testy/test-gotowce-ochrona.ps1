# Przywracanie jednym kliknięciem: przypadki z recenzji REV-20261231-001 (F1-F5). Rusza tylko bazy, które sam założył.
. (Join-Path $PSScriptRoot 'pomoc.ps1')
$tag = "go_$(Get-Date -Format HHmmss)"; $P = "$T\kopie\$tag"; $ki = "$P\KOPIETEST"; $dane = "$T\da_$tag"; $dom = "$T\dd_$tag"
$A = "$tag alfa"; $B = "$tag beta"
$inne = @(Sql 'SELECT name FROM sys.databases WHERE database_id > 4' | ForEach-Object { [string]$_.name })
function Jest([string]$n) { @(Sql 'SELECT 1 AS x FROM sys.databases WHERE name = @n' @{ n = $n }).Count -gt 0 }
function Usun([string]$n) { if (Jest $n) { [void](Sql "DROP DATABASE $(Format-Nazwa $n)") } }
function Zaloz([string]$n, [string]$plik) {
  $q = Format-Nazwa $n; [void](Sql "CREATE DATABASE $q ON (NAME = N'dane', FILENAME = N'$dane\$plik.mdf') LOG ON (NAME = N'log', FILENAME = N'$dane\$plik.ldf')")
  [void](Sql "ALTER DATABASE $q SET RECOVERY SIMPLE; EXEC $q.sys.sp_executesql N'CREATE TABLE dbo.t (id int IDENTITY PRIMARY KEY, x nvarchar(200) NOT NULL, w uniqueidentifier NOT NULL DEFAULT NEWID())'"); Dopisz $n 300
}
function Klik([string]$Folder, [string]$Wybor, [string]$Bazy = '', [string]$Potw = '', [string]$Program = '') {
  $p = "$($script:PolecenieOdtworz) -BezPytan -Instancja '$Inst' -Wybor '$Wybor' -FolderDziennika '$T\dziennik\$tag' -FolderDanych '$dom'"
  if ($Bazy) { $p += " -Bazy '$Bazy'" }; if ($Potw) { $p += " -Potwierdzenie '$Potw'" }; if ($Program) { $p += " -Folder '$Folder'" }
  $env:MSSQL_KOPIE_ODTWORZ = $(if ($Program) { $Program } else { "$Folder\odtworz.ps1" })
  $script:Wyjscie = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "$p; exit `$LASTEXITCODE" 2>&1 | Out-String; $LASTEXITCODE
}
function Obcy([string]$p) { [IO.File]::WriteAllText($p, 'cudzy plik') }
function Caly([string]$p) { try { [IO.File]::ReadAllText($p) -eq 'cudzy plik' } catch { $false } }   # zajęty przez SQL = zastąpiony
function Tymczasowe { @(Sql "SELECT name FROM sys.databases WHERE name LIKE N'$($tag.Replace('_', '[_]'))%[_]NOWA[_]%'").Count }

try {
  foreach ($d in $dane, $dom) { [void][IO.Directory]::CreateDirectory($d); [void](& icacls.exe $d /grant "$([Security.Principal.WindowsIdentity]::GetCurrent().Name):(OI)(CI)F") }
  Zaloz $A 'a'; Zaloz $B 'b'
  $konf = Nowa-Konfiguracja $tag @{ Pomin = $inne; Komplety = 3; HistoriaDni = 0 }; [void](Bieg $konf)
  # F1 B: między pełną a różnicową plik bazy zmienia miejsce
  $q = Format-Nazwa $A; [void](Sql "ALTER DATABASE $q SET SINGLE_USER WITH ROLLBACK IMMEDIATE; EXEC sys.sp_detach_db @n" @{ n = $A }); [IO.File]::Move("$dane\a.mdf", "$dane\a2.mdf")
  [void](Sql "CREATE DATABASE $q ON (FILENAME = N'$dane\a2.mdf'), (FILENAME = N'$dane\a.ldf') FOR ATTACH; ALTER DATABASE $q SET MULTI_USER")
  Dopisz $A; Dopisz $B; $kod = Bieg $konf; $wA = Odcisk $A; $wB = Odcisk $B
  $sA = (Komplety $P $A)[-1].Folder; $sB = (Komplety $P $B)[-1].Folder
  Sprawdz "przygotowanie: pełna i różnicowa ze zmienioną ścieżką, kod $kod" ($kod -eq 0 -and @((Komplety $P $A)[-1].Kopie).Count -eq 2) $script:Wyjscie

  Obcy "$dane\a.mdf"; [void](Sql "ALTER AUTHORIZATION ON DATABASE::$q TO sa"); Dopisz $A 5
  $k = Klik $sA '4' '' 'NADPISZ 1'
  $wl = [string](@(Sql 'SELECT SUSER_SNAME(owner_sid) AS w FROM sys.databases WHERE name = @n' @{ n = $A })[0]).w
  Sprawdz "F1: obcy plik na ścieżce z pełnej kopii zostaje, baza przywrócona, kod $k" ($k -eq 0 -and (Caly "$dane\a.mdf") -and (Odcisk $A) -eq $wA) $script:Wyjscie
  Sprawdz 'po nadpisaniu baza ma dawnego właściciela, nic tymczasowego nie zostaje' ($wl -eq 'sa' -and (Tymczasowe) -eq 0) $wl

  # F1 A: jedna baza jest, drugiej nie ma, a w folderze domyślnym leży plik o nazwie, jaką dostałaby druga
  Usun $B; Obcy "$dane\b.mdf"; $zaj = "$dom\$(Get-NazwaFolderu $B)_1.mdf"; Obcy $zaj
  $k = Klik $ki '4' '' 'NADPISZ 2'; $cale = (Caly $zaj) -and (Caly "$dane\b.mdf"); $k2 = Klik $ki '4' '' 'NADPISZ 1'
  Sprawdz "F1: wybór 4 nie zakłada brakującej bazy na obcych plikach (kody $k, $k2)" ($cale -and (Caly $zaj) -and (Caly "$dane\b.mdf") -and $k2 -eq 2 -and $script:Wyjscie.Contains("NIE: $B") -and -not (Jest $B)) $script:Wyjscie
  $k = Klik $ki '1'
  Sprawdz "F1: wybór 1 obok obcych plików: kod $k" ($k -eq 0 -and (Caly $zaj) -and (Caly "$dane\b.mdf") -and (Odcisk $B) -eq $wB) $script:Wyjscie

  # F2: nazwy, których ten serwer nie odróżnia
  $C1 = "$tag FirmA"; $C2 = "$tag firma"; Zaloz $C1 'c1'; $kc = Nowa-Konfiguracja "${tag}_c1" @{ Pomin = $inne + $A + $B; Komplety = 1; HistoriaDni = 0 }; [void](Bieg $kc); Usun $C1
  Zaloz $C2 'c2'; $kd = Nowa-Konfiguracja "${tag}_c2" @{ Pomin = $inne + $A + $B; Komplety = 1; HistoriaDni = 0 }; [void](Bieg $kd); $w2 = Odcisk $C2
  $m = "$T\kopie\${tag}_mix"; [void][IO.Directory]::CreateDirectory($m)
  Copy-Item -LiteralPath "$T\kopie\${tag}_c1\KOPIETEST\$C1" "$m\pierwsza" -Recurse; Copy-Item -LiteralPath "$T\kopie\${tag}_c2\KOPIETEST\$C2" "$m\druga" -Recurse; Copy-Item "$ki\odtworz.ps1" $m
  $k = Klik ([IO.Directory]::GetDirectories("$m\pierwsza"))[0] '4' '' 'NADPISZ 1'
  Sprawdz "F2: baza o nazwie różnej tylko wielkością liter nietknięta, kod $k" ($k -eq 2 -and (Odcisk $C2) -eq $w2 -and @(Sql "SELECT 1 AS x FROM sys.databases WHERE name = N'$C2' COLLATE Latin1_General_BIN2").Count -eq 1) $script:Wyjscie
  Usun $C2; $k = Klik $m '1'
  Sprawdz "F2: dwie kopie o nieodróżnialnych nazwach: żadna nie wraca po cichu, kod $k" ($k -eq 2 -and -not (Jest $C2) -and $script:Wyjscie -match 'Przywrócone: 0 z 2') $script:Wyjscie

  # F2: baza zaczęła działać między pokazaniem listy a podmianą. Wprost przez funkcję, bo tej chwili nie da się trafić z zewnątrz
  $e = $null; $ast = [Management.Automation.Language.Parser]::ParseFile("$Repo\odtworz.ps1", [ref]$null, [ref]$e)
  function Pisz([string]$t) { $script:Pisane += "$t`n" }; $script:Pisane = ''
  $ast.FindAll({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -in 'Get-NaSerwerze','Get-PlikiBazy','Remove-Nowa','Switch-Baza' }, $true) | ForEach-Object { . ([scriptblock]::Create($_.Extent.Text)) }
  if (Get-Command Switch-Baza -ErrorAction SilentlyContinue) {
    $osobne = Connect-Sql $Inst; $przed = Odcisk $A; $n = "${A}_NOWA_test"; Zaloz $n 'nowa'
    $mapa = @{ '1' = [pscustomobject]@{ Sciezka = "$dane\nowa.mdf" }; '2' = [pscustomobject]@{ Sciezka = "$dane\nowa.ldf" } }
    $x = Switch-Baza $osobne (Get-NaSerwerze $osobne $A) $n $mapa $true
    Sprawdz 'F2: baza, która zaczęła działać, nie jest podmieniana, a tymczasowa znika' ($x -match 'zaczela dzialac' -and (Odcisk $A) -eq $przed -and -not (Jest $n)) $x
    $st = Get-NaSerwerze $osobne $A; $st.Utworzona = $st.Utworzona.AddMinutes(-5); $x = Switch-Baza $osobne $st "${A}_NOWA_brak" $mapa $false
    Sprawdz 'F2: inna baza pod tą samą nazwą niż przy wyborze: bez zmian' ($x -match 'zmienila sie' -and (Odcisk $A) -eq $przed) $x
    # Błąd u klienta po wykonanym DROP. Podstawiona funkcja najpierw wykonuje polecenie, potem zgłasza wyjątek
    $prawdziwe = ${function:Invoke-Sql}; $script:Przed = $false
    function Invoke-Sql($Polaczenie, [string]$Sql, [hashtable]$Parametry = @{}) {
      if ($Sql -match 'DROP DATABASE' -and $script:Przed) { throw 'udawany blad przed wykonaniem' }
      & $prawdziwe $Polaczenie $Sql $Parametry
      if ($Sql -match '@tylkoChora') { throw 'udawana utrata odpowiedzi' }
    }
    $D1 = "$tag dawna"; $n = "${D1}_NOWA_test"; Zaloz $D1 'dawna'; Zaloz $n 'nowa2'; $wd = Odcisk $D1; $wn = Odcisk $n
    $mapa = @{ '1' = [pscustomobject]@{ Sciezka = "$dane\nowa2.mdf" }; '2' = [pscustomobject]@{ Sciezka = "$dane\nowa2.ldf" } }
    $st = Get-NaSerwerze $osobne $D1; $script:Przed = $true; $x = Switch-Baza $osobne $st 'nie ma takiej' $mapa $false; $script:Przed = $false
    Sprawdz 'F3a: błąd przed usunięciem: dawna baza bez zmian' ($x -match 'dawna baza została' -and (Odcisk $D1) -eq $wd) $x
    $x = Switch-Baza $osobne $st $n $mapa $false
    Sprawdz 'F3a: dawna usunięta, a klient dostał błąd: sprawdzona nowa baza zostaje i jest w komunikacie' (-not (Jest $D1) -and (Jest $n) -and (Odcisk $n) -eq $wn -and $x -match 'już nie ma' -and $x.Contains($n)) $x
    Set-Item function:Invoke-Sql $prawdziwe; Usun $n
    $osobne.Dispose()
  } else { Sprawdz 'F2: baza, która zaczęła działać, nie jest podmieniana' $false 'stary kod nie ma ponownego sprawdzenia' }

  # F3: działająca baza z nowszymi danymi, a wybrana kopia jest zła
  Dopisz $A 7; $nowsze = Odcisk $A; $r = @([IO.Directory]::GetFiles($sA, 'roznicowa*.bak'))[0]; $d = [IO.File]::ReadAllBytes($r)
  $z = [byte[]]$d.Clone(); for ($i = [int]($z.Length / 3); $i -lt [int]($z.Length * 2 / 3); $i++) { $z[$i] = 7 }; [IO.File]::WriteAllBytes($r, $z)
  $k = Klik $sA '4' '' 'NADPISZ 1'; $o = try { Odcisk $A } catch { 'baza nie działa' }
  Sprawdz "F3: uszkodzona różnicowa: kod $k, działająca baza z nowszymi danymi bez zmian" ($k -eq 2 -and $o -eq $nowsze -and (Tymczasowe) -eq 0) "$o $($script:Wyjscie)"
  [IO.File]::WriteAllBytes($r, $d)
  $bak = "$sA\pelna.bak"; $d = [IO.File]::ReadAllBytes($bak); $js = [IO.File]::ReadAllText("$sA\komplet.json"); $obca = [IO.File]::ReadAllBytes("$sB\pelna.bak"); [IO.File]::WriteAllBytes($bak, $obca)
  [IO.File]::WriteAllText("$sA\komplet.json", $js.Replace("$($d.Length)", "$($obca.Length)"), $script:Utf8); if ($o -ne $nowsze) { Usun $A; [void](Klik $sB '0') }
  $k = Klik $sA '4' '' 'NADPISZ 1'; $o = try { Odcisk $A } catch { 'baza nie działa' }
  Sprawdz "F3: podłożona kopia innej bazy: odmowa, kod $k, baza bez zmian" ($k -eq 2 -and $o -eq $nowsze -and $script:Wyjscie -match 'to inna kopia|to kopia bazy') "$o $($script:Wyjscie)"
  [IO.File]::WriteAllBytes($bak, $d); [IO.File]::WriteAllText("$sA\komplet.json", $js, $script:Utf8)

  # F4: jedna baza nie ma dobrej kopii
  Usun $A; Usun $B; [IO.File]::Move($bak, "$bak.zaszyfrowany")
  $k = Klik $ki '1'
  Sprawdz "F4: baza bez dobrej kopii jest na liście NIE, druga wraca, kod $k" ($k -eq 2 -and (Odcisk $B) -eq $wB -and $script:Wyjscie.Contains("NIE: $A")) $script:Wyjscie
  [IO.File]::Move("$sA\komplet.json", "$sA\komplet.json.zaszyfrowany"); Usun $B; $k = Klik $ki '1'
  Sprawdz "F4: znikł opis: folder na liście NIE, kod $k" ($k -eq 2 -and (Jest $B) -and $script:Wyjscie.Contains("NIE: $([IO.Path]::GetDirectoryName($sA))")) $script:Wyjscie
  [IO.File]::Move("$bak.zaszyfrowany", $bak); [IO.File]::Move("$sA\komplet.json.zaszyfrowany", "$sA\komplet.json")
  $starszy = Join-Path ([IO.Path]::GetDirectoryName($sA)) '2099-01-01_000000'; [void][IO.Directory]::CreateDirectory($starszy); [IO.File]::WriteAllText("$starszy\pelna.bak.zaszyfrowany", 'x')
  $k = Klik $ki '1'
  Sprawdz "F4: nowsza kopia nieczytelna, wraca starsza i jest to w podsumowaniu, kod $k" ($k -eq 1 -and (Odcisk $A) -eq $wA -and $script:Wyjscie -match "STARSZY STAN[^\r\n]*$([regex]::Escape($A))") $script:Wyjscie
  [IO.Directory]::Delete($starszy, $true)

  # F5: folder kopii z podmienionymi skryptami, uruchomiony program z pakietu
  $znak = "$T\znacznik_$tag"; foreach ($g in "$ki\odtworz.ps1", "$sA\odtworz.ps1") { [IO.File]::WriteAllText($g, "[IO.File]::WriteAllText('$znak', 'x')") }
  foreach ($g in "$ki\ODTWORZ-WSZYSTKO.bat", "$sA\ODTWORZ.bat") { [IO.File]::WriteAllText($g, "@echo x> `"$znak`"`r`n") }
  Usun $A; $k = Klik $ki '1' '' '' "$Repo\odtworz.ps1"
  Sprawdz "F5: program z pakietu przywraca z podejrzanego folderu i nic z niego nie uruchamia, kod $k" ($k -eq 0 -and (Odcisk $A) -eq $wA -and -not [IO.File]::Exists($znak)) $script:Wyjscie
  $opis = [IO.File]::ReadAllText("$ki\CZYTAJ-TO.txt")
  Sprawdz 'F5: CZYTAJ-TO mówi, kiedy nie klikać' ($opis -match 'nie uruchamiaj stąd niczego' -and $opis -match 'ODTWORZ-Z-FOLDERU\.bat' -and [IO.File]::Exists("$Repo\ODTWORZ-Z-FOLDERU.bat"))
} finally { foreach ($x in @(Sql "SELECT name FROM sys.databases WHERE name LIKE N'$($tag.Replace('_', '[_]'))%'")) { [void](Sql "DROP DATABASE $(Format-Nazwa ([string]$x.name))") } }
Koniec
