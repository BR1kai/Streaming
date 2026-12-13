# Instala la app de bandeja: quita los arranques sueltos de antes (agente y copiador), comprueba la clave y la deja arrancando con el PC.
$ErrorActionPreference = 'Stop'
$aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
$tools = Split-Path -Parent $aqui
$inicio = [Environment]::GetFolderPath('Startup')
foreach ($v in 'Agente vMix Guia BCN.vbs', 'Copiar grabaciones ATEM.vbs') { $f = Join-Path $inicio $v; if (Test-Path $f) { Remove-Item $f -Force; Write-Host "Quitado el arranque suelto: $v" } }
$clave = Join-Path $tools 'vmix\clave.dat'
if (-not (Test-Path $clave)) {
  Write-Host 'Escribe la clave de la guía y pulsa Intro (no se muestra al escribir):'
  $s = Read-Host -AsSecureString
  if ($s.Length -lt 1) { Write-Host 'No has escrito nada.'; exit 1 }
  $s | ConvertFrom-SecureString | Set-Content -Path $clave -Encoding ASCII
}
$vbs = Join-Path $inicio 'Guia BCN.vbs'
$ps1 = Join-Path $aqui 'GuiaBCN.ps1'
Set-Content -Path $vbs -Value ('CreateObject("Wscript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""' + $ps1 + '""", 0, False') -Encoding ASCII
Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*GuiaBCN.ps1*' -and $_.ProcessId -ne $PID } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Start-Process wscript.exe -ArgumentList ('"' + $vbs + '"')
Write-Host ''
Write-Host 'Listo. Busca el icono verde con una G junto al reloj (puede estar en las flechas ^ de la barra de tareas).'
