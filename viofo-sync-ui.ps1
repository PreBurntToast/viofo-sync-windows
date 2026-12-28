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
      -Action OpenSettings  Open the settings file in Notepad
      -Action SyncNow       Start a sync now
      -Action SelfTest      Build both windows with sample data without showing
                            them (used by the automated tests on Windows)

    Everything that reads the camera or the footage folder is done by
    viofo-sync.ps1 (-StatusJson / -CheckJson), so the logic lives in one place.
#>
[CmdletBinding()]
param(
    [ValidateSet('Status', 'Check', 'OpenFootage', 'OpenLog', 'OpenSettings', 'SyncNow', 'SelfTest')]
    [string]$Action = 'Status'
)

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
$PsExe      = Join-Path $PSHOME 'powershell.exe'
if (-not (Test-Path -LiteralPath $PsExe)) { $PsExe = (Get-Process -Id $PID).Path }

$FontMain  = New-Object System.Drawing.Font('Segoe UI', 10)
$FontBold  = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$FontTitle = New-Object System.Drawing.Font('Segoe UI Semibold', 13)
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

function New-Button([string]$Text, [scriptblock]$OnClick) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.AutoSize = $true
    $b.Font = $FontMain
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 8)
    $b.Padding = New-Object System.Windows.Forms.Padding(6, 2, 6, 2)
    $b.Add_Click($OnClick)
    return $b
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

function Invoke-OpenSettings {
    if (-not (Test-Path -LiteralPath $ConfigFile)) { Show-Message 'VIOFO Sync is not set up yet. Run Install first.' 'Warning'; return }
    Start-Process notepad.exe -ArgumentList ('"{0}"' -f $ConfigFile)
}

# ---------------------------------------------------------------------------
# Check setup window
# ---------------------------------------------------------------------------

function Show-CheckWindow($Owner = $null) {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'VIOFO Sync - Check setup'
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
        $form.Dispose()
        return $out
    }
    $form.Add_Shown({ & $runCheck })
    if ($Owner) { [void]$form.ShowDialog($Owner) } else { [void]$form.ShowDialog() }
}

# ---------------------------------------------------------------------------
# Live progress
# ---------------------------------------------------------------------------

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
    $view = [pscustomobject]@{ Visible = $false; Text = ''; Color = $Gray; Percent = 0; Active = $false; Phase = $null }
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
            'checking'  { $view.Percent = -1; $view.Text = 'Looking for the camera...' }
            'listing'   { $view.Percent = -1; $view.Text = 'Camera found - reading its list of clips...' }
            'copying'   {
                $total = [Math]::Max(1, [int]$P.Total)
                $view.Percent = [int][Math]::Floor(100 * ([Math]::Max(0, [int]$P.Index - 1)) / $total)
                $speed = Format-Rate $Rate
                if ($speed) { $speed = ", $speed" } else { $speed = '' }
                $view.Text = ('Copying {0} of {1}: {2} ({3:N0} MB so far{4})' -f $P.Index, $P.Total, $P.CurrentFile, ($PartialBytes / 1MB), $speed)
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
            if ($P.Downloaded -eq 0 -and $P.Backlog -eq 0) {
                $view.Text = ('Finished {0}: nothing new to copy - everything is already on this PC.' -f (Format-When $P.Updated))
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
                $view.Text += ('{0} {1} clip(s) are still waiting and copy on the next trips.' -f $why, $P.Backlog)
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

function Show-StatusWindow {
    if (-not $script:SelfTest -and -not (Get-Config)) {
        Show-Message 'VIOFO Sync is not set up yet. Run Install first.' 'Warning'
        return
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'VIOFO Sync'
    $form.Size = New-Object System.Drawing.Size(560, 520)
    $form.MinimumSize = New-Object System.Drawing.Size(520, 460)
    $form.StartPosition = 'CenterScreen'
    $form.Font = $FontMain
    Set-FormIcon $form

    $title = New-Object System.Windows.Forms.Label
    $title.Text = 'VIOFO Sync'
    $title.Font = $FontTitle
    $title.AutoSize = $true
    $title.Dock = 'Top'
    $title.Padding = New-Object System.Windows.Forms.Padding(16, 14, 0, 4)

    $banner = New-Object System.Windows.Forms.Label
    $banner.AutoSize = $false
    $banner.Height = 44
    $banner.Dock = 'Top'
    $banner.Padding = New-Object System.Windows.Forms.Padding(16, 4, 16, 0)
    $banner.Font = $FontBold
    $banner.Text = ''

    $progPanel = New-Object System.Windows.Forms.Panel
    $progPanel.Dock = 'Top'
    $progPanel.Height = 62
    $progPanel.Padding = New-Object System.Windows.Forms.Padding(16, 0, 16, 6)
    $progPanel.Visible = $false
    $progBar = New-Object System.Windows.Forms.ProgressBar
    $progBar.Dock = 'Top'
    $progBar.Height = 16
    $progBar.Minimum = 0
    $progBar.Maximum = 100
    $progLabel = New-Object System.Windows.Forms.Label
    $progLabel.Dock = 'Top'
    $progLabel.Height = 40
    $progLabel.AutoSize = $false
    $progPanel.Controls.Add($progBar)
    $progPanel.Controls.Add($progLabel)

    $ui = @{ Click = $null; WasActive = $false; RateFile = $null; Samples = $null }

    $grid = New-Object System.Windows.Forms.TableLayoutPanel
    $grid.Dock = 'Fill'
    $grid.ColumnCount = 2
    $grid.Padding = New-Object System.Windows.Forms.Padding(16, 4, 16, 4)
    [void]$grid.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('AutoSize')))
    [void]$grid.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))

    $rows = [ordered]@{}
    foreach ($name in 'Camera', 'Automatic sync', 'Last sync', 'Waiting on camera', 'Copied today', 'Footage', 'Keeping', 'Free space', 'Newest clip') {
        $k = New-Object System.Windows.Forms.Label
        $k.Text = $name
        $k.Font = $FontBold
        $k.AutoSize = $true
        $k.Margin = New-Object System.Windows.Forms.Padding(0, 4, 16, 4)
        $v = New-Object System.Windows.Forms.Label
        $v.Text = '...'
        $v.AutoSize = $true
        $v.MaximumSize = New-Object System.Drawing.Size(360, 0)
        $v.Margin = New-Object System.Windows.Forms.Padding(0, 4, 0, 4)
        $grid.RowCount++
        [void]$grid.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
        $grid.Controls.Add($k, 0, $grid.RowCount - 1)
        $grid.Controls.Add($v, 1, $grid.RowCount - 1)
        $rows[$name] = $v
    }

    $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
    $buttons.Dock = 'Bottom'
    $buttons.AutoSize = $true
    $buttons.Padding = New-Object System.Windows.Forms.Padding(16, 8, 16, 8)

    $form.Controls.Add($grid)
    $form.Controls.Add($buttons)
    $form.Controls.Add($progPanel)
    $form.Controls.Add($banner)
    $form.Controls.Add($title)

    $setBanner = {
        param($text, $color)
        $banner.Text = $text
        $banner.ForeColor = $color
    }

    $applyTask = {
        param($taskState)
        $row = $rows['Automatic sync']
        switch ($taskState) {
            'Missing'  { $row.Text = 'Not set up - run Install again'; $row.ForeColor = $Red }
            'Disabled' { $row.Text = 'Off (turned off in Task Scheduler) - run Install again to turn it on'; $row.ForeColor = $Orange }
            'Running'  { $row.Text = 'On - running now'; $row.ForeColor = $Green }
            default    { $row.Text = 'On - checks for the camera every minute'; $row.ForeColor = $Green }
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
        $v = Get-ProgressView $p $bytes $ui.Click (Get-Date) $rate
        $progPanel.Visible = $v.Visible
        $progLabel.Text = $v.Text
        $progLabel.ForeColor = $v.Color
        if ($v.Percent -lt 0) {
            $progBar.Style = 'Marquee'
        } else {
            $progBar.Style = 'Continuous'
            $progBar.Value = [Math]::Min(100, [Math]::Max(0, $v.Percent))
        }
        $progBar.Visible = $v.Active -or $v.Percent -lt 0 -or $v.Phase -eq 'done'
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
        $title.Text = "VIOFO Sync $($st.Version)"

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
            $rows['Free space'].ForeColor = [System.Drawing.SystemColors]::ControlText
        } else {
            $rows['Free space'].Text = 'Footage drive not available'
            $rows['Free space'].ForeColor = $Red
        }
        if ($st.NewestClip) { $rows['Newest clip'].Text = ('{0} ({1})' -f $st.NewestClip, (Format-When $st.NewestClipTime)) }
        else { $rows['Newest clip'].Text = 'None yet' }

        if ($null -eq $st.CameraOnline) {
            $rows['Camera'].Text = 'Checking...'
            $rows['Camera'].ForeColor = $Gray
        } elseif ($st.CameraOnline) {
            $rows['Camera'].Text = ('Online at {0}' -f $st.CamIP)
            $rows['Camera'].ForeColor = $Green
        } else {
            $rows['Camera'].Text = ('Not reachable at {0} (normal while the car is away or parked)' -f $st.CamIP)
            $rows['Camera'].ForeColor = $Gray
        }

        # Most important message first.
        if (-not $st.StorageAvailable) { & $setBanner 'The footage drive is not available. Connect it, or choose another folder in Settings.' $Red }
        elseif ($taskState -eq 'Missing') { & $setBanner 'Automatic sync is not set up. Run Install again.' $Red }
        elseif ($taskState -eq 'Disabled') { & $setBanner 'Automatic sync is turned off. Run Install again to turn it back on.' $Orange }
        elseif ($lr -and $lr.StoppedLowSpace) { & $setBanner 'The last sync stopped because the drive is almost full.' $Red }
        elseif ($lr -and $lr.CameraLost -and $lr.Backlog -gt 0) { & $setBanner 'Last time the camera went offline before everything was copied. That is normal; the rest copies on later trips.' $Gray }
        elseif ($st.CameraOnline) { & $setBanner 'The camera is here. New clips copy automatically.' $Green }
        else { & $setBanner '' $Gray }
    }

    $refresh = {
        $refreshButton.Enabled = $false
        # Quick pass without the camera, then the camera check.
        Start-Engine @('-StatusJson', '-SkipCamera') {
            param($text)
            & $fill (ConvertFrom-EngineJson $text)
            Start-Engine @('-StatusJson') {
                param($text2)
                & $fill (ConvertFrom-EngineJson $text2)
                $refreshButton.Enabled = $true
            }
        }
    }

    $openButton    = New-Button 'Open footage' { Invoke-OpenFootage }
    $syncButton    = New-Button 'Sync now' {
        $ui.Click = Get-Date
        [void](Start-SyncNow)
        & $showProgress
    }
    $checkButton   = New-Button 'Check setup' { Show-CheckWindow $form }
    $logButton      = New-Button 'View log' { Invoke-OpenLog }
    $settingsButton = New-Button 'Settings' { Invoke-OpenSettings }
    $refreshButton  = New-Button 'Refresh' { & $refresh }
    foreach ($b in $openButton, $syncButton, $checkButton, $logButton, $settingsButton, $refreshButton) {
        $buttons.Controls.Add($b)
    }

    if ($script:SelfTest) {
        & $fill ($script:SampleStatus | ConvertFrom-Json)
        $out = @{}
        foreach ($k in $rows.Keys) { $out[$k] = $rows[$k].Text }
        $out['Banner'] = $banner.Text
        $out['Title'] = $title.Text
        $form.Dispose()
        return $out
    }
    $poll = New-Object System.Windows.Forms.Timer
    $poll.Interval = 1000
    $poll.Add_Tick({ & $showProgress })
    $form.Add_Shown({ & $refresh; & $showProgress; $poll.Start() })
    $form.Add_FormClosed({ $poll.Stop(); $poll.Dispose() })
    [void]$form.ShowDialog()
}

$script:SampleStatus = @'
{ "Version": "9.9.9", "CamIP": "192.0.2.10", "CamPort": 80, "CameraOnline": false, "DestDir": "C:\\Footage",
  "StorageAvailable": true, "FreeBytes": 107374182400, "ClipCount": 42, "LockedCount": 3, "FootageBytes": 21474836480,
  "OtherVideos": 0, "NewestClip": "2026_1228_101500_0001F.MP4", "NewestClipTime": "2026-12-28T10:15:00",
  "MaxFolderGB": 500, "MaxAgeDays": 30, "MinFreeGB": 20,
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
    $st = Show-StatusWindow
    if ($st['Title'] -ne 'VIOFO Sync 9.9.9') { $failures += "title: $($st['Title'])" }
    if ($st['Last sync'] -notmatch 'copied 6 clip\(s\) \(1 locked\) at 9\.4 MB/s average') { $failures += "last sync: $($st['Last sync'])" }
    if ($st['Waiting on camera'] -notmatch '^14 clip') { $failures += "waiting: $($st['Waiting on camera'])" }
    if ($st['Footage'] -notmatch '42 clips, 20\.0 GB of 500 GB limit \(3 locked\)') { $failures += "footage: $($st['Footage'])" }
    if ($st['Keeping'] -notmatch '30 days or 500 GB') { $failures += "keeping: $($st['Keeping'])" }
    if ($st['Camera'] -notmatch 'Not reachable at 192\.0\.2\.10') { $failures += "camera: $($st['Camera'])" }
    if ($st['Copied today'] -ne '0 clip(s)') { $failures += "today: $($st['Copied today'])" }
    if (-not $st['Banner']) { $failures += 'banner empty' }
    $now = [datetime]'2026-12-28T10:30:00'
    $copying = '{"Started":"2026-12-28T10:29:00","Updated":"2026-12-28T10:29:50","Phase":"copying","Index":3,"Total":12,"CurrentFile":"2026_1228_101500_0001F.MP4"}' | ConvertFrom-Json
    $v = Get-ProgressView $copying (87MB) $null $now (9.4MB)
    if (-not $v.Active -or $v.Text -notmatch '^Copying 3 of 12: 2026_1228_101500_0001F\.MP4 \(87 MB so far, 9\.4 MB/s\)' -or $v.Percent -ne 16) { $failures += "progress copying: $($v.Text) / $($v.Percent)" }
    $v = Get-ProgressView $copying (87MB) $null $now
    if ($v.Text -notmatch '\(87 MB so far\)$') { $failures += "progress copying without a speed yet: $($v.Text)" }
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
        'OpenFootage'  { Invoke-OpenFootage }
        'OpenLog'      { Invoke-OpenLog }
        'OpenSettings' { Invoke-OpenSettings }
        'SyncNow'      {
            [void](Start-SyncNow)
            Show-Message 'Sync started. If the camera is reachable (engine running, Wi-Fi connected), new clips start copying now.'
        }
    }
} catch {
    # These windows run without a console, so show any unexpected error.
    Show-Message ("Something went wrong:`n`n{0}`n`nPlease report this on the project's GitHub page." -f $_.Exception.Message) 'Error'
}
