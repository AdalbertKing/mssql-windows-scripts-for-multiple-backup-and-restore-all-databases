#requires -Version 5.1
# Bieg kopii jednej instancji: dla każdej bazy pełna albo różnicowa, kontrola, skrypty odtworzenia, retencja.
# Kod wyjścia: 0 dobrze, 1 dobrze z ostrzeżeniem, 2 błąd co najmniej jednej bazy, 3 bieg się nie odbył.
param([Parameter(Mandatory)][string]$Konfiguracja)

# Błąd poza obsługą też znaczy „bieg się nie odbył”; bez tego PowerShell zwróciłby 1, czyli tylko ostrzeżenie
trap { try { "BLAD: $_" | Out-Host } catch { }; exit 3 }
. (Join-Path $PSScriptRoot 'wspolne.ps1')

$script:Linie = New-Object Collections.Generic.List[string]
$script:PlikDziennika = $null
$script:Ostrzezenia = New-Object Collections.Generic.List[string]
$script:Bazy = New-Object Collections.Generic.List[object]

function Write-Dziennik([string]$t, [string]$Poziom = 'INFO') {
  $l = '{0:yyyy-MM-dd HH:mm:ss} {1,-5} {2}' -f (Get-Date), $Poziom, ($t -replace '\r?\n', ' ')
  $script:Linie.Add($l)
  # Brak miejsca albo prawa do dziennika nie może zatrzymać kopii
  if ($script:PlikDziennika) {
    try { [IO.File]::AppendAllText($script:PlikDziennika, "$l`r`n", $script:Utf8) }
    catch { $script:PlikDziennika = $null; Add-Ostrzezenie "Dziennik nie jest zapisywany: $($_.Exception.Message)" }
  }
  Write-Output $l | Out-Host
}
function Add-Ostrzezenie([string]$t) { $script:Ostrzezenia.Add($t); Write-Dziennik $t 'UWAGA' }
function Add-Wynik([string]$Baza, [string]$Wynik, [string]$Rodzaj, [string]$Komunikat, [int64]$Rozmiar = 0) {
  $script:Bazy.Add([ordered]@{ Baza = $Baza; Wynik = $Wynik; Rodzaj = $Rodzaj; Rozmiar = $Rozmiar; Komunikat = $Komunikat })
}

# Dlaczego pełna; pusty tekst = różnicowa. Czysta funkcja, bez SQL i dysku.
function Get-PowodPelnej($Ustawienia, $Baza, $Komplet, [string[]]$Podstawy, [DateTime]$Teraz) {
  if (-not $Komplet) { return 'brak sprawdzonego kompletu' }
  if ($Baza.Nazwa -eq 'master') { return 'master ma tylko kopie pełne' }
  if ($Baza.Systemowa) { return 'baza systemowa' }
  if ($Ustawienia.Tryb -eq 'tylko-pelne') { return 'tryb tylko-pelne' }
  # SQL nie zapisuje punktu odniesienia w bazie tylko do odczytu
  if ($Baza.TylkoOdczyt) { return 'baza tylko do odczytu' }
  $p = Get-Pelna $Komplet
  if ((Get-Lokalnie $p.Start) -gt $Teraz.AddMinutes(5)) { return 'ostatnia pełna ma datę z przyszłości (zegar był przestawiony)' }
  if (@($Podstawy | Where-Object { $_ -eq $p.Guid }).Count -eq 0 -or @($Podstawy | Where-Object { $_ -and $_ -ne $p.Guid }).Count) { return 'OBCA' }
  $dzien = (Get-Lokalnie $p.Start).Date
  if ("$($Teraz.DayOfWeek)" -eq $Ustawienia.PelnaDzien -and $dzien -lt $Teraz.Date) { return 'dzień pełnej' }
  if (($Teraz.Date - $dzien).Days -gt [int]$Ustawienia.PelnaMaxDni) { return "pełna starsza niż $($Ustawienia.PelnaMaxDni) dni" }
  ''
}

function Test-Miejsce($Polaczenie, $Baza, [string]$Folder, $Komplet, [bool]$Pelna) {
  $potrzeba = 0
  if (-not $Pelna) {
    $r = Get-Roznicowa $Komplet
    if ($r) { $potrzeba = [int64]($r.Rozmiar * 1.2) }
  } else {
    try {
      $w = @(Invoke-Sql $Polaczenie ("EXEC $(Format-Nazwa $Baza.Nazwa).sys.sp_executesql N'SELECT SUM(CAST(FILEPROPERTY(name, ''SpaceUsed'') AS bigint)) * 8192 AS b FROM sys.database_files WHERE type = 0'"))
      if ($w[0].b -isnot [DBNull]) { $potrzeba = [int64]$w[0].b }
    } catch { Write-Dziennik "$($Baza.Nazwa): nie znam zajętego miejsca, kontrola pominięta: $(Get-BladSql $_)" }
  }
  $potrzeba = [int64]($potrzeba * 1.05) + 2MB
  $wolne = Get-WolneMiejsce $Folder
  if ($wolne -lt $potrzeba) { throw ('Za mało miejsca: potrzeba {0:N0} MB, wolne {1:N0} MB' -f ($potrzeba / 1MB), ($wolne / 1MB)) }
}

# Rodowód odróżnia tę samą bazę od innej, założonej lub odtworzonej później pod tą samą nazwą.
function Get-Rodowod($Komplet, $Opis, $Baza, [string[]]$Podstawy) {
  if ($Komplet) {
    $p = Get-Pelna $Komplet
    if ($Podstawy -contains $p.Guid) { return $Komplet.Rodowod }
    if ($Opis.Rodzina -eq $Komplet.Rodzina -and $Baza.Utworzona -eq $Komplet.Utworzona) { return $Komplet.Rodowod }
  }
  [guid]::NewGuid().ToString()
}

function New-Pelna($Polaczenie, $Ust, $Baza, [string]$FolderBazy, $Poprzedni, [string[]]$Podstawy, [int]$Nr) {
  $d = Join-Path $FolderBazy (Get-Date -Format 'yyyy-MM-dd_HHmmss')
  if ([IO.Directory]::Exists($d)) { throw "Folder już istnieje: $d" }
  [void][IO.Directory]::CreateDirectory($d)
  $k = [pscustomobject]@{ Folder = $d; Stan = 'w toku'; Baza = $Baza.Nazwa; Instancja = $Ust.Instancja; Rodowod = ''; Rodzina = ''; Utworzona = $Baza.Utworzona; WersjaSql = ''; Zarchiwizowany = ''; Sprawdzono = ''; BladKontroli = ''; Kopie = @() }
  Save-Komplet $k
  try {
    Test-Miejsce $Polaczenie $Baza $d $null $true
    $o = New-Kopia $Polaczenie $Baza.Nazwa (Join-Path $d 'pelna.bak') 'pelna'
  } catch { Remove-Komplet $k; throw }
  $k.Rodowod = Get-Rodowod $Poprzedni $o $Baza $Podstawy
  $k.Rodzina = $o.Rodzina; $k.WersjaSql = $o.WersjaSql; $k.Stan = 'gotowy'
  $k.Kopie = @(Select-Opis $o $Nr); $k.Sprawdzono = [DateTime]::UtcNow.ToString('o')
  Save-Komplet $k
  $k
}

function Select-Opis($o, [int]$Nr) { [pscustomobject]@{ Nr = $Nr; Plik = $o.Plik; Rodzaj = $o.Rodzaj; Start = $o.Start; Guid = $o.Guid; Podstawa = $o.Podstawa; Rozmiar = $o.Rozmiar; Pliki = $o.Pliki } }

function Write-SkryptyBazy($Ust, $Komplet) {
  if ($Komplet.Baza -in 'master','msdb') { return }   # odtwarza się je inaczej, zwykły skrypt byłby szkodliwy
  # Brak pliku pomocniczego nie może unieważnić dobrej kopii
  try { Write-GotowceKompletu $Komplet } catch { Add-Ostrzezenie "$($Komplet.Baza): nie zapisano ODTWORZ.bat: $($_.Exception.Message)" }
  $n = "Odtworzenie bazy $(Format-Komentarz $Komplet.Baza) z instancji $($Komplet.Instancja), SQL $($Komplet.WersjaSql)."
  Write-Sql (Join-Path $Komplet.Folder 'restore.sql') (Get-SkryptRestore @(Get-Pozycja $Komplet $Komplet.Baza) $n '')
  if ($Ust.FolderProby) {
    $c = Get-NazwaProby $Komplet.Baza
    Write-Sql (Join-Path $Komplet.Folder 'restore-proba.sql') (Get-SkryptRestore @(Get-Pozycja $Komplet $c) "PROBA. $n" $Ust.FolderProby)
  }
}

# Czy z kompletu naprawdę da się korzystać: czyta pełną i ostatnią różnicową. Zwraca powód albo pusty tekst.
function Test-KompletSql($Polaczenie, $Komplet) {
  if ($Komplet.Brakuje.Count) { return "brakuje plików: $($Komplet.Brakuje -join ', ')" }
  foreach ($c in @(Get-Pelna $Komplet) + @(Get-Roznicowa $Komplet | Where-Object { $_ })) {
    try { [void](Invoke-Sql $Polaczenie 'RESTORE VERIFYONLY FROM DISK = @p WITH CHECKSUM' @{ p = (Join-Path $Komplet.Folder $c.Plik) }) }
    catch {
      $b = Get-BladSql $_
      if ($c.Rodzaj -eq 'pelna') { $Komplet.BladKontroli = $b; Save-Komplet $Komplet }
      return "$($c.Plik): $b"
    }
  }
  ''
}

# $Rzad: komplety jednej bazy, od najnowszego. Komplet znika, gdy jest dość nowszych i gdy następny po nim sam sięga HistoriaDni
# wstecz. Inaczej pełna co noc (obcy program, tryb tylko-pelne) skróciłaby historię do dwóch nocy.
# Przed kasowaniem czytane są komplety, które mają zastąpić kasowany. Zły się nie liczy i nie jest kasowany.
function Remove-Stare($Polaczenie, $Ust, [string]$Nazwa, $Rzad) {
  $ile = [int]$Ust.Komplety; $dobre = @($Rzad[0].Folder)   # najnowszy sprawdził ten bieg
  $wolno = { param($i) ((Get-Date).Date - (Get-Lokalnie (Get-Pelna $Rzad[$i - 1]).Start).Date).Days -ge [int]$Ust.HistoriaDni }
  while ($true) {
    $i = $ile; while ($i -lt $Rzad.Count -and -not (& $wolno $i)) { $i++ }
    if ($i -ge $Rzad.Count) { return }
    $zly = $null
    foreach ($k in @($Rzad[0..($ile - 1)]) + @($Rzad[$i - 1])) {
      if ($k.Folder -in $dobre) { continue }
      $x = Test-KompletSql $Polaczenie $k
      if ($x) { $zly = $k; Add-Ostrzezenie "${Nazwa}: starszy komplet nie przeszedł kontroli, więc retencja zostawia wcześniejszy. $($k.Folder), $x"; break }
      $dobre += $k.Folder
    }
    if ($zly) { $Rzad = @($Rzad | Where-Object { $_.Folder -ne $zly.Folder }); continue }
    for ($j = $i; $j -lt $Rzad.Count; $j++) {
      if (-not (& $wolno $j)) { continue }
      Write-Dziennik "${Nazwa}: retencja kasuje $($Rzad[$j].Folder)"
      Remove-Komplet $Rzad[$j]
    }
    return
  }
}

function Backup-Baza($Polaczenie, $Ust, $Baza, [string]$FolderBazy) {
  $wszystkie = @(Get-Komplety $FolderBazy | Where-Object { $_.Baza -ceq $Baza.Nazwa })
  # Resztki przerwanego biegu; blokada gwarantuje, że nikt ich teraz nie pisze
  foreach ($r in @($wszystkie | Where-Object Stan -ne 'gotowy')) { Write-Dziennik "$($Baza.Nazwa): sprzątam przerwany bieg $($r.Folder)"; Remove-Komplet $r }
  $dobre = @($wszystkie | Where-Object Dobry | Sort-Object { Get-Kolejnosc $_ })
  $nr = 1 + [int](@($wszystkie | ForEach-Object { $_.Kopie } | ForEach-Object { $_.Nr }) | Measure-Object -Maximum).Maximum
  foreach ($z in $wszystkie) { if ($z.Brakuje.Count) { Add-Ostrzezenie "$($Baza.Nazwa): zniknęły albo zmieniły rozmiar pliki kopii w $($z.Folder): $($z.Brakuje -join ', ')" } }
  foreach ($z in @($wszystkie | Where-Object { $_.Stan -eq 'gotowy' -and -not $_.Dobry })) { Add-Ostrzezenie "$($Baza.Nazwa): komplet bez dobrej pełnej kopii, sprawdź: $($z.Folder)" }
  $ost = if ($dobre.Count) { $dobre[-1] } else { $null }
  if ($ost) { foreach ($t in [IO.Directory]::GetFiles($ost.Folder, '*.tmp')) { if (Test-Pomocniczy $t) { [IO.File]::Delete($t) } } }

  $podstawy = @(Invoke-Sql $Polaczenie 'SELECT CONVERT(nvarchar(36), differential_base_guid) AS g FROM sys.master_files WHERE database_id = @id AND type = 0' @{ id = $Baza.Id } | ForEach-Object { if ($_.g -is [DBNull]) { '' } else { [string]$_.g } })
  $powod = Get-PowodPelnej $Ust $Baza $ost $podstawy (Get-Date)
  if ($powod -eq 'OBCA') {
    $powod = 'punkt odniesienia to nie nasza pełna (obca kopia albo odtworzenie bazy)'
    Add-Ostrzezenie "$($Baza.Nazwa): $powod; robię nową pełną"
  }

  # Wszystkie różnicowe zależą od pełnej, więc jej plik jest sprawdzany ponownie
  $zla = $null
  if (-not $powod -and [int]$Ust.KontrolaPelnejDni -gt 0) {
    $wiek = if ($ost.Sprawdzono) { ((Get-Date).Date - (Get-Lokalnie $ost.Sprawdzono).Date).Days } else { 99999 }
    if ($wiek -ge [int]$Ust.KontrolaPelnejDni -or $wiek -lt 0) {
      try {
        [void](Invoke-Sql $Polaczenie 'RESTORE VERIFYONLY FROM DISK = @p WITH CHECKSUM' @{ p = (Join-Path $ost.Folder (Get-Pelna $ost).Plik) })
        $ost.Sprawdzono = [DateTime]::UtcNow.ToString('o')
      } catch {
        $powod = 'pełna z ostatniego kompletu nie przeszła kontroli'; $zla = Get-BladSql $_
        Add-Ostrzezenie "$($Baza.Nazwa): $powod ($zla); robię nową pełną. Zły komplet: $($ost.Folder)"
      }
    }
  }

  $rodzaj = 'pelna'; $nowy = $null
  # Planowa pełna może się nie udać (np. brak miejsca). Wtedy lepsza jest różnicowa do starej pełnej niż nic.
  if ($powod -match '^(dzień pełnej|pełna starsza)') {
    try { $nowy = New-Pelna $Polaczenie $Ust $Baza $FolderBazy $ost $podstawy $nr }
    catch { Add-Ostrzezenie "$($Baza.Nazwa): pełna się nie udała ($(Get-BladSql $_)); robię różnicową do poprzedniej pełnej"; $powod = '' }
  }
  if (-not $powod) {
    Test-Miejsce $Polaczenie $Baza $ost.Folder $ost $false
    $plik = Join-Path $ost.Folder ('roznicowa_{0}.bak' -f (Get-Date -Format 'yyyy-MM-dd_HHmmss'))
    $o = New-Kopia $Polaczenie $Baza.Nazwa $plik 'roznicowa' (Get-Pelna $ost).Guid
    if ($o.ZlaPodstawa) {
      $powod = 'obca pełna kopia weszła w trakcie biegu'
      Add-Ostrzezenie "$($Baza.Nazwa): $powod; robię nową pełną"
    } else {
      $rodzaj = 'roznicowa'
      $usun = @()
      $ost.Kopie = @($ost.Kopie) + @(Select-Opis $o $nr)
      $ost.Zarchiwizowany = ''   # w archiwum nie ma jeszcze tej różnicowej
      if ([int]$Ust.Roznicowe -gt 0) {
        $usun = @($ost.Kopie | Where-Object Rodzaj -eq 'roznicowa' | Sort-Object Nr, Start -Descending | Select-Object -Skip ([int]$Ust.Roznicowe))
        $ost.Kopie = @($ost.Kopie | Where-Object { $_.Plik -notin @($usun | ForEach-Object { $_.Plik }) })
      }
      Save-Komplet $ost
      Write-SkryptyBazy $Ust $ost
      foreach ($u in $usun) { [IO.File]::Delete((Join-Path $ost.Folder $u.Plik)) }
      $nowy = $ost; $rozmiar = $o.Rozmiar
    }
  }
  if ($rodzaj -eq 'pelna') {
    if (-not $nowy) { $nowy = New-Pelna $Polaczenie $Ust $Baza $FolderBazy $ost $podstawy $nr }
    if ($zla) { $ost.BladKontroli = $zla; Save-Komplet $ost; $dobre = @($dobre | Where-Object { $_.Folder -ne $ost.Folder }) }
    $rozmiar = (Get-Pelna $nowy).Rozmiar
    Write-SkryptyBazy $Ust $nowy
    # Retencja: tylko komplety tej samej bazy, nie innej o tej samej nazwie
    Remove-Stare $Polaczenie $Ust $Baza.Nazwa @(@($nowy) + @($dobre | Where-Object { $_.Rodowod -eq $nowy.Rodowod } | Sort-Object { Get-Kolejnosc $_ } -Descending))
  }
  foreach ($g in @($dobre | Where-Object { $_.Rodowod -ne $nowy.Rodowod } | Group-Object Rodowod)) { Add-DoArchiwum $Ust $g.Group 'inna baza o tej samej nazwie' }
  Add-Wynik $Baza.Nazwa 'OK' $rodzaj $powod $rozmiar
  Write-Dziennik ('{0}: {1}, {2:N1} MB{3}' -f $Baza.Nazwa, $rodzaj, ($rozmiar / 1MB), $(if ($powod) { " ($powod)" }))
  if ($Baza.Model -ne 'SIMPLE' -and -not $Baza.Systemowa) { Add-Ostrzezenie "$($Baza.Nazwa): model $($Baza.Model); ten zestaw nie robi kopii dziennika transakcji, dziennik będzie rósł" }
}

function Add-DoArchiwum($Ust, $Komplety, [string]$Powod) {
  $n = @($Komplety | Sort-Object { Get-Kolejnosc $_ })[-1]
  # Ten bieg nie ogląda archiwum, więc nigdy nie mówi, że coś wolno usunąć
  if ($n.Zarchiwizowany) { Write-Dziennik "$($n.Baza): $Powod. Archiwizowana $((Get-Lokalnie $n.Zarchiwizowany).ToString('yyyy-MM-dd HH:mm')). Przed ręcznym usunięciem sprawdź: archiwum.ps1 -Konfiguracja $(Format-TekstPs $Konfiguracja) -SprawdzKomplet $(Format-TekstPs $n.Folder)"; return }
  Add-Ostrzezenie "$($n.Baza): $Powod. Kopie zostają. Do archiwum: archiwum.ps1 -Konfiguracja $(Format-TekstPs $Konfiguracja) -DodajKomplet $(Format-TekstPs $n.Folder)"
}

function Write-Stan([int]$Kod, [bool]$WToku) {
  Write-Json (Join-Path $folder 'STAN.json') ([ordered]@{ Instancja = $ust.Instancja; Start = $start.ToUniversalTime().ToString('o'); Koniec = $(if ($WToku) { '' } else { [DateTime]::UtcNow.ToString('o') }); WToku = $WToku; Kod = $Kod
      Ostrzezenia = $script:Ostrzezenia.ToArray(); Bazy = $script:Bazy.ToArray(); Dziennik = $script:PlikDziennika })
}

$kod = 3; $blokada = $null; $pol = $null; $folder = $null; $ust = $null
$start = Get-Date
try {
  $ust = Read-Konfiguracja $Konfiguracja
  $inst = Get-NazwaInstancji $ust.Instancja
  try { [void][IO.Directory]::CreateDirectory($ust.Dziennik); $script:PlikDziennika = Join-Path $ust.Dziennik ('{0}_{1:yyyy-MM-dd_HHmmss}_{2}.log' -f $inst, $start, $PID) }
  catch { Add-Ostrzezenie "Dziennik nie jest zapisywany: $($_.Exception.Message)" }
  Write-Dziennik "Start: $($ust.Instancja), tryb $($ust.Tryb), konto $([Security.Principal.WindowsIdentity]::GetCurrent().Name)"
  $f = Join-Path $ust.FolderKopii $inst
  [void][IO.Directory]::CreateDirectory($f)
  $blokada = Open-Blokada $f
  $folder = $f
  Write-Stan 3 $true   # gdy bieg zostanie zabity, nie zostanie po nim wczorajsze „dobrze”

  $pol = Connect-Sql $ust.Instancja
  if ([Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) { $script:Ogranicz = $true; Limit-Sesja $pol }
  $s = @(Invoke-Sql $pol "SELECT CONVERT(nvarchar(128), SERVERPROPERTY('MachineName')) AS m, CONVERT(nvarchar(128), SERVERPROPERTY('ProductVersion')) AS w, CONVERT(nvarchar(128), SERVERPROPERTY('Edition')) AS e")[0]
  if ($s.m -ne $env:COMPUTERNAME) { throw "Instancja działa na $($s.m), a skrypt na $env:COMPUTERNAME. Uruchom go na serwerze SQL." }
  Write-Dziennik "SQL Server $($s.w), $($s.e)"

  $lista = @(Invoke-Sql $pol "SELECT database_id, name, state_desc, is_in_standby, is_read_only, recovery_model_desc, CONVERT(nvarchar(30), create_date, 126) AS utworzona FROM sys.databases WHERE source_database_id IS NULL AND name <> N'tempdb' ORDER BY name" | ForEach-Object {
      [pscustomobject]@{ Id = [int]$_.database_id; Nazwa = [string]$_.name; Stan = [string]$_.state_desc; Standby = [bool]$_.is_in_standby; TylkoOdczyt = [bool]$_.is_read_only
        Model = [string]$_.recovery_model_desc; Utworzona = [string]$_.utworzona; Systemowa = ([int]$_.database_id -le 4) } })
  $mapa = Get-MapaFolderow @($lista | ForEach-Object { $_.Nazwa })

  foreach ($b in $lista) {
    if ($b.Systemowa -and ($b.Nazwa -eq 'model' -or -not $ust.BazySystemowe)) { continue }
    # Inna wielkość liter w Pomin wystarcza, gdy pasuje tylko jedna baza
    if ($ust.Pomin -ccontains $b.Nazwa -or ($ust.Pomin -contains $b.Nazwa -and @($lista | Where-Object Nazwa -eq $b.Nazwa).Count -eq 1)) { Add-Wynik $b.Nazwa 'POMINIETA' '' 'ustawienie Pomin'; Write-Dziennik "$($b.Nazwa): pominięta (ustawienie Pomin)"; continue }
    if ($b.Nazwa -like '*_PROBA') { Add-Wynik $b.Nazwa 'POMINIETA' '' 'próba odtworzenia'
      # Prawdziwa baza o takiej nazwie nie może zostać po cichu bez kopii
      Add-Ostrzezenie "$($b.Nazwa): bez kopii, bo nazwa kończy się na _PROBA. Usuń próbę albo zmień nazwę"; continue }
    if ($b.Stan -eq 'OFFLINE') { Add-Wynik $b.Nazwa 'POMINIETA' '' 'OFFLINE'; Add-Ostrzezenie "$($b.Nazwa): OFFLINE, bez kopii"; continue }
    if ($b.Stan -ne 'ONLINE' -or $b.Standby) {
      $t = if ($b.Standby) { 'STANDBY' } else { $b.Stan }
      Add-Wynik $b.Nazwa 'BLAD' '' "stan $t"; Write-Dziennik "$($b.Nazwa): stan $t, kopia niemożliwa" 'BLAD'; continue
    }
    try { Backup-Baza $pol $ust $b (Join-Path $folder $mapa[$b.Nazwa]) }
    catch {
      $t = Get-BladSql $_
      if ($t -match '\[(262|916|15247)\]') {
        $l = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $t += " | Brak prawa. Nada je uprawnienia.sql uruchomione ponownie albo: USE $(Format-Nazwa $b.Nazwa); CREATE USER $(Format-Nazwa $l) FOR LOGIN $(Format-Nazwa $l); EXEC sp_addrolemember N'db_backupoperator', $(Format-Tekst $l);"
      }
      Add-Wynik $b.Nazwa 'BLAD' '' $t
      Write-Dziennik "$($b.Nazwa): $t" 'BLAD'
    }
  }

  # Komplety baz, których nie ma już na serwerze, oraz skrypty zbiorcze
  $poz = @(); $bez = @(); $brak = @(); $spis = @()
  foreach ($d in [IO.Directory]::GetDirectories($folder)) {
    $kd = @(Get-Komplety $d)
    foreach ($x in @($kd | Where-Object Stan -ne 'gotowy')) {
      foreach ($p in @(Get-NieznaneKopie $x)) { Add-Ostrzezenie "$($x.Baza): kopia, której nie ma w opisie kompletu, nie jest kasowana. Sprawdź ją i usuń albo przenieś cały folder: $p" }
    }
    foreach ($g in @($kd | Where-Object { $_.Dobry -and $_.Baza -notin 'master','msdb' } | Group-Object Baza -CaseSensitive)) {
      $spis += @($g.Group | Sort-Object { Get-Kolejnosc $_ })[-1]
      # Komplety sprzed wersji 4.1 też dostają pliki do przywracania
      foreach ($x in $g.Group) { if (-not [IO.File]::Exists((Join-Path $x.Folder 'ODTWORZ.bat'))) { try { Write-GotowceKompletu $x } catch { Add-Ostrzezenie "$($x.Baza): nie zapisano ODTWORZ.bat: $($_.Exception.Message)" } } }
      if (-not $mapa.ContainsKey($g.Name)) { $brak += Get-Pozycja @($g.Group | Sort-Object { Get-Kolejnosc $_ })[-1] $g.Name; foreach ($r in @($g.Group | Group-Object Rodowod)) { Add-DoArchiwum $ust $r.Group 'nie ma jej już na serwerze' } }
    }
  }
  foreach ($b in $lista) {
    if ($b.Systemowa -or $b.Nazwa -like '*_PROBA') { continue }
    $k = @(Get-Komplety (Join-Path $folder $mapa[$b.Nazwa]) | Where-Object { $_.Dobry -and $_.Baza -ceq $b.Nazwa } | Sort-Object { Get-Kolejnosc $_ })
    if ($k.Count) { $poz += Get-Pozycja $k[-1] $b.Nazwa } else { $bez += (Format-Komentarz $b.Nazwa) }
  }
  $n = "Odtworzenie wszystkich baz uzytkownika instancji $($ust.Instancja), SQL $($s.w). Wygenerowano $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')."
  if ($bez.Count) { $n += "`nBAZY BEZ KOPII: " + ($bez -join ', ') }
  # Serwer postawiony od nowa nie ma jeszcze baz: skrypt zbiorczy byłby pusty, więc brakujące mają własny
  $sb = Join-Path $folder 'restoreall-brakujace.sql'
  if ($brak.Count) {
    $n += "`nBAZY, KTORYCH NIE MA NA SERWERZE, A SA ICH KOPIE: osobny skrypt restoreall-brakujace.sql"
    Write-Sql $sb (Get-SkryptRestore $brak "Odtworzenie baz, ktorych nie ma na serwerze $($ust.Instancja), a sa ich kopie.`nBaza usunieta celowo tez tu jest: skasuj jej blok." '')
  } elseif ([IO.File]::Exists($sb)) { [IO.File]::Delete($sb) }
  Write-Sql (Join-Path $folder 'restoreall.sql') (Get-SkryptRestore $poz $n '')
  if ($spis.Count) {
    try { Write-Gotowce $folder 'ODTWORZ-WSZYSTKO.bat' $ust.Instancja $s.w @($spis | ForEach-Object { Get-DoSpisu $_ }) } catch { Add-Ostrzezenie "Nie zapisano ODTWORZ-WSZYSTKO.bat: $($_.Exception.Message)" }
  }

  foreach ($x in $script:Nieczytelne) { Add-Ostrzezenie "Nieczytelny komplet.json, komplet pominięty, sprawdź ręcznie: $x" }
  if ($script:PlikDziennika) { foreach ($x in [IO.Directory]::GetFiles($ust.Dziennik, "${inst}_*.log")) {
    if ([IO.Path]::GetFileName($x) -match '_\d{4}-\d\d-\d\d_\d{6}_\d+\.log$' -and [IO.File]::GetLastWriteTime($x) -lt $start.AddDays(-[int]$ust.DziennikDni)) { [IO.File]::Delete($x) }
  } }
  $kod = if (@($script:Bazy | Where-Object { $_.Wynik -eq 'BLAD' }).Count) { 2 } elseif ($script:Ostrzezenia.Count) { 1 } else { 0 }
} catch {
  $kod = 3
  Write-Dziennik "Bieg przerwany: $(Get-BladSql $_)" 'BLAD'
} finally {
  if ($pol) { $pol.Dispose() }
}

$ok = @($script:Bazy | Where-Object { $_.Wynik -eq 'OK' }).Count; $zle = @($script:Bazy | Where-Object { $_.Wynik -eq 'BLAD' }).Count
$podsumowanie = "Koniec, kod $kod. Kopie: $ok, błędy: $zle, ostrzeżenia: $($script:Ostrzezenia.Count)."
Write-Dziennik $podsumowanie $(if ($kod -ge 2) { 'BLAD' } elseif ($kod) { 'UWAGA' } else { 'INFO' })
if ($blokada) {
  try {
    Write-Stan $kod $false
  } catch { Write-Dziennik "Nie zapisano STAN.json: $($_.Exception.Message)" 'BLAD'; $kod = [Math]::Max($kod, 2) }
  $blokada.Dispose()
}
try {
  $typ = if ($kod -ge 2) { 'Error' } elseif ($kod) { 'Warning' } else { 'Information' }
  $t = (@($podsumowanie, "Konfiguracja: $Konfiguracja") + @($script:Linie | Where-Object { $_ -match '^\S+ \S+ (BLAD|UWAGA)' })) -join "`r`n"
  [Diagnostics.EventLog]::WriteEntry('mssql-kopie', $t.Substring(0, [Math]::Min($t.Length, 30000)), $typ, 100 + $kod)
} catch { Write-Dziennik "Bez wpisu w Dzienniku zdarzeń: $($_.Exception.Message)" }
exit $kod
