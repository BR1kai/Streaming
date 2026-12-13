@echo off
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0copiar_grabaciones.ps1" -Diagnostico
echo.
pause
