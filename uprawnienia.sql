-- Prawa dla konta SYSTEM, na którym działa zadanie kopii. Uruchamia administrator SQL (sysadmin).
-- Bez roli sysadmin i bez prawa odczytu tabel. Można uruchamiać wielokrotnie.
SET NOCOUNT ON;
USE master;
DECLARE @sid varbinary(85) = 0x010100000000000512000000;   -- SYSTEM; nazwa zależy od języka Windows
DECLARE @login sysname = SUSER_SNAME(@sid), @q nvarchar(300), @sql nvarchar(max), @db sysname, @zle int = 0;
IF IS_SRVROLEMEMBER('sysadmin') <> 1 BEGIN RAISERROR(N'Potrzebna rola sysadmin.', 16, 1); RETURN; END
SET @q = QUOTENAME(@login);

IF NOT EXISTS (SELECT 1 FROM sys.server_principals WHERE sid = @sid)
  EXEC(N'CREATE LOGIN ' + @q + N' FROM WINDOWS;');
-- RESTORE VERIFYONLY i HEADERONLY wymagają CREATE DATABASE
EXEC(N'GRANT CREATE ANY DATABASE TO ' + @q + N';');

DECLARE k CURSOR LOCAL STATIC FOR
  SELECT name FROM sys.databases WHERE state = 0 AND is_in_standby = 0 AND source_database_id IS NULL AND name <> N'tempdb';
OPEN k; FETCH NEXT FROM k INTO @db;
WHILE @@FETCH_STATUS = 0
BEGIN
  IF DATABASEPROPERTYEX(@db, 'Updateability') = 'READ_ONLY'
    PRINT @db + N': tylko do odczytu, pominięta';
  ELSE
  BEGIN
    SET @sql = N'USE ' + QUOTENAME(@db) + N';
      DECLARE @u sysname = (SELECT name FROM sys.database_principals WHERE sid = @sid);
      IF @u IS NULL BEGIN EXEC(N''CREATE USER '' + @q + N'' FOR LOGIN '' + @q + N'';''); SET @u = @login; END
      IF @u <> N''dbo'' EXEC sp_addrolemember N''db_backupoperator'', @u;';
    BEGIN TRY
      EXEC sp_executesql @sql, N'@sid varbinary(85), @q nvarchar(300), @login sysname', @sid, @q, @login;
      PRINT @db + N': OK';
    END TRY
    BEGIN CATCH
      SET @zle = @zle + 1; PRINT @db + N': BŁĄD ' + ERROR_MESSAGE();
    END CATCH
  END
  FETCH NEXT FROM k INTO @db;
END
CLOSE k; DEALLOCATE k;
IF @zle > 0 RAISERROR(N'Bazy bez nadanych praw: %d', 16, 1, @zle);
