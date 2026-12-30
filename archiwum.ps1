#requires -Version 5.1
# Archiwum nieużywanych baz. Ten skrypt nigdy niczego z archiwum nie kasuje.
#   -Dodaj BAZA            baza, która jeszcze działa (pełna COPY_ONLY, nie rusza różnicowych)
#   -DodajKomplet FOLDER   baza, której już nie ma: ostatni komplet z folderu kopii (polecenie podaje nocny bieg)
#   -SprawdzKomplet FOLDER czy ten komplet można ręcznie usunąć: sprawdza teraz archiwum i porównuje je z plikami kompletu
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
  [Parameter(Mandatory, ParameterSetName = 'Zgoda')][string]$SprawdzKomplet,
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
    try { if (Copy-DoDrugiego $ust $w) { Zglos "Drugie miejsce: dopisana $($w.Baza)" } } catch { Zglos "BŁĄD, drugie miejsce, $($w.Baza): $($_.Exception.Message)" 2 }
  }
}
# Ta sama blokada co nocny bieg: retencja nie może teraz ruszyć tych plików
function Open-Komplet([string]$Folder) {
  $f = Join-Path $ust.FolderKopii (Get-NazwaInstancji $ust.Instancja)
  $script:blokada = Open-Blokada $f
  $d = [IO.Path]::GetFullPath($Folder).TrimEnd('\')
  if (-not $d.StartsWith("$f\", [StringComparison]::OrdinalIgnoreCase)) { throw "Komplet musi leżeć w $f" }
  $k = @(Get-Komplety (Split-Path $d) | Where-Object { $_.Folder -eq $d -and $_.Dobry })
  if (-not $k.Count) { throw "To nie jest sprawdzony komplet: $d" }
  # Przed jakimkolwiek zapisem: Get-Komplety pomija brakujące pliki, więc Save-Komplet zatarłby ślad po nich
  if ($k[0].Brakuje.Count) { throw "W komplecie brakuje plików: $($k[0].Brakuje -join ', '). Przywróć je. Nie usuwaj: $d" }
  foreach ($m in $ust.Archiwum, $ust.ArchiwumDrugie) { if ($m -and ([IO.Path]::GetFullPath($m).TrimEnd('\') + '\').StartsWith("$d\", [StringComparison]::OrdinalIgnoreCase)) { throw "Archiwum $m leży w tym komplecie. Nie usuwaj: $d" } }
  $k[0]
}
# Jedyne miejsce, które mówi, że komplet można usunąć. Zgoda nie jest zapisywana: wynika z kontroli zrobionej teraz
function Write-Zgoda($Komplet) {
  $x = Test-DoUsuniecia $ust $Komplet
  if ($x) { Zglos "Nie usuwaj $($Komplet.Folder): $x" 2 } else { Zglos (Format-Zgoda $ust $Komplet) }
}

try {
  $ust = Read-Konfiguracja $Konfiguracja
  if (-not $ust.Archiwum) { throw 'W konfiguracji brak ustawienia Archiwum' }
  $tryb = $PSCmdlet.ParameterSetName; $brak = ''; $oba = $true
  if ($tryb -ne 'Zaloz') {
    $brak = Test-MiejsceArchiwum $ust.Archiwum
    if ($brak) { if ($Okresowo) { Zglos "UWAGA: archiwum niedostępne, kontrola odłożona: $brak" 1 } else { throw "Archiwum niedostępne: $brak" } }
    $x = if ($ust.ArchiwumDrugie) { Test-MiejsceArchiwum $ust.ArchiwumDrugie }
    if ($x) {
      if ($tryb -in 'Uzupelnij','Zgoda') { throw "Drugie miejsce archiwum niedostępne: $x" }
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
      $k = Open-Komplet $DodajKomplet
      $pol = Connect-Sql $ust.Instancja
      $kopie = @(Get-Pelna $k) + @(Get-Roznicowa $k | Where-Object { $_ })
      $w = Add-DoArchiwumZPlikow $pol $ust $k.Baza $Firma $kopie @($kopie | ForEach-Object { Join-Path $k.Folder $_.Plik })
      $k.Zarchiwizowany = [DateTime]::UtcNow.ToString('o')
      Save-Komplet $k
      Zglos "Zarchiwizowana: $($w.Folder)"
    }

    'Zgoda' { Write-Zgoda (Open-Komplet $SprawdzKomplet) }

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
  if ($tryb -eq 'Uzupelnij') {
    foreach ($w in @(Get-WpisyArchiwum $ust.Archiwum)) { $x = Test-WpisArchiwum $ust $w; if ($x) { Zglos "BŁĄD $($w.Baza): $x" 2 } }
  }
  if ($tryb -ne 'Zgoda') { foreach ($x in @(Write-Spis $ust)) { Zglos "BŁĄD: $x" 2 } }
  if ($tryb -eq 'Komplet') {
    if (-not $oba) { Zglos "Nie usuwaj $($k.Folder): drugie miejsce archiwum jest niedostępne. Po podłączeniu: -Uzupelnij, potem -SprawdzKomplet" 1 }
    elseif ($kod -ge 2) { Zglos "Nie usuwaj $($k.Folder): najpierw usuń błędy archiwum, potem -SprawdzKomplet" 2 }
    else { Write-Zgoda $k }
  } }
} catch { Zglos "BŁĄD: $(Get-BladSql $_)" 2 }
finally { if ($pol) { $pol.Dispose() }; if ($blokada) { $blokada.Dispose() } }

if ($Okresowo) {
  try { [Diagnostics.EventLog]::WriteEntry('mssql-kopie', "Archiwum, kod $kod`r`n$raport".Substring(0, [Math]::Min(30000, "Archiwum, kod $kod`r`n$raport".Length)), $(if ($kod -ge 2) { 'Error' } elseif ($kod) { 'Warning' } else { 'Information' }), 200 + $kod) } catch { }
}
exit $kod
