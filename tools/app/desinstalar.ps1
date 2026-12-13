$vbs = Join-Path ([Environment]::GetFolderPath('Startup')) 'Guia BCN.vbs'
if (Test-Path $vbs) { Remove-Item $vbs -Force; Write-Host 'Quitado del inicio de sesión.' }
foreach ($n in 'GuiaBCN.ps1', 'agente.ps1', 'copiar_grabaciones.ps1') {
  Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like "*$n*" -and $_.ProcessId -ne $PID } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force; Write-Host "Parado: $n" }
}
Write-Host 'Hecho.'
