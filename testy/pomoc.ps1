# Wspólne dla testów. Działa tylko na instancji testowej KOPIETEST.
. (Join-Path (Split-Path $PSScriptRoot) 'wspolne.ps1')
$Repo = Split-Path $PSScriptRoot
$T = 'D:\sqltest'; $Inst = '.\KOPIETEST'
$script:Dobre = 0; $script:Zle = 0
$pol = Connect-Sql $Inst
if ((@(Invoke-Sql $pol "SELECT CONVERT(nvarchar(100), SERVERPROPERTY('InstanceName')) AS i")[0]).i -ne 'KOPIETEST') { throw 'To nie jest instancja testowa' }
# Sama nazwa nie wystarcza: instancja musi działać na tym komputerze i trzymać pliki w folderze testów
$x = @(Invoke-Sql $pol "SELECT CONVERT(nvarchar(128), SERVERPROPERTY('MachineName')) AS m, CONVERT(nvarchar(260), SERVERPROPERTY('InstanceDefaultDataPath')) AS p, (SELECT physical_name FROM sys.master_files WHERE database_id = 1 AND file_id = 1) AS s")[0]
if ($x.m -ne $env:COMPUTERNAME) { throw "Instancja działa na $($x.m), a test na $env:COMPUTERNAME" }
foreach ($p in $x.p, $x.s) { if (-not "$p".StartsWith("$T\", [StringComparison]::OrdinalIgnoreCase)) { throw "Instancja trzyma pliki poza ${T}: $p" } }

function Sprawdz([string]$Opis, [bool]$Warunek, $Szczegol = '') {
  if ($Warunek) { $script:Dobre++; "  ok   $Opis" | Out-Host } else { $script:Zle++; "  ZLE  $Opis   $Szczegol" | Out-Host }
}
function Koniec { "WYNIK: dobre $script:Dobre, zle $script:Zle" | Out-Host; exit ([int]($script:Zle -gt 0)) }
function Sql([string]$s, $p = @{}) { Invoke-Sql $pol $s $p }

# Bazy, których pliki nie leżą w folderach zakładanych przez testy, są cudze: test się przerywa i niczego nie kasuje
function Get-CudzeBazy {
  @(Sql 'SELECT d.name, f.physical_name AS p FROM sys.databases d LEFT JOIN sys.master_files f ON f.database_id = d.database_id WHERE d.database_id > 4' |
      Where-Object { $p = "$($_.p)"; -not @("$T\dane\", "$T\proba\", "$T\ndf_" | Where-Object { $p.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }).Count } | ForEach-Object { [string]$_.name } | Sort-Object -Unique)
}
function Usun-Bazy {
  $c = @(Get-CudzeBazy); if ($c.Count) { throw "Na instancji są bazy spoza testów: $($c -join ', '). Test przerwany, nic nie skasowano" }
  foreach ($b in @(Sql 'SELECT name, state FROM sys.databases WHERE database_id > 4')) {
    $n = Format-Nazwa $b.name
    if ($b.state -eq 0) { [void](Sql "ALTER DATABASE $n SET READ_WRITE WITH ROLLBACK IMMEDIATE; ALTER DATABASE $n SET SINGLE_USER WITH ROLLBACK IMMEDIATE") }
    if ($b.state -eq 6) { [void](Sql "ALTER DATABASE $n SET ONLINE") }
    [void](Sql "DROP DATABASE $n")
  }
}
function Nowa-Baza([string]$Nazwa, [int]$Wierszy = 200) {
  $n = Format-Nazwa $Nazwa
  $g = [guid]::NewGuid().ToString('N').Substring(0, 12)
  [void](Sql "CREATE DATABASE $n ON (NAME = N'dane', FILENAME = N'$T\dane\$g.mdf') LOG ON (NAME = N'log', FILENAME = N'$T\dane\$g.ldf') COLLATE Polish_CI_AS")
  [void](Sql "ALTER DATABASE $n SET RECOVERY SIMPLE")
  [void](Sql "EXEC $n.sys.sp_executesql N'CREATE TABLE dbo.t (id int IDENTITY PRIMARY KEY, x nvarchar(200) NOT NULL, w uniqueidentifier NOT NULL DEFAULT NEWID())'")
  Dopisz $Nazwa $Wierszy
}
function Dopisz([string]$Nazwa, [int]$Ile = 20) {
  [void](Sql "EXEC $(Format-Nazwa $Nazwa).sys.sp_executesql N'INSERT dbo.t (x) SELECT TOP (@i) N''zażółć '' + CONVERT(nvarchar(36), NEWID()) FROM sys.all_objects a CROSS JOIN sys.all_objects b; UPDATE TOP (5) dbo.t SET x = x + N''!'' WHERE LEN(x) < 150', N'@i int', @i" @{ i = $Ile })
}
function Odcisk([string]$Nazwa) {
  $w = @(Sql "SELECT id, x, w FROM $(Format-Nazwa $Nazwa).dbo.t ORDER BY id" | ForEach-Object { "$($_.id)|$($_.x)|$($_.w)" })
  "$($w.Count):" + (Get-Skrot ($w -join "`n"))
}
# Konfiguracja testu w osobnym folderze
function Nowa-Konfiguracja([string]$Nazwa, [hashtable]$Zmiany = @{}) {
  $f = "$T\kopie\$Nazwa"
  $k = @{ Instancja = $Inst; FolderKopii = $f; FolderProby = "$T\proba"; Dziennik = "$T\dziennik\$Nazwa"; BazySystemowe = $false; Komplety = 2; PelnaDzien = "$((Get-Date).AddDays(3).DayOfWeek)" }
  foreach ($z in $Zmiany.Keys) { $k[$z] = $Zmiany[$z] }
  [void][IO.Directory]::CreateDirectory("$T\ustawienia")
  $w = foreach ($n in $k.Keys) {
    $v = $k[$n]
    $v = if ($v -is [bool]) { "`$$v" } elseif ($v -is [int]) { "$v" } elseif ($v -is [array]) { '@(' + ((@($v) | ForEach-Object { "'" + $_.Replace("'", "''") + "'" }) -join ',') + ')' } else { "'" + "$v".Replace("'", "''") + "'" }
    "  $n = $v"
  }
  $p = "$T\ustawienia\$Nazwa.psd1"
  [IO.File]::WriteAllText($p, "@{`r`n" + ($w -join "`r`n") + "`r`n}", $script:Utf8)
  $p
}
function Bieg([string]$Konf) {
  $script:Wyjscie = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$Repo\backupall.ps1" -Konfiguracja $Konf 2>&1 | Out-String
  $LASTEXITCODE
}
function Stan([string]$Folder) { Read-Json "$Folder\KOPIETEST\STAN.json" }
function Komplety([string]$Folder, [string]$Baza) { @(Get-Komplety "$Folder\KOPIETEST\$(Get-NazwaFolderu $Baza)" | Sort-Object { $p = Get-Pelna $_; if ($p) { $p.Start } else { '' } }) }
# Udaje, że kopie bazy powstały $Dni wcześniej
function Postarz([string]$Folder, [string]$Baza, [int]$Dni) {
  foreach ($k in (Komplety $Folder $Baza)) {
    foreach ($c in $k.Kopie) { $c.Start = [DateTime]::Parse($c.Start, [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind').AddDays(-$Dni).ToString('o') }
    Save-Komplet $k
  }
}
function Uruchom-Sql([string]$Plik, [switch]$Nadpisz) {
  if ($Nadpisz) {
    $x = [IO.File]::ReadAllText($Plik).Replace('@nadpisz bit = 0', '@nadpisz bit = 1')
    $Plik = "$T\nadpisz.sql"; [IO.File]::WriteAllText($Plik, $x, [Text.Encoding]::Unicode)
  }
  $script:Wyjscie = & sqlcmd.exe -S $Inst -E -b -x -i $Plik 2>&1 | Out-String
  $LASTEXITCODE
}
