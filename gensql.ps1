#requires -Version 5.1
# Tworzy skrypt odtworzenia jednej bazy: z wybranego dnia, pod inną nazwą, w innym folderze. Niczego nie odtwarza.
param(
  [Parameter(Mandatory)][string]$Konfiguracja,
  [Parameter(Mandatory)][string]$Baza,
  [string]$Data,        # 2026-12-28 (stan na koniec dnia) albo '2026-12-28 14:00'; puste = najnowszy
  [string]$JakoNazwa,   # wymaga -Folder
  [string]$Folder,
  [string]$Wyjscie
)
. (Join-Path $PSScriptRoot 'wspolne.ps1')
$ust = Read-Konfiguracja $Konfiguracja
$f = Join-Path $ust.FolderKopii (Get-NazwaInstancji $ust.Instancja)
$do = [DateTime]::MaxValue
if ($Data) {
  # Tylko zapis rok-miesiąc-dzień: 05.01.2027 zostałoby po cichu odczytane jako 1 maja
  if (-not [DateTime]::TryParseExact($Data.Trim(), [string[]]('yyyy-MM-dd', 'yyyy-MM-dd HH:mm', 'yyyy-MM-dd HH:mm:ss', 'yyyy-MM-dd HH:mm:ss.fff'), [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$do)) { throw "Data w postaci 2026-12-28 albo '2026-12-28 14:00', jest '$Data'" }
  if ($Data.Trim() -match '^\d{4}-\d\d-\d\d$') { $do = $do.AddDays(1).AddTicks(-1) }
}
$wszystkie = @([IO.Directory]::GetDirectories($f) | ForEach-Object { Get-Komplety $_ })
# Dokładna nazwa ma pierwszeństwo. Inna wielkość liter tylko wtedy, gdy pasuje dokładnie jedna baza.
if (-not @($wszystkie | Where-Object { $_.Baza -ceq $Baza }).Count) {
  $nazwy = @($wszystkie | Where-Object { $_.Baza -eq $Baza } | ForEach-Object { $_.Baza } | Sort-Object -Unique -CaseSensitive)
  if ($nazwy.Count -gt 1) { throw "Nazwa '$Baza' pasuje do kilku baz: $($nazwy -join ', '). Podaj dokładną." }
  if ($nazwy.Count) { $Baza = $nazwy[0] }
}
$k = @($wszystkie |
    Where-Object { $_.Dobry -and $_.Baza -ceq $Baza -and (Get-Lokalnie (Get-Pelna $_).Start) -le $do } | Sort-Object { Get-Kolejnosc $_ })
foreach ($x in $script:Nieczytelne) { Write-Warning "Nieczytelny komplet.json, komplet pominięty: $x" }
if (-not $k.Count) { throw "Brak kopii bazy '$Baza'$(if ($Data) { " z okresu do $Data" })." }
$k = $k[-1]
$cel = if ($JakoNazwa) { $JakoNazwa } else { $k.Baza }
# Bez folderu skrypt wskazywałby pliki oryginalnej bazy, a REPLACE mógłby je nadpisać
if ($cel -cne $k.Baza -and -not $Folder) { throw "Inna nazwa bazy ($cel) wymaga parametru -Folder: osobnego folderu na jej pliki." }
if (-not $Wyjscie) { $Wyjscie = Join-Path (Get-Location -PSProvider FileSystem).ProviderPath "restore_$(Get-NazwaFolderu $cel).sql" }
$p = Get-Pozycja $k $cel $do
Write-Sql $Wyjscie (Get-SkryptRestore @($p) "Odtworzenie bazy $(Format-Komentarz $k.Baza) jako $(Format-Komentarz $cel), SQL $($k.WersjaSql)." $Folder.TrimEnd('\'))
"$($p.Opis)`r`nSkrypt: $Wyjscie"
