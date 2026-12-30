@echo off
rem uzycie: uruchom-kopie.bat NAZWA_KONFIGURACJI   Uruchamia zadanie kopii bez praw administratora i czeka na wynik.
if "%~1"=="" (echo Uzycie: uruchom-kopie.bat NAZWA_KONFIGURACJI & exit /b 3)
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0uruchom-kopie.ps1" -Konfiguracja "%~1"
exit /b %ERRORLEVEL%
