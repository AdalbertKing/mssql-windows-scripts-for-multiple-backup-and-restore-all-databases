# Zgoda na ręczne usunięcie kompletów pada dopiero, gdy archiwum jest w obu skonfigurowanych miejscach.
# Zakłada i usuwa tylko własne bazy, innych nie rusza.
. (Join-Path $PSScriptRoot 'pomoc.ps1')
. (Join-Path $Repo 'wspolne-archiwum.ps1')
$tag = "zn_$(Get-Date -Format HHmmss)"; $cudze = @(Sql 'SELECT name FROM sys.databases WHERE database_id > 4' | ForEach-Object { [string]$_.name })
$zgoda = '[Mm]ożna (teraz )?usunąć ręcznie'; $moje = New-Object Collections.Generic.List[string]
function Arch { $script:Wyjscie = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$Repo\archiwum.ps1" -Konfiguracja $konf @args 2>&1 | Out-String -Width 4000; $LASTEXITCODE }
# Zakłada bazę, robi pełną i różnicową, usuwa bazę. Zostawia $f, $konf, $a1, $a2, $folder kompletu i $wzor danych
function Znikajaca([string]$n, [bool]$Drugie) {
  $script:n = "${tag}_$n"; $script:f = "$T\kopie\$script:n"; $script:a1 = "$T\archiwum\$script:n"; $script:a2 = "$T\archiwum2\$script:n"
  $script:konf = Nowa-Konfiguracja $script:n @{ Pomin = $cudze; Archiwum = $a1; ArchiwumDrugie = $(if ($Drugie) { $a2 } else { '' }) }
  if ((Arch -Zaloz) -ne 0) { throw $script:Wyjscie }
  $moje.Add($script:n); Nowa-Baza $script:n; [void](Bieg $konf); Dopisz $script:n; [void](Bieg $konf); $script:wzor = Odcisk $script:n
  [void](Sql "DROP DATABASE $(Format-Nazwa $script:n)")
  $script:folder = (Komplety $f $script:n)[-1].Folder
}
function Noc([string]$Opis, [bool]$Wolno) {
  $k = Bieg $konf; $jest = $script:Wyjscie -match $zgoda
  Sprawdz "${Opis}: kod $k, zgoda na usunięcie: $jest" ($jest -eq $Wolno -and $k -eq $(if ($Wolno) { 0 } else { 1 })) $script:Wyjscie
}
try {
  '-- drugie miejsce odłączone'
  Znikajaca 'odl' $true
  [IO.Directory]::Move($a2, "${a2}_odlaczone")
  $k = Arch -DodajKomplet $folder
  Sprawdz "dodanie do głównego: kod $k, bez zgody" ($k -eq 1 -and $script:Wyjscie -match 'Zarchiwizowana' -and $script:Wyjscie -notmatch $zgoda) $script:Wyjscie
  Noc 'następny nocny bieg' $false
  Sprawdz 'bieg podaje -Uzupelnij' (@((Stan $f).Ostrzezenia)[0] -match '-Uzupelnij') $script:Wyjscie
  [IO.Directory]::Move("${a2}_odlaczone", $a2)
  Noc 'dysk wrócił, ale jeszcze pusty' $false
  $blok = Open-Blokada "$f\KOPIETEST"
  try { $k = Arch -Uzupelnij } finally { $blok.Dispose() }
  Sprawdz "-Uzupelnij w czasie nocnego biegu: kod $k, bez zgody" ($k -eq 1 -and $script:Wyjscie -notmatch $zgoda) $script:Wyjscie
  $k = Arch -Uzupelnij
  Sprawdz "-Uzupelnij: kod $k, zgoda" ($k -eq 0 -and $script:Wyjscie -match $zgoda) $script:Wyjscie
  Noc 'bieg po uzupełnieniu' $true
  Sprawdz 'komplet nadal istnieje, skrypt niczego nie skasował' (Test-Path "$folder\pelna.bak")

  '-- realne odtworzenie z drugiego miejsca'
  $w = @(Get-WpisyArchiwum $a2); Sprawdz 'jeden wpis: pełna i różnicowa' ($w.Count -eq 1 -and $w[0].Kopie.Count -eq 2)
  $x = "$T\proba\$n"; [IO.Compression.ZipFile]::ExtractToDirectory("$($w[0].Folder)\kopia.zip", $x)
  $s = [IO.File]::ReadAllText("$($w[0].Folder)\restore.sql").Replace("@zrodlo nvarchar(260) = N''", "@zrodlo nvarchar(260) = N'$x'").Replace('@folder nvarchar(260) = NULL', "@folder nvarchar(260) = N'$T\proba'")
  [IO.File]::WriteAllText("$T\$n.sql", $s, [Text.Encoding]::Unicode)
  Sprawdz 'te same dane' ((Uruchom-Sql "$T\$n.sql") -eq 0 -and (Odcisk $n) -eq $wzor) $script:Wyjscie
  $e = try { [void](Sql "DBCC CHECKDB ($(Format-Tekst $n)) WITH NO_INFOMSGS"); '' } catch { Get-BladSql $_ }
  Sprawdz 'CHECKDB czysty' ($e -eq '') $e

  '-- drugie miejsce podłączone, zapis się nie udaje'
  Znikajaca 'zapis' $true
  $zly = "$a2\$(Get-NazwaFolderu $n)"; [IO.File]::WriteAllText($zly, 'plik w miejscu folderu')
  $k = Arch -DodajKomplet $folder
  Sprawdz "dodanie: kod $k, bez zgody" ($k -eq 2 -and $script:Wyjscie -match 'Zarchiwizowana' -and $script:Wyjscie -notmatch $zgoda) $script:Wyjscie
  Noc 'następny nocny bieg' $false
  [IO.File]::Delete($zly); $k = Arch -Uzupelnij
  Sprawdz "po naprawie -Uzupelnij: kod $k, zgoda" ($k -eq 0 -and $script:Wyjscie -match $zgoda) $script:Wyjscie
  Noc 'bieg po naprawie' $true

  '-- kopia w drugim miejscu uszkodzona, zanim ją potwierdzono'
  Znikajaca 'bit' $true
  $m = "$a2\mssql-kopie-archiwum.json"; [IO.File]::Move($m, "$m.x"); [void](Arch -DodajKomplet $folder); [IO.File]::Move("$m.x", $m)
  $w = @(Get-WpisyArchiwum $a1)[0]; $d2 = Get-FolderDrugi (Read-Konfiguracja $konf) $w.Folder; [void][IO.Directory]::CreateDirectory((Split-Path $d2)); Copy-Item $w.Folder $d2 -Recurse -Force
  $b = [IO.File]::ReadAllBytes("$d2\kopia.zip"); $i = [int]($b.Length / 2); $b[$i] = $b[$i] -bxor 1; [IO.File]::WriteAllBytes("$d2\kopia.zip", $b)
  $k = Arch -Uzupelnij
  Sprawdz "jeden zmieniony bit: kod $k, bez zgody" ($k -eq 2 -and $script:Wyjscie -match 'zmieniona zawartość' -and $script:Wyjscie -notmatch $zgoda) $script:Wyjscie
  Noc 'następny nocny bieg' $false

  '-- opis kopii w drugim miejscu: brak albo od innej bazy'
  $b[$i] = $b[$i] -bxor 1; [IO.File]::WriteAllBytes("$d2\kopia.zip", $b); $op = [IO.File]::ReadAllText("$d2\kopia.json"); [IO.File]::Delete("$d2\kopia.json")
  $k = Arch -Uzupelnij
  Sprawdz "brak kopia.json: kod $k, bez zgody" ($k -eq 2 -and $script:Wyjscie -match 'brak .*kopia\.json' -and $script:Wyjscie -notmatch $zgoda) $script:Wyjscie
  [IO.File]::WriteAllText("$d2\kopia.json", $op.Replace($n, 'inna')); $k = Arch -Sprawdz
  Sprawdz "opis innej bazy, -Sprawdz: kod $k" ($k -eq 2 -and $script:Wyjscie -match 'opis innej kopii') $script:Wyjscie
  [IO.File]::WriteAllText("$d2\kopia.json", $op); $k = Arch -Uzupelnij
  Sprawdz "przywrócony: kod $k, zgoda" ($k -eq 0 -and $script:Wyjscie -match $zgoda) $script:Wyjscie

  '-- nowa baza o tej samej nazwie: zgoda tylko na komplet z archiwum'
  Znikajaca 'rod' $false; $stary = $folder; $sn = Split-Path $stary -Leaf
  Nowa-Baza $n 50; Start-Sleep 1; $k = Bieg $konf; $q = @(Komplety $f $n)
  $nowy = @($q | Where-Object Folder -ne $stary)[0].Folder; $nn = Split-Path $nowy -Leaf
  Sprawdz 'dwa rodowody w jednym folderze' ($q.Count -eq 2 -and $q[0].Rodowod -ne $q[1].Rodowod -and $k -eq 1) $script:Wyjscie
  $tylko = "tylko ten komplet: $([regex]::Escape($stary))\. Zgoda nie obejmuje folderów obok: $nn"
  $k = Arch -DodajKomplet $stary
  $jeden = $script:Wyjscie -replace '\r?\n', ''
  Sprawdz "archiwizacja starej: kod $k, zgoda tylko na $sn" ($k -eq 0 -and $jeden -match $tylko) $script:Wyjscie
  $k = Bieg $konf; $jeden = $script:Wyjscie -replace '\r?\n', ''
  Sprawdz "nocny bieg: kod $k, zgoda tylko na $sn" ($k -eq 0 -and $jeden -match $tylko) $script:Wyjscie
  Sprawdz 'komplet nowej bazy nie jest oznaczony' (-not @(Komplety $f $n | Where-Object Folder -eq $nowy)[0].Zarchiwizowany)

  '-- jedno miejsce, drugie dodane później'
  Znikajaca 'jedno' $false
  $k = Arch -DodajKomplet $folder
  Sprawdz "jedno miejsce: kod $k, zgoda od razu" ($k -eq 0 -and $script:Wyjscie -match $zgoda) $script:Wyjscie
  Noc 'nocny bieg' $true
  $konf = Nowa-Konfiguracja $n @{ Pomin = $cudze; Archiwum = $a1; ArchiwumDrugie = $a2 }
  Noc 'dopisane drugie miejsce cofa zgodę' $false
  [void](Arch -Zaloz); $k = Arch -Uzupelnij
  Sprawdz "po -Zaloz i -Uzupelnij: kod $k, zgoda" ($k -eq 0 -and $script:Wyjscie -match $zgoda) $script:Wyjscie
  Noc 'bieg po uzupełnieniu' $true

  '-- ochrona cudzych baz'
  if ($cudze.Count) { $e = try { Usun-Bazy; '' } catch { "$($_.Exception.Message)" }; Sprawdz 'Usun-Bazy odmawia' ($e -match 'nic nie skasowano') $e }
  else { '  NOT RUN: na instancji nie ma cudzych baz' }
}
finally { foreach ($x in $moje) { [void](Sql "IF DB_ID(@n) IS NOT NULL DROP DATABASE $(Format-Nazwa $x)" @{ n = $x }) } }
Sprawdz 'cudze bazy nadal ONLINE' (@($cudze | Where-Object { -not @(Sql 'SELECT 1 AS x FROM sys.databases WHERE name = @n AND state = 0' @{ n = $_ }).Count }).Count -eq 0)
Koniec
