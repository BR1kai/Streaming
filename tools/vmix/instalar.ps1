# Instala el agente: guarda la clave de la guía (cifrada para este usuario de Windows) y lo deja arrancando al iniciar sesión, oculto.
$ErrorActionPreference = 'Stop'
$aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
Write-Host 'Escribe la clave de la guía y pulsa Intro (no se muestra al escribir):'
$s = Read-Host -AsSecureString
if ($s.Length -lt 1) { Write-Host 'No has escrito nada.'; exit 1 }
$s | ConvertFrom-SecureString | Set-Content -Path (Join-Path $aqui 'clave.dat') -Encoding ASCII
$vbs = Join-Path ([Environment]::GetFolderPath('Startup')) 'Agente vMix Guia BCN.vbs'
$ps1 = Join-Path $aqui 'agente.ps1'
$linea = 'CreateObject("Wscript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""' + $ps1 + '""", 0, False'
Set-Content -Path $vbs -Value $linea -Encoding ASCII
Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*agente.ps1*' -and $_.ProcessId -ne $PID } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Start-Process wscript.exe -ArgumentList ('"' + $vbs + '"')
Write-Host ''
Write-Host 'Listo. El agente ya está en marcha, oculto, y arrancará solo cada vez que inicies sesión.'
Write-Host 'Solo actúa cuando vMix está abierto con el proyecto indicado en agente.json.'
