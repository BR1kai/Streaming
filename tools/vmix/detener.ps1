$vbs = Join-Path ([Environment]::GetFolderPath('Startup')) 'Agente vMix Guia BCN.vbs'
if (Test-Path $vbs) { Remove-Item $vbs -Force; Write-Host 'Quitado del inicio de sesión.' }
Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*agente.ps1*' -and $_.ProcessId -ne $PID } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force; Write-Host 'Agente detenido.' }
Write-Host 'Hecho.'
