#requires -Version 5.1
# Jednorazowy import surowych plików mdf/ldf do archiwum. TYLKO na testowym SQL, nigdy na serwerze klienta.
# Pracuje na kopiach plików; źródło jest tylko czytane. Nieudane bazy trafiają do raportu.
# Kod wyjścia: 0 wszystkie zaliczone, 2 coś niezaliczone.
param(
  [Parameter(Mandatory)][string]$Konfiguracja,   # Instancja testowa, FolderProby, Archiwum
  [Parameter(Mandatory)][string]$Zrodlo,         # folder z kopiami plików mdf/ldf
  [Parameter(Mandatory)][string]$Raport,         # plik .csv z wynikiem
  [string[]]$Pomin = @(),                        # nazwy plików mdf bez rozszerzenia, np. żywe bazy
  [string]$Firma = ''
)
. (Join-Path $PSScriptRoot 'wspolne.ps1')
. (Join-Path $PSScriptRoot 'wspolne-archiwum.ps1')
$ust = Read-Konfiguracja $Konfiguracja
if (-not $ust.Archiwum -or -not $ust.FolderProby) { throw 'Potrzebne ustawienia Archiwum i FolderProby' }
$Zrodlo = [IO.Path]::GetFullPath($Zrodlo).TrimEnd('\')
foreach ($x in $ust.FolderProby, $ust.Archiwum) { if ("$x\".StartsWith("$Zrodlo\", [StringComparison]::OrdinalIgnoreCase)) { throw "Folder roboczy leży w źródle: $x" } }
$brak = Test-MiejsceArchiwum $ust.Archiwum; if ($brak) { throw "Archiwum niedostępne: $brak" }
$pol = Connect-Sql $ust.Instancja
$wyniki = @()

foreach ($m in [IO.Directory]::GetFiles($Zrodlo, '*.mdf') | Sort-Object) {
  $n = [IO.Path]::GetFileNameWithoutExtension($m)
  if ($Pomin -contains $n) { $wyniki += [pscustomobject]@{ baza = $n; wynik = 'POMINIETA'; dziennik = ''; folder = ''; komunikat = '' }; continue }
  $id = [guid]::NewGuid().ToString('N').Substring(0, 12); $tym = "import_${id}_PROBA"
  $f = Join-Path $ust.FolderProby "import_$id"
  $wynik = [pscustomobject]@{ baza = $n; wynik = 'BLAD'; dziennik = ''; folder = ''; komunikat = '' }
  $kopie = @()
  try {
    $zr = @($m)
    $ldf = @("${n}_log.ldf", "$n.ldf" | ForEach-Object { Join-Path $Zrodlo $_ } | Where-Object { [IO.File]::Exists($_) })
    if ($ldf.Count) { $zr += $ldf[0]; $wynik.dziennik = [IO.Path]::GetFileName($ldf[0]) } else { $wynik.dziennik = 'BRAK' }
    $suma = [int64](($zr | ForEach-Object { ([IO.FileInfo]$_).Length } | Measure-Object -Sum).Sum)
    if ((Get-WolneMiejsce $ust.FolderProby) -lt (2 * $suma + 50MB)) { throw 'Za mało miejsca w folderze próby' }
    [void][IO.Directory]::CreateDirectory($f)
    # Podłączenie wymaga pełnych praw do plików, także dla konta, które je zleca; dotyczy tylko tego folderu roboczego
    $usl = Get-NazwaInstancji $ust.Instancja; if ($usl -ne 'MSSQLSERVER') { $usl = "MSSQL`$$usl" }
    & icacls.exe $f /grant "NT SERVICE\${usl}:(OI)(CI)F" "$([Security.Principal.WindowsIdentity]::GetCurrent().Name):(OI)(CI)F" | Out-Null
    if ($LASTEXITCODE) { throw "icacls: $LASTEXITCODE ($f)" }
    foreach ($z in $zr) {
      $c = Join-Path $f ([IO.Path]::GetFileName($z)); $kopie += $c
      $we = [IO.File]::Open($z, 'Open', 'Read', 'Read'); $wy = [IO.File]::Open($c, 'CreateNew', 'Write', 'None')
      try { $s1 = (Copy-ZSuma $we $wy).Suma } finally { $wy.Dispose(); $we.Dispose() }
      if ((Get-SumaPliku $c) -ne $s1) { throw "Kopia pliku różni się od źródła: $z" }
    }
    # Baza z większą liczbą plików: SQL otworzyłby brakujące w ich oryginalnym miejscu, zmienił je, a DROP by je skasował.
    # Lista plików jest czytana z kopii mdf, bez podłączania.
    $wBazie = @(Invoke-Sql $pol "DBCC CHECKPRIMARYFILE ($(Format-Tekst $kopie[0]), 3) WITH NO_INFOMSGS")
    $sciezki = @($wBazie | ForEach-Object { ([string]$_.filename).Trim() })
    if ($wBazie.Count -gt 2) { throw "Baza ma $($wBazie.Count) pliki, import obsługuje mdf i jeden dziennik: $($sciezki -join ', ')" }
    if (-not $ldf.Count) { foreach ($s in $sciezki) { if ($s -match '\.ldf$' -and [IO.File]::Exists($s)) { throw "Brak kopii dziennika, a pod oryginalną ścieżką leży plik $s. Skopiuj go do źródła." } } }
    # Data danych: ostatnia zmiana pliku mdf w źródle
    $dane = [IO.File]::GetLastWriteTimeUtc($m).ToString('o')
    $pliki = @($kopie | ForEach-Object { "(FILENAME = $(Format-Tekst $_))" }) -join ', '
    [void](Invoke-Sql $pol "CREATE DATABASE $(Format-Nazwa $tym) ON $pliki FOR ATTACH")
    $poza = @(Invoke-Sql $pol 'SELECT physical_name AS p FROM sys.master_files WHERE database_id = DB_ID(@b)' @{ b = $tym } | ForEach-Object { [string]$_.p } | Where-Object { -not $_.StartsWith("$f\", [StringComparison]::OrdinalIgnoreCase) })
    if ($poza.Count) {
      # Odłączenie, nigdy DROP: te pliki nie są kopią
      [void](Invoke-Sql $pol 'EXEC sys.sp_detach_db @b' @{ b = $tym })
      throw "SQL otworzył pliki spoza folderu roboczego, baza odłączona: $($poza -join ', ')"
    }
    [void](Invoke-Sql $pol "DBCC CHECKDB ($(Format-Tekst $tym)) WITH NO_INFOMSGS")
    $w = Add-DoArchiwumZBazy $pol $ust $tym $Firma "import: $m" $dane $n
    $wynik.folder = $w.Folder
    Invoke-ProbaArchiwum $pol $ust $w
    $wynik.wynik = 'ZALICZONA'
  } catch { $wynik.komunikat = Get-BladSql $_ }
  finally {
    if ($pol.State -ne 'Open') { $pol.Open() }
    try { [void](Invoke-Sql $pol "IF DB_ID($(Format-Tekst $tym)) IS NOT NULL DROP DATABASE $(Format-Nazwa $tym)") } catch { $wynik.komunikat += " | sprzątanie: $(Get-BladSql $_)" }
    if ([IO.Directory]::Exists($f)) { try { [IO.Directory]::Delete($f, $true) } catch { $wynik.komunikat += " | sprzątanie: $($_.Exception.Message)" } }
  }
  $wyniki += $wynik
  "$($wynik.wynik) $n $($wynik.komunikat)"
}
$pol.Dispose()
$braki = @(Write-Spis $ust); $braki
Write-Plik $Raport (($wyniki | ConvertTo-Csv -NoTypeInformation -Delimiter ';') -join "`r`n")
$zle = @($wyniki | Where-Object wynik -eq 'BLAD').Count
"Zaliczone: $(@($wyniki | Where-Object wynik -eq 'ZALICZONA').Count), błędy: $zle. Raport: $Raport"
exit $(if ($zle -or $braki.Count) { 2 } else { 0 })
