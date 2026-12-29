#Requires -Version 5.1
<#
.SYNOPSIS
    Windows for viofo-sync: status, connection check, and quick actions.

.DESCRIPTION
    Started from the Start menu shortcuts that install.ps1 creates.

      -Action Status        Status window (default)
      -Action Check         "Check setup" window: plain-English checklist
      -Action OpenFootage   Open the footage folder in File Explorer
      -Action OpenLog       Open the sync log in Notepad
      -Action OpenSettings  Settings window
      -Action SyncNow       Start a sync now
      -Action Incident      "Save as incident" window for -File (from Explorer's right-click menu)
      -Action SelfTest      Build both windows with sample data without showing
                            them (used by the automated tests on Windows)

    Everything that reads the camera or the footage folder is done by
    viofo-sync.ps1 (-StatusJson / -CheckJson), so the logic lives in one place.
#>
[CmdletBinding()]
param(
    [ValidateSet('Status', 'Check', 'ImportCard', 'OpenFootage', 'OpenLog', 'OpenSettings', 'SyncNow', 'Incident', 'SelfTest')]
    [string]$Action = 'Status',
    [string[]]$File = @(),
    [string]$ScreenshotDir      # -Action SelfTest: also save pictures of the windows here
)
$script:ScreenshotDir = $ScreenshotDir

$ErrorActionPreference = 'Stop'
$script:SelfTest = ($Action -eq 'SelfTest')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$TaskName   = 'VIOFO Sync'
$Engine     = Join-Path $PSScriptRoot 'viofo-sync.ps1'
$ConfigFile = Join-Path $env:APPDATA 'viofo-sync\config.psd1'
$LogFile    = Join-Path $env:LOCALAPPDATA 'viofo-sync\sync.log'
$ProgressFile = Join-Path $env:LOCALAPPDATA 'viofo-sync\progress.json'
$IconFile   = Join-Path $PSScriptRoot 'logo.ico'
if (-not (Test-Path -LiteralPath $IconFile)) { $IconFile = Join-Path $PSScriptRoot 'assets\logo.ico' }   # running from the project folder
$PsExe      = Join-Path $PSHOME 'powershell.exe'
if (-not (Test-Path -LiteralPath $PsExe)) { $PsExe = (Get-Process -Id $PID).Path }

$FontMain  = New-Object System.Drawing.Font('Segoe UI', 10)
$FontBold  = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$FontTitle = New-Object System.Drawing.Font('Segoe UI Semibold', 13)
$FontHeader = New-Object System.Drawing.Font('Segoe UI Semibold', 16)
$FontStrong = New-Object System.Drawing.Font('Segoe UI Semibold', 10.5)
$FontSmall  = New-Object System.Drawing.Font('Segoe UI', 9)
# Windows 11-style palette: light backdrop, white cards, blue accent.
$Backdrop    = [System.Drawing.Color]::FromArgb(243, 243, 243)
$Surface     = [System.Drawing.Color]::White
$CardBorder  = [System.Drawing.Color]::FromArgb(229, 229, 229)
$TrackColor  = [System.Drawing.Color]::FromArgb(225, 225, 225)
$Accent      = [System.Drawing.Color]::FromArgb(0, 103, 192)
$AccentHover = [System.Drawing.Color]::FromArgb(0, 90, 168)
$TextMain    = [System.Drawing.Color]::FromArgb(27, 27, 27)
$TextMuted   = [System.Drawing.Color]::FromArgb(96, 96, 96)
$Dot         = " $([char]0x00B7) "
$Green  = [System.Drawing.Color]::FromArgb(16, 124, 16)
$Orange = [System.Drawing.Color]::FromArgb(176, 96, 0)
$Red    = [System.Drawing.Color]::FromArgb(196, 43, 28)
$Gray   = [System.Drawing.Color]::FromArgb(96, 96, 96)

function Show-Message([string]$Text, [string]$Kind = 'Information') {
    [void][System.Windows.Forms.MessageBox]::Show($Text, 'VIOFO Sync', 'OK', $Kind)
}

function Get-Config {
    if (-not (Test-Path -LiteralPath $ConfigFile)) { return $null }
    try { return Import-PowerShellDataFile -LiteralPath $ConfigFile } catch { return $null }
}

function Format-Size($Bytes) {
    if ($null -eq $Bytes) { return '?' }
    if ($Bytes -ge 1GB) { return ('{0:N1} GB' -f ($Bytes / 1GB)) }
    return ('{0:N0} MB' -f ($Bytes / 1MB))
}

function Format-Rate($BytesPerSecond) {
    if ($null -eq $BytesPerSecond -or $BytesPerSecond -le 0) { return $null }
    return ('{0:N1} MB/s' -f ($BytesPerSecond / 1MB))
}

function Format-Duration([double]$Seconds) {
    if ($Seconds -lt 1) { return 'under a second' }
    if ($Seconds -lt 60) { return ('{0} s' -f [int][Math]::Ceiling($Seconds)) }
    $m = [int][Math]::Ceiling($Seconds / 60)
    if ($m -lt 60) { return ('{0} min' -f $m) }
    $h = [int][Math]::Floor($m / 60)
    $rest = $m - 60 * $h
    if ($h -ge 24) { return ('{0} days' -f [Math]::Round($h / 24.0, 1)) }
    if ($rest -eq 0) { return ('{0} h' -f $h) }
    return ('{0} h {1} min' -f $h, $rest)
}

# Live numbers are padded with figure spaces (as wide as a digit) to a fixed
# number of digits, so the text after them doesn't jump about as they change.
$FigureSpace = [string][char]0x2007
function Format-Fixed([string]$Text, [int]$Width) {
    if ($Text.Length -ge $Width) { return $Text }
    return ($FigureSpace * ($Width - $Text.Length)) + $Text
}

# Format-Duration with its first number padded to two digits (so "7 s" lines up with "17 s").
function Format-DurationFixed([double]$Seconds) {
    $d = Format-Duration $Seconds
    if ($d -match '^(\d+)(.*)$') { return (Format-Fixed $Matches[1] 2) + $Matches[2] }
    return $d
}

function Format-When($IsoTime) {
    if (-not $IsoTime) { return 'never' }
    $t = [datetime]$IsoTime
    $span = (Get-Date) - $t
    if ($span.TotalMinutes -lt 1) { return 'just now' }
    if ($span.TotalMinutes -lt 60) { return ('{0} min ago' -f [int]$span.TotalMinutes) }
    if ($t.Date -eq (Get-Date).Date) { return ('today at {0}' -f $t.ToString('t')) }
    if ($t.Date -eq (Get-Date).Date.AddDays(-1)) { return ('yesterday at {0}' -f $t.ToString('t')) }
    return $t.ToString('g')
}

# Runs viofo-sync.ps1 in the background and calls $OnDone with its output text,
# so windows stay responsive while the camera is checked (up to ~15 s).
function Start-Engine([string[]]$EngineArgs, [scriptblock]$OnDone) {
    $out = [IO.Path]::GetTempFileName()
    $argLine = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" {1}' -f $Engine, ($EngineArgs -join ' ')
    $proc = Start-Process -FilePath $PsExe -ArgumentList $argLine -RedirectStandardOutput $out `
        -WindowStyle Hidden -PassThru
    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 250
    $state = @{ Proc = $proc; Out = $out; Done = $OnDone; Timer = $timer }
    $timer.Tag = $state
    $timer.Add_Tick({
        param($tmr, $evt)
        $st = $tmr.Tag
        if (-not $st.Proc.HasExited) { return }
        $tmr.Stop()
        $text = ''
        try { $text = Get-Content -LiteralPath $st.Out -Raw -ErrorAction SilentlyContinue } catch { }
        Remove-Item -LiteralPath $st.Out -Force -ErrorAction SilentlyContinue
        & $st.Done $text
        $tmr.Dispose()
    })
    $timer.Start()
}

function ConvertFrom-EngineJson([string]$Text) {
    if (-not $Text) { return $null }
    $start = $Text.IndexOfAny([char[]]'{[')
    if ($start -lt 0) { return $null }
    try { return ($Text.Substring($start) | ConvertFrom-Json) } catch { return $null }
}

function Get-TaskState {
    $t = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $t) { return 'Missing' }
    return [string]$t.State
}

function Start-SyncNow {
    if ((Get-TaskState) -ne 'Missing') {
        try { Start-ScheduledTask -TaskName $TaskName; return $true } catch { }
    }
    Start-Process -FilePath $PsExe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $Engine) -WindowStyle Hidden
    return $true
}

function Set-FormIcon($Form) {
    if (Test-Path -LiteralPath $IconFile) {
        try { $Form.Icon = New-Object System.Drawing.Icon($IconFile) } catch { }
    }
}

function New-Button([string]$Text, [scriptblock]$OnClick, [switch]$Primary) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.AutoSize = $true
    $b.Font = $FontMain
    $b.FlatStyle = 'Flat'
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 8)
    $b.Padding = New-Object System.Windows.Forms.Padding(12, 5, 12, 5)
    if ($Primary) {
        $b.BackColor = $Accent
        $b.ForeColor = [System.Drawing.Color]::White
        $b.FlatAppearance.BorderSize = 0
        $b.FlatAppearance.MouseOverBackColor = $AccentHover
        $b.Add_EnabledChanged({
            param($s, $e)
            if ($s.Enabled) { $s.BackColor = $Accent } else { $s.BackColor = [System.Drawing.Color]::FromArgb(160, 190, 222) }
        })
    } else {
        $b.BackColor = $Surface
        $b.ForeColor = $TextMain
        $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(208, 208, 208)
        $b.FlatAppearance.BorderSize = 1
        $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(246, 246, 246)
    }
    $b.Add_Click($OnClick)
    return $b
}

# A white "card" with a hairline border; rows are added with Add-CardRow.
function New-Card {
    $c = New-Object System.Windows.Forms.TableLayoutPanel
    $c.BackColor = $Surface
    $c.AutoSize = $true
    $c.AutoSizeMode = 'GrowAndShrink'
    $c.Dock = 'Fill'
    $c.ColumnCount = 1
    [void]$c.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
    $c.Padding = New-Object System.Windows.Forms.Padding(18, 14, 18, 14)
    $c.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 12)
    $c.Add_Paint({
        param($s, $e)
        $pen = New-Object System.Drawing.Pen($CardBorder)
        $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - 1, $s.Height - 1)
        $pen.Dispose()
    })
    return $c
}

function Add-CardRow($Card, $Control) {
    $Card.RowCount++
    [void]$Card.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
    $Card.Controls.Add($Control, 0, $Card.RowCount - 1)
}

# Draws a window to a PNG without needing anyone to look at the screen (used
# by the self-test on GitHub's Windows machines to check the design).
function Save-FormImage($Form, [string]$Path, [scriptblock]$BeforeDraw = $null) {
    try {
        $Form.StartPosition = 'Manual'
        $Form.Location = New-Object System.Drawing.Point(0, 0)
        $Form.ShowInTaskbar = $false
        $Form.TopMost = $true
        $Form.Show()
        $Form.Activate()
        [System.Windows.Forms.Application]::DoEvents()
        if ($BeforeDraw) { & $BeforeDraw }
        $Form.PerformLayout()
        $Form.Refresh()
        for ($i = 0; $i -lt 5; $i++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
        $bmp = New-Object System.Drawing.Bitmap($Form.Width, $Form.Height)
        try {
            # A screen capture shows every control (DrawToBitmap leaves rich text boxes blank).
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            $g.CopyFromScreen($Form.Location, [System.Drawing.Point]::Empty, $Form.Size)
            $g.Dispose()
        } catch {
            $Form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $Form.Width, $Form.Height)))
        }
        $bmp.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        $Form.Hide()
    } catch {
        Write-Output "NOTE could not save $Path : $($_.Exception.Message)"
    }
}

# ---------------------------------------------------------------------------
# Simple actions
# ---------------------------------------------------------------------------

function Invoke-OpenFootage {
    $cfg = Get-Config
    if (-not $cfg) { Show-Message 'VIOFO Sync is not set up yet. Run Install first.' 'Warning'; return }
    $dir = [string]$cfg.DestDir
    if (-not (Test-Path -LiteralPath $dir)) {
        Show-Message "The footage folder isn't available:`n$dir`n`nIf it's on an external or network drive, connect it." 'Warning'
        return
    }
    Start-Process explorer.exe -ArgumentList ('"{0}"' -f $dir)
}

function Invoke-OpenLog {
    if (-not (Test-Path -LiteralPath $LogFile)) { Show-Message 'There is no log yet. It appears after the first time the camera is found.'; return }
    Start-Process notepad.exe -ArgumentList ('"{0}"' -f $LogFile)
}

function Invoke-OpenSettingsFile {
    if (-not (Test-Path -LiteralPath $ConfigFile)) { Show-Message 'VIOFO Sync is not set up yet. Run Install first.' 'Warning'; return }
    Start-Process notepad.exe -ArgumentList ('"{0}"' -f $ConfigFile)
}

# ---------------------------------------------------------------------------
# Check setup window
# ---------------------------------------------------------------------------

function Show-CheckWindow($Owner = $null) {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'VIOFO Sync - Check setup'
    $form.BackColor = $Surface
    $form.Size = New-Object System.Drawing.Size(640, 520)
    $form.MinimumSize = New-Object System.Drawing.Size(480, 360)
    $form.StartPosition = 'CenterScreen'
    $form.Font = $FontMain
    Set-FormIcon $form

    $box = New-Object System.Windows.Forms.RichTextBox
    $box.ReadOnly = $true
    $box.BorderStyle = 'None'
    $box.BackColor = [System.Drawing.SystemColors]::Window
    $box.Dock = 'Fill'
    $box.Font = $FontMain
    $box.DetectUrls = $false

    $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
    $buttons.Dock = 'Bottom'
    $buttons.AutoSize = $true
    $buttons.Padding = New-Object System.Windows.Forms.Padding(12, 8, 12, 4)

    $pad = New-Object System.Windows.Forms.Panel
    $pad.Dock = 'Fill'
    $pad.Padding = New-Object System.Windows.Forms.Padding(16, 12, 16, 4)
    $pad.Controls.Add($box)

    $form.Controls.Add($pad)
    $form.Controls.Add($buttons)

    $write = {
        param($text, $color, $font)
        $box.SelectionStart = $box.TextLength
        $box.SelectionColor = $color
        $box.SelectionFont = $font
        $box.AppendText($text)
    }

    $render = {
            param($text)
            $box.Clear()
            $results = ConvertFrom-EngineJson $text
            if ($null -eq $results) {
                & $write "The check couldn't run.`n`n" $Red $FontBold
                & $write ($text + "`n") $Gray $FontMain
            } elseif ($results.PSObject.Properties['Error']) {
                & $write ($results.Error + "`n") $Red $FontBold
            } else {
                $problems = @($results | Where-Object { $_.Result -eq 'Problem' }).Count
                if ($problems -eq 0) {
                    & $write "Everything needed for automatic sync looks good.`n`n" $Green $FontTitle
                } else {
                    & $write ("{0} thing(s) need attention.`n`n" -f $problems) $Red $FontTitle
                }
                foreach ($r in $results) {
                    switch ($r.Result) {
                        'OK'      { $mark = [string][char]0x2714; $color = $Green }
                        'Warning' { $mark = [string][char]0x26A0; $color = $Orange }
                        'Problem' { $mark = [string][char]0x2716; $color = $Red }
                        default   { $mark = [string][char]0x2139; $color = $Gray }
                    }
                    & $write ("{0}  {1}: " -f $mark, $r.Name) $color $FontBold
                    & $write ("{0}`n" -f $r.Detail) ([System.Drawing.SystemColors]::WindowText) $FontMain
                    foreach ($h in @($r.Hints)) {
                        if ($h) { & $write ("      {0} {1}`n" -f [char]0x2022, $h) $Gray $FontMain }
                    }
                    & $write "`n" $Gray $FontMain
                }
            }
            $againButton.Enabled = $true
    }

    $runCheck = {
        $box.Clear()
        & $write "Checking... this takes up to 15 seconds.`n" $Gray $FontMain
        $againButton.Enabled = $false
        Start-Engine @('-CheckJson') $render
    }

    $againButton = New-Button 'Run again' { & $runCheck }
    $closeButton = New-Button 'Close' { $form.Close() }
    $buttons.Controls.Add($againButton)
    $buttons.Controls.Add($closeButton)
    $form.AcceptButton = $closeButton
    if ($script:SelfTest) {
        & $render $script:SampleCheck
        $out = $box.Text
        if ($script:ScreenshotDir) { Save-FormImage $form (Join-Path $script:ScreenshotDir 'check-setup-window.png') }
        $form.Dispose()
        return $out
    }
    $form.Add_Shown({ & $runCheck })
    if ($Owner) { [void]$form.ShowDialog($Owner) } else { [void]$form.ShowDialog() }
}

# ---------------------------------------------------------------------------
# Settings file helpers
# ---------------------------------------------------------------------------

# Writes a settings hashtable as a .psd1 file that Import-PowerShellDataFile
# can read. Only plain values are written: strings, numbers, booleans, arrays.
function ConvertTo-Psd1Text($Settings) {
    $order = @('CamIP', 'CamPort', 'DestDir', 'SyncScope', 'FolderLayout', 'MaxFolderGB', 'MaxAgeDays', 'MinFreeGB', 'TargetFreeGB',
               'IncidentDir', 'StaleDays', 'NotifyCopied', 'NotifyIncomplete', 'NotifyStale', 'CheckForUpdates',
               'PruneExtensions', 'DownloadExtensions', 'MaxFileGB', 'ReserveGB', 'VerifyNewest')
    $keys = @($order | Where-Object { $Settings.ContainsKey($_) }) + @($Settings.Keys | Where-Object { $order -notcontains $_ } | Sort-Object)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('# VIOFO Sync settings. Edited by the Settings window; see config.example.psd1')
    $lines.Add('# in the program folder for what each setting does.')
    $lines.Add('@{')
    foreach ($k in $keys) {
        $v = $Settings[$k]
        if ($k -notmatch '^[A-Za-z][A-Za-z0-9]*$') { continue }
        $lines.Add(('    {0} = {1}' -f $k.PadRight(18), (ConvertTo-Psd1Value $v)))
    }
    $lines.Add('}')
    return ($lines -join "`r`n") + "`r`n"
}

function ConvertTo-Psd1Value($Value) {
    if ($null -eq $Value) { return "''" }
    if ($Value -is [bool]) { if ($Value) { return '$true' } else { return '$false' } }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [decimal]) { return ([string]$Value) }
    if ($Value -is [double] -or $Value -is [single]) { return $Value.ToString([Globalization.CultureInfo]::InvariantCulture) }
    if ($Value -is [array]) { return '@(' + ((@($Value) | ForEach-Object { ConvertTo-Psd1Value $_ }) -join ', ') + ')' }
    return "'" + ([string]$Value -replace "'", "''") + "'"
}

function Save-Settings($Settings, [string]$Path) {
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $tmp = "$Path.tmp"
    Set-Content -LiteralPath $tmp -Value (ConvertTo-Psd1Text $Settings) -Encoding UTF8 -NoNewline
    $null = Import-PowerShellDataFile -LiteralPath $tmp    # refuses to save anything unreadable
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function Test-FolderChoice([string]$Path) {
    if (-not $Path) { return 'Choose a folder.' }
    if (-not [IO.Path]::IsPathRooted($Path)) { return 'Use a full folder path, like D:\Dashcam.' }
    if ([IO.Path]::GetPathRoot($Path).TrimEnd('\') -eq $Path.TrimEnd('\')) { return 'Choose a folder, not a whole drive.' }
    return $null
}

function Select-FolderDialog($Owner, [string]$Initial, [string]$Description) {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = $Description
    $dlg.ShowNewFolderButton = $true
    $start = $Initial
    while ($start -and -not (Test-Path -LiteralPath $start)) { $start = Split-Path -Parent $start }
    if ($start) { $dlg.SelectedPath = $start }
    if ($dlg.ShowDialog($Owner) -eq [System.Windows.Forms.DialogResult]::OK) { return $dlg.SelectedPath }
    return $null
}

function Get-DefaultIncidentDir {
    return (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Dashcam incidents')
}

# ---------------------------------------------------------------------------
# Settings window
# ---------------------------------------------------------------------------

function Show-SettingsWindow($Owner = $null, $ConfigOverride = $null, [string]$SavePath = $ConfigFile) {
    $cfg = $ConfigOverride
    if (-not $cfg) { $cfg = Get-Config }
    if (-not $cfg) { Show-Message 'VIOFO Sync is not set up yet. Run Install first.' 'Warning'; return }
    $settings = @{}
    foreach ($k in $cfg.Keys) { $settings[$k] = $cfg[$k] }
    $get = { param($k, $d) if ($settings.ContainsKey($k) -and $null -ne $settings[$k] -and "$($settings[$k])" -ne '') { $settings[$k] } else { $d } }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'VIOFO Sync - Settings'
    $form.BackColor = $Surface
    $form.Size = New-Object System.Drawing.Size(640, 720)
    $form.MinimumSize = New-Object System.Drawing.Size(600, 600)
    $form.StartPosition = 'CenterScreen'
    $form.Font = $FontMain
    $form.AutoScroll = $true
    Set-FormIcon $form

    $grid = New-Object System.Windows.Forms.TableLayoutPanel
    $grid.Dock = 'Fill'
    $grid.AutoScroll = $true
    $grid.ColumnCount = 2
    $grid.Padding = New-Object System.Windows.Forms.Padding(16, 12, 16, 4)
    [void]$grid.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('AutoSize')))
    [void]$grid.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))

    $addRow = {
        param($label, $control)
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $label
        $l.Font = $FontBold
        $l.AutoSize = $true
        $l.Margin = New-Object System.Windows.Forms.Padding(0, 8, 16, 4)
        $grid.RowCount++
        [void]$grid.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
        $grid.Controls.Add($l, 0, $grid.RowCount - 1)
        $grid.Controls.Add($control, 1, $grid.RowCount - 1)
    }
    $newFlow = {
        $f = New-Object System.Windows.Forms.FlowLayoutPanel
        $f.AutoSize = $true
        $f.WrapContents = $true
        $f.Dock = 'Fill'
        $f.Margin = New-Object System.Windows.Forms.Padding(0, 4, 0, 4)
        $f
    }
    $newText = {
        param($text, $width)
        $t = New-Object System.Windows.Forms.TextBox
        $t.Text = [string]$text
        $t.Width = $width
        $t
    }
    $newNumber = {
        param($value, $max, $decimals)
        $n = New-Object System.Windows.Forms.NumericUpDown
        $n.Minimum = 0
        $n.Maximum = $max
        $n.DecimalPlaces = $decimals
        $n.Width = 90
        $n.Value = [decimal][Math]::Min([double]$max, [Math]::Max(0, [double]$value))
        $n
    }
    $newNote = {
        param($text)
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $text
        $l.AutoSize = $true
        $l.ForeColor = $Gray
        $l.Margin = New-Object System.Windows.Forms.Padding(4, 6, 8, 0)
        $l
    }

    # Camera
    $camFlow = & $newFlow
    $camText = & $newText (& $get 'CamIP' '') 160
    $findButton = New-Button 'Find camera' {}
    $findNote = & $newNote ''
    $camFlow.Controls.AddRange(@($camText, $findButton, $findNote))
    & $addRow 'Camera address' $camFlow

    # Footage folder
    $destFlow = & $newFlow
    $destText = & $newText (& $get 'DestDir' '') 340
    $destBrowse = New-Button 'Browse...' {
        $p = Select-FolderDialog $form $destText.Text 'Choose the folder for your dashcam footage.'
        if ($p) { $destText.Text = $p }
    }
    $destFlow.Controls.AddRange(@($destText, $destBrowse))
    & $addRow 'Footage folder' $destFlow

    # What to copy
    $scopeFlow = & $newFlow
    $scopeFlow.FlowDirection = 'TopDown'
    $scopeFlow.WrapContents = $false
    $scopeAll = New-Object System.Windows.Forms.RadioButton
    $scopeAll.Text = 'Everything, locked clips first, then the newest'
    $scopeAll.AutoSize = $true
    $scopeLocked = New-Object System.Windows.Forms.RadioButton
    $scopeLocked.Text = 'Only locked clips and photos'
    $scopeLocked.AutoSize = $true
    if ([string](& $get 'SyncScope' 'All') -eq 'Locked') { $scopeLocked.Checked = $true } else { $scopeAll.Checked = $true }
    $scopeNote = & $newNote ('Choose "only locked" if your camera''s Wi-Fi time is too short to copy every drive. ' +
        'Driving clips then stay on the SD card until the camera records over them.')
    $scopeNote.MaximumSize = New-Object System.Drawing.Size(400, 0)
    $scopeNote.Margin = New-Object System.Windows.Forms.Padding(18, 0, 0, 4)
    $scopeFlow.Controls.AddRange(@($scopeAll, $scopeLocked, $scopeNote))
    & $addRow 'What to copy' $scopeFlow

    # Layout
    $layoutFlow = & $newFlow
    $layoutFlow.FlowDirection = 'TopDown'
    $byDate = New-Object System.Windows.Forms.RadioButton
    $byDate.Text = 'By date: 2026-12-28\Driving, Parking, Locked, Photos'
    $byDate.AutoSize = $true
    $byCamera = New-Object System.Windows.Forms.RadioButton
    $byCamera.Text = "Camera's layout: Movie, Movie\RO, Movie\Parking, Photo"
    $byCamera.AutoSize = $true
    $oldLayout = [string](& $get 'FolderLayout' 'Camera')
    if ($oldLayout -eq 'ByDate') { $byDate.Checked = $true } else { $byCamera.Checked = $true }
    $layoutFlow.Controls.AddRange(@($byDate, $byCamera))
    & $addRow 'Folder layout' $layoutFlow

    # Limits
    $sizeFlow = & $newFlow
    $maxGb = & $newNumber (& $get 'MaxFolderGB' 0) 100000 0
    $sizeFlow.Controls.AddRange(@($maxGb, (& $newNote 'GB maximum for the footage folder (0 = no limit)')))
    & $addRow 'Size limit' $sizeFlow
    $ageFlow = & $newFlow
    $maxAge = & $newNumber (& $get 'MaxAgeDays' 0) 3650 0
    $ageFlow.Controls.AddRange(@($maxAge, (& $newNote 'days - delete older clips (0 = keep until the size limit)')))
    & $addRow 'Age limit' $ageFlow
    $freeFlow = & $newFlow
    $minFree = & $newNumber (& $get 'MinFreeGB' 20) 100000 0
    $freeFlow.Controls.AddRange(@($minFree, (& $newNote 'GB free space to always leave on that drive (0 = off)')))
    & $addRow 'Free space' $freeFlow
    & $addRow '' (& $newNote 'Locked (emergency) clips and saved incidents are never deleted.')

    # Incidents
    $incFlow = & $newFlow
    $incText = & $newText (& $get 'IncidentDir' (Get-DefaultIncidentDir)) 340
    $incBrowse = New-Button 'Browse...' {
        $p = Select-FolderDialog $form $incText.Text 'Choose where saved incidents go.'
        if ($p) { $incText.Text = $p }
    }
    $incFlow.Controls.AddRange(@($incText, $incBrowse))
    & $addRow 'Incidents folder' $incFlow

    # Notifications
    $noteFlow = & $newFlow
    $noteFlow.FlowDirection = 'TopDown'
    $nCopied = New-Object System.Windows.Forms.CheckBox
    $nCopied.Text = 'When clips are copied'
    $nCopied.AutoSize = $true
    $nCopied.Checked = [bool](& $get 'NotifyCopied' $true)
    $nIncomplete = New-Object System.Windows.Forms.CheckBox
    $nIncomplete.Text = 'When a sync is cut short with clips still waiting'
    $nIncomplete.AutoSize = $true
    $nIncomplete.Checked = [bool](& $get 'NotifyIncomplete' $true)
    $staleFlow = & $newFlow
    $nStale = New-Object System.Windows.Forms.CheckBox
    $nStale.Text = 'When nothing new arrives for'
    $nStale.AutoSize = $true
    $nStale.Checked = [bool](& $get 'NotifyStale' $true)
    $staleDays = & $newNumber (& $get 'StaleDays' 5) 365 0
    $staleDays.Minimum = 1
    $staleFlow.Controls.AddRange(@($nStale, $staleDays, (& $newNote 'days')))
    $noteFlow.Controls.AddRange(@($nCopied, $nIncomplete, $staleFlow))
    & $addRow 'Notifications' $noteFlow

    # Updates
    $updFlow = & $newFlow
    $updFlow.FlowDirection = 'TopDown'
    $updFlow.WrapContents = $false
    $updates = New-Object System.Windows.Forms.CheckBox
    $updates.Text = 'Check once a week for a new version'
    $updates.AutoSize = $true
    $updates.Checked = [bool](& $get 'CheckForUpdates' $false)
    $updNote = & $newNote "Reads this project's GitHub releases page. Never downloads or installs anything itself."
    $updNote.MaximumSize = New-Object System.Drawing.Size(400, 0)
    $updNote.Margin = New-Object System.Windows.Forms.Padding(18, 0, 0, 4)
    $updFlow.Controls.AddRange(@($updates, $updNote))
    & $addRow 'Updates' $updFlow

    $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
    $buttons.Dock = 'Bottom'
    $buttons.AutoSize = $true
    $buttons.Padding = New-Object System.Windows.Forms.Padding(16, 8, 16, 8)

    $form.Controls.Add($grid)
    $form.Controls.Add($buttons)

    $findButton.Add_Click({
        $findButton.Enabled = $false
        $findNote.ForeColor = $Gray
        $findNote.Text = 'Searching your network (about 10 seconds)...'
        $scan = @('-FindCamera')
        if ($camText.Text -match '^(\d{1,3}\.\d{1,3}\.\d{1,3})\.\d{1,3}$') { $scan += @('-ScanPrefix', $Matches[1]) }
        Start-Engine $scan {
            param($text)
            $res = ConvertFrom-EngineJson $text
            $found = @()
            if ($res -and $res.PSObject.Properties['Found']) { $found = @($res.Found) }
            if ($found.Count -eq 0) {
                $findNote.ForeColor = $Orange
                $findNote.Text = "No camera found. Is the engine running and Station Mode on? A camera on a separate network can't be searched for - type its address."
            } else {
                $camText.Text = $found[0].IP
                $findNote.ForeColor = $Green
                if ($found.Count -eq 1) { $findNote.Text = "Found a VIOFO camera at $($found[0].IP)." }
                else { $findNote.Text = ('Found {0} cameras: {1}. Using the first.' -f $found.Count, (($found | ForEach-Object { $_.IP }) -join ', ')) }
            }
            $findButton.Enabled = $true
        }
    })

    $saveButton = New-Button -Primary 'Save' {
        $ip = $camText.Text.Trim()
        if ($ip -notmatch '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$') { Show-Message 'The camera address should be four numbers, like 192.168.1.50.' 'Warning'; return }
        $dest = $destText.Text.Trim()
        $problem = Test-FolderChoice $dest
        if ($problem) { Show-Message "Footage folder: $problem" 'Warning'; return }
        $inc = $incText.Text.Trim()
        $problem = Test-FolderChoice $inc
        if ($problem) { Show-Message "Incidents folder: $problem" 'Warning'; return }
        if ($dest -match 'OneDrive|Dropbox|Google Drive|iCloud') {
            $a = [System.Windows.Forms.MessageBox]::Show("The footage folder looks like a cloud-synced folder. Old clips deleted here would also be deleted from the cloud.`n`nUse it anyway?", 'VIOFO Sync', 'YesNo', 'Warning')
            if ($a -ne 'Yes') { return }
        }
        $oldDest = [string](& $get 'DestDir' '')
        $settings['CamIP'] = $ip
        $settings['DestDir'] = $dest
        if ($scopeLocked.Checked) { $settings['SyncScope'] = 'Locked' } else { $settings['SyncScope'] = 'All' }
        if ($byDate.Checked) { $settings['FolderLayout'] = 'ByDate' } else { $settings['FolderLayout'] = 'Camera' }
        $settings['MaxFolderGB'] = [int]$maxGb.Value
        $settings['MaxAgeDays'] = [int]$maxAge.Value
        $mf = [int]$minFree.Value
        $settings['MinFreeGB'] = $mf
        if ($mf -eq 0) { $settings['TargetFreeGB'] = 0 } else { $settings['TargetFreeGB'] = $mf + [Math]::Max(5, [int]($mf * 0.2)) }
        $settings['IncidentDir'] = $inc
        $settings['NotifyCopied'] = [bool]$nCopied.Checked
        $settings['NotifyIncomplete'] = [bool]$nIncomplete.Checked
        $settings['NotifyStale'] = [bool]$nStale.Checked
        $settings['StaleDays'] = [int]$staleDays.Value
        $settings['CheckForUpdates'] = [bool]$updates.Checked
        try { Save-Settings $settings $SavePath }
        catch { Show-Message "Couldn't save the settings:`n$($_.Exception.Message)" 'Error'; return }

        if ($oldDest -and $oldDest.TrimEnd('\') -ne $dest.TrimEnd('\')) {
            Show-Message "Saved. New clips will go to:`n$dest`n`nTo keep your existing footage together, move it from the old folder while the car is away:`n$oldDest"
        }
        $movedToDate = ($oldLayout -ne 'ByDate') -and $byDate.Checked
        $hasCameraFolders = (Test-Path -LiteralPath (Join-Path $dest 'Movie')) -or (Test-Path -LiteralPath (Join-Path $dest 'Photo'))
        if ($movedToDate -and $hasCameraFolders) {
            $a = [System.Windows.Forms.MessageBox]::Show("New clips will be filed by date.`n`nMove your existing footage (Movie, Movie\RO, Photo...) into date folders now? Locked clips go to each day's Locked folder. Nothing is deleted.", 'VIOFO Sync', 'YesNo', 'Question')
            if ($a -eq 'Yes') {
                $form.UseWaitCursor = $true
                $out = & $PsExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Engine -Reorganize 2>&1 | Out-String
                $form.UseWaitCursor = $false
                $res = ConvertFrom-EngineJson $out
                if ($res -and $res.PSObject.Properties['Moved']) {
                    $msg = "Moved $($res.Moved) file(s) into date folders."
                    if ($res.Skipped -gt 0) { $msg += " $($res.Skipped) file(s) were left where they were (see View log)." }
                    Show-Message $msg
                } elseif ($res -and $res.PSObject.Properties['Error']) {
                    Show-Message $res.Error 'Warning'
                } else {
                    Show-Message "The move didn't finish (a sync may be running). Try again from Settings in a minute.`n`n$out" 'Warning'
                }
            }
        }
        $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $form.Close()
    }
    $cancelButton = New-Button 'Cancel' { $form.Close() }
    $advancedButton = New-Button 'Edit settings file...' { Invoke-OpenSettingsFile }
    $buttons.Controls.AddRange(@($saveButton, $cancelButton, $advancedButton))
    $form.AcceptButton = $saveButton
    $form.CancelButton = $cancelButton

    if ($script:SelfTest) {
        $out = @{
            CamIP = $camText.Text; DestDir = $destText.Text; ByDate = $byDate.Checked; MaxGB = $maxGb.Value
            MaxAge = $maxAge.Value; IncidentDir = $incText.Text; Updates = $updates.Checked; NotifyStale = $nStale.Checked
        }
        if ($script:ScreenshotDir) { Save-FormImage $form (Join-Path $script:ScreenshotDir 'settings-window.png') }
        $form.Dispose()
        return $out
    }
    if ($Owner) { [void]$form.ShowDialog($Owner) } else { [void]$form.ShowDialog() }
}

# ---------------------------------------------------------------------------
# Save as incident
# ---------------------------------------------------------------------------

$IncidentMedia = @('.MP4', '.TS', '.JPG')
$ClipNamePatternUI = '^(\d{4})_?(\d{2})(\d{2})_?(\d{2})(\d{2})(\d{2})'

function Get-ClipTimeUI([string]$Name) {
    if ($Name -match $ClipNamePatternUI) {
        try {
            return New-Object DateTime ([int]$Matches[1]), ([int]$Matches[2]), ([int]$Matches[3]),
                                       ([int]$Matches[4]), ([int]$Matches[5]), ([int]$Matches[6])
        } catch { }
    }
    return $null
}

function Get-SafeName([string]$Text) {
    # Windows' rules, whatever system this runs on.
    $bad = @([IO.Path]::GetInvalidFileNameChars()) + '<>:"/\|?*'.ToCharArray() + (0..31 | ForEach-Object { [char]$_ })
    $clean = -join ($Text.ToCharArray() | ForEach-Object { if ($bad -contains $_) { '-' } else { $_ } })
    $clean = $clean.Trim().Trim('.')
    if ($clean.Length -gt 80) { $clean = $clean.Substring(0, 80).Trim() }
    if (-not $clean) { $clean = 'Incident' }
    return $clean
}

# Expands the clips chosen in Explorer: the other cameras' clips from the same
# moment (front/rear/interior share the timestamp) and the clip just before
# and after each one, from the same folder.
function Get-IncidentFiles([string[]]$Paths, [bool]$OtherCameras, [bool]$Neighbours) {
    $result = New-Object System.Collections.Generic.List[string]
    $add = { param($p) if ($p -and -not $result.Contains($p)) { $result.Add($p) } }
    foreach ($p in $Paths) {
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { continue }
        $file = Get-Item -LiteralPath $p
        & $add $file.FullName
        if (-not ($file.Name -match $ClipNamePatternUI)) { continue }
        $folder = @(Get-ChildItem -LiteralPath $file.DirectoryName -File -ErrorAction SilentlyContinue |
                    Where-Object { $IncidentMedia -contains $_.Extension.ToUpperInvariant() -and $_.Name -match $ClipNamePatternUI })
        $picked = @($file)
        if ($Neighbours) {
            $suffix = ''
            if ($file.BaseName -match '([A-Za-z]+)$') { $suffix = $Matches[1] }
            $same = @($folder | Where-Object { $_.Extension -eq $file.Extension -and ($_.BaseName -match "([A-Za-z]+)$") -and $Matches[1] -eq $suffix } |
                      Sort-Object @{ Expression = { Get-ClipTimeUI $_.Name } }, Name)
            $names = @($same | ForEach-Object { $_.Name })
            $i = [Array]::IndexOf($names, $file.Name)
            if ($i -gt 0) { $picked += $same[$i - 1] }
            if ($i -ge 0 -and $i -lt $same.Count - 1) { $picked += $same[$i + 1] }
        }
        foreach ($c in $picked) {
            & $add $c.FullName
            if ($OtherCameras -and ($c.Name -match $ClipNamePatternUI)) {
                $stamp = $Matches[0]
                foreach ($o in $folder) { if ($o.Name.StartsWith($stamp)) { & $add $o.FullName } }
            }
        }
    }
    return @($result | Sort-Object)
}

function Get-DefaultIncidentName([string[]]$Paths) {
    $times = @($Paths | ForEach-Object { Get-ClipTimeUI (Split-Path -Leaf $_) } | Where-Object { $_ } | Sort-Object)
    $t = Get-Date
    if ($times.Count -gt 0) { $t = $times[0] }
    return ('{0} incident' -f $t.ToString('yyyy-MM-dd HHmm'))
}

function Get-SevenZip {
    foreach ($p in @((Join-Path "$env:ProgramFiles" '7-Zip\7z.exe'), (Join-Path "${env:ProgramFiles(x86)}" '7-Zip\7z.exe'))) {
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    }
    $cmd = Get-Command 7z.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

function Get-UniquePath([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $Path }
    $dir = Split-Path -Parent $Path
    $leaf = Split-Path -Leaf $Path
    $ext = [IO.Path]::GetExtension($leaf)
    $base = $leaf.Substring(0, $leaf.Length - $ext.Length)
    for ($i = 2; $i -lt 1000; $i++) {
        $candidate = Join-Path $dir ("{0} ({1}){2}" -f $base, $i, $ext)
        if (-not (Test-Path -LiteralPath $candidate)) { return $candidate }
    }
    throw "Too many incidents named '$base'."
}

# Copies (never moves) the clips into <IncidentDir>\<name>\, or packs them into
# <IncidentDir>\<name>.7z with AES-256 encryption (file names hidden too).
function Save-Incident([string[]]$Files, [string]$IncidentRoot, [string]$Name, [string]$Notes, [string]$Password) {
    if (-not (Test-Path -LiteralPath $IncidentRoot)) { New-Item -ItemType Directory -Force -Path $IncidentRoot | Out-Null }
    $safe = Get-SafeName $Name
    $header = "Saved by VIOFO Sync on $((Get-Date).ToString('f'))`r`nIncident: $Name`r`n`r`nClips:`r`n" +
              (($Files | ForEach-Object { "  $_" }) -join "`r`n") + "`r`n"
    if ($Notes) { $header += "`r`nNotes:`r`n$Notes`r`n" }
    if ($Password) {
        $sevenZip = Get-SevenZip
        if (-not $sevenZip) { throw '7-Zip is not installed.' }
        $archive = Get-UniquePath (Join-Path $IncidentRoot "$safe.7z")
        $temp = Join-Path ([IO.Path]::GetTempPath()) ('viofo-incident-' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $temp | Out-Null
        try {
            $notesFile = Join-Path $temp 'incident-notes.txt'
            Set-Content -LiteralPath $notesFile -Value $header -Encoding UTF8
            $list = Join-Path $temp 'files.txt'
            # UTF-8 without a byte-order mark, so 7-Zip reads the first path correctly.
            [IO.File]::WriteAllLines($list, [string[]](@($Files) + $notesFile), (New-Object System.Text.UTF8Encoding($false)))
            # -mx=0: video doesn't compress, so just store; -mhe=on hides file names too.
            $out = & $sevenZip a -t7z -mx=0 -mhe=on "-p$Password" -scsUTF-8 $archive "@$list" 2>&1 | Out-String
            if ($LASTEXITCODE -ne 0) { throw "7-Zip reported a problem:`n$out" }
            if ($out -notmatch ('Add new data to archive: {0} files' -f (@($Files).Count + 1))) {
                Remove-Item -LiteralPath $archive -Force -ErrorAction SilentlyContinue
                throw "7-Zip didn't add all the files:`n$out"
            }
        } finally {
            Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
        }
        return $archive
    }
    $folder = Get-UniquePath (Join-Path $IncidentRoot $safe)
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    foreach ($f in $Files) { Copy-Item -LiteralPath $f -Destination $folder }
    Set-Content -LiteralPath (Join-Path $folder 'incident-notes.txt') -Value $header -Encoding UTF8
    return $folder
}

# Explorer starts one copy of this script per selected file. Each copy drops
# its file into a queue; the first one waits briefly, gathers them all and
# shows a single window.
function Invoke-IncidentFromExplorer([string[]]$Paths) {
    $queue = Join-Path $env:LOCALAPPDATA 'viofo-sync\incident-queue'
    New-Item -ItemType Directory -Force -Path $queue | Out-Null
    foreach ($p in $Paths) {
        if ($p) { Set-Content -LiteralPath (Join-Path $queue ([Guid]::NewGuid().ToString('N') + '.txt')) -Value $p -Encoding UTF8 }
    }
    $mutex = New-Object System.Threading.Mutex -ArgumentList $false, ('viofo-sync-incident-' + [Environment]::UserName)
    $mine = $false
    try { $mine = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $mine = $true }
    if (-not $mine) { return }
    $all = New-Object System.Collections.Generic.List[string]
    try {
        $quiet = 0
        while ($quiet -lt 2) {
            Start-Sleep -Milliseconds 400
            $items = @(Get-ChildItem -LiteralPath $queue -Filter '*.txt' -ErrorAction SilentlyContinue)
            if ($items.Count -eq 0) { $quiet++; continue }
            $quiet = 0
            foreach ($i in $items) {
                try {
                    $line = (Get-Content -LiteralPath $i.FullName -Raw).Trim()
                    if ($line -and -not $all.Contains($line)) { $all.Add($line) }
                    Remove-Item -LiteralPath $i.FullName -Force
                } catch { }
            }
        }
    } finally {
        $mutex.ReleaseMutex()
        $mutex.Dispose()
    }
    if ($all.Count -gt 0) { Show-IncidentWindow $all.ToArray() }
}

function Show-IncidentWindow([string[]]$Paths) {
    $cfg = Get-Config
    $root = Get-DefaultIncidentDir
    if ($cfg -and $cfg.ContainsKey('IncidentDir') -and "$($cfg.IncidentDir)".Trim()) { $root = "$($cfg.IncidentDir)".Trim() }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'VIOFO Sync - Save as incident'
    $form.BackColor = $Surface
    $form.Size = New-Object System.Drawing.Size(620, 720)
    $form.MinimumSize = New-Object System.Drawing.Size(560, 560)
    $form.StartPosition = 'CenterScreen'
    $form.Font = $FontMain
    $form.TopMost = $true
    Set-FormIcon $form

    $panel = New-Object System.Windows.Forms.FlowLayoutPanel
    $panel.Dock = 'Fill'
    $panel.FlowDirection = 'TopDown'
    $panel.WrapContents = $false
    $panel.AutoScroll = $true
    $panel.Padding = New-Object System.Windows.Forms.Padding(16, 12, 16, 4)

    $mk = {
        param($text, $font)
        $l = New-Object System.Windows.Forms.Label
        $l.Text = $text
        $l.AutoSize = $true
        $l.MaximumSize = New-Object System.Drawing.Size(560, 0)
        if ($font) { $l.Font = $font }
        $l.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 2)
        $l
    }

    $panel.Controls.Add((& $mk 'Copies the chosen clips (the originals stay where they are) into your incidents folder, which size and age limits never touch.' $null))
    $panel.Controls.Add((& $mk 'Name' $FontBold))
    $nameBox = New-Object System.Windows.Forms.TextBox
    $nameBox.Width = 540
    $nameBox.Text = Get-DefaultIncidentName $Paths
    $panel.Controls.Add($nameBox)

    $other = New-Object System.Windows.Forms.CheckBox
    $other.Text = "Include the other cameras' clips from the same moment (rear, interior)"
    $other.AutoSize = $true
    $other.Checked = $true
    $near = New-Object System.Windows.Forms.CheckBox
    $near.Text = 'Include the clip just before and just after'
    $near.AutoSize = $true
    $near.Checked = $true
    $panel.Controls.AddRange(@($other, $near))

    $panel.Controls.Add((& $mk 'Clips to save' $FontBold))
    # Clip name and its folder (e.g. 2026-12-28\Driving); the full path shows on hover.
    $list = New-Object System.Windows.Forms.ListView
    $list.View = 'Details'
    $list.FullRowSelect = $true
    $list.HeaderStyle = 'Nonclickable'
    $list.ShowItemToolTips = $true
    $list.Width = 540
    $list.Height = 140
    [void]$list.Columns.Add('Clip', 300)
    [void]$list.Columns.Add('Folder', 215)
    $panel.Controls.Add($list)
    $summary = & $mk '' $null
    $summary.ForeColor = $Gray
    $panel.Controls.Add($summary)

    $panel.Controls.Add((& $mk 'Notes (optional) - what happened, where, other vehicles' $FontBold))
    $notes = New-Object System.Windows.Forms.TextBox
    $notes.Multiline = $true
    $notes.ScrollBars = 'Vertical'
    $notes.Width = 540
    $notes.Height = 70
    $panel.Controls.Add($notes)

    $sevenZip = Get-SevenZip
    $encrypt = New-Object System.Windows.Forms.CheckBox
    $encrypt.AutoSize = $true
    $encrypt.Text = 'Encrypt as a password-protected 7-Zip archive (AES-256)'
    if (-not $sevenZip) { $encrypt.Enabled = $false; $encrypt.Text += ' - install 7-Zip to use this' }
    $panel.Controls.Add($encrypt)
    $pwFlow = New-Object System.Windows.Forms.FlowLayoutPanel
    $pwFlow.AutoSize = $true
    $pw1 = New-Object System.Windows.Forms.TextBox
    $pw1.UseSystemPasswordChar = $true
    $pw1.Width = 200
    $pw2 = New-Object System.Windows.Forms.TextBox
    $pw2.UseSystemPasswordChar = $true
    $pw2.Width = 200
    $pwFlow.Controls.AddRange(@((& $mk 'Password' $null), $pw1, (& $mk 'Again' $null), $pw2))
    $pwFlow.Enabled = $false
    $panel.Controls.Add($pwFlow)
    $pwNote = & $mk 'The password is never saved by VIOFO Sync. Keep it in your password manager - without it the archive cannot be opened.' $null
    $pwNote.ForeColor = $Gray
    $panel.Controls.Add($pwNote)
    $encrypt.Add_CheckedChanged({ $pwFlow.Enabled = $encrypt.Checked })

    $panel.Controls.Add((& $mk "Saves to: $root" $null))

    $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
    $buttons.Dock = 'Bottom'
    $buttons.AutoSize = $true
    $buttons.Padding = New-Object System.Windows.Forms.Padding(16, 8, 16, 8)
    $form.Controls.Add($panel)
    $form.Controls.Add($buttons)

    $state = @{ Files = @() }
    $refreshList = {
        $state.Files = @(Get-IncidentFiles $Paths $other.Checked $near.Checked)
        $list.Items.Clear()
        $bytes = 0
        foreach ($f in $state.Files) {
            $item = New-Object System.Windows.Forms.ListViewItem((Split-Path -Leaf $f))
            $dir = Split-Path -Parent $f
            [void]$item.SubItems.Add((Join-Path (Split-Path -Leaf (Split-Path -Parent $dir)) (Split-Path -Leaf $dir)))
            $item.ToolTipText = $f
            [void]$list.Items.Add($item)
            try { $bytes += (Get-Item -LiteralPath $f).Length } catch { }
        }
        $summary.Text = ('{0} file(s), {1}' -f $state.Files.Count, (Format-Size $bytes))
    }
    $other.Add_CheckedChanged({ & $refreshList })
    $near.Add_CheckedChanged({ & $refreshList })
    & $refreshList

    $saveButton = New-Button -Primary 'Save incident' {
        if ($state.Files.Count -eq 0) { Show-Message 'None of the chosen files could be found.' 'Warning'; return }
        $password = $null
        if ($encrypt.Checked) {
            if (-not $pw1.Text) { Show-Message 'Enter a password, or untick encryption.' 'Warning'; return }
            if ($pw1.Text -cne $pw2.Text) { Show-Message "The two passwords don't match." 'Warning'; return }
            if ($pw1.Text.Contains('"')) { Show-Message 'Please use a password without double quotes (").' 'Warning'; return }
            $password = $pw1.Text
        }
        $form.UseWaitCursor = $true
        $saveButton.Enabled = $false
        try {
            $where = Save-Incident $state.Files $root $nameBox.Text.Trim() $notes.Text.Trim() $password
        } catch {
            $form.UseWaitCursor = $false
            $saveButton.Enabled = $true
            Show-Message "Couldn't save the incident:`n$($_.Exception.Message)" 'Error'
            return
        } finally {
            $pw1.Text = ''; $pw2.Text = ''; $password = $null
        }
        $form.UseWaitCursor = $false
        $a = [System.Windows.Forms.MessageBox]::Show("Saved:`n$where`n`nOpen the incidents folder?", 'VIOFO Sync', 'YesNo', 'Information')
        if ($a -eq 'Yes') { Start-Process explorer.exe -ArgumentList ('/select,"{0}"' -f $where) }
        $form.Close()
    }
    $cancelButton = New-Button 'Cancel' { $form.Close() }
    $buttons.Controls.AddRange(@($saveButton, $cancelButton))
    $form.CancelButton = $cancelButton

    if ($script:SelfTest) {
        $out = @{ Name = $nameBox.Text; Files = $state.Files; Summary = $summary.Text }
        if ($script:ScreenshotDir) { Save-FormImage $form (Join-Path $script:ScreenshotDir 'incident-window.png') }
        $other.Checked = $false
        $near.Checked = $false
        $out['FilesPlain'] = $state.Files
        $form.Dispose()
        return $out
    }
    $form.Add_Shown({ $form.Activate(); $form.TopMost = $false })
    [void]$form.ShowDialog()
}

# ---------------------------------------------------------------------------
# Live progress
# ---------------------------------------------------------------------------

# Exact size of the clip being copied, from the response headers the sync
# saves next to the partial file ($null until they arrive).
function Get-HeaderLength([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    try { $text = [IO.File]::ReadAllText($Path) } catch { return $null }
    # A resumed copy answers with Content-Range: bytes N-M/TOTAL.
    $r = [regex]::Matches($text, '(?im)^\s*Content-Range:\s*bytes\s+\d+-\d+/(\d+)')
    if ($r.Count -gt 0) { return [int64]$r[$r.Count - 1].Groups[1].Value }
    $m = [regex]::Matches($text, '(?im)^\s*Content-Length:\s*(\d+)')
    if ($m.Count -gt 0) { return [int64]$m[$m.Count - 1].Groups[1].Value }
    return $null
}

function Read-Progress {
    if (-not (Test-Path -LiteralPath $ProgressFile)) { return $null }
    try { return (Get-Content -LiteralPath $ProgressFile -Raw -ErrorAction Stop | ConvertFrom-Json) } catch { return $null }
}

# Turns the sync's progress file into what the status window shows.
#   $P            progress object (or $null)
#   $PartialBytes size so far of the file being copied
#   $ClickTime    when "Sync now" was pressed in this window (or $null)
#   $Rate         current transfer speed in bytes per second (or $null)
# Returns Visible, Text, Color, Percent (-1 = moving bar), Active, Phase.
function Get-ProgressView($P, [long]$PartialBytes, $ClickTime, [datetime]$Now = (Get-Date), $Rate = $null) {
    $view = [pscustomobject]@{ Visible = $false; Text = ''; Detail = ''; Color = $Gray; Percent = 0; Active = $false; Phase = $null }
    $clicked = $null -ne $ClickTime
    if ($null -eq $P) {
        if ($clicked -and ($Now - $ClickTime).TotalSeconds -gt 20) {
            $view.Visible = $true; $view.Color = $Orange
            $view.Text = "The sync didn't report back. Open View log to see what happened."
        } elseif ($clicked) {
            $view.Visible = $true; $view.Percent = -1; $view.Text = 'Starting sync...'
        }
        return $view
    }
    $started = [datetime]$P.Started
    $updated = [datetime]$P.Updated
    $thisClick = $clicked -and $started -ge $ClickTime.AddSeconds(-5)
    $view.Phase = $P.Phase
    $active = @('checking', 'listing', 'copying', 'finishing') -contains $P.Phase
    $fromCard = $P.PSObject.Properties['Source'] -and $P.Source -eq 'card'
    # An "active" file not updated for 10 minutes belongs to a run that was cut off.
    if ($active -and ($Now - $updated).TotalMinutes -gt 10) { $active = $false }

    if ($clicked -and -not $thisClick) {
        if (($Now - $ClickTime).TotalSeconds -gt 20) {
            $view.Visible = $true; $view.Color = $Orange
            $view.Text = "The sync didn't start. Another sync may still be running; try again in a minute, or open View log."
        } else {
            $view.Visible = $true; $view.Percent = -1; $view.Text = 'Starting sync...'
        }
        return $view
    }

    if ($active) {
        $view.Visible = $true; $view.Active = $true; $view.Color = [System.Drawing.SystemColors]::ControlText
        switch ($P.Phase) {
            'checking'  {
                $view.Percent = -1
                if ($fromCard) { $view.Text = 'Reading the SD card...' } else { $view.Text = 'Looking for the camera...' }
            }
            'listing'   { $view.Percent = -1; $view.Text = 'Camera found - reading its list of clips...' }
            'copying'   {
                $total = [Math]::Max(1, [int]$P.Total)
                $index = [Math]::Max(1, [int]$P.Index)
                $size = $null
                if ($P.PSObject.Properties['CurrentSize'] -and $P.CurrentSize -gt 0) { $size = [double]$P.CurrentSize }
                $fraction = 0.0
                if ($size) { $fraction = [Math]::Min(1.0, $PartialBytes / $size) }
                $view.Percent = [int][Math]::Floor(100 * (($index - 1) + $fraction) / $total)
                $verb = 'Copying'
                if ($fromCard) { $verb = 'Importing from the SD card:' }
                $view.Text = ('{0} {1} of {2}{3}{4}' -f $verb, (Format-Fixed ([string]$index) ([string]$total).Length), $total, $Dot, $P.CurrentFile)
                $parts = @()
                $about = ''
                if ($P.PSObject.Properties['SizeApprox'] -and $P.SizeApprox) { $about = 'about ' }
                if ($size) {
                    $sizeText = '{0:N0}' -f ($size / 1MB)
                    $doneText = Format-Fixed ('{0:N0}' -f ($PartialBytes / 1MB)) $sizeText.Length
                    $parts += ('{0} of {1}{2} MB ({3}%)' -f $doneText, $about, $sizeText, (Format-Fixed ([string][int]($fraction * 100)) 3))
                }
                else { $parts += ('{0:N0} MB so far' -f ($PartialBytes / 1MB)) }
                $speed = Format-Rate $Rate
                if ($speed) {
                    $parts += (Format-Fixed $speed 9)    # up to "99.9 MB/s"
                    if ($size) { $parts += ('{0} left for this clip' -f (Format-DurationFixed (($size - $PartialBytes) / $Rate))) }
                    $after = $total - $index
                    if ($after -gt 0) {
                        # Estimate the rest from the average clip size so far.
                        $avg = $size
                        if ($P.PSObject.Properties['Downloaded'] -and $P.Downloaded -gt 0 -and $P.CopiedBytes -gt 0) { $avg = [double]$P.CopiedBytes / $P.Downloaded }
                        if ($avg) {
                            $restBytes = [Math]::Max(0, ($size - $PartialBytes)) + $after * $avg
                            $parts += ('about {0} for all {1} still to copy' -f (Format-Duration ($restBytes / $Rate)), ($after + 1))
                        }
                    }
                }
                $view.Detail = $parts -join $Dot
            }
            'finishing' { $view.Percent = 100; $view.Text = 'Almost done - applying your size and age limits...' }
        }
        return $view
    }

    $recent = ($Now - $updated).TotalMinutes -lt 2
    switch ($P.Phase) {
        'done' {
            if (-not ($thisClick -or $recent)) { return $view }
            $view.Visible = $true; $view.Percent = 100; $view.Color = $Green
            $locked = ''
            if ($P.DownloadedLocked -gt 0) { $locked = " ($($P.DownloadedLocked) locked)" }
            if ($fromCard -and $P.PSObject.Properties['CardMissing'] -and $P.CardMissing) {
                $view.Color = $Orange
                $view.Text = 'No dashcam SD card found. Put the card in a card reader and try again.'
                return $view
            }
            if ($P.Downloaded -eq 0 -and $P.Backlog -eq 0) {
                $view.Text = ('Finished {0}: nothing new to copy - everything is already on this PC.' -f (Format-When $P.Updated))
            } elseif ($fromCard) {
                $avg = ''
                if ($P.PSObject.Properties['AvgBytesPerSec'] -and (Format-Rate $P.AvgBytesPerSec)) {
                    $avg = (' ({0:N0} MB at {1} average)' -f ($P.CopiedBytes / 1MB), (Format-Rate $P.AvgBytesPerSec))
                }
                $view.Text = ('Finished {0}: imported {1} clip(s){2}{3} from the SD card. You can remove the card.' -f (Format-When $P.Updated), $P.Downloaded, $locked, $avg)
            } else {
                $avg = ''
                if ($P.PSObject.Properties['AvgBytesPerSec'] -and (Format-Rate $P.AvgBytesPerSec)) {
                    $avg = (' ({0:N0} MB at {1} average)' -f ($P.CopiedBytes / 1MB), (Format-Rate $P.AvgBytesPerSec))
                }
                $view.Text = ('Finished {0}: copied {1} clip(s){2}{3}.' -f (Format-When $P.Updated), $P.Downloaded, $locked, $avg)
            }
            if ($P.Backlog -gt 0) {
                $view.Color = $Orange
                $why = ''
                if ($P.CameraLost) { $why = ' The camera went offline;' }
                if ($P.StoppedLowSpace) { $why = ' The drive is almost full;' }
                if ($fromCard) {
                    if ($P.PSObject.Properties['CardLost'] -and $P.CardLost) { $why = ' The card was removed;' }
                    $view.Text += ('{0} {1} clip(s) were not copied. Import again to finish.' -f $why, $P.Backlog)
                } else {
                    $view.Text += ('{0} {1} clip(s) are still waiting and copy on the next trips.' -f $why, $P.Backlog)
                }
            }
        }
        'offline' {
            if (-not $thisClick) { return $view }
            $view.Visible = $true; $view.Color = $Orange
            $view.Text = "Camera not found. It only has Wi-Fi while the engine is running (plus any parking-mode delay). If it is running, use Check setup."
        }
        'storage-missing' {
            if (-not ($thisClick -or $recent)) { return $view }
            $view.Visible = $true; $view.Color = $Red
            $view.Text = "The footage drive isn't available, so nothing was copied. Connect it, or choose another folder in Settings."
        }
    }
    return $view
}

# ---------------------------------------------------------------------------
# Status window
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# SD card import
# ---------------------------------------------------------------------------

# The question asked before an import, from the engine's scan of one card.
function Get-ImportPrompt($Card) {
    $where = $Card.Path
    if ($Card.Label) { $where = "$($Card.Path) ($($Card.Label))" }
    $deleted = 0
    if ($Card.PSObject.Properties['DeletedOnPC']) { $deleted = [int]$Card.DeletedOnPC }
    if ($Card.New -eq 0 -and $deleted -gt 0) {
        # Clips copied before and since deleted on the PC are normally left
        # alone, so cleaning up doesn't bring them back. Offer them anyway.
        $size = ''
        if ($Card.PSObject.Properties['DeletedBytes'] -and $Card.DeletedBytes -gt 0) { $size = ", $(Format-Size $Card.DeletedBytes)" }
        $lines = @("Found the dashcam card on $where.", '',
                   ('{0} clip(s){1} on the card were copied to this PC before and have since been deleted here, so they are normally skipped.' -f $deleted, $size))
        if ($Card.OnPC -gt 0) { $lines += ('{0} other clip(s) are already on this PC.' -f $Card.OnPC) }
        $lines += ''
        $lines += 'Copy the deleted clips again? Nothing on the card is changed or deleted.'
        return [pscustomobject]@{ Text = ($lines -join "`n"); Ask = $true; IncludeDeleted = $true }
    }
    if ($Card.New -eq 0) {
        $text = "Found the dashcam card on $where.`n`nEverything on it is already on this PC"
        if ($Card.TooOld -gt 0) { $text += (", apart from {0} clip(s) older than your {1}-day limit" -f $Card.TooOld, $Card.MaxAgeDays) }
        return [pscustomobject]@{ Text = $text + '.'; Ask = $false; IncludeDeleted = $false }
    }
    $lines = @("Found the dashcam card on $where.", '')
    $locked = ''
    if ($Card.NewLocked -gt 0) { $locked = " ($($Card.NewLocked) locked)" }
    $lines += ('New to copy: {0} clip(s){1}, {2}' -f $Card.New, $locked, (Format-Size $Card.NewBytes))
    if ($Card.OnPC -gt 0) { $lines += ('Already on this PC: {0}' -f $Card.OnPC) }
    if ($Card.TooOld -gt 0) { $lines += ('Older than your {0}-day limit (skipped): {1}' -f $Card.MaxAgeDays, $Card.TooOld) }
    if ($deleted -gt 0) { $lines += ('Deleted on this PC before (skipped; import again afterwards to get them back): {0}' -f $deleted) }
    if ($Card.MaxFolderGB -gt 0 -and $Card.NewBytes -gt ($Card.MaxFolderGB * 1GB)) {
        $lines += ''
        $lines += ('That is more than your {0} GB size limit, so the oldest clips will be deleted again afterwards.' -f $Card.MaxFolderGB)
    }
    if ($null -ne $Card.FreeBytes -and $Card.NewBytes -gt $Card.FreeBytes) {
        $lines += ''
        $lines += ('Only {0} is free on the footage drive, so not everything will fit.' -f (Format-Size $Card.FreeBytes))
    }
    $lines += ''
    $lines += 'Copy them now? Nothing on the card is changed or deleted. Keep the card in until it says it has finished.'
    return [pscustomobject]@{ Text = ($lines -join "`n"); Ask = $true; IncludeDeleted = $false }
}

# Scans for a card, asks, then starts the import in the background.
# $OnStarted runs once the import has been started.
function Start-CardImport([scriptblock]$OnStarted) {
    # Kept at script level: the scan finishes after this function has returned.
    $script:ImportOnStarted = $OnStarted
    Start-Engine @('-ImportCard', '-ImportScan') {
        param($text)
        $scan = ConvertFrom-EngineJson $text
        if ($null -eq $scan -or -not $scan.PSObject.Properties['Cards']) {
            Show-Message "Couldn't look for the SD card.`n`n$text" 'Warning'
            return
        }
        $cards = @($scan.Cards)
        if ($cards.Count -eq 0) {
            Show-Message ("No dashcam SD card found.`n`nTake the card out of the camera (with the camera off), put it in a card reader on this PC, wait for it to appear in File Explorer, then try again.") 'Information'
            return
        }
        $prompt = Get-ImportPrompt $cards[0]
        if (-not $prompt.Ask) { Show-Message $prompt.Text 'Information'; return }
        $answer = [System.Windows.Forms.MessageBox]::Show($prompt.Text, 'VIOFO Sync - Import from SD card', 'YesNo', 'Question')
        if ($answer -ne 'Yes') { return }
        $cardArg = ([string]$cards[0].Path).TrimEnd('\')
        $argLine = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -ImportCard -CardPath "{1}"' -f $Engine, $cardArg
        if ($prompt.IncludeDeleted) { $argLine += ' -ImportDeleted' }
        Start-Process -FilePath $PsExe -ArgumentList $argLine -WindowStyle Hidden
        if ($script:ImportOnStarted) { & $script:ImportOnStarted }
    }
}

function Show-StatusWindow([switch]$StartImport) {
    if (-not $script:SelfTest -and -not (Get-Config)) {
        Show-Message 'VIOFO Sync is not set up yet. Run Install first.' 'Warning'
        return
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'VIOFO Sync'
    $form.Size = New-Object System.Drawing.Size(660, 660)
    $form.MinimumSize = New-Object System.Drawing.Size(580, 560)
    $form.StartPosition = 'CenterScreen'
    $form.Font = $FontMain
    $form.BackColor = $Backdrop
    $form.ForeColor = $TextMain
    $form.KeyPreview = $true
    $form.Padding = New-Object System.Windows.Forms.Padding(14, 10, 14, 6)
    Set-FormIcon $form

    # The cards scroll if the window is made small; the buttons below them
    # are pinned to the bottom edge so they're always visible.
    $root = New-Object System.Windows.Forms.TableLayoutPanel
    $root.Dock = 'Fill'
    $root.AutoScroll = $true
    $root.ColumnCount = 1
    $root.BackColor = $Backdrop
    [void]$root.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
    foreach ($i in 1..3) { [void]$root.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize'))) }
    $root.RowCount = 3

    # Header: icon, name, version, one-line camera status
    $header = New-Object System.Windows.Forms.TableLayoutPanel
    $header.ColumnCount = 2
    $header.AutoSize = $true
    $header.Dock = 'Fill'
    $header.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 10)
    [void]$header.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('AutoSize')))
    [void]$header.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
    $logo = New-Object System.Windows.Forms.PictureBox
    $logo.Size = New-Object System.Drawing.Size(44, 44)
    $logo.SizeMode = 'Zoom'
    $logo.Margin = New-Object System.Windows.Forms.Padding(0, 2, 12, 0)
    if (Test-Path -LiteralPath $IconFile) {
        try { $logo.Image = (New-Object System.Drawing.Icon($IconFile, 64, 64)).ToBitmap() } catch { }
    }
    $titleFlow = New-Object System.Windows.Forms.FlowLayoutPanel
    $titleFlow.AutoSize = $true
    $titleFlow.WrapContents = $false
    $titleFlow.Margin = New-Object System.Windows.Forms.Padding(0)
    $title = New-Object System.Windows.Forms.Label
    $title.Text = 'VIOFO Sync'
    $title.Font = $FontHeader
    $title.AutoSize = $true
    $title.Margin = New-Object System.Windows.Forms.Padding(0)
    $version = New-Object System.Windows.Forms.Label
    $version.Text = ''
    $version.Font = $FontSmall
    $version.ForeColor = $TextMuted
    $version.AutoSize = $true
    $version.Margin = New-Object System.Windows.Forms.Padding(6, 9, 0, 0)
    $titleFlow.Controls.AddRange(@($title, $version))
    $subtitle = New-Object System.Windows.Forms.Label
    $subtitle.Text = 'Checking...'
    $subtitle.AutoSize = $true
    $subtitle.ForeColor = $TextMuted
    $subtitle.Margin = New-Object System.Windows.Forms.Padding(1, 0, 0, 0)
    $headerText = New-Object System.Windows.Forms.FlowLayoutPanel
    $headerText.FlowDirection = 'TopDown'
    $headerText.AutoSize = $true
    $headerText.WrapContents = $false
    $headerText.Margin = New-Object System.Windows.Forms.Padding(0)
    $headerText.Controls.AddRange(@($titleFlow, $subtitle))
    $header.Controls.Add($logo, 0, 0)
    $header.Controls.Add($headerText, 1, 0)

    # Status card: main message and live progress
    $statusCard = New-Card
    $banner = New-Object System.Windows.Forms.Label
    $banner.AutoSize = $true
    $banner.Font = $FontStrong
    $banner.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 2)
    $progTitle = New-Object System.Windows.Forms.Label
    $progTitle.AutoSize = $true
    $progTitle.Font = $FontStrong
    $progTitle.Margin = New-Object System.Windows.Forms.Padding(0, 8, 0, 6)
    $barTrack = New-Object System.Windows.Forms.Panel
    $barTrack.Height = 6
    $barTrack.BackColor = $TrackColor
    $barTrack.Anchor = 'Left, Right, Top'
    $barTrack.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 6)
    $barFill = New-Object System.Windows.Forms.Panel
    $barFill.BackColor = $Accent
    $barFill.Height = 6
    $barFill.Width = 0
    $barTrack.Controls.Add($barFill)
    $progDetail = New-Object System.Windows.Forms.Label
    $progDetail.AutoSize = $true
    $progDetail.ForeColor = $TextMuted
    $progDetail.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 0)
    foreach ($c in $banner, $progTitle, $barTrack, $progDetail) { Add-CardRow $statusCard $c }

    # Details card
    $details = New-Card
    $details.ColumnStyles.Clear()
    $details.ColumnCount = 2
    [void]$details.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('AutoSize')))
    [void]$details.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
    $rows = [ordered]@{}
    foreach ($name in 'Camera', 'Automatic sync', 'Copying', 'Last sync', 'Waiting on camera', 'Copied today', 'Footage', 'Keeping', 'Free space', 'Newest clip') {
        $k = New-Object System.Windows.Forms.Label
        $k.Text = $name
        $k.ForeColor = $TextMuted
        $k.AutoSize = $true
        $k.Margin = New-Object System.Windows.Forms.Padding(0, 5, 18, 5)
        $v = New-Object System.Windows.Forms.Label
        $v.Text = '...'
        $v.AutoSize = $true
        $v.Margin = New-Object System.Windows.Forms.Padding(0, 5, 0, 5)
        $details.RowCount++
        [void]$details.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
        $details.Controls.Add($k, 0, $details.RowCount - 1)
        $details.Controls.Add($v, 1, $details.RowCount - 1)
        $rows[$name] = $v
    }

    $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
    $buttons.AutoSize = $true
    $buttons.Dock = 'Bottom'
    $buttons.BackColor = $Backdrop
    $buttons.Padding = New-Object System.Windows.Forms.Padding(0, 10, 0, 2)

    $root.Controls.Add($header, 0, 0)
    $root.Controls.Add($statusCard, 0, 1)
    $root.Controls.Add($details, 0, 2)
    # Copying is done by the hidden scheduled task, not by this window.
    $footNote = New-Object System.Windows.Forms.Label
    $footNote.Text = "Syncing runs in the background. It's fine to close this window."

    $footNote.Dock = 'Bottom'
    $footNote.AutoSize = $false
    $footNote.Height = 22
    $footNote.ForeColor = $TextMuted
    $footNote.BackColor = $Backdrop
    $footNote.TextAlign = 'MiddleLeft'
    $footNote.Padding = New-Object System.Windows.Forms.Padding(0, 2, 0, 0)

    $form.Controls.Add($root)
    $form.Controls.Add($buttons)
    $form.Controls.Add($footNote)

    # Long messages wrap to the card's width.
    $relayout = {
        $w = [Math]::Max(200, $statusCard.ClientSize.Width - $statusCard.Padding.Horizontal)
        foreach ($l in $banner, $progTitle, $progDetail) { $l.MaximumSize = New-Object System.Drawing.Size($w, 0) }
        $barTrack.Width = $w
        # The note wraps onto a second line in a narrow window instead of being cut off.
        $need = [System.Windows.Forms.TextRenderer]::MeasureText($footNote.Text, $footNote.Font,
            (New-Object System.Drawing.Size([Math]::Max(100, $footNote.ClientSize.Width), 0)),
            [System.Windows.Forms.TextFormatFlags]::WordBreak).Height
        $footNote.Height = [Math]::Max(22, $need + 6)
        $vw = [Math]::Max(150, $details.ClientSize.Width - $details.Padding.Horizontal - 180)
        foreach ($v in $rows.Values) { $v.MaximumSize = New-Object System.Drawing.Size($vw, 0) }
        & $drawBar
    }

    $ui = @{ Click = $null; WasActive = $false; RateFile = $null; Samples = $null; Percent = 0; Moving = $false; Offset = 0; Refreshing = $false }

    $drawBar = {
        $w = $barTrack.ClientSize.Width
        if ($ui.Moving) {
            $seg = [int]($w * 0.28)
            $barFill.Width = $seg
            $barFill.Left = $ui.Offset - $seg
        } else {
            $barFill.Left = 0
            $barFill.Width = [int]($w * [Math]::Min(100, [Math]::Max(0, $ui.Percent)) / 100)
        }
    }
    $anim = New-Object System.Windows.Forms.Timer
    $anim.Interval = 30
    $anim.Add_Tick({
        $w = $barTrack.ClientSize.Width
        $ui.Offset = ($ui.Offset + [Math]::Max(4, [int]($w / 90))) % ($w + [int]($w * 0.28))
        & $drawBar
    })

    $setBanner = {
        param($text, $color)
        $banner.Text = $text
        $banner.ForeColor = $color
        $banner.Visible = [bool]$text
    }

    $applyTask = {
        param($taskState)
        $row = $rows['Automatic sync']
        switch ($taskState) {
            'Missing'  { $row.Text = 'Not set up - run Install again'; $row.ForeColor = $Red }
            'Disabled' { $row.Text = 'Off (turned off in Task Scheduler) - run Install again to turn it on'; $row.ForeColor = $Orange }
            default    { $row.Text = 'On - watching for the camera'; $row.ForeColor = $Green }
        }
    }

    $showProgress = {
        $p = Read-Progress
        $bytes = 0
        if ($p -and $p.Phase -eq 'copying' -and $p.Partial -and (Test-Path -LiteralPath $p.Partial)) {
            try { $bytes = (Get-Item -LiteralPath $p.Partial).Length } catch { }
        }
        # Current speed: bytes gained over the last few seconds of this file.
        $rate = $null
        if ($p -and $p.Phase -eq 'copying') {
            if ($ui.RateFile -ne $p.CurrentFile) { $ui.RateFile = $p.CurrentFile; $ui.Samples = New-Object System.Collections.ArrayList }
            [void]$ui.Samples.Add(@((Get-Date), $bytes))
            while ($ui.Samples.Count -gt 6) { $ui.Samples.RemoveAt(0) }
            $first = $ui.Samples[0]; $last = $ui.Samples[$ui.Samples.Count - 1]
            $span = ($last[0] - $first[0]).TotalSeconds
            if ($span -ge 1.5 -and $last[1] -ge $first[1]) { $rate = ($last[1] - $first[1]) / $span }
            elseif ($p.PSObject.Properties['CopyStarted'] -and $p.CopyStarted) {
                # Start of a new file: show the average so far instead.
                $elapsed = ((Get-Date) - [datetime]$p.CopyStarted).TotalSeconds
                if ($elapsed -gt 2) { $rate = ([double]$p.CopiedBytes + $bytes) / $elapsed }
            }
        }
        if ($p -and $p.Phase -eq 'copying' -and $p.Partial) {
            $exact = Get-HeaderLength "$($p.Partial).hdr"
            if ($exact) {
                $p | Add-Member -NotePropertyName CurrentSize -NotePropertyValue $exact -Force
                $p | Add-Member -NotePropertyName SizeApprox -NotePropertyValue $false -Force
            }
        }
        $v = Get-ProgressView $p $bytes $ui.Click (Get-Date) $rate
        $progTitle.Visible = $v.Visible
        $progTitle.Text = $v.Text
        $progTitle.ForeColor = $v.Color
        $progDetail.Text = $v.Detail
        $progDetail.Visible = $v.Visible -and [bool]$v.Detail
        $showBar = $v.Visible -and ($v.Active -or $v.Percent -lt 0 -or $v.Phase -eq 'done')
        $barTrack.Visible = $showBar
        $ui.Moving = $v.Percent -lt 0
        if ($ui.Moving) { if (-not $anim.Enabled) { $anim.Start() } }
        else { $anim.Stop(); $ui.Percent = $v.Percent }
        if ($v.Phase -eq 'done' -and $v.Color -eq $Green) { $barFill.BackColor = $Green } else { $barFill.BackColor = $Accent }
        & $drawBar
        $syncButton.Enabled = -not $v.Active
        # When a sync finishes, update the rest of the window once.
        if ($ui.WasActive -and -not $v.Active) { & $refresh }
        $ui.WasActive = $v.Active
    }

    $fill = {
        param($st)
        if ($null -eq $st -or $st.PSObject.Properties['Error']) {
            & $setBanner 'Could not read the status. Use Check setup for details.' $Red
            return
        }
        $version.Text = "v$($st.Version)"

        $taskState = Get-TaskState
        & $applyTask $taskState

        $lr = $st.LastRun
        if ($lr) {
            $locked = ''
            if ($lr.DownloadedLocked -gt 0) { $locked = " ($($lr.DownloadedLocked) locked)" }
            $avg = ''
            if ($lr.PSObject.Properties['AvgBytesPerSec'] -and (Format-Rate $lr.AvgBytesPerSec)) { $avg = " at $(Format-Rate $lr.AvgBytesPerSec) average" }
            $rows['Last sync'].Text = ('{0} - copied {1} clip(s){2}{3}' -f (Format-When $lr.Time), $lr.Downloaded, $locked, $avg)
            if ($lr.Backlog -gt 0) {
                $rows['Waiting on camera'].Text = ('{0} clip(s) - they copy on the next trips' -f $lr.Backlog)
                $rows['Waiting on camera'].ForeColor = $Orange
            } else {
                $rows['Waiting on camera'].Text = 'None - all caught up'
                $rows['Waiting on camera'].ForeColor = $Green
            }
            $today = 0
            if ($lr.TodayDate -eq (Get-Date).ToString('yyyy-MM-dd')) { $today = $lr.TodayCopied }
            $rows['Copied today'].Text = "$today clip(s)"
        } else {
            $rows['Last sync'].Text = 'Not yet - waiting for the camera'
            $rows['Waiting on camera'].Text = 'Unknown until the first sync'
            $rows['Copied today'].Text = '0 clips'
        }

        if ($st.PSObject.Properties['SyncScope'] -and $st.SyncScope -eq 'Locked') {
            $rows['Copying'].Text = 'Locked clips and photos only - driving clips stay on the camera'
        } else {
            $rows['Copying'].Text = 'Everything, locked clips first'
        }
        $limit = ''
        if ($st.MaxFolderGB -gt 0) { $limit = (' of {0} GB limit' -f $st.MaxFolderGB) }
        $rows['Footage'].Text = ('{0} clips, {1}{2} ({3} locked)' -f $st.ClipCount, (Format-Size $st.FootageBytes), $limit, $st.LockedCount)
        $keep = @()
        if ($st.MaxAgeDays -gt 0) { $keep += ('{0} days' -f $st.MaxAgeDays) }
        if ($st.MaxFolderGB -gt 0) { $keep += ('{0} GB' -f $st.MaxFolderGB) }
        if ($keep.Count -gt 0) { $rows['Keeping'].Text = ('Up to {0}; locked clips are always kept' -f ($keep -join ' or ')) }
        else { $rows['Keeping'].Text = 'Everything (no size or age limit)' }

        if ($st.StorageAvailable) {
            $rows['Free space'].Text = ('{0} on the footage drive' -f (Format-Size $st.FreeBytes))
            $rows['Free space'].ForeColor = $TextMain
        } else {
            $rows['Free space'].Text = 'Footage drive not available'
            $rows['Free space'].ForeColor = $Red
        }
        if ($st.NewestClip) { $rows['Newest clip'].Text = ('{0} ({1})' -f $st.NewestClip, (Format-When $st.NewestClipTime)) }
        else { $rows['Newest clip'].Text = 'None yet' }

        $dot = [string][char]0x25CF
        if ($null -eq $st.CameraOnline) {
            $rows['Camera'].Text = 'Checking...'
            $rows['Camera'].ForeColor = $TextMuted
            $subtitle.Text = 'Checking for the camera...'
            $subtitle.ForeColor = $TextMuted
        } elseif ($st.CameraOnline) {
            $rows['Camera'].Text = ('Online at {0}' -f $st.CamIP)
            $rows['Camera'].ForeColor = $Green
            $subtitle.Text = "$dot  Camera connected"
            $subtitle.ForeColor = $Green
        } else {
            $rows['Camera'].Text = ('Not reachable at {0} (normal while the car is away or parked)' -f $st.CamIP)
            $rows['Camera'].ForeColor = $TextMuted
            $subtitle.Text = "$dot  Camera not connected"
            $subtitle.ForeColor = $TextMuted
        }

        # Most important message first.
        if (-not $st.StorageAvailable) { & $setBanner 'The footage drive is not available. Connect it, or choose another folder in Settings.' $Red }
        elseif ($taskState -eq 'Missing') { & $setBanner 'Automatic sync is not set up. Run Install again.' $Red }
        elseif ($taskState -eq 'Disabled') { & $setBanner 'Automatic sync is turned off. Run Install again to turn it back on.' $Orange }
        elseif ($lr -and $lr.StoppedLowSpace) { & $setBanner 'The last sync stopped because the drive is almost full.' $Red }
        elseif ($st.CameraOnline) { & $setBanner 'The camera is here. New clips copy automatically.' $Green }
        elseif ($st.PSObject.Properties['Update'] -and $st.Update -and $st.Update.Available) { & $setBanner "VIOFO Sync $($st.Update.Latest) is available. Use Get update to open its download page." $Accent }
        elseif ($lr -and $lr.CameraLost -and $lr.Backlog -gt 0) { & $setBanner 'Last time the camera went offline before everything was copied. That is normal; the rest copies on later trips.' $TextMuted }
        else { & $setBanner 'Waiting for the camera. New clips copy automatically when the car is home.' $TextMuted }
        $updateButton.Visible = [bool]($st.PSObject.Properties['Update'] -and $st.Update -and $st.Update.Available)
        if ($updateButton.Visible) { $updateButton.Tag = [string]$st.Update.Url }
        & $relayout
    }

    $refresh = {
        if ($ui.Refreshing) { return }
        $ui.Refreshing = $true
        # Quick pass without the camera, then the camera check.
        Start-Engine @('-StatusJson', '-SkipCamera') {
            param($text)
            & $fill (ConvertFrom-EngineJson $text)
            Start-Engine @('-StatusJson') {
                param($text2)
                & $fill (ConvertFrom-EngineJson $text2)
                $ui.Refreshing = $false
            }
        }
    }

    $runImport = {
        $importButton.Enabled = $false
        Start-CardImport {
            $ui.Click = Get-Date
            & $showProgress
        }
        # The scan takes a few seconds; let the button be used again after that.
        $reenable = New-Object System.Windows.Forms.Timer
        $reenable.Interval = 5000
        $reenable.Add_Tick({ param($tmr, $e) $tmr.Stop(); $importButton.Enabled = $true; $tmr.Dispose() })
        $reenable.Start()
    }
    $syncButton = New-Button 'Sync now' {
        $ui.Click = Get-Date
        [void](Start-SyncNow)
        & $showProgress
    } -Primary
    $importButton   = New-Button 'Import SD card' { & $runImport }
    $openButton     = New-Button 'Open footage' { Invoke-OpenFootage }
    $checkButton    = New-Button 'Check setup' { Show-CheckWindow $form }
    $settingsButton = New-Button 'Settings' { Show-SettingsWindow $form; & $refresh }
    $logButton      = New-Button 'View log' { Invoke-OpenLog }
    $updateButton   = New-Button 'Get update' {
        # Only ever open this project's own GitHub release pages.
        $url = [string]$updateButton.Tag
        if (-not $url.StartsWith('https://github.com/PreBurntToast/viofo-sync-windows/', [StringComparison]::OrdinalIgnoreCase)) {
            $url = 'https://github.com/PreBurntToast/viofo-sync-windows/releases'
        }
        Start-Process $url
    }
    $updateButton.Visible = $false
    $buttons.Controls.AddRange(@($syncButton, $importButton, $openButton, $checkButton, $settingsButton, $logButton, $updateButton))

    $form.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'F5') { & $refresh } })
    $form.Add_Resize({ & $relayout })

    if ($script:SelfTest) {
        $form.CreateControl()
        & $fill ($script:SampleStatus | ConvertFrom-Json)
        $out = @{}
        foreach ($k in $rows.Keys) { $out[$k] = $rows[$k].Text }
        $out['Banner'] = $banner.Text
        $out['Title'] = "$($title.Text) $($version.Text)"
        $out['Subtitle'] = $subtitle.Text
        $out['Buttons'] = @($buttons.Controls | ForEach-Object { $_.Text })
        $out['FootNote'] = $footNote.Text
        # Shrunk window: the buttons must stay inside the visible area.
        $form.ClientSize = New-Object System.Drawing.Size(560, 360)
        $form.PerformLayout()
        if ($buttons.Dock -ne 'Bottom' -or $buttons.Bottom -gt $form.ClientSize.Height -or -not $root.AutoScroll -or
            $footNote.Bottom -gt $form.ClientSize.Height -or $footNote.Top -lt $buttons.Bottom) { $out['SmallWindowButtons'] = 'hidden' }
        else { $out['SmallWindowButtons'] = 'visible' }
        $form.ClientSize = New-Object System.Drawing.Size(644, 620)
        if ($script:ScreenshotDir) {
            # Render the window as it would look, for checking the design.
            $sample = '{"Started":"' + (Get-Date).AddSeconds(-40).ToString('o') + '","Updated":"' + (Get-Date).ToString('o') +
                      '","Phase":"copying","Index":10,"Total":296,"CurrentFile":"2026_1228_174019_000336F.MP4","CurrentSize":218103808,"Downloaded":9,"CopiedBytes":1887436800}'
            $v = Get-ProgressView ($sample | ConvertFrom-Json) 173015040 $null (Get-Date) 2726297
            $progTitle.Text = $v.Text; $progTitle.Visible = $true; $progTitle.ForeColor = $TextMain
            $progDetail.Text = $v.Detail; $progDetail.Visible = $true
            $barTrack.Visible = $true; $ui.Percent = $v.Percent
            Save-FormImage $form (Join-Path $script:ScreenshotDir 'status-window.png') { & $relayout }
        }
        $form.Dispose()
        return $out
    }

    $poll = New-Object System.Windows.Forms.Timer
    $poll.Interval = 1000
    $poll.Add_Tick({ & $showProgress })
    $auto = New-Object System.Windows.Forms.Timer
    $auto.Interval = 30000
    $auto.Add_Tick({ if (-not $ui.WasActive) { & $refresh } })
    $form.Add_Shown({
        & $relayout; & $refresh; & $showProgress; $poll.Start(); $auto.Start()
        if ($StartImport) { & $runImport }
    })
    $form.Add_FormClosed({ $poll.Stop(); $poll.Dispose(); $auto.Stop(); $auto.Dispose(); $anim.Stop(); $anim.Dispose() })
    [void]$form.ShowDialog()
}

$script:SampleStatus = @'
{ "Version": "9.9.9", "CamIP": "192.0.2.10", "CamPort": 80, "CameraOnline": false, "DestDir": "C:\\Footage",
  "StorageAvailable": true, "FreeBytes": 107374182400, "ClipCount": 42, "LockedCount": 3, "FootageBytes": 21474836480,
  "OtherVideos": 0, "NewestClip": "2026_1228_101500_0001F.MP4", "NewestClipTime": "2026-12-28T10:15:00",
  "MaxFolderGB": 500, "MaxAgeDays": 30, "MinFreeGB": 20, "SyncScope": "Locked",
  "LastRun": { "Time": "2026-12-28T10:20:00", "Seconds": 95, "Downloaded": 6, "DownloadedLocked": 1, "Failed": 1,
               "Backlog": 14, "CameraLost": true, "StoppedLowSpace": false, "TodayDate": "2000-01-01", "TodayCopied": 6,
               "CopiedBytes": 1258291200, "AvgBytesPerSec": 9856614 } }
'@

$script:SampleCheck = @'
noise before the JSON
[ { "Name": "Settings", "Result": "OK", "Detail": "Loaded", "Hints": [] },
  { "Name": "Camera", "Result": "Problem", "Detail": "No answer from 192.0.2.10 (timed out).", "Hints": ["Is the engine running?", "Is Station Mode on?"] },
  { "Name": "PC sleep", "Result": "Warning", "Detail": "Sleeps after 30 minutes.", "Hints": ["Set sleep to Never."] },
  { "Name": "Last sync", "Result": "Info", "Detail": "No sync yet.", "Hints": [] } ]
'@

function Invoke-SelfTest {
    $failures = @()
    if ($script:ScreenshotDir) { New-Item -ItemType Directory -Force -Path $script:ScreenshotDir | Out-Null }
    $st = Show-StatusWindow
    if ($st['Title'] -ne 'VIOFO Sync v9.9.9') { $failures += "title: $($st['Title'])" }
    if ($st['Subtitle'] -notmatch 'Camera not connected') { $failures += "subtitle: $($st['Subtitle'])" }
    if ($st['FootNote'] -notmatch 'close this window') { $failures += "footnote: $($st['FootNote'])" }
    if ($st['SmallWindowButtons'] -ne 'visible') { $failures += 'buttons hidden in a small window' }
    if (($st['Buttons'] -join ',') -ne 'Sync now,Import SD card,Open footage,Check setup,Settings,View log,Get update') { $failures += "buttons: $($st['Buttons'] -join ',')" }
    if ($st['Last sync'] -notmatch 'copied 6 clip\(s\) \(1 locked\) at 9\.4 MB/s average') { $failures += "last sync: $($st['Last sync'])" }
    if ($st['Waiting on camera'] -notmatch '^14 clip') { $failures += "waiting: $($st['Waiting on camera'])" }
    if ($st['Footage'] -notmatch '42 clips, 20\.0 GB of 500 GB limit \(3 locked\)') { $failures += "footage: $($st['Footage'])" }
    if ($st['Copying'] -notmatch '^Locked clips and photos only') { $failures += "copying: $($st['Copying'])" }
    if ($st['Keeping'] -notmatch '30 days or 500 GB') { $failures += "keeping: $($st['Keeping'])" }
    if ($st['Camera'] -notmatch 'Not reachable at 192\.0\.2\.10') { $failures += "camera: $($st['Camera'])" }
    if ($st['Copied today'] -ne '0 clip(s)') { $failures += "today: $($st['Copied today'])" }
    if (-not $st['Banner']) { $failures += 'banner empty' }
    $now = [datetime]'2026-12-28T10:30:00'
    $copying = '{"Started":"2026-12-28T10:29:00","Updated":"2026-12-28T10:29:50","Phase":"copying","Index":3,"Total":12,"CurrentFile":"2026_1228_101500_0001F.MP4"}' | ConvertFrom-Json
    $v = Get-ProgressView $copying (87MB) $null $now (9.4MB)
    $v.Text = $v.Text -replace $FigureSpace, ''; $v.Detail = $v.Detail -replace $FigureSpace, ''
    if (-not $v.Active -or $v.Text -notmatch '^Copying 3 of 12 . 2026_1228_101500_0001F\.MP4$' -or $v.Detail -notmatch '^87 MB so far . 9\.4 MB/s$' -or $v.Percent -ne 16) { $failures += "progress copying: $($v.Text) / $($v.Detail) / $($v.Percent)" }
    $v = Get-ProgressView $copying (87MB) $null $now
    if (($v.Detail -replace $FigureSpace, '') -ne '87 MB so far') { $failures += "progress copying without a speed yet: $($v.Detail)" }
    $sized = '{"Started":"2026-12-28T10:29:00","Updated":"2026-12-28T10:29:50","Phase":"copying","Index":10,"Total":296,"CurrentFile":"2026_1228_174019_000336F.MP4","CurrentSize":218103808,"Downloaded":9,"CopiedBytes":1887436800}' | ConvertFrom-Json
    $v = Get-ProgressView $sized (165MB) $null $now (2.6MB)
    $v.Detail = $v.Detail -replace $FigureSpace, ''
    if ($v.Detail -notmatch '^165 of 208 MB \(79%\) . 2\.6 MB/s . 17 s left for this clip . about \d+ h( \d+ min)? for all 287 still to copy$' -or $v.Percent -ne 3) { $failures += "progress with size: $($v.Detail) / $($v.Percent)" }
    $lastOne = '{"Started":"2026-12-28T10:29:00","Updated":"2026-12-28T10:29:50","Phase":"copying","Index":5,"Total":5,"CurrentFile":"x.MP4","CurrentSize":104857600}' | ConvertFrom-Json
    $v = Get-ProgressView $lastOne (52428800) $null $now (10MB)
    $v.Detail = $v.Detail -replace $FigureSpace, ''
    if ($v.Detail -notmatch '^50 of 100 MB \(50%\) . 10\.0 MB/s . 5 s left for this clip$') { $failures += "progress last clip: $($v.Detail)" }
    $approx = '{"Started":"2026-12-28T10:29:00","Updated":"2026-12-28T10:29:50","Phase":"copying","Index":5,"Total":5,"CurrentFile":"x.MP4","CurrentSize":104857600,"SizeApprox":true}' | ConvertFrom-Json
    $v = Get-ProgressView $approx (52428800) $null $now (10MB)
    $v.Detail = $v.Detail -replace $FigureSpace, ''
    if ($v.Detail -notmatch '^50 of about 100 MB \(50%\)') { $failures += "progress approximate size: $($v.Detail)" }
    # Steady text: the part before "left for this clip" keeps the same length as the numbers change.
    $early = Get-ProgressView $sized (9MB) $null $now (9.4MB)
    $late = Get-ProgressView $sized (165MB) $null $now (12.6MB)
    $cut = { param($s) $s.Substring(0, $s.IndexOf(' left')) }
    if ((& $cut $early.Detail).Length -ne (& $cut $late.Detail).Length) { $failures += "progress text width changes: '$($early.Detail)' / '$($late.Detail)'" }
    $s1 = '{"Started":"2026-12-28T10:29:00","Updated":"2026-12-28T10:29:50","Phase":"copying","Index":9,"Total":296,"CurrentFile":"x.MP4"}' | ConvertFrom-Json
    $s2 = '{"Started":"2026-12-28T10:29:00","Updated":"2026-12-28T10:29:50","Phase":"copying","Index":110,"Total":296,"CurrentFile":"x.MP4"}' | ConvertFrom-Json
    if ((Get-ProgressView $s1 0 $null $now).Text.Length -ne (Get-ProgressView $s2 0 $null $now).Text.Length) { $failures += 'progress title width changes' }
    $hdrFile = [IO.Path]::GetTempFileName()
    [IO.File]::WriteAllText($hdrFile, "HTTP/1.1 200 OK`r`nContent-Type: video/mp4`r`ncontent-length: 218103808`r`n`r`n")
    if ((Get-HeaderLength $hdrFile) -ne 218103808) { $failures += "header length: $(Get-HeaderLength $hdrFile)" }
    Remove-Item -LiteralPath $hdrFile -Force
    if ($null -ne (Get-HeaderLength 'C:\no\such\file.hdr')) { $failures += 'header length for a missing file' }
    if ((Format-Duration 45) -ne '45 s' -or (Format-Duration 61) -ne '2 min' -or (Format-Duration 3600) -ne '1 h' -or (Format-Duration 22000) -ne '6 h 7 min') { $failures += 'durations' }
    $done = '{"Started":"2026-12-28T10:29:00","Updated":"2026-12-28T10:29:55","Phase":"done","Downloaded":6,"DownloadedLocked":1,"Backlog":14,"CameraLost":true,"StoppedLowSpace":false,"CopiedBytes":1258291200,"AvgBytesPerSec":9856614}' | ConvertFrom-Json
    $v = Get-ProgressView $done 0 $null $now
    if (-not $v.Visible -or $v.Text -notmatch 'copied 6 clip\(s\) \(1 locked\) \(1,200 MB at 9\.4 MB/s average\)\. The camera went offline; 14 clip') { $failures += "progress done: $($v.Text)" }
    $off = '{"Started":"2026-12-28T10:29:58","Updated":"2026-12-28T10:29:59","Phase":"offline"}' | ConvertFrom-Json
    $v = Get-ProgressView $off 0 ([datetime]'2026-12-28T10:29:57') $now
    if (-not $v.Visible -or $v.Text -notmatch '^Camera not found') { $failures += "progress offline after click: $($v.Text)" }
    $v = Get-ProgressView $off 0 $null $now
    if ($v.Visible) { $failures += 'progress offline should be hidden without a click' }
    $stale = '{"Started":"2026-12-28T09:00:00","Updated":"2026-12-28T09:05:00","Phase":"copying","Index":1,"Total":3}' | ConvertFrom-Json
    $v = Get-ProgressView $stale 0 $null $now
    if ($v.Active) { $failures += 'progress: an old interrupted run should not show as active' }
    # Settings window and settings file
    $sample = @{ CamIP = '192.0.2.10'; DestDir = 'C:\Footage'; FolderLayout = 'ByDate'; MaxFolderGB = 500; MaxAgeDays = 30
                 MinFreeGB = 20; IncidentDir = 'C:\Incidents'; CheckForUpdates = $true; NotifyStale = $false
                 PruneExtensions = @('.MP4', '.TS'); MaxFileGB = 4.5; CustomKey = "it's kept" }
    $sw = Show-SettingsWindow $null $sample (Join-Path ([IO.Path]::GetTempPath()) 'viofo-selftest.psd1')
    if ($sw.CamIP -ne '192.0.2.10' -or $sw.DestDir -ne 'C:\Footage' -or -not $sw.ByDate -or $sw.MaxGB -ne 500 -or
        $sw.MaxAge -ne 30 -or $sw.IncidentDir -ne 'C:\Incidents' -or -not $sw.Updates -or $sw.NotifyStale) { $failures += "settings window fields: $($sw | Out-String)" }
    $tmpCfg = Join-Path ([IO.Path]::GetTempPath()) ('viofo-selftest-' + [Guid]::NewGuid().ToString('N') + '.psd1')
    Save-Settings $sample $tmpCfg
    $back = Import-PowerShellDataFile -LiteralPath $tmpCfg
    Remove-Item -LiteralPath $tmpCfg -Force
    if ($back.CamIP -ne '192.0.2.10' -or $back.MaxFolderGB -ne 500 -or $back.CheckForUpdates -ne $true -or $back.NotifyStale -ne $false -or
        @($back.PruneExtensions).Count -ne 2 -or $back.MaxFileGB -ne 4.5 -or $back.CustomKey -ne "it's kept") { $failures += "settings file round trip: $($back | Out-String)" }

    # Save as incident: picking related clips and saving copies
    $tmpRoot = Join-Path ([IO.Path]::GetTempPath()) ('viofo-incident-test-' + [Guid]::NewGuid().ToString('N'))
    $clipDir = Join-Path $tmpRoot 'Driving'
    New-Item -ItemType Directory -Force -Path $clipDir | Out-Null
    foreach ($n in '2026_1228_101400_0001F.MP4', '2026_1228_101400_0001R.MP4', '2026_1228_101500_0002F.MP4', '2026_1228_101500_0002R.MP4',
                   '2026_1228_101600_0003F.MP4', '2026_1228_101600_0003R.MP4', '2026_1228_101700_0004F.MP4') {
        [IO.File]::WriteAllBytes((Join-Path $clipDir $n), [byte[]](1, 2, 3))
    }
    $chosen = Join-Path $clipDir '2026_1228_101500_0002F.MP4'
    $plain = @(Get-IncidentFiles @($chosen) $false $false | ForEach-Object { Split-Path -Leaf $_ })
    $both = @(Get-IncidentFiles @($chosen) $true $false | ForEach-Object { Split-Path -Leaf $_ })
    $wide = @(Get-IncidentFiles @($chosen) $true $true | ForEach-Object { Split-Path -Leaf $_ })
    if ($plain.Count -ne 1) { $failures += "incident plain: $($plain -join ',')" }
    if ($both.Count -ne 2 -or $both -notcontains '2026_1228_101500_0002R.MP4') { $failures += "incident other cameras: $($both -join ',')" }
    if ($wide.Count -ne 6 -or $wide -contains '2026_1228_101700_0004F.MP4') { $failures += "incident neighbours: $($wide -join ',')" }
    if ((Get-DefaultIncidentName @($chosen)) -ne '2026-12-28 1015 incident') { $failures += "incident name: $(Get-DefaultIncidentName @($chosen))" }
    if ((Get-SafeName 'Crash: A/B?') -ne 'Crash- A-B-') { $failures += "safe name: $(Get-SafeName 'Crash: A/B?')" }
    $saved = Save-Incident (Get-IncidentFiles @($chosen) $true $false) (Join-Path $tmpRoot 'Incidents') 'Test: one' 'Hit from behind' $null
    $savedFiles = @(Get-ChildItem -LiteralPath $saved | ForEach-Object { $_.Name })
    if ((Split-Path -Leaf $saved) -ne 'Test- one' -or $savedFiles.Count -ne 3 -or $savedFiles -notcontains 'incident-notes.txt') { $failures += "incident save: $saved / $($savedFiles -join ',')" }
    if (-not (Test-Path -LiteralPath $chosen)) { $failures += 'incident save moved the original' }
    $saved2 = Save-Incident @($chosen) (Join-Path $tmpRoot 'Incidents') 'Test: one' '' $null
    if ((Split-Path -Leaf $saved2) -ne 'Test- one (2)') { $failures += "incident unique name: $saved2" }
    $iw = Show-IncidentWindow @($chosen)
    if (@($iw.Files).Count -ne 6 -or @($iw.FilesPlain).Count -ne 1 -or $iw.Name -ne '2026-12-28 1015 incident') { $failures += "incident window: $(@($iw.Files).Count)/$(@($iw.FilesPlain).Count)/$($iw.Name)" }
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue

    # SD card import: the question asked, and the progress wording.
    $card = [pscustomobject]@{ Path = 'E:\'; Label = 'VIOFO'; Files = 300; New = 214; NewLocked = 2; NewBytes = 38762565632; OnPC = 21
                               DeletedOnPC = 3; TooOld = 60; TooBig = 0; FreeBytes = 236868689920; MaxFolderGB = 100; MaxAgeDays = 30 }
    $ip = Get-ImportPrompt $card
    if (-not $ip.Ask -or $ip.Text -notmatch 'E:\\ \(VIOFO\)' -or $ip.Text -notmatch 'New to copy: 214 clip\(s\) \(2 locked\), 36\.1 GB' -or
        $ip.Text -notmatch 'Already on this PC: 21' -or $ip.Text -notmatch '30-day limit \(skipped\): 60' -or $ip.Text -notmatch 'Nothing on the card is changed') { $failures += "import prompt: $($ip.Text)" }
    $card.New = 0
    $ip = Get-ImportPrompt $card
    if (-not $ip.Ask -or -not $ip.IncludeDeleted -or $ip.Text -notmatch '3 clip\(s\) on the card were copied to this PC before' -or $ip.Text -notmatch 'Copy the deleted clips again\?') { $failures += "import prompt (only deleted clips): $($ip.Text)" }
    $card.DeletedOnPC = 0
    $ip = Get-ImportPrompt $card
    if ($ip.Ask -or $ip.Text -notmatch 'already on this PC') { $failures += "import prompt (nothing new): $($ip.Text)" }
    $now2 = [datetime]'2026-12-28T20:00:30'
    $imp = '{"Started":"2026-12-28T20:00:00","Updated":"2026-12-28T20:00:25","Phase":"copying","Source":"card","Index":3,"Total":214,"CurrentFile":"2026_1228_101500_0001F.MP4","CurrentSize":178257920,"Downloaded":2,"CopiedBytes":356515840}' | ConvertFrom-Json
    $v = Get-ProgressView $imp (89128960) $null $now2 (60MB)
    $v.Text = $v.Text -replace $FigureSpace, ''
    if ($v.Text -notmatch '^Importing from the SD card: 3 of 214') { $failures += "import progress: $($v.Text)" }
    $impDone = '{"Started":"2026-12-28T20:00:00","Updated":"2026-12-28T20:00:25","Phase":"done","Source":"card","Downloaded":214,"DownloadedLocked":2,"Backlog":0,"CopiedBytes":38762565632,"AvgBytesPerSec":62914560}' | ConvertFrom-Json
    $v = Get-ProgressView $impDone 0 $null $now2
    if ($v.Text -notmatch 'imported 214 clip\(s\) \(2 locked\).* from the SD card\. You can remove the card\.') { $failures += "import done: $($v.Text)" }
    $impLost = '{"Started":"2026-12-28T20:00:00","Updated":"2026-12-28T20:00:25","Phase":"done","Source":"card","Downloaded":10,"Backlog":204,"CardLost":true,"CopiedBytes":1,"AvgBytesPerSec":0}' | ConvertFrom-Json
    $v = Get-ProgressView $impLost 0 $null $now2
    if ($v.Text -notmatch 'The card was removed; 204 clip\(s\) were not copied') { $failures += "import card removed: $($v.Text)" }

    $ck = Show-CheckWindow
    if ($ck -notmatch '1 thing\(s\) need attention') { $failures += 'check: summary missing' }
    if ($ck -notmatch 'Camera: No answer' -or $ck -notmatch 'Is Station Mode on\?') { $failures += 'check: camera line or hints missing' }
    if ($failures.Count -gt 0) {
        $failures | ForEach-Object { Write-Output "FAIL $_" }
        exit 1
    }
    Write-Output 'SELFTEST OK'
    exit 0
}

if ($script:SelfTest) { Invoke-SelfTest }

try {
    switch ($Action) {
        'Status'       { Show-StatusWindow }
        'Check'        { Show-CheckWindow }
        'ImportCard'   { Show-StatusWindow -StartImport }
        'OpenFootage'  { Invoke-OpenFootage }
        'OpenLog'      { Invoke-OpenLog }
        'OpenSettings' { Show-SettingsWindow }
        'Incident'     { Invoke-IncidentFromExplorer $File }
        'SyncNow'      {
            [void](Start-SyncNow)
            Show-Message 'Sync started. If the camera is reachable (engine running, Wi-Fi connected), new clips start copying now.'
        }
    }
} catch {
    # These windows run without a console, so show any unexpected error.
    Show-Message ("Something went wrong:`n`n{0}`n`nPlease report this on the project's GitHub page." -f $_.Exception.Message) 'Error'
}
