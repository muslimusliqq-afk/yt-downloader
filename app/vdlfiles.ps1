param([string]$Link)
Add-Type -AssemblyName System.Windows.Forms
$app  = 'Скачивание из Instagram'
$base = Join-Path $env:LOCALAPPDATA 'VideoDL'
$env:Path = $base + ';' + [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
$owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true }
$log = Join-Path $base 'last-files.log'
Set-Content -Path $log -Value "=== $(Get-Date) ===" -Encoding UTF8
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
$script:work = $null

function Fail([string]$msg) {
  if ($script:work) { Remove-Item -LiteralPath $script:work -Recurse -Force -ErrorAction SilentlyContinue }
  [System.Windows.Forms.MessageBox]::Show($owner, $msg, $app, 'OK', 'Error') | Out-Null
  exit 1
}

# Тихое уведомление Windows; нажатие на него открывает файл или папку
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

function Clean([string]$s) {
  $s = ($s -replace '[\\/:*?"<>|\x00-\x1f]', '_').Trim().Trim('.')
  if ($s.Length -gt 120) { $s = $s.Substring(0, 120) }
  return $s
}
# Свободное имя: если файл уже есть — добавляем _2, _3, ...
function Unique([string]$dir, [string]$file) {
  $stem = [IO.Path]::GetFileNameWithoutExtension($file)
  $ext = [IO.Path]::GetExtension($file)
  $path = Join-Path $dir $file
  $i = 2
  while (Test-Path -LiteralPath $path) { $path = Join-Path $dir ("${stem}_$i$ext"); $i++ }
  return $path
}
function Get-File([string]$url, [string]$path) {
  try {
    Invoke-WebRequest -Uri $url -OutFile $path -UseBasicParsing -UserAgent $ua -ErrorAction Stop
    return $true
  } catch {
    Add-Content -Path $log -Value "$url`n$($_.Exception.Message)" -Encoding UTF8
    return $false
  }
}
# Картинки иногда приходят в WebP — переводим в обычный JPG
function Fix-Image([string]$path) {
  try {
    $fs = [IO.File]::OpenRead($path)
    $buf = New-Object byte[] 12
    [void]$fs.Read($buf, 0, 12)
    $fs.Close()
    $sig = [Text.Encoding]::ASCII.GetString($buf)
    if ($sig.StartsWith('RIFF') -and $sig.Substring(8, 4) -eq 'WEBP') {
      $tmp = $path + '.conv.jpg'
      & ffmpeg -y -v error -i $path -frames:v 1 -update 1 -q:v 2 $tmp 2>&1 | Out-File -FilePath $log -Append -Encoding UTF8
      if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $tmp)) { Move-Item -LiteralPath $tmp -Destination $path -Force }
    }
  } catch {
    Add-Content -Path $log -Value "Fix-Image: $($_.Exception.Message)" -Encoding UTF8
  }
}

# ---------- Команда от стрелки: vdlf:name=...&u0=...&n0=...&u1=...&n1=... ----------
$p = @{}
foreach ($pair in (($Link -replace '^vdlf:/*', '') -split '&')) {
  $kv = $pair -split '=', 2
  if ($kv.Count -eq 2) { $p[$kv[0]] = [Uri]::UnescapeDataString($kv[1].Replace('+', ' ')) }
}

# Превью YouTube или файлы Instagram
$isYt = ([string]$p['u0']) -match '^https://([^/?#]*\.)?ytimg\.com/'
if ($isYt) { $app = 'Скачивание превью YouTube' }

$name = Clean ([string]$p['name'])
if (-not $name) { $name = if ($isYt) { 'youtube' } else { 'instagram' } }

$items = New-Object System.Collections.Generic.List[object]
for ($i = 0; $p.ContainsKey("u$i"); $i++) {
  $url = [string]$p["u$i"]
  $u = $null
  if (-not [Uri]::TryCreate($url, [UriKind]::Absolute, [ref]$u) -or $u.Scheme -ne 'https') { Fail "Некорректная ссылка:`n$url" }
  # Защита: только серверы Instagram и серверы превью YouTube
  $h = $u.Host.ToLower()
  $okHost = $h.EndsWith('.cdninstagram.com') -or $h.EndsWith('.fbcdn.net') -or $h -eq 'ytimg.com' -or $h.EndsWith('.ytimg.com')
  if (-not $okHost) { Fail "Отклонено: ссылка не с разрешённых серверов (Instagram, YouTube)`n$($u.Host)" }
  $fn = Clean ([string]$p["n$i"])
  if (-not $fn) { $fn = "${name}_$($i + 1).jpg" }
  if (-not [IO.Path]::GetExtension($fn)) { $fn += '.jpg' }
  $items.Add([pscustomobject]@{ Url = $url; File = $fn })
}
if ($items.Count -eq 0) { Fail 'Нечего скачивать.' }

# Последняя выбранная папка (общая с основной программой)
$cfg = Join-Path $base 'lastdir.txt'
$start = Join-Path $env:USERPROFILE 'Downloads'
if (Test-Path $cfg) { $d = (Get-Content $cfg -Raw).Trim(); if ($d -and (Test-Path $d)) { $start = $d } }

# ---------- Один файл: окно «Куда сохранить» ----------
if ($items.Count -eq 1) {
  $it = $items[0]
  $ext = [IO.Path]::GetExtension($it.File).ToLower()
  $isVid = $ext -eq '.mp4'
  $dlg = New-Object System.Windows.Forms.SaveFileDialog
  $dlg.Title = if ($isVid) { 'Куда сохранить видео' } elseif ($isYt) { 'Куда сохранить превью' } else { 'Куда сохранить фото' }
  $dlg.Filter = if ($isVid) { 'Видео MP4 (*.mp4)|*.mp4' } else { 'Фото JPG (*.jpg)|*.jpg' }
  $dlg.InitialDirectory = $start
  $dlg.FileName = Split-Path (Unique $start $it.File) -Leaf
  if ($dlg.ShowDialog($owner) -ne [System.Windows.Forms.DialogResult]::OK) { exit 0 }
  $out = $dlg.FileName
  Set-Content -Path $cfg -Value (Split-Path $out -Parent) -Encoding UTF8

  # Скачиваем во временную папку, на место кладём готовый файл одним действием
  $script:work = Join-Path $env:TEMP ('vdlf-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $script:work | Out-Null
  $tmp = Join-Path $script:work ('file' + $ext)
  if (-not (Get-File $it.Url $tmp)) { Fail "Не получилось скачать файл.`nОтчёт: $log" }
  if (-not $isVid) { Fix-Image $tmp }
  try { Move-Item -LiteralPath $tmp -Destination $out -Force -ErrorAction Stop }
  catch { Fail "Не удалось сохранить файл:`n$out`n`n$($_.Exception.Message)" }
  Remove-Item -LiteralPath $script:work -Recurse -Force -ErrorAction SilentlyContinue
  $done = if ($isVid) { 'Видео скачано' } elseif ($isYt) { 'Превью скачано' } else { 'Фото скачано' }
  Notify $done (Split-Path $out -Leaf) $out
  exit 0
}

# ---------- Несколько файлов: выбор папки, внутри — папка поста ----------
$fb = New-Object System.Windows.Forms.FolderBrowserDialog
$fb.Description = "Куда сохранить? Внутри будет создана папка «$name»"
$fb.SelectedPath = $start
$fb.ShowNewFolderButton = $true
if ($fb.ShowDialog($owner) -ne [System.Windows.Forms.DialogResult]::OK) { exit 0 }
Set-Content -Path $cfg -Value $fb.SelectedPath -Encoding UTF8

$dest = Join-Path $fb.SelectedPath $name
$n = 2
while (Test-Path -LiteralPath $dest) { $dest = Join-Path $fb.SelectedPath "${name}_$n"; $n++ }
New-Item -ItemType Directory -Path $dest | Out-Null

$ok = 0
foreach ($it in $items) {
  $target = Unique $dest $it.File
  if (Get-File $it.Url $target) {
    if ([IO.Path]::GetExtension($target).ToLower() -ne '.mp4') { Fix-Image $target }
    $ok++
  }
}
if ($ok -eq 0) {
  Remove-Item -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue
  Fail "Не получилось скачать ни одного файла.`nОтчёт: $log"
}
Notify 'Карусель скачана' "$ok из $($items.Count) файлов — $name" $dest
