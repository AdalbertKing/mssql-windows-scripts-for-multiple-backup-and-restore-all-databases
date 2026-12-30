@echo off
rem ver 4.0  uzycie: backupall.bat NAZWA_KONFIGURACJI   np. backupall.bat INSERTGT
rem Kod wyjscia: 0 dobrze, 1 ostrzezenie, 2 blad bazy, 3 bieg sie nie odbyl
if "%~1"=="" (echo Uzycie: backupall.bat NAZWA_KONFIGURACJI & exit /b 3)
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0backupall.ps1" -Konfiguracja "%~1"
exit /b %ERRORLEVEL%
