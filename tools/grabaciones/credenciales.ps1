# Guarda en el Administrador de credenciales de Windows (solo en este PC y este usuario) el acceso al ATEM.
# Nada se guarda en archivos ni en el repositorio. Para borrarlo: cmdkey /delete:ATEM-Mini-Extreme-ISO
$ErrorActionPreference = 'Stop'
$aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfg = Get-Content (Join-Path $aqui 'grabaciones.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$u = Read-Host 'Usuario del ATEM'
$s = Read-Host 'Contraseña del ATEM (no se muestra)' -AsSecureString
if (-not $u -or $s.Length -lt 1) { Write-Host 'Faltan datos.'; exit 1 }
$p = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))
foreach ($h in @($cfg.equipo, $cfg.ip) | Where-Object { $_ }) { & cmdkey.exe /add:$h /user:$u /pass:$p | Out-Null }
$p = $null
Write-Host 'Guardado. Ahora ejecuta Probar_conexion_ATEM.bat con ATEM Setup cerrado.'
