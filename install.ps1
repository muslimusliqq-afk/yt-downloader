# YT Downloader — установка и обновление программы для Windows
# https://github.com/muslimusliqq-afk/yt-downloader
# Установка (в PowerShell):
#   [Net.ServicePointManager]::SecurityProtocol = 'Tls12'; irm https://raw.githubusercontent.com/muslimusliqq-afk/yt-downloader/main/install.ps1 | iex

function Install-YtDownloader([bool]$Silent) {
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

  $repo = 'https://raw.githubusercontent.com/muslimusliqq-afk/yt-downloader/main'
  $page = 'https://github.com/muslimusliqq-afk/yt-downloader'
  $base = Join-Path $env:LOCALAPPDATA 'VideoDL'
  $logFile = Join-Path $base 'update.log'

  function Say([string]$text, [string]$color = 'Gray') {
    if ($Silent) { try { Add-Content -LiteralPath $logFile -Value $text -Encoding UTF8 } catch {} }
    else { Write-Host $text -ForegroundColor $color }
  }
  function Get-Text([string]$url) {
    $wc = New-Object Net.WebClient
    $wc.Encoding = [Text.Encoding]::UTF8
    $wc.Headers['User-Agent'] = 'yt-downloader'
    return $wc.DownloadString($url).TrimStart([char]0xFEFF)
  }
  function Get-File([string]$url, [string]$path) {
    $wc = New-Object Net.WebClient
    $wc.Headers['User-Agent'] = 'yt-downloader'
    $wc.DownloadFile($url, $path)
  }
  function Get-FromZip([string]$url, [string[]]$names) {
    $zip = Join-Path $env:TEMP ('vdl-' + [guid]::NewGuid().ToString('N') + '.zip')
    $dir = $zip + '.dir'
    try {
      Get-File $url $zip
      Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force
      foreach ($n in $names) {
        $src = Get-ChildItem -LiteralPath $dir -Recurse -Filter $n | Select-Object -First 1
        if (-not $src) { throw "в архиве нет файла $n" }
        Copy-Item -LiteralPath $src.FullName -Destination (Join-Path $base $n) -Force
      }
    } finally {
      Remove-Item -LiteralPath $zip, $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
  }

  try {
    if ($Silent) {
      New-Item -ItemType Directory -Path $base -Force | Out-Null
      Set-Content -LiteralPath $logFile -Value "=== $(Get-Date) ===" -Encoding UTF8
    } else {
      Write-Host ''
      Write-Host '  YT Downloader — установка' -ForegroundColor Green
      Write-Host ''
    }

    # ---------- Проверка компьютера ----------
    Say 'Проверяю компьютер…'
    if ($ExecutionContext.SessionState.LanguageMode -ne 'FullLanguage') {
      throw 'PowerShell работает в ограниченном режиме (так бывает на рабочих компьютерах). Установка невозможна без разрешения администратора.'
    }
    $os = [Environment]::OSVersion.Version
    if ($os.Major -lt 10) { throw 'Нужна Windows 10 или Windows 11.' }
    $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    if ($arch -eq 'x86') { throw '32-битная Windows не поддерживается — нужна 64-битная.' }
    if ($arch -eq 'ARM64' -and $os.Build -lt 22000) { throw 'Компьютер с ARM-процессором на Windows 10 не поддерживается — нужна Windows 11.' }
    New-Item -ItemType Directory -Path $base -Force | Out-Null
    $free = (Get-Item -LiteralPath $base).PSDrive.Free
    if ($free -lt 700MB) { throw 'Мало места на диске: нужно хотя бы 700 МБ свободного места.' }
    try { $remoteVer = (Get-Text "$repo/version.txt").Trim() }
    catch { throw "Нет доступа к GitHub. Проверьте интернет (или VPN) и попробуйте снова. ($($_.Exception.Message))" }

    # ---------- Программа ----------
    $verFile = Join-Path $base 'version.txt'
    $localVer = ''
    if (Test-Path -LiteralPath $verFile) { $localVer = (Get-Content -LiteralPath $verFile -Raw).Trim() }
    $files = 'vdl.ps1', 'vdlfiles.ps1', 'vdlwin.ps1'
    $missing = @($files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $base $_)) }).Count -gt 0
    if (-not $Silent -or $missing -or $remoteVer -ne $localVer) {
      Say "Скачиваю программу (версия $remoteVer)…"
      $texts = @{}
      foreach ($f in $files) {
        $t = Get-Text "$repo/app/$f"
        if ($t.Length -lt 500) { throw "файл $f скачался не полностью" }
        $texts[$f] = $t
      }
      # UTF-8 с BOM — иначе PowerShell 5.1 ломает кириллицу
      $bom = New-Object Text.UTF8Encoding $true
      foreach ($f in $files) { [IO.File]::WriteAllText((Join-Path $base $f), $texts[$f], $bom) }
    }

    # ---------- Инструменты ----------
    $ytdlp = Join-Path $base 'yt-dlp.exe'
    if (-not (Test-Path -LiteralPath $ytdlp)) {
      Say 'Скачиваю yt-dlp…'
      Get-File 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe' $ytdlp
    } else {
      Say 'Обновляю yt-dlp…'
      $ErrorActionPreference = 'Continue'
      try { & $ytdlp -U 2>&1 | ForEach-Object { Say "  $_" 'DarkGray' } } catch {}
      $ErrorActionPreference = 'Stop'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $base 'ffmpeg.exe')) -or -not (Test-Path -LiteralPath (Join-Path $base 'ffprobe.exe'))) {
      Say 'Скачиваю ffmpeg (больше 100 МБ, это может занять несколько минут)…'
      Get-FromZip 'https://github.com/yt-dlp/FFmpeg-Builds/releases/latest/download/ffmpeg-master-latest-win64-gpl.zip' @('ffmpeg.exe', 'ffprobe.exe')
    }
    if (-not (Test-Path -LiteralPath (Join-Path $base 'deno.exe'))) {
      Say 'Скачиваю deno (нужен для YouTube)…'
      Get-FromZip 'https://github.com/denoland/deno/releases/latest/download/deno-x86_64-pc-windows-msvc.zip' @('deno.exe')
    }

    # ---------- Регистрация в Windows (ссылки vdl: и vdlf:) ----------
    Say 'Регистрирую программу в Windows…'
    $ps = Join-Path $PSHOME 'powershell.exe'
    $protos = [ordered]@{ vdl = 'vdl.ps1'; vdlf = 'vdlfiles.ps1' }
    foreach ($name in $protos.Keys) {
      $key = "HKCU:\Software\Classes\$name"
      $cmdKey = "$key\shell\open\command"
      if (-not (Test-Path -LiteralPath $cmdKey)) { New-Item -Path $cmdKey -Force | Out-Null }
      Set-ItemProperty -LiteralPath $key -Name '(default)' -Value "URL:$name Protocol"
      Set-ItemProperty -LiteralPath $key -Name 'URL Protocol' -Value ''
      $target = Join-Path $base $protos[$name]
      Set-ItemProperty -LiteralPath $cmdKey -Name '(default)' -Value ("`"$ps`" -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$target`" `"%1`"")
    }

    Set-Content -LiteralPath $verFile -Value $remoteVer -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $base 'lastupdate.txt') -Value (Get-Date -Format 'yyyy-MM-dd') -Encoding ASCII

    if ($Silent) {
      Say "Готово: версия $remoteVer"
    } else {
      Write-Host ''
      Write-Host '  ГОТОВО! Программа установлена.' -ForegroundColor Green
      Write-Host ''
      Write-Host '  Дальше установите скрипты в браузер (шаги 2 и 3 на странице проекта):'
      Write-Host "  $page" -ForegroundColor Cyan
      Write-Host ''
    }
  } catch {
    Say ''
    Say ('  ОШИБКА: ' + $_.Exception.Message) 'Red'
    if (-not $Silent) {
      Say ''
      Say '  Сделайте скриншот этого окна и отправьте тому, кто прислал вам программу.' 'Yellow'
      Say ''
    }
  }
}

Install-YtDownloader ($args -contains '-Update')
