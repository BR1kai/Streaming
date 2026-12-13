@echo off
cd /d "%~dp0"
powershell -NoProfile -Command "if (Test-Path copiar.log) { Get-Content copiar.log -Tail 25 -Encoding UTF8 } else { \"Todavia no hay registro.\" }"
echo.
pause
