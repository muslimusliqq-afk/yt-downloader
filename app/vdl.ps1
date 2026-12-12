# YT Downloader — программа скачивания (ссылки vdl:)
# https://github.com/muslimusliqq-afk/yt-downloader
param([string]$Link)
Add-Type -AssemblyName System.Windows.Forms
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$app  = 'Скачивание видео'
$base = Join-Path $env:LOCALAPPDATA 'VideoDL'
$repoRaw = 'https://raw.githubusercontent.com/muslimusliqq-afk/yt-downloader/main'
$env:Path = $base + ';' + [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
$owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true }
$mainLog = Join-Path $base 'last.log'
$log = $mainLog
Set-Content -Path $log -Value "=== $(Get-Date) ===" -Encoding UTF8
$jobsDir = Join-Path $base 'jobs'
$ru  = [Globalization.CultureInfo]::GetCultureInfo('ru-RU')
$inv = [Globalization.CultureInfo]::InvariantCulture
$script:work = $null
$script:job = $null
$script:jobFile = $null
$script:cancelFile = $null
$script:proc = $null
$script:lastSave = [datetime]::MinValue

function Log([string]$s) { Add-Content -Path $log -Value $s -Encoding UTF8 }

# Раз в день — тихая проверка обновлений на GitHub (в фоне, не мешает скачиванию)
function Start-Update {
  try {
    $stamp = Join-Path $base 'lastupdate.txt'
    $today = Get-Date -Format 'yyyy-MM-dd'
    if ((Test-Path -LiteralPath $stamp) -and ((Get-Content -LiteralPath $stamp -Raw).Trim() -eq $today)) { return }
    Set-Content -LiteralPath $stamp -Value $today -Encoding ASCII
    $cmd = "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; " +
           "`$wc = New-Object Net.WebClient; `$wc.Encoding = [Text.Encoding]::UTF8; " +
           "`$t = `$wc.DownloadString('$repoRaw/install.ps1').TrimStart([char]0xFEFF); " +
           "& ([scriptblock]::Create(`$t)) -Update"
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
    Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WindowStyle Hidden -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $enc)
  } catch {}
}

# ---------- Состояние загрузки для окна «Загрузки» ----------
function Save-Job([bool]$force = $false) {
  if (-not $script:job) { return }
  $now = Get-Date
  if (-not $force -and ($now - $script:lastSave).TotalMilliseconds -lt 500) { return }
  $script:lastSave = $now
  $json = ConvertTo-Json -InputObject $script:job -Compress
  $enc = New-Object Text.UTF8Encoding $false
  $tries = if ($force) { 20 } else { 1 }
  for ($i = 0; $i -lt $tries; $i++) {
    try { [IO.File]::WriteAllText($script:jobFile, $json, $enc); return }
    catch { if ($force) { Start-Sleep -Milliseconds 100 } }
  }
}

function Remove-Work {
  if (-not $script:work) { return }
  for ($i = 0; $i -lt 10 -and (Test-Path -LiteralPath $script:work); $i++) {
    Remove-Item -LiteralPath $script:work -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $script:work) { Start-Sleep -Milliseconds 300 }
  }
}

function Stop-Proc {
  $pr = $script:proc
  if ($pr) {
    try { if (-not $pr.HasExited) { & taskkill.exe /PID $pr.Id /T /F 2>&1 | Out-Null; [void]$pr.WaitForExit(5000) } } catch {}
  }
  $script:proc = $null
}

function Fail([string]$msg) {
  Stop-Proc
  Remove-Work
  if ($script:job) {
    if ($log -ne $mainLog) { Copy-Item -LiteralPath $log -Destination $mainLog -Force -ErrorAction SilentlyContinue }
    $script:job.status = 'error'
    $script:job.err = (($msg -split "`n")[0]).Trim()
    $script:job.log = $mainLog
    $script:job.busy = $false
    Save-Job $true
  }
  Start-Update
  [System.Windows.Forms.MessageBox]::Show($owner, $msg, $app, 'OK', 'Error') | Out-Null
  exit 1
}
function FailLog([string]$msg) {
  $tail = (Get-Content -LiteralPath $log -Tail 6 -ErrorAction SilentlyContinue) -join "`n"
  Fail "$msg`n`n$tail`n`nПолный отчёт: $mainLog"
}

# Отмена из окна «Загрузки»: останавливаем всё и удаляем недокачанное
function Cancel-Job {
  Stop-Proc
  Remove-Work
  $script:job = $null
  foreach ($x in @($script:jobFile, $script:cancelFile, $log)) {
    if (-not $x) { continue }
    for ($i = 0; $i -lt 10 -and (Test-Path -LiteralPath $x); $i++) {
      Remove-Item -LiteralPath $x -Force -ErrorAction SilentlyContinue
      if (Test-Path -LiteralPath $x) { Start-Sleep -Milliseconds 100 }
    }
  }
  exit 0
}

# Тихое уведомление Windows; нажатие на него открывает файл
function Notify([string]$title, [string]$text, [string]$file) {
  try {
    [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
    [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
    $e = [Security.SecurityElement]
    $launch = ''
    if ($file) { $launch = ' activationType="protocol" launch="' + $e::Escape(([Uri]$file).AbsoluteUri) + '"' }
    $xml = "<toast$launch><visual><binding template=`"ToastGeneric`"><text>$($e::Escape($title))</text><text>$($e::Escape($text))</text></binding></visual><audio silent=`"true`"/></toast>"
    $doc = New-Object Windows.Data.Xml.Dom.XmlDocument
    $doc.LoadXml($xml)
    $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
    [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show([Windows.UI.Notifications.ToastNotification]::new($doc))
  } catch {
    if ($file) { [System.Windows.Forms.MessageBox]::Show($owner, "$title`n$text", $app) | Out-Null }
  }
}

function YtDlp([string[]]$a) {
  & yt-dlp --encoding utf-8 @a 2>&1 | Out-File -FilePath $log -Append -Encoding UTF8
  return $LASTEXITCODE
}

# ---------- Запуск программы с чтением прогресса ----------
function QArg([string]$a) {
  if ($a -eq '') { return '""' }
  if ($a -notmatch '[\s"]') { return $a }
  $sb = New-Object Text.StringBuilder
  [void]$sb.Append('"')
  $bs = 0
  foreach ($ch in $a.ToCharArray()) {
    if ($ch -eq [char]'\') { $bs++; continue }
    if ($ch -eq [char]'"') { [void]$sb.Append([char]'\', 2 * $bs + 1); [void]$sb.Append('"'); $bs = 0; continue }
    if ($bs) { [void]$sb.Append([char]'\', $bs); $bs = 0 }
    [void]$sb.Append($ch)
  }
  if ($bs) { [void]$sb.Append([char]'\', 2 * $bs) }
  [void]$sb.Append('"')
  return $sb.ToString()
}

function Run-Proc([string]$exe, [string[]]$argv, [string]$handler) {
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $exe
  $psi.Arguments = (@($argv | ForEach-Object { QArg $_ })) -join ' '
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
  $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
  $psi.EnvironmentVariables['PYTHONUNBUFFERED'] = '1'
  Log ('> ' + [IO.Path]::GetFileName($exe) + ' ' + $psi.Arguments)
  $script:proc = [Diagnostics.Process]::Start($psi)
  $so = $script:proc.StandardOutput
  $se = $script:proc.StandardError
  $tOut = $so.ReadLineAsync()
  $tErr = $se.ReadLineAsync()
  $outOpen = $true; $errOpen = $true
  while ($outOpen -or $errOpen) {
    $wait = New-Object 'System.Collections.Generic.List[System.Threading.Tasks.Task]'
    if ($outOpen) { $wait.Add($tOut) }
    if ($errOpen) { $wait.Add($tErr) }
    [void][System.Threading.Tasks.Task]::WaitAny($wait.ToArray(), 400)
    if ($outOpen -and $tOut.IsCompleted) {
      $line = $null; try { $line = $tOut.Result } catch {}
      if ($null -eq $line) { $outOpen = $false } else { & $handler $line; $tOut = $so.ReadLineAsync() }
    }
    if ($errOpen -and $tErr.IsCompleted) {
      $line = $null; try { $line = $tErr.Result } catch {}
      if ($null -eq $line) { $errOpen = $false } else { & $handler $line; $tErr = $se.ReadLineAsync() }
    }
    if ($script:cancelFile -and (Test-Path -LiteralPath $script:cancelFile)) { Cancel-Job }
    Save-Job
  }
  $script:proc.WaitForExit()
  $rc = $script:proc.ExitCode
  $script:proc = $null
  return $rc
}

# ---------- Форматирование ----------
function Num([string]$s) {
  $d = 0.0
  if ([double]::TryParse($s, [Globalization.NumberStyles]::Float, $inv, [ref]$d)) { return $d }
  return -1.0
}
function Fmt-Size([double]$b) {
  if ($b -ge 1GB) { return ($b / 1GB).ToString('0.0', $ru) + ' ГБ' }
  if ($b -ge 1MB) { return ($b / 1MB).ToString('0', $ru) + ' МБ' }
  return ([Math]::Max(1.0, [Math]::Round($b / 1KB))).ToString('0', $ru) + ' КБ'
}
function Fmt-Dur([double]$sec) {
  $s = [int][Math]::Max(0.0, [Math]::Round($sec))
  if ($s -lt 60) { return "$s с" }
  $m = [int][Math]::Round($s / 60.0)
  if ($m -lt 60) { return "$m мин" }
  $h = [int][Math]::Floor($m / 60.0)
  $mm = $m % 60
  if ($mm -eq 0) { return "$h ч" }
  return "$h ч $mm мин"
}
function Fmt-Eta([double]$sec) { return '~' + (Fmt-Dur $sec) }

function Codec-Name([string]$c) {
  if (-not $c -or $c -eq 'none' -or $c -eq 'NA') { return '' }
  if ($c -match '^av0?1') { return 'AV1' }
  if ($c -match '^vp0?9') { return 'VP9' }
  if ($c -match '^(avc|h264)') { return 'H.264' }
  if ($c -match '^(hev|hvc|h265)') { return 'H.265' }
  if ($c -match '^vp0?8') { return 'VP8' }
  return ($c -split '\.')[0].ToUpper()
}
function Q-Label([int]$v) {
  if ($v -ge 2160) { return '4K' }
  if ($v -ge 1440) { return '2K' }
  return "${v}p"
}
function Make-Quality($i) {
  $w = 0; $h = 0
  [void][int]::TryParse([string]$i.width, [ref]$w)
  [void][int]::TryParse([string]$i.height, [ref]$h)
  $parts = New-Object System.Collections.Generic.List[string]
  $tier = 0
  if ($w -gt 0 -and $h -gt 0) {
    $long = [Math]::Max($w, $h); $short = [Math]::Min($w, $h)
    if ($long -ge 3800 -or $short -ge 2160) { $tier = 2160; $lbl = '4K' }
    elseif ($long -ge 2500 -or $short -ge 1440) { $tier = 1440; $lbl = '2K' }
    else { $tier = $short; $lbl = "${short}p" }
    $parts.Add("$w×$h ($lbl)")
  }
  $fps = Num ([string]$i.fps)
  if ($fps -gt 0) { $parts.Add(([Math]::Round($fps)).ToString('0') + ' fps') }
  $vc = Codec-Name ([string]$i.vcodec)
  if ($vc) {
    if (($codec -eq 'h264' -or $site -eq 'tt') -and $vc -ne 'H.264') { $parts.Add("$vc → H.264") } else { $parts.Add($vc) }
  }
  $parts.Add('MP4')
  $txt = $parts -join ' · '
  if ($site -eq 'yt' -and $tier -gt 0 -and $tier -lt $q) { $txt += ' · ' + (Q-Label $q) + ' у этого видео нет' }
  return $txt
}

# ---------- Прогресс yt-dlp ----------
function Update-DlStatus {
  $n = $script:streams.Count
  if ($n -eq 0) { return }
  $total = 0.0; $done = 0.0; $cur = 0; $curKind = ''; $i = 0; $allFin = $true
  foreach ($sk in @($script:streams.Keys)) {
    $i++
    $st = $script:streams[$sk]
    $done += [double]$st.done
    $total += [Math]::Max([double]$st.size, [double]$st.done)
    if (-not $st.fin) { $allFin = $false; if ($cur -eq 0) { $cur = $i; $curKind = $st.kind } }
  }
  $nAll = [Math]::Max($n, $script:expected)
  if ($n -lt $nAll) { $allFin = $false; if ($cur -eq 0) { $cur = $n + 1 } }
  $steps = $nAll
  if ($nAll -ge 2) { $steps++ }
  if ($script:predictEnc) { $steps++ }
  if ($allFin) {
    $script:job.pct = 100; $script:job.busy = $true; $script:job.eta = ''
    if ($nAll -ge 2) { $script:job.stage = "Этап $($nAll + 1) из ${steps}: склейка видео и звука…" }
    else { $script:job.stage = 'Обработка файла…' }
    Save-Job $true
    return
  }
  if (-not $curKind) { $curKind = if ($nAll -ge 2 -and $cur -ge 2) { 'звук' } else { 'видео' } }
  $parts = New-Object System.Collections.Generic.List[string]
  if ($steps -gt 1) { $parts.Add("Этап $cur из ${steps}: $curKind") } else { $parts.Add('Скачивание') }
  if ($total -gt 0) { $parts.Add((Fmt-Size $done) + ' из ' + (Fmt-Size $total)) }
  if ($script:spd -gt 0) { $parts.Add((Fmt-Size $script:spd) + '/с') }
  $script:job.stage = $parts -join ' · '
  $script:job.busy = $false
  $script:job.pct = if ($total -gt 0) { [Math]::Min(99.9, $done / $total * 100) } else { 0 }
  if ($total -gt 0 -and $script:spd -gt 0) { $script:job.eta = 'Осталось ' + (Fmt-Eta (($total - $done) / $script:spd)) }
  else { $script:job.eta = 'Осталось: считаю…' }
  Save-Job
}

function On-YtLine([string]$line) {
  if ($line.StartsWith('VDLP ')) {
    $a = $line.Substring(5).Split('|')
    if ($a.Count -lt 7) { return }
    $sk = 'f' + $a[0]
    if (-not $script:streams.Contains($sk)) { $script:streams[$sk] = @{ size = 0.0; done = 0.0; fin = $false; kind = '' } }
    $st = $script:streams[$sk]
    $dl = Num $a[2]; $tot = Num $a[3]
    if ($tot -le 0) { $tot = Num $a[4] }
    $sp = Num $a[5]
    if ($tot -gt 0) { $st.size = $tot }
    if ($dl -ge 0) { $st.done = $dl }
    if ($a[1] -eq 'finished') {
      $st.fin = $true
      if ($st.done -gt 0) { $st.size = $st.done } elseif ($st.size -gt 0) { $st.done = $st.size }
    }
    if ($sp -gt 0) {
      if ($script:spd -gt 0) { $script:spd = $script:spd * 0.7 + $sp * 0.3 } else { $script:spd = $sp }
    }
    Update-DlStatus
  }
  elseif ($line.StartsWith('VDLI ')) {
    try {
      $i = $line.Substring(5) | ConvertFrom-Json
      if ($i.title) { $script:job.title = [string]$i.title }
      $ch = ''
      if ($i.channel) { $ch = [string]$i.channel } elseif ($i.uploader) { $ch = [string]$i.uploader }
      $script:job.sub = (@($ch, $siteName) | Where-Object { $_ }) -join ' · '
      $script:job.quality = Make-Quality $i
      if ($codec -eq 'h264' -or $site -eq 'tt') {
        $vc = [string]$i.vcodec; $ac = [string]$i.acodec
        $script:predictEnc = ($vc -and $vc -ne 'none' -and $vc -notmatch '^(avc|h264)') -or ($ac -and $ac -ne 'none' -and $ac -notmatch '^(mp4a|aac)')
      }
      Save-Job $true
    } catch { Log "VDLI: $($_.Exception.Message)" }
  }
  elseif ($line.StartsWith('VDLR ')) {
    try {
      $arr = $line.Substring(5) | ConvertFrom-Json
      foreach ($f in @($arr)) {
        if ($null -eq $f) { continue }
        $size = 0.0
        if ($f.filesize) { $size = [double]$f.filesize } elseif ($f.filesize_approx) { $size = [double]$f.filesize_approx }
        $kind = if ([string]$f.vcodec -eq 'none') { 'звук' } else { 'видео' }
        $script:streams['f' + [string]$f.format_id] = @{ size = $size; done = 0.0; fin = $false; kind = $kind }
      }
      $script:expected = $script:streams.Count
    } catch { }
  }
  elseif ($line.Trim()) { Log $line }
}

# ---------- Прогресс перекодирования ffmpeg ----------
function Update-EncStatus {
  $t = $script:encT; $d = $script:encDur
  $el = ((Get-Date) - $script:encT0).TotalSeconds
  $txt = $script:encLabel
  if ($script:encSpeed -gt 0) { $txt += ' · скорость ×' + $script:encSpeed.ToString('0.0', $ru) }
  if ($d -gt 0) {
    $script:job.encPct = [Math]::Min(99.9, [Math]::Max(0.0, $t / $d * 100))
    if ($el -ge 5 -and $t -gt 0) { $script:job.eta = 'Осталось ' + (Fmt-Eta (($d - $t) * $el / $t)) }
  } else {
    $txt += ' · обработано ' + (Fmt-Dur $t)
  }
  $script:job.encText = $txt
  Save-Job
}
function On-FfLine([string]$line) {
  if ($line -match '^out_time_us=(\d+)') { $script:encT = [double]$Matches[1] / 1000000 }
  elseif ($line -match '^speed=\s*([\d.]+)x') { $script:encSpeed = [double]$Matches[1] }
  elseif ($line -match '^progress=') { Update-EncStatus }
  elseif ($line -notmatch '^[a-z_0-9]+=') { if ($line.Trim()) { Log $line } }
}

# ---------- Окно «Загрузки» (одно на все скачивания) ----------
function Start-Window {
  $m = $null
  if ([System.Threading.Mutex]::TryOpenExisting('Local\VideoDL-Window', [ref]$m)) { $m.Dispose(); return }
  $win = Join-Path $base 'vdlwin.ps1'
  if (-not (Test-Path -LiteralPath $win)) { return }
  $ps = Join-Path $PSHOME 'powershell.exe'
  Start-Process -FilePath $ps -WindowStyle Hidden -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', "`"$win`"")
}

# ---------- Команда от кнопки ----------
$p = @{}
foreach ($pair in (($Link -replace '^vdl:/*', '') -split '&')) {
  $kv = $pair -split '=', 2
  if ($kv.Count -eq 2) { $p[$kv[0]] = [Uri]::UnescapeDataString($kv[1].Replace('+', ' ')) }
}
$mode = [string]$p['mode']; if (-not $mode) { $mode = 'video' }
if ($mode -notin 'video', 'audio', 'subs') { Fail "Неизвестный режим: $mode" }
$url = [string]$p['url']
[int]$q = 2160
[void][int]::TryParse([string]$p['q'], [ref]$q)
if ($q -notin 360, 480, 720, 1080, 1440, 2160) { $q = 2160 }
$codec = [string]$p['codec']; if ($codec -ne 'h264') { $codec = 'orig' }
$lang = [string]$p['lang']; if ($lang -notin 'orig', 'ru', 'uk', 'en') { $lang = 'orig' }

# Защита: только https-ссылки разрешённых сайтов
$u = $null
if (-not [Uri]::TryCreate($url, [UriKind]::Absolute, [ref]$u) -or $u.Scheme -ne 'https') { Fail "Некорректная ссылка:`n$url" }
$allowed = 'youtube.com','youtu.be','instagram.com','cdninstagram.com','fbcdn.net','tiktok.com','soundcloud.com'
if (-not ($allowed | Where-Object { $u.Host -eq $_ -or $u.Host.EndsWith(".$_") })) { Fail "Отклонено: ссылка не с разрешённого сайта`n$($u.Host)" }
if (-not (Get-Command yt-dlp -ErrorAction SilentlyContinue)) { Fail 'Не найден yt-dlp.' }

$site = 'ig'
if ($u.Host -like '*youtu*') { $site = 'yt' }
elseif ($u.Host -like '*tiktok.com') { $site = 'tt' }
elseif ($u.Host -like '*soundcloud.com') { $site = 'sc' }
if ($site -eq 'sc' -and $mode -eq 'video') { $mode = 'audio' }
if ($mode -eq 'subs' -and $site -ne 'yt') { Fail 'Субтитры можно скачать только с YouTube.' }

$name = ([string]$p['name'] -replace '[\\/:*?"<>|\x00-\x1f]', '_').Trim().Trim('.')
if (-not $name) { $name = 'video' }
if ($name.Length -gt 120) { $name = $name.Substring(0, 120) }

$kinds = @{
  video = @{ ext = '.mp4'; filter = 'Видео MP4 (*.mp4)|*.mp4';    title = 'Куда сохранить видео';    done = 'Видео скачано' }
  audio = @{ ext = '.mp3'; filter = 'Музыка MP3 (*.mp3)|*.mp3';   title = 'Куда сохранить музыку';   done = 'Музыка скачана' }
  subs  = @{ ext = '.srt'; filter = 'Субтитры SRT (*.srt)|*.srt'; title = 'Куда сохранить субтитры'; done = 'Субтитры скачаны' }
}
$k = $kinds[$mode]

# ---------- Субтитры: какие есть и какой язык взять ----------
function Get-Subs {
  $lines = & yt-dlp --encoding utf-8 --no-playlist --skip-download -O '%(language)s' -O '%(subtitles)j' -O '%(automatic_captions)j' -- $url 2>&1
  $rc = $LASTEXITCODE
  $lines | Where-Object { $_ -is [Management.Automation.ErrorRecord] } | ForEach-Object { Log "$_" }
  $txt = @($lines | Where-Object { $_ -isnot [Management.Automation.ErrorRecord] } | ForEach-Object { "$_" })
  if ($rc -ne 0 -or $txt.Count -lt 3) { return $null }
  $s = @{ lang = $txt[-3]; man = @(); auto = @() }
  if ($s.lang -eq 'NA') { $s.lang = '' }
  try {
    if ($txt[-2] -ne 'NA') { $s.man  = @(($txt[-2] | ConvertFrom-Json).PSObject.Properties | ForEach-Object Name | Where-Object { $_ -ne 'live_chat' }) }
    if ($txt[-1] -ne 'NA') { $s.auto = @(($txt[-1] | ConvertFrom-Json).PSObject.Properties | ForEach-Object Name) }
  } catch { Log "$_"; return $null }
  return $s
}
function Pick($s, [string]$want) {
  $man = $s.man; $auto = $s.auto; $vl = $s.lang
  if ($want -eq 'orig') {
    if ($vl) { $m = $man | Where-Object { $_ -eq $vl -or $_ -like "$vl-*" } | Select-Object -First 1; if ($m) { return $m } }
    if ($man.Count) { return $man[0] }
    $a = $auto | Where-Object { $_ -like '*-orig' } | Select-Object -First 1; if ($a) { return $a }
    if ($vl -and ($auto -contains $vl)) { return $vl }
    return $null
  }
  $m = $man | Where-Object { $_ -eq $want -or $_ -like "$want-*" } | Select-Object -First 1; if ($m) { return $m }
  if ($auto -contains "$want-orig") { return "$want-orig" }
  if ($auto -contains $want) { return $want }
  return $null
}

# ---------- Куда сохранить ----------
function Get-OutPath {
  $fixed = [string]$p['dir']
  if ($fixed) {
    if (-not (Test-Path -LiteralPath $fixed -PathType Container)) { Fail "Папка из настроек кнопки не найдена:`n$fixed" }
    $o = Join-Path $fixed ($name + $k.ext); $i = 2
    while (Test-Path -LiteralPath $o) { $o = Join-Path $fixed ("$name ($i)" + $k.ext); $i++ }
    return $o
  }
  $cfg = Join-Path $base 'lastdir.txt'
  $start = Join-Path $env:USERPROFILE 'Downloads'
  if (Test-Path $cfg) { $d = (Get-Content $cfg -Raw).Trim(); if ($d -and (Test-Path $d)) { $start = $d } }
  $dlg = New-Object System.Windows.Forms.SaveFileDialog
  $dlg.Title = $k.title
  $dlg.Filter = $k.filter
  $dlg.InitialDirectory = $start
  $dlg.FileName = $name + $k.ext
  if ($dlg.ShowDialog($owner) -ne [System.Windows.Forms.DialogResult]::OK) { exit 0 }
  Set-Content -Path $cfg -Value (Split-Path $dlg.FileName -Parent) -Encoding UTF8
  return $dlg.FileName
}

$key = $null
if ($mode -eq 'subs') {
  Notify 'Ищу субтитры…' $name ''
  $s = Get-Subs
  if (-not $s) { FailLog 'Не удалось получить список субтитров.' }
  $key = Pick $s $lang
  if (-not $key) {
    if (($s.man.Count + $s.auto.Count) -eq 0) { Fail 'У этого видео нет субтитров — ни авторских, ни автоматических. Обычно так бывает, если в видео нет речи.' }
    Fail 'Нет субтитров на выбранном языке. Поменяйте язык в настройках кнопки (шестерёнка в меню).'
  }
}

$out = Get-OutPath

# Всё собирается во временной папке, в выбранное место попадает только готовый файл
$script:work = Join-Path $env:TEMP ('vdl-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $script:work | Out-Null
$tpl = ((Join-Path $script:work 'out') -replace '%', '%%') + '.%(ext)s'
$file = $null
$t0 = Get-Date

switch ($mode) {
  'video' {
    if ($site -eq 'tt')        { $f = 'b/bv*+ba'; $sort = "vcodec:h264,res:$q" }   # TikTok: без водяного знака, H.264
    elseif ($codec -eq 'h264') { $f = 'bv*[vcodec^=avc1]+ba[ext=m4a]/b[vcodec^=avc1]/bv*+ba/b'; $sort = "res:$q" }
    else                       { $f = 'bv*+ba[acodec^=mp4a]/bv*+ba/b'; $sort = "res:$q" }      # оригинал без потерь

    # Карточка загрузки для окна «Загрузки»
    $siteName = @{ yt = 'YouTube'; ig = 'Instagram'; tt = 'TikTok' }[$site]
    New-Item -ItemType Directory -Path $jobsDir -Force | Out-Null
    $jobId = (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '-' + $PID
    $script:jobFile = Join-Path $jobsDir "$jobId.json"
    $script:cancelFile = Join-Path $jobsDir "$jobId.cancel"
    $log = Join-Path $jobsDir "$jobId.log"
    Set-Content -Path $log -Value "=== $(Get-Date) === $url" -Encoding UTF8
    $script:streams = [ordered]@{}
    $script:expected = 0
    $script:spd = 0.0
    $script:predictEnc = $false
    $script:job = @{
      id = $jobId; pid = $PID; status = 'running'; title = $name; sub = $siteName; quality = ''
      stage = 'Подготовка: получаю данные о видео…'; pct = 0; busy = $true; eta = ''
      enc = $false; encText = ''; encPct = 0; out = $out; doneText = ''; err = ''; log = $log
    }
    Save-Job $true
    Start-Window

    $ytdlp = (Get-Command yt-dlp).Source
    $pt = 'download:VDLP %(info.format_id)s|%(progress.status)s|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s'
    $ya = @('--encoding', 'utf-8', '--no-playlist', '--no-mtime', '--no-simulate',
            '--progress', '--newline', '--progress-delta', '0.5', '--progress-template', $pt,
            '--print', 'before_dl:VDLI %(.{title,channel,uploader,width,height,fps,vcodec,acodec,duration})j',
            '--print', 'before_dl:VDLR %(requested_formats.:.{format_id,filesize,filesize_approx,vcodec,acodec})j',
            '-f', $f, '-S', $sort, '--merge-output-format', 'mp4', '-o', $tpl, '--', $url)
    $rc = Run-Proc $ytdlp $ya 'On-YtLine'
    $file = Join-Path $script:work 'out.mp4'
    if ($rc -ne 0 -or -not (Test-Path -LiteralPath $file)) { FailLog "Не получилось скачать видео (код $rc)." }

    if ($codec -eq 'h264' -or $site -eq 'tt') {
      # Если пришёл не H.264/AAC — перекодируем, чтобы открывалось везде
      $vc = & ffprobe -v error -select_streams v:0 -show_entries stream=codec_name -of 'default=nw=1:nk=1' $file 2>$null | Select-Object -First 1
      $ac = & ffprobe -v error -select_streams a:0 -show_entries stream=codec_name -of 'default=nw=1:nk=1' $file 2>$null | Select-Object -First 1
      if ($vc -ne 'h264' -or ($ac -and $ac -ne 'aac')) {
        $conv = Join-Path $script:work 'conv.mp4'
        $vArgs = if ($vc -eq 'h264') { @('-c:v', 'copy') } else { @('-c:v', 'libx264', '-preset', 'veryfast', '-crf', '18', '-pix_fmt', 'yuv420p') }
        $aArgs = if ($ac -eq 'aac') { @('-c:a', 'copy') } else { @('-c:a', 'aac', '-b:a', '192k') }

        $durTxt = & ffprobe -v error -show_entries format=duration -of 'default=nw=1:nk=1' $file 2>$null | Select-Object -First 1
        $script:encDur = Num ([string]$durTxt)
        $script:encT = 0.0
        $script:encSpeed = 0.0
        $script:encT0 = Get-Date
        $dlSteps = [Math]::Max(1, $script:streams.Count)
        if ($dlSteps -ge 2) { $dlSteps++ }
        $label = if ($vc -eq 'h264') { 'перекодирование звука в AAC' } else { 'перекодирование в H.264' }
        $script:encLabel = "Этап $($dlSteps + 1) из $($dlSteps + 1): $label"
        $script:job.pct = 100
        $script:job.busy = $false
        $script:job.stage = 'Скачано · ' + (Fmt-Size ((Get-Item -LiteralPath $file).Length))
        $script:job.enc = $true
        $script:job.encText = $script:encLabel
        $script:job.encPct = 0
        $script:job.eta = 'Осталось: считаю…'
        Save-Job $true

        $ffmpeg = (Get-Command ffmpeg).Source
        $fa = @('-y', '-v', 'error', '-nostats', '-progress', 'pipe:1', '-i', $file) + $vArgs + $aArgs + @('-movflags', '+faststart', $conv)
        $rc2 = Run-Proc $ffmpeg $fa 'On-FfLine'
        if ($rc2 -ne 0 -or -not (Test-Path -LiteralPath $conv)) { FailLog 'Не удалось перевести видео в H.264.' }
        $file = $conv
      }
    }
  }
  'audio' {
    # MP3 берётся как есть, если сайт его отдаёт (SoundCloud); название, исполнитель и обложка — внутрь файла
    $rc = YtDlp @('--no-playlist', '--no-mtime', '--no-progress', '-f', 'ba[ext=mp3]/ba/b', '-x', '--audio-format', 'mp3', '--audio-quality', '192K',
                  '--embed-metadata', '--embed-thumbnail', '--convert-thumbnails', 'jpg', '-o', $tpl, '--', $url)
    $file = Join-Path $script:work 'out.mp3'
    if ($rc -ne 0 -or -not (Test-Path -LiteralPath $file)) { FailLog "Не получилось скачать музыку (код $rc)." }
  }
  'subs' {
    $rc = YtDlp @('--no-playlist', '--skip-download', '--write-subs', '--write-auto-subs', '--sub-langs', $key, '--convert-subs', 'srt', '-P', $script:work, '-o', 'sub', '--', $url)
    $srt = Get-ChildItem -LiteralPath $script:work -Filter '*.srt' | Select-Object -First 1
    if (-not $srt) { FailLog "Не получилось скачать субтитры (код $rc)." }
    $file = $srt.FullName
  }
}

# Готовый файл — одним действием на место
if ($script:job) {
  if (Test-Path -LiteralPath $script:cancelFile) { Cancel-Job }
  $script:job.stage = 'Сохранение в выбранную папку…'
  $script:job.busy = $true
  $script:job.eta = ''
  if ($script:job.enc) { $script:job.encPct = 100 }
  Save-Job $true
}
try { Move-Item -LiteralPath $file -Destination $out -Force -ErrorAction Stop }
catch { Fail "Не удалось сохранить файл:`n$out`n`n$($_.Exception.Message)" }
Remove-Work

$shown = $name
if ($script:job) {
  $size = 0
  try { $size = (Get-Item -LiteralPath $out).Length } catch {}
  $el = ((Get-Date) - $t0).TotalSeconds
  $script:job.status = 'done'
  $script:job.busy = $false
  $script:job.pct = 100
  $script:job.eta = ''
  $script:job.out = $out
  $script:job.doneText = 'Готово · ' + (Fmt-Size $size) + ' · за ' + (Fmt-Dur $el)
  Save-Job $true
  $shown = $script:job.title
}
Notify $k.done $shown $out
Start-Update
