# Copia automática de las grabaciones del ATEM a Google Drive.
# Detecta carpetas nuevas en el SSD del ATEM, espera a que termine la grabación y las copia.
# Mejoras sobre la versión anterior: encuentra el ATEM sola (sin abrir ATEM Setup), espera si no está
# disponible, recuerda lo ya copiado entre reinicios, verifica la copia y deja un registro.
# Uso:  copiar_grabaciones.ps1            (bucle, oculto)
#       copiar_grabaciones.ps1 -Diagnostico   (prueba cómo se ve el ATEM desde este PC y sale)
param([switch]$Diagnostico)
$ErrorActionPreference = 'Stop'
$aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
$logPath = Join-Path $aqui 'copiar.log'
$estadoPath = Join-Path $aqui 'copiadas.json'

function Log($t) {
  try {
    if ((Test-Path $logPath) -and ((Get-Item $logPath).Length -gt 300KB)) { Remove-Item $logPath -Force }
    Add-Content -Path $logPath -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $t) -Encoding UTF8
  } catch {}
  if ($Diagnostico) { Write-Host $t }
}

$cfg = Get-Content (Join-Path $aqui 'grabaciones.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$intervalo = [Math]::Max(5, [int]$cfg.intervaloSegundos)
$estab = [Math]::Max(10, [int]$cfg.estabilidadSegundos)

# ---------- Cómo llegar al ATEM ----------
function Puerto445($h) {
  try {
    $c = New-Object Net.Sockets.TcpClient
    $iar = $c.BeginConnect($h, 445, $null, $null)
    $ok = $iar.AsyncWaitHandle.WaitOne(2500) -and $c.Connected
    $c.Close(); return $ok
  } catch { return $false }
}
function Direcciones {
  # Nombres y direcciones a probar, por orden. Windows tarda en resolver el nombre del ATEM si nadie lo ha pedido antes.
  $l = New-Object System.Collections.ArrayList
  foreach ($n in @($cfg.equipo, "$($cfg.equipo).local")) {
    try { foreach ($a in [Net.Dns]::GetHostAddresses($n)) { if ($a.AddressFamily -eq 'InterNetwork') { [void]$l.Add(@{ via = $n; host = $a.IPAddressToString }) } } } catch {}
  }
  if ($cfg.ip) { [void]$l.Add(@{ via = 'ip de grabaciones.json'; host = "$($cfg.ip)" }) }
  return $l
}
$ultimaConexion = [datetime]::MinValue
function Conectar-Recurso($ruta) {
  # Windows no abre el recurso hasta que se conecta; ATEM Setup lo hace al pulsar «Show in file explorer». Aquí se intenta igual, sin contraseña.
  if (((Get-Date) - $script:ultimaConexion).TotalSeconds -lt 20 -and -not $Diagnostico) { return }
  $script:ultimaConexion = Get-Date
  try { $o = (& cmd.exe /c "net use `"$ruta`" 2>&1") -join ' '; Log "net use $ruta -> $o" } catch { Log "net use falló: $($_.Exception.Message)" }
}
$ultimaRuta = $null
function Buscar-Origen {
  # Devuelve la ruta UNC del SSD si el ATEM responde, o $null.
  $cands = @(Direcciones)
  foreach ($c in $cands) {
    if (-not (Puerto445 $c.host)) { continue }
    foreach ($h in @($cfg.equipo, $c.host)) {
      $ruta = "\\$h\$($cfg.recurso)"
      if (-not (Test-Path -LiteralPath $ruta)) { Conectar-Recurso $ruta }
      try { if (Test-Path -LiteralPath $ruta) { if ($script:ultimaRuta -ne $ruta) { Log "SSD del ATEM accesible en $ruta (resuelto por $($c.via))."; $script:ultimaRuta = $ruta }; return $ruta } } catch {}
    }
  }
  return $null
}

if ($Diagnostico) {
  Log '--- Diagnóstico del ATEM ---'
  Log "Equipo: $($cfg.equipo)  Recurso: $($cfg.recurso)"
  foreach ($n in @($cfg.equipo, "$($cfg.equipo).local")) {
    try { $a = [Net.Dns]::GetHostAddresses($n) | ForEach-Object { $_.IPAddressToString }; Log "Resuelve $n -> $($a -join ', ')" } catch { Log "NO resuelve $n" }
  }
  foreach ($c in @(Direcciones)) { Log "Puerto 445 en $($c.host) ($($c.via)): $(Puerto445 $c.host)" }
  foreach ($c in @(Direcciones)) { if (Puerto445 $c.host) { try { $null = Get-ChildItem -LiteralPath "\\$($c.host)\$($cfg.recurso)" -ErrorAction Stop; Log "Get-ChildItem por IP $($c.host): OK" } catch { Log "Get-ChildItem por IP $($c.host): $($_.Exception.Message)" } } }
  foreach ($c in @(Direcciones)) { if (Puerto445 $c.host) { Log "Recursos que comparte $($c.host):"; try { (& cmd.exe /c "net view \\$($c.host) 2>&1") | ForEach-Object { Log "  $_" } } catch {} } }
  Log 'Conexiones SMB actuales:'; try { (& cmd.exe /c 'net use 2>&1') | ForEach-Object { Log "  $_" } } catch {}
  $r = Buscar-Origen
  if ($r) { Log "RESULTADO: el SSD es accesible en $r" } else { Log 'RESULTADO: el SSD NO es accesible desde aquí (mira las líneas de arriba).' }
  Log "Destino existe: $(Test-Path -LiteralPath $cfg.destino)"
  exit 0
}

# ---------- Un solo copiador a la vez ----------
$mutex = New-Object System.Threading.Mutex($false, 'Local\GuiaBCNCopiarGrabaciones')
if (-not $mutex.WaitOne(0)) { Log 'Ya hay otro copiador en marcha. Salgo.'; exit 0 }

# ---------- Memoria de lo ya copiado ----------
$hechas = @{}
$primeraVez = -not (Test-Path $estadoPath)
if (-not $primeraVez) { try { foreach ($p in (Get-Content $estadoPath -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties) { $hechas[$p.Name] = $p.Value } } catch { Log "No pude leer copiadas.json: $($_.Exception.Message)" } }
function Guardar-Estado { try { ($hechas | ConvertTo-Json) | Set-Content -Path $estadoPath -Encoding UTF8 } catch { Log "No pude guardar copiadas.json: $($_.Exception.Message)" } }

# Estado para la guía (lo lee el agente): grabando / copiando / nada. Se renueva en cada vuelta; si se queda viejo, el agente lo ignora.
$estadoAtemPath = Join-Path $aqui 'atem_estado.json'
function Epoch($d) { [int][double]($d.ToUniversalTime() - [datetime]'1970-01-01').TotalSeconds }
function Escribir-Atem($est, $nombre, $inicio, $tam, $fin = 0) {
  try {
    $o = @{ u = (Epoch (Get-Date)); est = $est; n = $nombre; t = $inicio; mb = $tam; f = $fin; libre = $script:exLibre; total = $script:exTotal; ult = $script:exUlt; cp = $script:exCp }
    ($o | ConvertTo-Json -Compress) | Set-Content -Path $estadoAtemPath -Encoding UTF8
  } catch {}
}
# Espacio libre del SSD del ATEM, última grabación copiada y progreso de la copia (para las tarjetas de la guía)
$script:exLibre = $null; $script:exTotal = $null; $script:exUlt = $null; $script:exCp = $null
$ultimaPath = Join-Path $aqui 'ultima.json'
if (Test-Path $ultimaPath) { try { $script:exUlt = Get-Content $ultimaPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch {} }
try { Add-Type -Namespace GuiaBCN -Name Disco -ErrorAction Stop -MemberDefinition '[DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool GetDiskFreeSpaceEx(string dir, out ulong libreUsuario, out ulong total, out ulong libre);' } catch {}
function Actualizar-Disco($origen) {
  try {
    $a = [uint64]0; $t = [uint64]0; $f = [uint64]0
    if ([GuiaBCN.Disco]::GetDiskFreeSpaceEx(($origen.TrimEnd('\') + '\'), [ref]$a, [ref]$t, [ref]$f)) { $script:exLibre = [Math]::Round($f / 1GB, 1); $script:exTotal = [Math]::Round($t / 1GB, 1) }
  } catch {}
}
function Tamano($ruta) { (Get-ChildItem -LiteralPath $ruta -Recurse -File -ErrorAction Stop | Measure-Object -Property Length -Sum).Sum }

# Detección de «el ATEM está grabando» por actividad: la carpeta más reciente del SSD crece entre una vuelta y la siguiente.
# Funciona aunque la carpeta ya esté registrada o el copiador se haya reiniciado a mitad de grabación.
$mPrev = $null; $mIdle = 99; $mNombre = ''; $mIni = 0; $mMb = 0
function Monitor-Actividad($origen) {
  $dir = Get-ChildItem -LiteralPath $origen -Directory -ErrorAction Stop | Sort-Object CreationTime -Descending | Select-Object -First 1
  if (-not $dir) { $script:mPrev = $null; return $false }
  $arch = @(Get-ChildItem -LiteralPath $dir.FullName -Recurse -File -ErrorAction Stop)
  $tam = ($arch | Measure-Object -Property Length -Sum).Sum
  $mismo = ($script:mPrev -and $script:mPrev.n -eq $dir.Name)
  if ($mismo -and $tam -gt $script:mPrev.tam) { $script:mIdle = 0 } else { $script:mIdle++ }
  $script:mPrev = @{ n = $dir.Name; tam = $tam }
  $script:mMb = [Math]::Round($tam / 1MB)
  $activa = ($script:mIdle -lt 3 -and $mismo)
  if (-not $activa) { $script:mNombre = ''; $script:mIni = 0; return $false }
  if ($script:mNombre -ne $dir.Name -or $script:mIni -eq 0) {
    $script:mNombre = $dir.Name
    $ahoraE = Epoch (Get-Date); $ini = $ahoraE
    try {
      $nuevo = $arch | Sort-Object LastWriteTime -Descending | Select-Object -First 1
      $viejo = $arch | Sort-Object CreationTime | Select-Object -First 1
      # El reloj del ATEM puede ir desfasado: se corrige con el último archivo escrito (que se está escribiendo ahora mismo).
      $desfase = $ahoraE - (Epoch $nuevo.LastWriteTime)
      $c = (Epoch $viejo.CreationTime) + $desfase
      if ($c -gt ($ahoraE - 43200) -and $c -le $ahoraE) { $ini = $c }
      Log "ATEM grabando: $($dir.Name). Inicio estimado $([DateTimeOffset]::FromUnixTimeSeconds($ini).ToLocalTime().ToString('HH:mm:ss')) (desfase del reloj del ATEM: $desfase s)."
    } catch { Log "No pude calcular el inicio de la grabación: $($_.Exception.Message)" }
    $script:mIni = $ini
  }
  return $true
}

Log 'Copiador de grabaciones en marcha.'
$copiadaHasta = [datetime]::MinValue; $ultNombre = ''; $ultIni = 0; $ultMb = 0; $ultFin = 0
$avisadoEspera = $false; $script:vuelta = 0
while ($true) {
  try {
    $origen = Buscar-Origen
    if (-not $origen) {
      if (-not $avisadoEspera) { Log 'El ATEM no está disponible todavía (apagado, sin red o sin compartir). Sigo esperando.'; $avisadoEspera = $true }
      $script:ultimaRuta = $null
      Escribir-Atem 'sin_atem' '' 0 0
      Start-Sleep -Seconds $intervalo; continue
    }
    $avisadoEspera = $false
    if (-not (Test-Path -LiteralPath $cfg.destino)) {
      Log "No encuentro el destino $($cfg.destino). ¿Está abierto Google Drive (G:)? Espero."
      Start-Sleep -Seconds 30; continue
    }
    if (($script:vuelta % 3) -eq 0) { Actualizar-Disco $origen }
    $script:vuelta++
    $actuales = @(Get-ChildItem -LiteralPath $origen -Directory -ErrorAction Stop | Select-Object -ExpandProperty Name)
    if ($primeraVez) {
      if (-not $cfg.copiarLasQueYaHabia) { foreach ($n in $actuales) { $hechas[$n] = 'ya estaba al instalar' } ; Log "Primera vez: $($actuales.Count) grabaciones antiguas se ignoran." }
      Guardar-Estado; $primeraVez = $false
    }
    foreach ($nombre in ($actuales | Where-Object { -not $hechas.ContainsKey($_) })) {
      $src = Join-Path $origen $nombre; $dst = Join-Path $cfg.destino $nombre
      Log "Detectada nueva grabación: $nombre. Espero a que termine de escribirse."
      $estable = 0; $antes = Tamano $src; $limite = [Math]::Ceiling($estab / 5)
      $ini = Epoch (Get-Date); $tCamb = $ini
      # Inicio real: el archivo más antiguo de la carpeta (si el reloj del ATEM es fiable); si no, el momento en que lo detecto
      try {
        $viejo = Get-ChildItem -LiteralPath $src -Recurse -File -ErrorAction Stop | Sort-Object CreationTime | Select-Object -First 1
        foreach ($cand in @($viejo.CreationTime, (Get-Item -LiteralPath $src).CreationTime)) { if ($cand) { $c = Epoch $cand; if ($c -gt ($ini - 43200) -and $c -le $ini) { Log "Inicio de $nombre según el ATEM: $($cand.ToString('HH:mm:ss')) (hora del ATEM)."; $ini = $c; break } } }
      } catch {}
      while ($estable -lt $limite) {
        Escribir-Atem $(if ($estable -ge 3) { 'terminada' } else { 'grabando' }) $nombre $ini ([Math]::Round($antes / 1MB)) $tCamb
        Start-Sleep -Seconds 5
        $ahora = Tamano $src
        if ($ahora -eq $antes -and $ahora -gt 0) { $estable++ } else { $estable = 0; $tCamb = Epoch (Get-Date) }
        $antes = $ahora
      }
      Escribir-Atem 'copiando' $nombre $ini ([Math]::Round($antes / 1MB)) $tCamb
      Log "Tamaño estable ($([Math]::Round($antes / 1MB)) MB). Copio $nombre."
      $script:exCp = 0
      $pr = Start-Process -FilePath 'robocopy.exe' -ArgumentList @("`"$src`"", "`"$dst`"", '/E', '/R:3', '/W:5', '/NFL', '/NDL', '/NJH', '/NJS', '/NP') -PassThru -WindowStyle Hidden
      while (-not $pr.HasExited) {
        Start-Sleep -Seconds 3
        try { $script:exCp = [Math]::Round((Tamano $dst) / 1MB) } catch {}
        Escribir-Atem 'copiando' $nombre $ini ([Math]::Round($antes / 1MB)) $tCamb
      }
      $pr.WaitForExit(); $codigo = $pr.ExitCode
      if ($codigo -ge 8) { throw "robocopy falló con el código $codigo" }
      $tdst = Tamano $dst
      if ($tdst -lt $antes) { throw "La copia está incompleta ($tdst de $antes bytes)" }
      $hechas[$nombre] = (Get-Date).ToString('s'); Guardar-Estado
      $script:exCp = $null
      $durS = $tCamb - $ini; $mbT = [Math]::Round($antes / 1MB)
      $script:exUlt = @{ n = $nombre; f = (Epoch (Get-Date)); mb = $mbT; rate = $(if ($durS -gt 60) { [Math]::Round($mbT / ($durS / 60), 1) } else { 0 }) }
      try { ($script:exUlt | ConvertTo-Json -Compress) | Set-Content -Path $ultimaPath -Encoding UTF8 } catch {}
      $script:copiadaHasta = (Get-Date).AddMinutes(3); $script:ultNombre = $nombre; $script:ultIni = $ini; $script:ultMb = [Math]::Round($antes / 1MB); $script:ultFin = $tCamb
      Escribir-Atem 'copiada' $nombre $ini $script:ultMb $tCamb
      Log "Copia completada y verificada: $nombre"
    }
  } catch {
    Log "Aviso: $($_.Exception.Message). Reintento en un momento."
  }
  $activa = $false; try { if ($origen) { $activa = Monitor-Actividad $origen } } catch { Log "Monitor del ATEM: $($_.Exception.Message)" }
  if ($activa) { Escribir-Atem 'grabando' $mNombre $mIni $mMb 0 }
  elseif ((Get-Date) -lt $copiadaHasta) { Escribir-Atem 'copiada' $ultNombre $ultIni $ultMb $ultFin }
  else { Escribir-Atem 'ocioso' '' 0 0 }
  Start-Sleep -Seconds $intervalo
}
