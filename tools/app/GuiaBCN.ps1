# Guía BCN · app de bandeja del PC de streaming.
# Lleva dentro el agente de vMix (sincroniza con la guía) y el copiador de grabaciones del ATEM.
# Icono junto al reloj: Abrir la guía · Iniciar con el PC · Reiniciar servidor · Actualizar desde GitHub · Ver registros · Cerrar todo.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Windows.Forms.Application]::EnableVisualStyles()

$aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
$tools = Split-Path -Parent $aqui
$logApp = Join-Path $aqui 'app.log'
$urlGuia = 'https://br1kai.github.io/Streaming/'
$urlRepo = 'https://raw.githubusercontent.com/BR1kai/Streaming/main/'
$vbsInicio = Join-Path ([Environment]::GetFolderPath('Startup')) 'Guia BCN.vbs'

function Log($t) {
  try {
    if ((Test-Path $logApp) -and ((Get-Item $logApp).Length -gt 200KB)) { Remove-Item $logApp -Force }
    Add-Content -Path $logApp -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $t) -Encoding UTF8
  } catch {}
}

# Una sola app a la vez
$mutex = New-Object System.Threading.Mutex($false, 'Local\GuiaBCNApp')
if (-not $mutex.WaitOne(0)) { exit 0 }

# ---------- Programas que lleva dentro ----------
$hijos = @(
  @{ nombre = 'Agente vMix'; script = (Join-Path $tools 'vmix\agente.ps1'); clave = 'agente.ps1'; log = (Join-Path $tools 'vmix\agente.log'); proc = $null },
  @{ nombre = 'Copiador de grabaciones'; script = (Join-Path $tools 'grabaciones\copiar_grabaciones.ps1'); clave = 'copiar_grabaciones.ps1'; log = (Join-Path $tools 'grabaciones\copiar.log'); proc = $null }
)
$cerrando = $false

function Matar-Sueltos($h) {
  # Quita copias antiguas arrancadas por otros medios (por ejemplo los .vbs de antes) para que no se pisen.
  Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like "*$($h.clave)*" -and $_.ProcessId -ne $PID } | ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force } catch {} }
}
function Iniciar-Hijo($h) {
  if ($h.proc -and -not $h.proc.HasExited) { return }
  if (-not (Test-Path $h.script)) { Log "Falta $($h.script)"; return }
  Matar-Sueltos $h
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = 'powershell.exe'
  $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $h.script + '"'
  $psi.CreateNoWindow = $true; $psi.UseShellExecute = $false; $psi.WindowStyle = 'Hidden'
  $h.proc = [Diagnostics.Process]::Start($psi)
  Log "Arrancado: $($h.nombre) (pid $($h.proc.Id))"
}
function Parar-Hijo($h) {
  try { if ($h.proc -and -not $h.proc.HasExited) { Stop-Process -Id $h.proc.Id -Force } } catch {}
  $h.proc = $null; Matar-Sueltos $h
}
function Todos-Activos { foreach ($h in $hijos) { if (-not ($h.proc -and -not $h.proc.HasExited)) { return $false } }; return $true }

# ---------- Icono: servidor estilo Windows 95 con dos luces ----------
# Luz izquierda: estado (verde = todo en marcha, roja = algo parado). Luz derecha: sincronización (naranja = enviando a la guía o copiando).
$cacheIconos = @{}
function Rect($g, $c, $x, $y, $w, $h) { $br = New-Object Drawing.SolidBrush $c; $g.FillRectangle($br, $x, $y, $w, $h); $br.Dispose() }
function Hacer-Icono($verde, $naranja) {
  $clave = "$verde-$naranja"
  if ($script:cacheIconos.ContainsKey($clave)) { return $script:cacheIconos[$clave] }
  $bmp = New-Object Drawing.Bitmap 32, 32
  $g = [Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'None'; $g.PixelOffsetMode = 'Half'
  $g.Clear([Drawing.Color]::Transparent)
  $gris = [Drawing.Color]::FromArgb(192, 192, 192); $blanco = [Drawing.Color]::White; $osc = [Drawing.Color]::FromArgb(96, 96, 96)
  $neg = [Drawing.Color]::FromArgb(30, 30, 30)
  Rect $g $gris 5 0 22 32
  Rect $g $blanco 5 0 22 1; Rect $g $blanco 5 0 1 32
  Rect $g $osc 26 0 1 32; Rect $g $osc 5 31 22 1
  Rect $g ([Drawing.Color]::FromArgb(40, 40, 40)) 9 3 14 5; Rect $g $osc 9 3 14 1; Rect $g $blanco 9 7 14 1; Rect $g $neg 11 5 10 1
  Rect $g $osc 9 10 14 5; Rect $g ([Drawing.Color]::FromArgb(150, 150, 150)) 10 11 12 3; Rect $g $osc 11 12 6 1
  Rect $g $osc 9 17 14 1; Rect $g $osc 9 19 14 1
  $c1 = if ($verde) { [Drawing.Color]::FromArgb(40, 220, 90) } else { [Drawing.Color]::FromArgb(225, 50, 45) }
  $c2 = if ($naranja) { [Drawing.Color]::FromArgb(255, 150, 20) } else { [Drawing.Color]::FromArgb(95, 55, 5) }
  Rect $g $neg 9 23 6 6; Rect $g $c1 10 24 4 4
  Rect $g $neg 17 23 6 6; Rect $g $c2 18 24 4 4
  $g.Dispose()
  $ico = [Drawing.Icon]::FromHandle($bmp.GetHicon())
  $script:cacheIconos[$clave] = $ico
  return $ico
}

$ni = New-Object Windows.Forms.NotifyIcon
$ni.Icon = (Hacer-Icono $false $false); $ni.Text = 'Guía BCN'; $ni.Visible = $true
$menu = New-Object Windows.Forms.ContextMenuStrip
$ni.ContextMenuStrip = $menu

$miEstado = New-Object Windows.Forms.ToolStripMenuItem 'Arrancando…'; $miEstado.Enabled = $false
[void]$menu.Items.Add($miEstado)
[void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))

$miGuia = New-Object Windows.Forms.ToolStripMenuItem 'Abrir la guía'
$miGuia.Add_Click({ Start-Process $urlGuia })
[void]$menu.Items.Add($miGuia)

$miInicio = New-Object Windows.Forms.ToolStripMenuItem 'Iniciar con el PC'
$miInicio.CheckOnClick = $true; $miInicio.Checked = (Test-Path $vbsInicio)
$miInicio.Add_Click({
  try {
    if ($miInicio.Checked) {
      $ps1 = Join-Path $aqui 'GuiaBCN.ps1'
      $linea = 'CreateObject("Wscript.Shell").Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""' + $ps1 + '""", 0, False'
      Set-Content -Path $vbsInicio -Value $linea -Encoding ASCII
      Log 'Inicio con el PC: activado'
    } else {
      if (Test-Path $vbsInicio) { Remove-Item $vbsInicio -Force }
      Log 'Inicio con el PC: desactivado'
    }
  } catch { Log "No pude cambiar el inicio con el PC: $($_.Exception.Message)"; $miInicio.Checked = (Test-Path $vbsInicio) }
})
[void]$menu.Items.Add($miInicio)

function Reiniciar-Servidor {
  Log 'Reiniciando servidor…'
  foreach ($h in $hijos) { Parar-Hijo $h }
  Start-Sleep -Milliseconds 800
  foreach ($h in $hijos) { Iniciar-Hijo $h }
  $ni.ShowBalloonTip(3000, 'Guía BCN', 'Servidor reiniciado.', [Windows.Forms.ToolTipIcon]::Info)
}
$miReiniciar = New-Object Windows.Forms.ToolStripMenuItem 'Reiniciar servidor'
$miReiniciar.Add_Click({ Reiniciar-Servidor })
[void]$menu.Items.Add($miReiniciar)

$miActualizar = New-Object Windows.Forms.ToolStripMenuItem 'Actualizar desde GitHub'
$miActualizar.Add_Click({
  # Baja solo estos archivos de tu repositorio, comprueba que son válidos y los sustituye. No toca agente.json ni grabaciones.json.
  $archivos = @('tools/vmix/agente.ps1', 'tools/vmix/esperado.json', 'tools/grabaciones/copiar_grabaciones.ps1', 'tools/app/GuiaBCN.ps1')
  $nuevos = @{}
  try {
    foreach ($f in $archivos) {
      $bytes = (New-Object Net.WebClient).DownloadData($urlRepo + $f)
      $txt = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF)
      if ($bytes.Length -lt 50) { throw "Archivo vacío: $f" }
      if ($f -like '*.ps1') {
        $err = $null; $tok = $null
        [void][Management.Automation.Language.Parser]::ParseInput($txt, [ref]$tok, [ref]$err)
        if ($err -and $err.Count) { throw "Error de sintaxis en $f" }
      } else { $null = $txt | ConvertFrom-Json }
      $nuevos[$f] = $bytes
    }
    foreach ($f in $nuevos.Keys) { [IO.File]::WriteAllBytes((Join-Path (Split-Path -Parent $tools) ($f -replace '/', '\')), $nuevos[$f]) }
    Log 'Actualizado desde GitHub.'
    Reiniciar-Servidor
    $ni.ShowBalloonTip(4000, 'Guía BCN', 'Actualizado. La app en sí se renueva la próxima vez que la abras.', [Windows.Forms.ToolTipIcon]::Info)
  } catch {
    Log "Actualización cancelada: $($_.Exception.Message)"
    $ni.ShowBalloonTip(5000, 'Guía BCN', "No se actualizó: $($_.Exception.Message)", [Windows.Forms.ToolTipIcon]::Warning)
  }
})
[void]$menu.Items.Add($miActualizar)

$miLogs = New-Object Windows.Forms.ToolStripMenuItem 'Ver registros'
$miLogs.Add_Click({ foreach ($l in @($logApp) + @($hijos | ForEach-Object { $_.log })) { if (Test-Path $l) { Start-Process notepad.exe $l } } })
[void]$menu.Items.Add($miLogs)

[void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
$ctx = New-Object Windows.Forms.ApplicationContext
$miCerrar = New-Object Windows.Forms.ToolStripMenuItem 'Cerrar todo'
$miCerrar.Add_Click({
  $script:cerrando = $true
  foreach ($h in $hijos) { Parar-Hijo $h }
  Log 'Cerrado todo desde el menú.'
  $ni.Visible = $false; $ni.Dispose()
  $ctx.ExitThread()
})
[void]$menu.Items.Add($miCerrar)
$ni.Add_DoubleClick({ Start-Process $urlGuia })

# ---------- Vigilancia: si algo se cae, se levanta; y se actualizan las luces ----------
$ciclos = 0
function Sincronizando {
  # Naranja: el agente acaba de enviar algo a la guía (su registro cambió hace menos de 12 s) o el copiador está copiando una grabación.
  try {
    $la = $hijos[0].log; if ((Test-Path $la) -and (((Get-Date) - (Get-Item $la).LastWriteTime).TotalSeconds -lt 12)) { return $true }
    $lc = $hijos[1].log
    if (Test-Path $lc) { $u = (Get-Content $lc -Tail 1 -Encoding UTF8); if ($u -match 'Detectada nueva|Tamaño estable|Copio ') { return $true } }
  } catch {}
  return $false
}
function Refrescar {
  if ($script:cerrando) { return }
  $script:ciclos++
  if ($script:ciclos % 4 -eq 1) {
    foreach ($h in $hijos) { if (-not ($h.proc -and -not $h.proc.HasExited)) { Log "$($h.nombre) estaba parado: lo levanto."; Iniciar-Hijo $h } }
  }
  $ok = Todos-Activos
  $partes = foreach ($h in $hijos) { $h.nombre + ': ' + $(if ($h.proc -and -not $h.proc.HasExited) { 'en marcha' } else { 'parado' }) }
  $miEstado.Text = ($partes -join ' · ')
  $sync = Sincronizando
  $ni.Icon = (Hacer-Icono $ok $sync)
  $ni.Text = $(if (-not $ok) { 'Guía BCN: algo parado' } elseif ($sync) { 'Guía BCN: sincronizando' } else { 'Guía BCN: todo en marcha' })
}
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 4000
$timer.Add_Tick({ try { Refrescar } catch { Log "Error al vigilar: $($_.Exception.Message)" } })

try {
  Log 'App iniciada.'
  foreach ($h in $hijos) { Iniciar-Hijo $h }
  Refrescar
  $timer.Start()
  $ni.ShowBalloonTip(3000, 'Guía BCN', 'En marcha. El icono está junto al reloj.', [Windows.Forms.ToolTipIcon]::Info)
  [Windows.Forms.Application]::Run($ctx)
} catch { Log "Error grave: $($_.Exception.Message)" }
finally {
  try { foreach ($h in $hijos) { Parar-Hijo $h } } catch {}
  try { $ni.Visible = $false; $ni.Dispose() } catch {}
  try { $mutex.ReleaseMutex() } catch {}
}
