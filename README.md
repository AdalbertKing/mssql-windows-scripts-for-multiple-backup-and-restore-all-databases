# Backup and restore of all MSSQL databases (Windows), version 4.1

Scheduled full and differential backups of every database on a local SQL Server instance, Express included.
After each run you get ready-made SQL scripts that restore what was just backed up.

**Instrukcja po polsku: [INSTRUKCJA.md](INSTRUKCJA.md).** Script messages are in Polish.

- One scheduled task. For each database the script decides: full or differential. A new database gets a full backup first.
- Every backup is made `WITH CHECKSUM` and checked with `RESTORE VERIFYONLY` before it counts.
- Before a differential, the script checks that its base is our own full backup, not one made by another program.
- Retention removes only whole, superseded sets, after the new full backup has been verified.
- `restoreall.sql` for the whole instance, `restore.sql` per database, `restore-proba.sql` for a test restore under another name.
- `ODTWORZ.bat` (one database) and `ODTWORZ-WSZYSTKO.bat` (all or selected): double-click, guided restore, works from a moved folder
  on a new server without this package installed. `CZYTAJ-TO.txt` next to them lists the folders and steps.
  After ransomware use `ODTWORZ-Z-FOLDERU.bat` from a clean copy of this package: it runs nothing from the backup folder.
- Long-term archive for databases no longer in use, and a one-time import of raw mdf/ldf files.
- Backups use Windows authentication only: no passwords in files. The task runs as SYSTEM and limits its SQL session to backup rights.

Requirements: Windows PowerShell 5.1, SQL Server on the same machine. Tested on SQL Server 2019 Express.

## Version 3.5

The previous version (sqlcmd and .bat, remote instances, `attach` scripts, `copy_mdf.bat`) is kept under the tag `v3.5`.
Version 4.0 keeps its model but not its parameters or folder layout. It was based on scripts by
[Paul Hewson](https://www.sqlserversnippets.com/2013/10/generate-scripts-to-attach-multiple.html) and
[Greg Robidoux](https://www.mssqltips.com/sqlservertip/1070/simple-script-to-backup-all-sql-server-databases/).

WOJCIECH KROL, lurk@lurk.com.pl
