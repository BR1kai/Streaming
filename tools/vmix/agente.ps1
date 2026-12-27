# Agente vMix de la Guía BCN
# Corre oculto desde el inicio de sesión. SOLO LEE vMix (peticiones GET a su API) y solo actúa si
# vMix está abierto Y con el proyecto indicado en agente.json. Manda el estado cifrado a la guía.
param([switch]$Una, [switch]$Prueba)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
$logPath = Join-Path $aqui 'agente.log'

function Log($t) {
  try {
    if ((Test-Path $logPath) -and ((Get-Item $logPath).Length -gt 200KB)) { Remove-Item $logPath -Force }
    Add-Content -Path $logPath -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $t) -Encoding UTF8
  } catch {}
}

# ---------- Un solo agente a la vez ----------
$mutex = New-Object System.Threading.Mutex($false, 'Local\GuiaBCNAgenteVmix')
if (-not $mutex.WaitOne(0)) { Log 'Ya hay otro agente en marcha. Salgo.'; exit 0 }

# ---------- Configuración ----------
$cfg = Get-Content (Join-Path $aqui 'agente.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$intervalo = [int]$cfg.intervaloSegundos; if ($intervalo -lt 10) { $intervalo = 10 }
$latido = [int]$cfg.latidoSegundos; if ($latido -lt 60) { $latido = 60 }

# ---------- Clave de la guía (guardada cifrada para este usuario de Windows) ----------
function Leer-Clave {
  if ($env:GUIA_CLAVE) { return $env:GUIA_CLAVE }
  $f = Join-Path $aqui 'clave.dat'
  if (-not (Test-Path $f)) { throw 'Falta clave.dat: ejecuta Instalar_agente.bat' }
  $sec = (Get-Content $f -Raw).Trim() | ConvertTo-SecureString
  $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
  try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

# ---------- Cifrado (el navegador lo descifra con WebCrypto) ----------
# PBKDF2-SHA256 (600000) -> 96 bytes: [0..31] AES-CBC, [32..63] HMAC-SHA256, [64..95] nombre del canal.
function Derivar($clave) {
  $salt = [Text.Encoding]::UTF8.GetBytes('vmix-bcn-estado-v1')
  $kdf = [Security.Cryptography.Rfc2898DeriveBytes]::new([string]$clave, [byte[]]$salt, 600000, [Security.Cryptography.HashAlgorithmName]::SHA256)
  $b = $kdf.GetBytes(96)
  $hex = -join ($b[64..75] | ForEach-Object { $_.ToString('x2') })
  return @{ enc = $b[0..31]; mac = $b[32..63]; canal = 'gbcn-' + $hex }
}
function Sellar($texto, $k) {
  $ms = New-Object IO.MemoryStream
  $gz = New-Object IO.Compression.GZipStream($ms, [IO.Compression.CompressionMode]::Compress)
  $raw = [Text.Encoding]::UTF8.GetBytes($texto)
  $gz.Write($raw, 0, $raw.Length); $gz.Close()
  $plano = $ms.ToArray()
  $aes = [Security.Cryptography.Aes]::Create()
  $aes.Mode = [Security.Cryptography.CipherMode]::CBC
  $aes.Padding = [Security.Cryptography.PaddingMode]::PKCS7
  $aes.Key = [byte[]]$k.enc
  $aes.GenerateIV()
  $iv = $aes.IV
  $ct = $aes.CreateEncryptor().TransformFinalBlock($plano, 0, $plano.Length)
  $hm = [Security.Cryptography.HMACSHA256]::new([byte[]]$k.mac)
  $tag = $hm.ComputeHash([byte[]]($iv + $ct))
  return [Convert]::ToBase64String([byte[]]($iv + $ct + $tag))
}

# ---------- Lo esperado (la guía): se baja del repositorio y se guarda copia local ----------
$esperadoLocal = Join-Path $aqui 'esperado.json'
$esperado = $null; $esperadoHora = [datetime]::MinValue
function Cargar-Esperado {
  try {
    $r = Invoke-WebRequest -Uri $cfg.esperadoUrl -UseBasicParsing -TimeoutSec 10
    $txt = [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())
    $o = $txt | ConvertFrom-Json
    if ($o.inputs) { Set-Content -Path $esperadoLocal -Value $txt -Encoding UTF8; $script:esperado = $o; $script:esperadoHora = Get-Date; Log 'Esperado actualizado desde el repositorio.'; return }
  } catch { Log ('No pude bajar lo esperado: ' + $_.Exception.Message) }
  if (-not $script:esperado -and (Test-Path $esperadoLocal)) { $script:esperado = Get-Content $esperadoLocal -Raw -Encoding UTF8 | ConvertFrom-Json }
  $script:esperadoHora = Get-Date
}

function Norm($t) {
  $t = "$t".ToLower() -replace '\.(mp4|mov|jpg|png|mp3|wav)$', ''
  $t = $t.Normalize([Text.NormalizationForm]::FormD) -replace '\p{Mn}', ''
  return ($t -replace '[^a-z0-9]', '')
}

# ---------- Lectura y evaluación ----------
function Leer-Vmix {
  try { $r = Invoke-WebRequest -Uri $cfg.api -UseBasicParsing -TimeoutSec 4 } catch { return $null }
  try { return [xml]([Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())) } catch { return $null }
}
function Texto($x) { if ($x -is [Xml.XmlElement]) { return $x.InnerText } return "$x" }
function Es-Verdadero($x) { return ((Texto $x).Trim().ToLower() -eq 'true') }

function Evaluar($x, $esp) {
  $al = New-Object System.Collections.ArrayList
  function Add-Al($id, $n, $m) { [void]$al.Add(@{ i = $id; n = $n; m = $m }) }
  $v = $x.vmix
  $ins = @{}
  foreach ($e in $v.inputs.input) {
    $capas = @(); foreach ($o in @($e.overlay)) { if ($o) { $capas += "$($o.key)" } }
    $t = $e.title; if (-not $t) { $t = $e.'#text' }
    $ins["$($e.number)"] = @{ titulo = "$t".Trim(); tipo = "$($e.type)"; capas = $capas; clave = "$($e.key)"; mu = $e.GetAttribute('muted'); vo = $e.GetAttribute('volume'); bu = $e.GetAttribute('audiobusses'); ga = $e.GetAttribute('gainDb'); aa = $e.GetAttribute('audioAuto'); at = (@($e.Attributes | ForEach-Object { $_.Name }) -join ','); mt = $e.HasAttribute('meterF1'); st = "$($e.state)" }
  }
  $porClave = @{}; foreach ($k in $ins.Keys) { $porClave[$ins[$k].clave] = $k }
  foreach ($k in @($ins.Keys)) { $ins[$k].capas = @($ins[$k].capas | ForEach-Object { if ($porClave.ContainsKey($_)) { $porClave[$_] } else { '?' } }) }

  $ok = 0
  if ($esp) {
    if ($ins.Count -ne [int]$esp.total_inputs) { Add-Al 'total' 'aviso' ("Hay $($ins.Count) inputs en vMix y la guía dice $($esp.total_inputs).") } else { $ok++ }
    foreach ($p in $esp.inputs.PSObject.Properties) {
      $n = $p.Name; $titulo = $p.Value
      if (@($esp.opcionales) -contains [int]$n -and -not $ins.ContainsKey($n)) { continue }
      if (-not $ins.ContainsKey($n)) { Add-Al "falta:$n" 'fallo' ("Input ${n}: falta (la guía dice «$titulo»).") }
      else {
        $a = Norm $ins[$n].titulo; $b = Norm $titulo
        if ($a.Contains($b) -or $b.Contains($a)) { $ok++ } else { Add-Al "nombre:$n" 'aviso' ("Input ${n}: se llama «$($ins[$n].titulo)» y la guía dice «$titulo».") }
      }
    }
    foreach ($n in $ins.Keys) { if (-not ($esp.inputs.PSObject.Properties.Name -contains $n)) { Add-Al "extra:$n" 'aviso' ("Input ${n} «$($ins[$n].titulo)»: está en vMix y no en la guía.") } }
    $cont = @($esp.ndi_contenedores)
    $ndi = @($ins.Keys | Where-Object { $ins[$_].tipo -ieq 'NDI' } | ForEach-Object { [int]$_ } | Where-Object { $cont -notcontains $_ } | Sort-Object)
    $ndiEsp = @($esp.ndi | Sort-Object)
    if (($ndi -join ',') -ne ($ndiEsp -join ',')) { Add-Al 'ndi' 'fallo' ("Los inputs NDI en vMix son $($ndi -join ', ') y la guía dice $($ndiEsp -join ', ').") } else { $ok++ }
    foreach ($p in $esp.mixes.PSObject.Properties) {
      if ($ins.ContainsKey($p.Name)) { if ($ins[$p.Name].tipo -ine 'Mix') { Add-Al "mix:$($p.Name)" 'fallo' ("Input $($p.Name) debería ser un Mix y es «$($ins[$p.Name].tipo)».") } else { $ok++ } }
    }
    foreach ($p in $esp.presets.PSObject.Properties) {
      $n = $p.Name
      if (-not $ins.ContainsKey($n) -or $ins[$n].capas.Count -eq 0) { continue }
      $reales = @($ins[$n].capas | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ } | Sort-Object -Unique)
      if (($reales -join ',') -ne (@($p.Value | Sort-Object) -join ',')) { Add-Al "capas:$n" 'fallo' ("«$($ins[$n].titulo)» ($n): sus capas son $($reales -join ', ') y la guía dice $(@($p.Value) -join ', ').") } else { $ok++ }
    }
  } else { Add-Al 'esperado' 'aviso' 'No tengo todavía la lista de lo esperado (sin conexión al repositorio).' }

  $rec = Es-Verdadero $v.recording; $ext = Es-Verdadero $v.external
  $str = Es-Verdadero $v.streaming
  if ($v.streaming -is [Xml.XmlElement]) { foreach ($a in $v.streaming.Attributes) { if ($a.Name -like 'channel*' -and (Es-Verdadero $a.Value)) { $str = $true } } }
  if ($str -and -not $rec) { Add-Al 'emi:sin-grabar' 'aviso' 'Se está emitiendo, pero no se está grabando.' }
  elseif ($rec -and -not $str) { Add-Al 'emi:sin-emitir' 'aviso' 'Se está grabando, pero no se está emitiendo.' }
  elseif (-not $rec -and -not $str) { Add-Al 'emi:nada' 'info' 'Ahora mismo no hay emisión ni grabación.' }
  $m = $v.audio.master
  if ($m) {
    if ((Es-Verdadero $m.muted) -and ($str -or $rec)) { Add-Al 'audio:mute' 'fallo' 'El audio general (master) está silenciado durante la emisión.' }
    elseif ([double]$m.volume -le 0 -and ($str -or $rec)) { Add-Al 'audio:cero' 'fallo' 'El audio general (master) está al 0 %.' }
  }
  $pk = "$($v.active)"; $vk = "$($v.preview)"
  $pn = ""; if ($ins.ContainsKey($pk)) { $pn = $ins[$pk].titulo }; $vn = ""; if ($ins.ContainsKey($vk)) { $vn = $ins[$vk].titulo }
  $live = @{ p = $pk; v = $vk; pn = $pn; vn = $vn; ins = @{} }
  foreach ($n in @($cfg.vigilar)) {
    $kn = "$n"
    if ($ins.ContainsKey($kn)) { $live.ins[$kn] = @{ mu = $ins[$kn].mu; vo = $ins[$kn].vo; bu = $ins[$kn].bu; ga = $ins[$kn].ga; aa = $ins[$kn].aa; at = $ins[$kn].at } }
  }
  # Seguimiento de la escaleta: cuándo empezó la emisión y cuándo entró STREAMING (4) en Program por primera vez
  $epoch = [int][double]((Get-Date).ToUniversalTime() - [datetime]'1970-01-01').TotalSeconds
  # Si el agente se reinicia con la emisión en marcha, recupera los inicios guardados (si son de hace menos de 15 min)
  $fe = Join-Path $aqui 'emi_estado.json'
  if (-not $script:emiVisto -and ($str -or $rec) -and (Test-Path $fe)) {
    try {
      $g = Get-Content $fe -Raw -Encoding UTF8 | ConvertFrom-Json
      if (($epoch - [int]$g.u) -lt 900) {
        if ($str -and [int]$g.t0 -gt 0) { $script:emiT0 = [int]$g.t0; if ([int]$g.t4 -gt 0) { $script:emiT4 = [int]$g.t4 } }
        if ($rec -and [int]$g.tr -gt 0) { $script:emiTr = [int]$g.tr }
        if ($g.chT) { if (-not $script:chT) { $script:chT = @{} }; foreach ($pp in $g.chT.PSObject.Properties) { $script:chT[$pp.Name] = [int]$pp.Value } }
        $script:emiRestaurado = $true
      }
    } catch {}
  }
  if ($str) {
    if (-not $script:emiT0) { $script:emiT0 = $epoch; if (-not $script:emiVisto) { $script:emiAprox = $true } }
    if (-not $script:emiT4 -and "$($v.active)" -eq '4') { $script:emiT4 = $epoch }
  } else { $script:emiT0 = $null; $script:emiT4 = $null; $script:emiAprox = $false }
  if ($rec) { if (-not $script:emiTr) { $script:emiTr = $epoch; if (-not $script:emiVisto) { $script:emiAprox = $true } } } else { $script:emiTr = $null }
  $script:emiVisto = $true
  try { (@{ u = $epoch; t0 = $script:emiT0; t4 = $script:emiT4; tr = $script:emiTr; chT = $script:chT } | ConvertTo-Json -Compress) | Set-Content -Path $fe -Encoding UTF8 } catch {}
  $canales = @{}
  if ($v.streaming -is [Xml.XmlElement]) { foreach ($at in $v.streaming.Attributes) { if ($at.Name -match '^channel(\d+)$') { $canales[$Matches[1]] = [bool](Es-Verdadero $at.Value) } } }
  if (-not $script:chT) { $script:chT = @{} }
  foreach ($ck in @($canales.Keys)) { if ($canales[$ck]) { if (-not $script:chT.ContainsKey($ck)) { $script:chT[$ck] = $epoch } } else { [void]$script:chT.Remove($ck) } }
  foreach ($ck in @($script:chT.Keys)) { if (-not $canales.ContainsKey($ck)) { [void]$script:chT.Remove($ck) } }
  # Grabación del ATEM: la anota el copiador de grabaciones en atem_estado.json (se ignora si está desactualizado)
  $atem = $null; $atx = $null
  try {
    $fa = Join-Path (Split-Path -Parent $aqui) 'grabaciones\atem_estado.json'
    if (Test-Path $fa) {
      $ja = Get-Content $fa -Raw -Encoding UTF8 | ConvertFrom-Json
      if (($epoch - [int]$ja.u) -lt 90) { $atx = @{ e = "$($ja.est)"; l = $ja.libre; t = $ja.total; ult = $ja.ult; cp = $ja.cp; mb = $ja.mb } }
      if (($epoch - [int]$ja.u) -lt 90 -and $ja.est -notin @('ocioso', 'sin_atem')) { $atem = @{ e = "$($ja.est)"; t = [int]$ja.t; n = "$($ja.n)"; mb = [int]$ja.mb; f = [int]$ja.f } }
    }
  } catch {}
  $live.emi = @{ s = [bool]$str; r = [bool]$rec; t0 = $script:emiT0; t4 = $script:emiT4; tr = $script:emiTr; ap = [bool]$script:emiAprox; ch = $canales; chT = $script:chT; atem = $atem }
  $live.atx = $atx
  # Fuentes que importan (cámaras, Mac mini…): estado de cada una según vMix
  $fu = @(); if ($esp -and $esp.fuentes) { foreach ($fn in @($esp.fuentes)) { $fk = "$fn"; if ($ins.ContainsKey($fk)) { $fu += , @($fk, $ins[$fk].titulo, $ins[$fk].st) } else { $fu += , @($fk, '', 'falta') } } }
  $live.fu = $fu
  # Calidad: fotogramas, tiempo de render por fotograma y CPU del PC
  $q = @{}
  $nm = [Globalization.NumberStyles]::Float; $ci = [Globalization.CultureInfo]::InvariantCulture
  $fv = 0.0; if ([double]::TryParse("$($v.fps)", $nm, $ci, [ref]$fv)) { $q.fps = $fv }
  $rv = 0.0; if ([double]::TryParse("$($v.renderTime)", $nm, $ci, [ref]$rv)) { $q.rt = $rv }
  try { if (-not $script:cpuC) { $script:cpuC = New-Object Diagnostics.PerformanceCounter('Processor', '% Processor Time', '_Total'); [void]$script:cpuC.NextValue() }; $q.cpu = [math]::Round($script:cpuC.NextValue(), 0) } catch {}
  $live.q = $q
  $live.nz = @{}
  foreach ($k in $ins.Keys) {
    if (@($cfg.vigilar) -contains [int]$k) { continue }
    if (-not $ins[$k].mt) { continue }
    if ($esp -and $esp.sin_fader -and (@($esp.sin_fader) -contains [int]$k)) { continue }
    $d = 0.0; if ([double]::TryParse("$($ins[$k].vo)", [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$d) -and $d -gt 0.5) { $live.nz[$k] = [math]::Round($d, 0) }
  }
  if ($m -is [Xml.XmlElement]) { $live.master = @{ mu = $m.GetAttribute('muted'); vo = $m.GetAttribute('volume') } }
  foreach ($bn in 'busA', 'busB') {
    $bx = $v.audio.$bn
    if ($bx -is [Xml.XmlElement]) { $live[$bn] = @{ mu = $bx.GetAttribute('muted'); vo = $bx.GetAttribute('volume'); sm = $bx.GetAttribute('sendToMaster') } }
  }
  return @{ live = $live; alertas = $al; ok = $ok; vivo = @{ s = $str; g = $rec; e = $ext }; ver = "$($v.version)"; ed = "$($v.edition)"; preset = "$($v.preset)" }
}

# ---------- Envío ----------
$k = $null
$enviadosHoy = 0; $diaEnvio = (Get-Date).Date
$noAntes = [datetime]::MinValue; $ultimoHash = ''; $ultimoLive = ''; $ultimoE = ''; $ultimoEnvio = [datetime]::MinValue
function Enviar($payload) {
  if ((Get-Date).Date -ne $script:diaEnvio) { $script:diaEnvio = (Get-Date).Date; $script:enviadosHoy = 0 }
  if ($script:enviadosHoy -ge 200) { Log 'Tope diario de envíos alcanzado.'; return }
  $json = $payload | ConvertTo-Json -Depth 6 -Compress
  $body = Sellar $json $script:k
  $url = ($cfg.relay.TrimEnd('/')) + '/' + $script:k.canal
  [void](Invoke-WebRequest -Uri $url -Method Post -Body $body -ContentType 'text/plain; charset=utf-8' -UseBasicParsing -TimeoutSec 10)
  $script:enviadosHoy++; $script:ultimoEnvio = Get-Date
}

function Ciclo {
  $x = Leer-Vmix
  $ahora = [int][double]((Get-Date).ToUniversalTime() - [datetime]'1970-01-01').TotalSeconds
  $p = @{ v = 1; t = $ahora; modo = 'cerrado'; proyecto = $cfg.proyecto; vmix = @{}; vivo = @{}; ok = 0; alertas = @() }
  if ($x) {
    $nombre = ("$($x.vmix.preset)" -split '[\\/]')[-1]
    if ($nombre -ine $cfg.proyecto) { $p.modo = 'otro'; $p.vmix = @{ proyecto = $nombre } }
    else {
      if (((Get-Date) - $script:esperadoHora).TotalMinutes -gt 10 -or -not $script:esperado) { Cargar-Esperado }
      $r = Evaluar $x $script:esperado
      $p.modo = 'activo'; $p.ok = $r.ok; $p.vivo = $r.vivo; $p.vmix = @{ ver = $r.ver; ed = $r.ed; proyecto = $nombre }
      $p.alertas = @($r.alertas | Select-Object -First 60)
      $p.nAlertas = $r.alertas.Count; $p.live = $r.live
    }
  }
  $hash = ($p.modo + '|' + (($p.alertas | ForEach-Object { $_.i + $_.n }) -join ',') + '|' + $p.vivo.s + $p.vivo.g + $p.vmix.proyecto)
  $hashLive = ''
  if ($p.live) {
    # CPU, fotogramas y tiempo de render cambian en cada lectura: no deben provocar un envío por sí solos
    $cl = $p.live.Clone(); $qq = $cl['q']; [void]$cl.Remove('q')
    $qb = ''; if ($qq) { $qb = "$([bool]($qq.cpu -gt 85))$([bool]($qq.rt -gt 85))" }
    $hashLive = ($cl | ConvertTo-Json -Depth 6 -Compress) + $qb
  }
  $seg = ((Get-Date) - $script:ultimoEnvio).TotalSeconds
  $hashE = ''; if ($p.live -and $p.live.emi) { $hashE = ($p.live.emi | ConvertTo-Json -Depth 4 -Compress) }
  $toca = ($hash -ne $script:ultimoHash) -or ($seg -ge $latido) -or (($hashLive -ne $script:ultimoLive) -and ($seg -ge 60)) -or (($hashE -ne $script:ultimoE) -and ($seg -ge 15))
  if ($toca -and (Get-Date) -ge $script:noAntes -and (((Get-Date) - $script:ultimoEnvio).TotalSeconds -ge 8)) {
    try { Enviar $p; $script:ultimoHash = $hash; $script:ultimoLive = $hashLive; $script:ultimoE = $hashE; Log ("Enviado: modo=$($p.modo) alertas=$($p.alertas.Count)") } catch { $script:noAntes = (Get-Date).AddMinutes(10); $det = ''; try { if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $det = ' | ' + $_.ErrorDetails.Message } } catch {}; Log ('Fallo al enviar (reintento en 10 min): ' + $_.Exception.Message + $det) }
  }
}

try {
  Log 'Agente iniciado.'
  $k = Derivar (Leer-Clave)
  if ($Prueba) { Write-Host "Canal: $($k.canal)"; Write-Host (Sellar '{"prueba":"ok"}' $k); exit 0 }
  Cargar-Esperado
  do {
    try { Ciclo } catch { Log ('Error en el ciclo: ' + $_.Exception.Message) }
    if ($Una) { break }
    Start-Sleep -Seconds $intervalo
  } while ($true)
} catch { Log ('Error grave: ' + $_.Exception.Message) } finally { try { $mutex.ReleaseMutex() } catch {} }
