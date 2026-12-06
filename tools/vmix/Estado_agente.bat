@echo off
cd /d "%~dp0"
echo Ultimas lineas del registro del agente:
echo.
powershell -NoProfile -Command "if (Test-Path agente.log) { Get-Content agente.log -Tail 25 -Encoding UTF8 } else { 'Todavia no hay registro.' }"
echo.
pause
