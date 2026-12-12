# vdlwin.ps1 — окно «Загрузки»: прогресс всех скачиваний видео (запускается из vdl.ps1)
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$base    = Join-Path $env:LOCALAPPDATA 'VideoDL'
$jobsDir = Join-Path $base 'jobs'
$winCfg  = Join-Path $base 'window.txt'
$mainLog = Join-Path $base 'last.log'
New-Item -ItemType Directory -Path $jobsDir -Force | Out-Null

# Окно может быть только одно
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\VideoDL-Window', [ref]$created)
if (-not $created) { exit 0 }

Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public class VdlForm : Form {
  protected override bool ShowWithoutActivation { get { return true; } }
  public VdlForm() { this.DoubleBuffered = true; }
}
public class VdlPanel : Panel {
  public VdlPanel() { this.DoubleBuffered = true; }
}

[ComImport, Guid("ea1afb91-9e28-4b86-90e9-9e9f8a5eefaf"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface ITaskbarList3 {
  void HrInit();
  void AddTab(IntPtr hwnd);
  void DeleteTab(IntPtr hwnd);
  void ActivateTab(IntPtr hwnd);
  void SetActiveAlt(IntPtr hwnd);
  void MarkFullscreenWindow(IntPtr hwnd, [MarshalAs(UnmanagedType.Bool)] bool fFullscreen);
  void SetProgressValue(IntPtr hwnd, ulong ullCompleted, ulong ullTotal);
  void SetProgressState(IntPtr hwnd, int tbpFlags);
}
[ComImport, Guid("56FDF344-FD6D-11d0-958A-006097C9A090")]
class CTaskbarList { }

public static class VdlNative {
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
  [DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appID);
  [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int val, int size);
  static ITaskbarList3 tb;
  public static void Dark(IntPtr h) {
    try { int v = 1; if (DwmSetWindowAttribute(h, 20, ref v, 4) != 0) DwmSetWindowAttribute(h, 19, ref v, 4); } catch { }
  }
  public static void Progress(IntPtr h, int state, int value) {
    try {
      if (tb == null) { tb = (ITaskbarList3)new CTaskbarList(); tb.HrInit(); }
      tb.SetProgressState(h, state);
      if (state == 2) tb.SetProgressValue(h, (ulong)value, 100);
    } catch { }
  }
}
"@

[System.Windows.Forms.Application]::EnableVisualStyles()
[void][VdlNative]::SetCurrentProcessExplicitAppUserModelID('Local.VideoDL.Downloads')

# ---------- Цвета и шрифты (тёмная тема как на YouTube) ----------
function Hex([string]$h) { [System.Drawing.ColorTranslator]::FromHtml($h) }
$cBg    = Hex '#0f0f0f'
$cCard  = Hex '#1e1e1e'
$cFg    = Hex '#f1f1f1'
$cSub   = Hex '#aaaaaa'
$cGreen = Hex '#22a352'
$cTrack = Hex '#e6e6e6'
$cBtn   = Hex '#333333'
$cBtnHi = Hex '#474747'
$cRed   = Hex '#ff7070'
$fTitle = New-Object System.Drawing.Font('Segoe UI Semibold', 10.5)
$fText  = New-Object System.Drawing.Font('Segoe UI', 9.5)
$fSmall = New-Object System.Drawing.Font('Segoe UI', 9)

function New-AppIcon {
  $bmp = New-Object System.Drawing.Bitmap 32, 32
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $g.Clear([System.Drawing.Color]::Transparent)
  $g.FillEllipse((New-Object System.Drawing.SolidBrush $cGreen), 1, 1, 30, 30)
  $w = [System.Drawing.Brushes]::White
  $g.FillRectangle($w, 14, 7, 4, 10)
  $pts = [System.Drawing.Point[]]@((New-Object System.Drawing.Point 9, 15), (New-Object System.Drawing.Point 23, 15), (New-Object System.Drawing.Point 16, 22))
  $g.FillPolygon($w, $pts)
  $g.FillRectangle($w, 9, 24, 14, 2)
  $g.Dispose()
  return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}

function Remove-JobFiles([string]$id) {
  foreach ($e in '.json', '.cancel', '.log') {
    Remove-Item -LiteralPath (Join-Path $jobsDir ($id + $e)) -Force -ErrorAction SilentlyContinue
  }
}

# ---------- Уборка старых записей ----------
foreach ($f in @(Get-ChildItem -LiteralPath $jobsDir -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
  $keep = $false
  try {
    $j = [IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json
    if ($j.status -eq 'running' -and (Get-Process -Id ([int]$j.pid) -ErrorAction SilentlyContinue)) { $keep = $true }
  } catch { if ($f.LastWriteTime -gt (Get-Date).AddMinutes(-1)) { $keep = $true } }
  if (-not $keep) { Remove-JobFiles $f.BaseName }
}
foreach ($f in @(Get-ChildItem -LiteralPath $jobsDir -File -ErrorAction SilentlyContinue)) {
  if ($f.Extension -ne '.json' -and -not (Test-Path -LiteralPath (Join-Path $jobsDir ($f.BaseName + '.json')))) {
    if ($f.LastWriteTime -lt (Get-Date).AddMinutes(-1)) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
  }
}

# ---------- Окно ----------
$form = New-Object VdlForm
$form.Text = 'Загрузки'
$form.Icon = New-AppIcon
$form.BackColor = $cBg
$form.ForeColor = $cFg
$form.Font = $fText
$form.StartPosition = 'Manual'
$form.MinimumSize = New-Object System.Drawing.Size(440, 220)
$form.Opacity = 0
$form.Add_HandleCreated({ [VdlNative]::Dark($this.Handle) })

# Положение: в первый раз — справа внизу над часами, потом — где оставили
$wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$W0 = 540; $H0 = 460
$rect = New-Object System.Drawing.Rectangle(($wa.Right - $W0 - 12), ($wa.Bottom - $H0 - 12), $W0, $H0)
try {
  if (Test-Path -LiteralPath $winCfg) {
    $v = (Get-Content -LiteralPath $winCfg -Raw).Trim() -split ','
    if ($v.Count -eq 4) {
      $r2 = New-Object System.Drawing.Rectangle([int]$v[0], [int]$v[1], [int]$v[2], [int]$v[3])
      $onScreen = @([System.Windows.Forms.Screen]::AllScreens | Where-Object { $_.WorkingArea.IntersectsWith($r2) }).Count -gt 0
      if ($r2.Width -ge 440 -and $r2.Height -ge 220 -and $onScreen) { $rect = $r2 }
    }
  }
} catch {}
$form.Bounds = $rect

$list = New-Object System.Windows.Forms.FlowLayoutPanel
$list.Dock = 'Fill'
$list.FlowDirection = 'TopDown'
$list.WrapContents = $false
$list.AutoScroll = $true
$list.Padding = New-Object System.Windows.Forms.Padding(10)
$list.BackColor = $cBg
$form.Controls.Add($list)

$empty = New-Object System.Windows.Forms.Label
$empty.Text = 'Загрузок пока нет'
$empty.ForeColor = $cSub
$empty.AutoSize = $false
$empty.Height = 40
$empty.TextAlign = 'MiddleCenter'
$list.Controls.Add($empty)

$rows = @{}

# ---------- Элементы карточки ----------
function New-Lbl($font, $color) {
  $l = New-Object System.Windows.Forms.Label
  $l.AutoSize = $false
  $l.AutoEllipsis = $true
  $l.Font = $font
  $l.ForeColor = $color
  $l.BackColor = [System.Drawing.Color]::Transparent
  $l.TextAlign = 'MiddleLeft'
  return $l
}
function New-Btn([string]$text) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text
  $b.FlatStyle = 'Flat'
  $b.FlatAppearance.BorderSize = 0
  $b.FlatAppearance.MouseOverBackColor = $cBtnHi
  $b.BackColor = $cBtn
  $b.ForeColor = $cFg
  $b.UseVisualStyleBackColor = $false
  $b.Cursor = [System.Windows.Forms.Cursors]::Hand
  return $b
}
function New-Bar {
  $t = New-Object VdlPanel
  $t.BackColor = $cTrack
  $fill = New-Object VdlPanel
  $fill.BackColor = $cGreen
  $fill.SetBounds(0, 0, 0, 8)
  $t.Controls.Add($fill)
  return $t
}
function Place($c, [int]$x, [int]$y, [int]$w, [int]$h) {
  $c.SetBounds($x, $y, [Math]::Max(1, $w), $h)
  $c.Visible = $true
}
function Set-Text($c, [string]$t) { if ($c.Text -ne $t) { $c.Text = $t } }
function Row-Width { return [Math]::Max(300, $list.ClientSize.Width - $list.Padding.Horizontal - 4) }

function Layout-Row($r) {
  $p = $r.Panel
  $p.SuspendLayout()
  foreach ($c in $p.Controls) { $c.Visible = $false }
  $x = 14; $iw = $p.Width - 28; $y = 10
  Place $r.Title $x $y $iw 22; $y += 23
  Place $r.Sub $x $y $iw 18; $y += 20
  if ($r.Status -eq 'running') {
    if ($r.Qual.Text) { Place $r.Qual $x $y $iw 18; $y += 22 } else { $y += 4 }
    Place $r.Bar $x ($y + 6) ($iw - 54) 8
    Place $r.Pct ($x + $iw - 50) $y 50 20
    $y += 22
    Place $r.Stage $x $y $iw 18; $y += 22
    if ($r.Enc) {
      Place $r.EncLbl $x $y $iw 18; $y += 20
      Place $r.EncBar $x ($y + 6) ($iw - 54) 8
      Place $r.EncPct ($x + $iw - 50) $y 50 20
      $y += 24
    }
    Place $r.Eta $x $y ($iw - 104) 28
    Place $r.BtnCancel ($x + $iw - 96) $y 96 28
    $y += 28
  } elseif ($r.Status -eq 'done') {
    $y += 4
    Place $r.State $x $y ($iw - 196) 28
    Place $r.BtnOpen ($x + $iw - 190) $y 100 28
    Place $r.BtnFolder ($x + $iw - 84) $y 84 28
    $y += 28
  } else {
    $y += 4
    Place $r.State $x $y ($iw - 186) 28
    Place $r.BtnLog ($x + $iw - 180) $y 90 28
    Place $r.BtnRemove ($x + $iw - 84) $y 84 28
    $y += 28
  }
  $p.Height = $y + 12
  $p.ResumeLayout()
}

function New-Row([string]$id) {
  $p = New-Object VdlPanel
  $p.BackColor = $cCard
  $p.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8)
  $p.Width = Row-Width
  $r = @{ Id = $id; Panel = $p; Status = ''; Enc = $false; Busy = $false; Target = 0.0; Disp = 0.0; Phase = 0.0; EncTarget = 0.0; EncDisp = 0.0 }
  $r.Title  = New-Lbl $fTitle $cFg
  $r.Sub    = New-Lbl $fSmall $cSub
  $r.Qual   = New-Lbl $fSmall $cFg
  $r.Bar    = New-Bar
  $r.Pct    = New-Lbl $fSmall $cFg
  $r.Pct.TextAlign = 'MiddleRight'
  $r.Stage  = New-Lbl $fSmall $cSub
  $r.EncLbl = New-Lbl $fSmall $cFg
  $r.EncBar = New-Bar
  $r.EncPct = New-Lbl $fSmall $cFg
  $r.EncPct.TextAlign = 'MiddleRight'
  $r.Eta    = New-Lbl $fText $cFg
  $r.State  = New-Lbl $fText $cGreen

  $r.BtnCancel = New-Btn 'Отмена'
  $r.BtnCancel.Tag = $id
  $r.BtnCancel.Add_Click({ Request-Cancel ([string]$this.Tag); $this.Enabled = $false; $this.Text = 'Отмена…' })
  $r.BtnOpen = New-Btn 'Открыть'
  $r.BtnOpen.Add_Click({ Open-File ([string]$this.Tag) })
  $r.BtnFolder = New-Btn 'Папка'
  $r.BtnFolder.Add_Click({ Open-Folder ([string]$this.Tag) })
  $r.BtnLog = New-Btn 'Отчёт'
  $r.BtnLog.Add_Click({ $lp = [string]$this.Tag; if ($lp -and (Test-Path -LiteralPath $lp)) { [void][System.Diagnostics.Process]::Start('notepad.exe', "`"$lp`"") } })
  $r.BtnRemove = New-Btn 'Убрать'
  $r.BtnRemove.Tag = $id
  $r.BtnRemove.Add_Click({ Remove-JobFiles ([string]$this.Tag) })

  foreach ($c in @($r.Title, $r.Sub, $r.Qual, $r.Bar, $r.Pct, $r.Stage, $r.EncLbl, $r.EncBar, $r.EncPct, $r.Eta, $r.State,
                   $r.BtnCancel, $r.BtnOpen, $r.BtnFolder, $r.BtnLog, $r.BtnRemove)) { $p.Controls.Add($c) }
  $list.Controls.Add($p)
  $list.Controls.SetChildIndex($p, 0)   # новые загрузки — сверху
  return $r
}

function Update-Row($r, $j) {
  $st  = [string]$j.status
  $enc = [bool]$j.enc
  $q   = [string]$j.quality
  $relayout = ($r.Status -ne $st) -or ($r.Enc -ne $enc) -or ([bool]$r.Qual.Text -ne [bool]$q)
  $r.Status = $st
  $r.Enc = $enc
  Set-Text $r.Title ([string]$j.title)
  Set-Text $r.Sub ([string]$j.sub)
  Set-Text $r.Qual $q
  if ($st -eq 'running') {
    $r.Busy = [bool]$j.busy
    $r.Target = [double]$j.pct
    if ($r.Busy) { Set-Text $r.Pct '' } else { Set-Text $r.Pct ('{0}%' -f [int][Math]::Floor([double]$j.pct)) }
    Set-Text $r.Stage ([string]$j.stage)
    Set-Text $r.EncLbl ([string]$j.encText)
    $r.EncTarget = [double]$j.encPct
    Set-Text $r.EncPct ('{0}%' -f [int][Math]::Floor([double]$j.encPct))
    Set-Text $r.Eta ([string]$j.eta)
  } elseif ($st -eq 'done') {
    $r.State.ForeColor = $cGreen
    Set-Text $r.State ('✓ ' + [string]$j.doneText)
    $r.BtnOpen.Tag = [string]$j.out
    $r.BtnFolder.Tag = [string]$j.out
  } else {
    $r.State.ForeColor = $cRed
    Set-Text $r.State ('⚠ Ошибка: ' + [string]$j.err)
    $r.BtnLog.Tag = [string]$j.log
  }
  if ($relayout) { Layout-Row $r }
}

function Set-RowWidths {
  if ($form.WindowState -eq 'Minimized') { return }
  $w = Row-Width
  $empty.Width = $w
  foreach ($r in $rows.Values) { if ($r.Panel.Width -ne $w) { $r.Panel.Width = $w; Layout-Row $r } }
}

# ---------- Действия ----------
function Request-Cancel([string]$id) {
  try { Set-Content -LiteralPath (Join-Path $jobsDir "$id.cancel") -Value '1' -Encoding ASCII } catch {}
}
function Open-File([string]$p) {
  if ($p -and (Test-Path -LiteralPath $p)) { [void][System.Diagnostics.Process]::Start($p) }
  else { [System.Windows.Forms.MessageBox]::Show($form, "Файл не найден — возможно, его переместили или удалили.`n$p", 'Загрузки') | Out-Null }
}
function Open-Folder([string]$p) {
  if ($p -and (Test-Path -LiteralPath $p)) { [void][System.Diagnostics.Process]::Start('explorer.exe', "/select,`"$p`"") }
  elseif ($p) {
    $d = Split-Path $p -Parent
    if ($d -and (Test-Path -LiteralPath $d)) { [void][System.Diagnostics.Process]::Start('explorer.exe', "`"$d`"") }
  }
}
function Set-Title([string]$t) { if ($form.Text -ne $t) { $form.Text = $t } }
function Save-Bounds {
  try {
    $b = if ($form.WindowState -eq 'Normal') { $form.Bounds } else { $form.RestoreBounds }
    Set-Content -LiteralPath $winCfg -Value ('{0},{1},{2},{3}' -f $b.X, $b.Y, $b.Width, $b.Height) -Encoding ASCII
  } catch {}
}

# ---------- Прогресс на значке панели задач и в заголовке ----------
function Update-Taskbar {
  $run = @($rows.Values | Where-Object { $_.Status -eq 'running' })
  if ($run.Count -eq 0) { [VdlNative]::Progress($form.Handle, 0, 0); Set-Title 'Загрузки'; return }
  $sum = 0.0; $known = 0
  foreach ($r in $run) {
    if ($r.Enc) { $sum += $r.EncTarget; $known++ }
    elseif (-not $r.Busy -or $r.Target -ge 99) { $sum += $r.Target; $known++ }
  }
  if ($known -eq 0) { [VdlNative]::Progress($form.Handle, 1, 0); Set-Title 'Загрузки — подготовка'; return }
  $avg = [int][Math]::Floor($sum / $known)
  [VdlNative]::Progress($form.Handle, 2, $avg)
  $t = "Загрузки — $avg%"
  if ($run.Count -gt 1) { $t += " ($($run.Count))" }
  Set-Title $t
}

# ---------- Чтение состояния загрузок ----------
function Poll {
  $seen = @{}
  $files = @(Get-ChildItem -LiteralPath $jobsDir -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object Name)
  foreach ($f in $files) {
    $id = $f.BaseName
    $j = $null
    try { $j = [IO.File]::ReadAllText($f.FullName) | ConvertFrom-Json } catch {}
    if (-not $j) { if ($rows.ContainsKey($id)) { $seen[$id] = $true }; continue }
    if ($j.status -eq 'running' -and -not (Get-Process -Id ([int]$j.pid) -ErrorAction SilentlyContinue)) {
      $j.status = 'error'; $j.err = 'загрузка прервалась'; $j.log = $mainLog
    }
    $seen[$id] = $true
    $isNew = $false
    if (-not $rows.ContainsKey($id)) { $rows[$id] = New-Row $id; $isNew = $true }
    Update-Row $rows[$id] $j
    if ($isNew) { Layout-Row $rows[$id] }
  }
  foreach ($id in @($rows.Keys)) {
    if (-not $seen.ContainsKey($id)) { $rows[$id].Panel.Dispose(); $rows.Remove($id) }
  }
  $empty.Visible = ($rows.Count -eq 0)
  Update-Taskbar
}

# ---------- Плавная анимация полос ----------
function Anim-Fill($bar, [double]$disp) {
  $fill = $bar.Controls[0]
  $w = [int]($bar.Width * [Math]::Max(0.0, [Math]::Min(100.0, $disp)) / 100)
  if ($fill.Left -ne 0 -or $fill.Width -ne $w -or $fill.Height -ne $bar.Height) { $fill.SetBounds(0, 0, $w, $bar.Height) }
}

$poll = New-Object System.Windows.Forms.Timer
$poll.Interval = 500
$poll.Add_Tick({ Poll })

$anim = New-Object System.Windows.Forms.Timer
$anim.Interval = 40
$anim.Add_Tick({
  foreach ($r in $rows.Values) {
    if ($r.Status -ne 'running') { continue }
    if ($r.Busy) {
      # «Бегущая» полоса: этап без процентов (подготовка, склейка, сохранение)
      $r.Phase += 0.02
      if ($r.Phase -gt 1.3) { $r.Phase = 0.0 }
      $tw = $r.Bar.Width
      $r.Bar.Controls[0].SetBounds([int](($r.Phase - 0.3) * $tw), 0, [int]($tw * 0.3), $r.Bar.Height)
    } else {
      $r.Disp += ($r.Target - $r.Disp) * 0.2
      if ([Math]::Abs($r.Target - $r.Disp) -lt 0.1) { $r.Disp = $r.Target }
      Anim-Fill $r.Bar $r.Disp
    }
    if ($r.Enc) {
      $r.EncDisp += ($r.EncTarget - $r.EncDisp) * 0.2
      if ([Math]::Abs($r.EncTarget - $r.EncDisp) -lt 0.1) { $r.EncDisp = $r.EncTarget }
      Anim-Fill $r.EncBar $r.EncDisp
    }
  }
})

$list.Add_ClientSizeChanged({ Set-RowWidths })
$form.Add_ResizeEnd({ Save-Bounds })

# Появляется сразу свёрнутым на панели задач, не забирая фокус
$form.Add_Shown({
  [void][VdlNative]::ShowWindow($form.Handle, 7)
  $form.Opacity = 1
  Set-RowWidths
  Poll
  $poll.Start()
  $anim.Start()
})

$form.Add_FormClosing({
  $ev = $_
  if ($ev.CloseReason -eq [System.Windows.Forms.CloseReason]::UserClosing) {
    $run = @($rows.Values | Where-Object { $_.Status -eq 'running' })
    if ($run.Count -gt 0) {
      $ans = [System.Windows.Forms.MessageBox]::Show($form, "Сейчас скачивается: $($run.Count).`n`nОтменить все загрузки? Недокачанное будет удалено.", 'Загрузки', 'YesNo', 'Question')
      if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { $ev.Cancel = $true; return }
      foreach ($r in $run) { Request-Cancel $r.Id }
    }
  }
  Save-Bounds
})
$form.Add_FormClosed({
  $poll.Stop()
  $anim.Stop()
  foreach ($r in @($rows.Values)) { if ($r.Status -ne 'running') { Remove-JobFiles $r.Id } }
})

[System.Windows.Forms.Application]::Run($form)
try { $mutex.ReleaseMutex() } catch {}
