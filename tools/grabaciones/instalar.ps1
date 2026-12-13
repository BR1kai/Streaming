# Deja el copiador arrancando al iniciar sesión, oculto, y lo pone en marcha.
$ErrorActionPreference = 'Stop'
$aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
$vbs = Join-Path ([Environment]::GetFolderPath('Startup')) 'Copiar grabaciones ATEM.vbs'
$ps1 = Join-Path $aqui 'copiar_grabaciones.ps1'
$linea = 'CreateObject("Wscript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""' + $ps1 + '""", 0, False'
Set-Content -Path $vbs -Value $linea -Encoding ASCII
Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*copiar_grabaciones.ps1*' -and $_.ProcessId -ne $PID } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Start-Process wscript.exe -ArgumentList ('"' + $vbs + '"')
Write-Host 'Listo. El copiador ya está en marcha, oculto, y arrancará solo cada vez que inicies sesión.'
