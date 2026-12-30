# Czy prawa z uprawnienia.sql wystarczają bez sysadmin. Połączenie udaje login SYSTEM (EXECUTE AS LOGIN),
# więc działa tylko z prawami tego loginu, bez grup, które ma prawdziwy proces SYSTEM.
. (Join-Path $PSScriptRoot 'pomoc.ps1')
$tag = "prawa_$(Get-Date -Format HHmmss)"; $f = "$T\kopie\$tag"; [void][IO.Directory]::CreateDirectory($f)
$u = (New-Object Security.Principal.SecurityIdentifier 'S-1-5-18').Translate([Security.Principal.NTAccount]).Value
function Proba([string]$Opis, [scriptblock]$Co) { try { [void](& $Co); '' } catch { Get-BladSql $_ } }
function Jako-System { $c = Connect-Sql $Inst; [void](Invoke-Sql $c "EXECUTE AS LOGIN = $(Format-Tekst $u)"); $c }

Usun-Bazy
if (@(Sql 'SELECT 1 AS x FROM sys.server_principals WHERE name = @u' @{ u = $u }).Count) { [void](Sql "REVOKE CREATE ANY DATABASE FROM $(Format-Nazwa $u)") }
foreach ($b in 'model','master','msdb') { [void](Sql "EXEC $b.sys.sp_executesql N'IF USER_ID(@u) IS NOT NULL EXEC(''DROP USER [''+@u+'']'')', N'@u sysname', @u" @{ u = $u }) }
Nowa-Baza 'prawa'
$s = Jako-System
$r = @(Invoke-Sql $s "SELECT IS_SRVROLEMEMBER('sysadmin') AS a, SUSER_SNAME() AS n")[0]
Sprawdz "połączenie jako $($r.n), sysadmin = $($r.a)" ($r.n -eq $u -and $r.a -eq 0)
$x = Proba '' { New-Kopia $s 'prawa' "$f\1.bak" 'pelna' }
Sprawdz 'bez praw: kopia odrzucona' ($x -match '\[(262|916)\]') $x; "   $x"
$s.Dispose()

Sprawdz 'uprawnienia.sql' ((Uruchom-Sql "$Repo\uprawnienia.sql") -eq 0) $script:Wyjscie
Nowa-Baza 'nowa po nadaniu'
$s = Jako-System
foreach ($b in 'prawa','nowa po nadaniu','master','msdb') {
  $script:o = $null
  $x = Proba '' { $script:o = New-Kopia $s $b "$f\$b.bak" 'pelna' }
  Sprawdz "pełna z VERIFYONLY i nagłówkiem: $b" ($x -eq '') $x
  if ($b -notin 'master','msdb') {
    $g = @(Invoke-Sql $s 'SELECT CONVERT(nvarchar(36), differential_base_guid) AS g FROM sys.master_files WHERE database_id = DB_ID(@b) AND type = 0' @{ b = $b })
    Sprawdz "punkt odniesienia widoczny i zgodny: $b" ($g.Count -eq 1 -and $g[0].g -eq $script:o.Guid)
    $x = Proba '' { $script:r = New-Kopia $s $b "$f\$b.r.bak" 'roznicowa' $script:o.Guid }
    Sprawdz "różnicowa: $b" ($x -eq '' -and -not $script:r.ZlaPodstawa) $x
    $x = Proba '' { Invoke-Sql $s "EXEC $(Format-Nazwa $b).sys.sp_executesql N'SELECT SUM(CAST(FILEPROPERTY(name, ''SpaceUsed'') AS bigint)) AS b FROM sys.database_files WHERE type = 0'" }
    Sprawdz "zajęte miejsce: $b" ($x -eq '') $x
  }
}
$x = Proba '' { Invoke-Sql $s 'SELECT TOP 1 * FROM [prawa].dbo.t' }
Sprawdz 'dane w tabelach niedostępne' ($x -match '\[229\]') $x
$x = Proba '' { Invoke-Sql $s "RESTORE DATABASE [prawa] FROM DISK = N'$f\prawa.bak' WITH REPLACE" }
Sprawdz 'nadpisanie istniejącej bazy niedozwolone' ($x -match '\[3110\]') $x
$x = Proba "" { . (Join-Path $Repo "wspolne-archiwum.ps1"); Invoke-ProbaArchiwum $s @{ FolderProby = "$T\proba" } $null }
Sprawdz "próba archiwum odmawia, zanim cokolwiek odtworzy" ($x -match "administrator SQL") $x
# Baza odtworzona z pliku sprzed nadania praw
[void](Sql "EXEC [prawa].sys.sp_executesql @s" @{ s = "DROP USER $(Format-Nazwa $u)" })
$x = Proba '' { New-Kopia $s 'prawa' "$f\2.bak" 'pelna' }
Sprawdz 'baza bez użytkownika: błąd, który bieg rozpoznaje' ($x -match '\[(262|916|15247)\]') $x; "   $x"
$s.Dispose()
Usun-Bazy
Koniec
