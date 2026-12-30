# Uruchamiany przez test-system.ps1 jako zadanie SYSTEM: jakie prawa w SQL ma naprawdę ten proces.
. (Join-Path (Split-Path $PSScriptRoot) 'wspolne.ps1')
$c = Connect-Sql '.\KOPIETEST'
$r = @(Invoke-Sql $c "SELECT IS_SRVROLEMEMBER('sysadmin') AS a, SUSER_SNAME() AS n, HAS_PERMS_BY_NAME(NULL, NULL, 'CONTROL SERVER') AS c")[0]
$w = @("login $($r.n); sysadmin $($r.a); CONTROL SERVER $($r.c)")
$w += Invoke-Sql $c "SELECT t.name, t.type, t.usage, CASE WHEN p.sid IS NULL THEN '' ELSE 'LOGIN W SQL' END AS l FROM sys.login_token t LEFT JOIN sys.server_principals p ON p.sid = t.sid ORDER BY 1" | ForEach-Object { "  $($_.name) | $($_.type) | $($_.l)" }
[IO.File]::WriteAllLines('D:\sqltest\token.txt', [string[]]$w)
