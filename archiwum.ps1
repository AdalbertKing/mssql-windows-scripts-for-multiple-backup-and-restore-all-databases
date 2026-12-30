#requires -Version 5.1
# Archiwum nieużywanych baz. Ten skrypt nigdy niczego z archiwum nie kasuje.
#   -Dodaj BAZA            baza, która jeszcze działa (pełna COPY_ONLY, nie rusza różnicowych)
#   -DodajKomplet FOLDER   baza, której już nie ma: ostatni komplet z folderu kopii (polecenie podaje nocny bieg)
#   -Zaloz                 zakłada pusty folder archiwum w miejscach z konfiguracji (raz, przy podłączonym dysku)
#   -Lista                 co jest w archiwum
#   -Uzupelnij             dopisuje do drugiego miejsca wpisy, których tam nie ma
#   -Sprawdz               sumy kontrolne w obu miejscach
#   -Proba BAZA            próbne odtworzenie z DBCC CHECKDB, potem usunięcie próby
#   -Okresowo              dla Harmonogramu: sumy co 28 dni, próba co 365 dni
# Kod wyjścia: 0 dobrze, 1 ostrzeżenie, 2 błąd.
[CmdletBinding(DefaultParameterSetName = 'Lista')]
param(
  [Parameter(Mandatory)][string]$Konfiguracja,
  [Parameter(Mandatory, ParameterSetName = 'Dodaj')][string]$Dodaj,
  [Parameter(Mandatory, ParameterSetName = 'Komplet')][string]$DodajKomplet,
  [Parameter(ParameterSetName = 'Dodaj')][Parameter(ParameterSetName = 'Komplet')][string]$Firma = '',
  [Parameter(Mandatory, ParameterSetName = 'Zaloz')][switch]$Zaloz,
  [Parameter(ParameterSetName = 'Lista')][switch]$Lista,
  [Parameter(Mandatory, ParameterSetName = 'Uzupelnij')][switch]$Uzupelnij,
  [Parameter(Mandatory, ParameterSetName = 'Sprawdz')][switch]$Sprawdz,
  [Parameter(Mandatory, ParameterSetName = 'Proba')][string]$Proba,
  [Parameter(Mandatory, ParameterSetName = 'Okresowo')][switch]$Okresowo
)
. (Join-Path $PSScriptRoot 'wspolne.ps1')
. (Join-Path $PSScriptRoot 'wspolne-archiwum.ps1')

$kod = 0; $pol = $null; $blokada = $null
function Zglos([string]$t, [int]$k = 0) { $script:kod = [Math]::Max($script:kod, $k); $script:raport += "$t`r`n"; Write-Output $t | Out-Host }
$raport = ''
function Update-Drugie {
  if (-not $ust.ArchiwumDrugie) { return }
  foreach ($w in @(Get-WpisyArchiwum $ust.Archiwum)) {
    try { if (Copy-DoDrugiego $ust $w ($tryb -eq 'Uzupelnij')) { Zglos "Drugie miejsce: dopisana $($w.Baza)" } } catch { Zglos "BŁĄD, drugie miejsce, $($w.Baza): $($_.Exception.Message)" 2 }
  }
  Update-Znaczniki
}
# Zgoda na usunięcie kompletów pada dopiero, gdy wpis leży w obu miejscach i obie sumy się zgadzają
function Update-Znaczniki {
  $f = Join-Path $ust.FolderKopii (Get-NazwaInstancji $ust.Instancja)
  if (-not [IO.Directory]::Exists($f)) { return }
  $czeka = { foreach ($d in [IO.Directory]::GetDirectories($f)) { Get-Komplety $d | Where-Object { $_.Zarchiwizowany -and $_.DrugieMiejsce -ne $ust.ArchiwumDrugie } } }
  if (-not @(& $czeka).Count) { return }
  $moja = $null
  try {
    if (-not $blokada) { $moja = Open-Blokada $f }
    foreach ($k in @(& $czeka)) {
      $dane = (@(Get-Pelna $k) + @(Get-Roznicowa $k | Where-Object { $_ }))[-1].Start
      $w = @(Get-WpisyArchiwum $ust.Archiwum | Where-Object { $_.Baza -ceq $k.Baza -and $_.Dane -eq $dane })
      $x = if ($w.Count) { Test-WpisArchiwum $ust $w[0] $false } else { 'nie ma tego stanu w archiwum' }
      if ($x) { Zglos "Nie usuwaj $($k.Folder): $x" 1; continue }
      $k.DrugieMiejsce = $ust.ArchiwumDrugie; Save-Komplet $k
      Zglos "W obu miejscach archiwum. $(Format-Zgoda $k)"
    }
  } catch { Zglos "Nie potwierdzono drugiego miejsca, komplety zostaw: $($_.Exception.Message)" 1 }
  finally { if ($moja) { $moja.Dispose() } }
}

try {
  $ust = Read-Konfiguracja $Konfiguracja
  if (-not $ust.Archiwum) { throw 'W konfiguracji brak ustawienia Archiwum' }
  $usunac = ''; $tryb = $PSCmdlet.ParameterSetName; $brak = ''; $oba = $true
  if ($tryb -ne 'Zaloz') {
    $brak = Test-MiejsceArchiwum $ust.Archiwum
    if ($brak) { if ($Okresowo) { Zglos "UWAGA: archiwum niedostępne, kontrola odłożona: $brak" 1 } else { throw "Archiwum niedostępne: $brak" } }
    $x = if ($ust.ArchiwumDrugie) { Test-MiejsceArchiwum $ust.ArchiwumDrugie }
    if ($x) {
      if ($tryb -eq 'Uzupelnij') { throw "Drugie miejsce archiwum niedostępne: $x" }
      Zglos "UWAGA: drugie miejsce archiwum niedostępne: $x. Po podłączeniu: -Uzupelnij" 1
      $ust.ArchiwumDrugie = ''; $oba = $false
    }
  }

  if (-not $brak) { switch ($tryb) {
    'Uzupelnij' { if (-not $ust.ArchiwumDrugie) { throw 'W konfiguracji brak ustawienia ArchiwumDrugie' } }

    'Zaloz' { foreach ($m in $ust.Archiwum, $ust.ArchiwumDrugie) { if ($m) { Zglos (New-MiejsceArchiwum $m) } } }

    'Lista' { Get-WpisyArchiwum $ust.Archiwum | Sort-Object Baza, Dane | Format-Table Baza, Firma, @{ n = 'Dane z'; e = { (Get-Lokalnie $_.Dane).ToString('yyyy-MM-dd HH:mm') } }, WersjaSql, @{ n = 'MB'; e = { [Math]::Round($_.Rozmiar / 1MB, 1) } }, Sprawdzono, Proba -AutoSize }

    'Dodaj' {
      $pol = Connect-Sql $ust.Instancja
      $b = @(Invoke-Sql $pol 'SELECT name FROM sys.databases WHERE name = @b AND state = 0 AND database_id > 4' @{ b = $Dodaj })
      if (-not $b.Count) { throw "Nie ma działającej bazy '$Dodaj'" }
      $w = Add-DoArchiwumZBazy $pol $ust ([string]$b[0].name) $Firma
      Zglos "Zarchiwizowana: $($w.Folder)"
    }

    'Komplet' {
      # Ta sama blokada co nocny bieg: retencja nie może teraz ruszyć tych plików
      $f = Join-Path $ust.FolderKopii (Get-NazwaInstancji $ust.Instancja)
      $blokada = Open-Blokada $f
      $d = [IO.Path]::GetFullPath($DodajKomplet).TrimEnd('\')
      if (-not $d.StartsWith("$f\", [StringComparison]::OrdinalIgnoreCase)) { throw "Komplet musi leżeć w $f" }
      $k = @(Get-Komplety (Split-Path $d) | Where-Object { $_.Folder -eq $d -and $_.Dobry })
      if (-not $k.Count) { throw "To nie jest sprawdzony komplet: $d" }
      $k = $k[0]
      $pol = Connect-Sql $ust.Instancja
      $kopie = @(Get-Pelna $k) + @(Get-Roznicowa $k | Where-Object { $_ })
      $w = Add-DoArchiwumZPlikow $pol $ust $k.Baza $Firma $kopie @($kopie | ForEach-Object { Join-Path $k.Folder $_.Plik })
      $k.Zarchiwizowany = [DateTime]::UtcNow.ToString('o')
      Save-Komplet $k
      Zglos "Zarchiwizowana: $($w.Folder)"
      if ($oba -and -not $ust.ArchiwumDrugie) { $usunac = Format-Zgoda $k } elseif (-not $oba) { Zglos "Nie usuwaj $d, dopóki -Uzupelnij nie zapisze drugiego miejsca." 1 }
    }

    'Sprawdz' { foreach ($w in @(Get-WpisyArchiwum $ust.Archiwum)) { $x = Test-WpisArchiwum $ust $w $oba; if ($x) { Zglos "BŁĄD $($w.Baza): $x" 2 } else { Zglos "OK $($w.Baza) $($w.Folder)" } } }

    'Proba' {
      $w = @(Get-WpisyArchiwum $ust.Archiwum | Where-Object Baza -eq $Proba)
      if (-not $w.Count) { throw "Brak '$Proba' w archiwum" }
      $pol = Connect-Sql $ust.Instancja
      foreach ($x in $w) { Invoke-ProbaArchiwum $pol $ust $x; Zglos "Próba udana: $($x.Baza), $($x.Folder)" }
    }

    'Okresowo' {
      Update-Drugie
      $teraz = [DateTime]::UtcNow
      foreach ($w in @(Get-WpisyArchiwum $ust.Archiwum)) {
        try {
          if (-not $w.Sprawdzono -or ($teraz - (Get-Lokalnie $w.Sprawdzono).ToUniversalTime()).TotalDays -ge 28) {
            $x = Test-WpisArchiwum $ust $w $oba
            if ($x) { throw $x }
            Zglos "Sumy zgodne: $($w.Baza)"
          }
          if (-not $w.Proba -or ($teraz - (Get-Lokalnie $w.Proba).ToUniversalTime()).TotalDays -ge 365) {
            if (-not $pol) { $pol = Connect-Sql $ust.Instancja }
            if (Test-AdminSql $pol) { Invoke-ProbaArchiwum $pol $ust $w; Zglos "Próba udana: $($w.Baza)" }
            else { Zglos "UWAGA $($w.Baza): zaległa próba odtworzenia. Administrator SQL: archiwum.ps1 -Konfiguracja $Konfiguracja -Proba '$($w.Baza.Replace("'", "''"))'" 1 }
          }
        } catch { Zglos "BŁĄD $($w.Baza) ($($w.Folder)): $(Get-BladSql $_)" 2 }
      }
    }
  }
  if ($tryb -in 'Dodaj','Komplet','Uzupelnij') { Update-Drugie }
  if ($usunac -and $kod -lt 2) { Zglos $usunac }
  foreach ($x in @(Write-Spis $ust)) { Zglos "BŁĄD: $x" 2 } }
} catch { Zglos "BŁĄD: $(Get-BladSql $_)" 2 }
finally { if ($pol) { $pol.Dispose() }; if ($blokada) { $blokada.Dispose() } }

if ($Okresowo) {
  try { [Diagnostics.EventLog]::WriteEntry('mssql-kopie', "Archiwum, kod $kod`r`n$raport".Substring(0, [Math]::Min(30000, "Archiwum, kod $kod`r`n$raport".Length)), $(if ($kod -ge 2) { 'Error' } elseif ($kod) { 'Warning' } else { 'Information' }), 200 + $kod) } catch { }
}
exit $kod
