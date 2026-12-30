#requires -Version 5.1
# Tworzy skrypt odtworzenia jednej bazy: z wybranego dnia, pod inną nazwą, w innym folderze. Niczego nie odtwarza.
param(
  [Parameter(Mandatory)][string]$Konfiguracja,
  [Parameter(Mandatory)][string]$Baza,
  [string]$Data,        # 2026-12-28 (stan na koniec dnia) albo '2026-12-28 14:00'; puste = najnowszy
  [string]$JakoNazwa,
  [string]$Folder,
  [string]$Wyjscie
)
. (Join-Path $PSScriptRoot 'wspolne.ps1')
$ust = Read-Konfiguracja $Konfiguracja
$f = Join-Path $ust.FolderKopii (Get-NazwaInstancji $ust.Instancja)
$do = [DateTime]::MaxValue
if ($Data) {
  $do = [DateTime]::Parse($Data, [Globalization.CultureInfo]::InvariantCulture)
  if ($Data.Trim() -match '^\d{4}-\d\d-\d\d$') { $do = $do.AddDays(1).AddTicks(-1) }
}
$k = @([IO.Directory]::GetDirectories($f) | ForEach-Object { Get-Komplety $_ } |
    Where-Object { $_.Dobry -and $_.Baza -eq $Baza -and (Get-Lokalnie (Get-Pelna $_).Start) -le $do } | Sort-Object { (Get-Pelna $_).Start })
if (-not $k.Count) { throw "Brak kopii bazy '$Baza'$(if ($Data) { " z okresu do $Data" })." }
$k = $k[-1]
$cel = if ($JakoNazwa) { $JakoNazwa } else { $k.Baza }
if (-not $Wyjscie) { $Wyjscie = Join-Path (Get-Location -PSProvider FileSystem).ProviderPath "restore_$(Get-NazwaFolderu $cel).sql" }
$p = Get-Pozycja $k $cel $do
Write-Sql $Wyjscie (Get-SkryptRestore @($p) "Odtworzenie bazy $(Format-Komentarz $k.Baza) jako $(Format-Komentarz $cel), SQL $($k.WersjaSql)." $Folder.TrimEnd('\') $true)
"$($p.Opis)`r`nSkrypt: $Wyjscie"
