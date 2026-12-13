@echo off
cd /d "%~dp0"
echo Ultimas lineas del registro del copiador:
echo.
powershell -NoProfile -Command "if (Test-Path copiar.log) { Get-Content copiar.log -Tail 25 -Encoding UTF8 } else { 'Todavia no hay registro.' }"
echo.
echo Estado que lee la guia (atem_estado.json):
powershell -NoProfile -Command "if (Test-Path atem_estado.json) { Get-Content atem_estado.json -Encoding UTF8 } else { 'No existe.' }"
echo.
pause
