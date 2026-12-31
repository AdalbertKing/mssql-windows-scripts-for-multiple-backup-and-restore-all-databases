@echo off
title Przywracanie baz SQL z zaufanego pakietu
rem Przeciagnij folder z kopiami na ten plik albo kliknij i wklej sciezke. Z folderu kopii nic nie jest uruchamiane.
set "MSSQL_KOPIE_ODTWORZ=%~dp0odtworz.ps1"
set "MSSQL_KOPIE_FOLDER=%~1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([Management.Automation.WildcardPattern]::Escape($env:MSSQL_KOPIE_ODTWORZ)) -Folder $env:MSSQL_KOPIE_FOLDER; exit $LASTEXITCODE"
exit /b %ERRORLEVEL%
