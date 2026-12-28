@echo off
rem Fensterwerk: Windows einrichten. Fragt einmal nach Administratorrechten.
powershell -NoProfile -ExecutionPolicy Bypass -Command "$p = Start-Process powershell -Verb RunAs -Wait -PassThru -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File %~dp0einrichten.ps1'; exit $p.ExitCode"
if errorlevel 1 (echo Das Einrichten ist fehlgeschlagen. / Setup failed.) else (echo Windows ist eingerichtet. / Windows is set up.)
pause
