#Requires -Version 5.1
<#
.SYNOPSIS
    Installs (or updates) viofo-sync for the current Windows user.

.DESCRIPTION
    Easiest: double-click Install.cmd. No administrator rights needed.

    - Copies the program to %LOCALAPPDATA%\Programs\viofo-sync
    - Asks a few questions (with a folder picker) and writes
      %APPDATA%\viofo-sync\config.psd1. An existing config is kept unless
      you choose to replace it.
    - Offers to stop the PC sleeping while plugged in.
    - Creates the "VIOFO Sync" scheduled task (checks every minute while you
      are signed in), Start menu shortcuts, and a "Save as dashcam incident"
      entry in File Explorer's right-click menu for video and photo files.
    - Checks the setup and explains anything that needs attention.
#>
[CmdletBinding()]
param(
    [int]$IntervalMinutes = 1
)

$ErrorActionPreference = 'Stop'
$Version    = '1.6.0'
$TaskName   = 'VIOFO Sync'
$InstallDir = Join-Path $env:LOCALAPPDATA 'Programs\viofo-sync'
$ConfigDir  = Join-Path $env:APPDATA 'viofo-sync'
$ConfigFile = Join-Path $ConfigDir 'config.psd1'
$MenuDir    = Join-Path ([Environment]::GetFolderPath('Programs')) 'VIOFO Sync'

function Ask([string]$Prompt, [string]$Default) {
    $answer = Read-Host "$Prompt [$Default]"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
    return $answer.Trim()
}

function Ask-YesNo([string]$Prompt, [bool]$Default = $true) {
    $hint = 'Y/n'
    if (-not $Default) { $hint = 'y/N' }
    $answer = Read-Host "$Prompt ($hint)"
    if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
    return ($answer.Trim() -match '^[Yy]')
}

function Write-Step([string]$Text) {
    Write-Host ""
    Write-Host $Text -ForegroundColor Cyan
}

# Windows "Choose folder" dialog. Returns the folder, '' if cancelled, or
# $null if a dialog can't be shown here.
function Select-Folder([string]$Initial) {
    try {
        if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') { return $null }
        Add-Type -AssemblyName System.Windows.Forms
        # An invisible, always-on-top owner keeps the dialog in front of the console.
        $owner = New-Object System.Windows.Forms.Form
        $owner.TopMost = $true
        $owner.ShowInTaskbar = $false
        $owner.Opacity = 0
        $owner.StartPosition = 'CenterScreen'
        $owner.Show()
        $owner.Activate()
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = 'Choose a folder for your dashcam footage. Use "Make New Folder" to create an empty one, for example Dashcam.'
        $dlg.ShowNewFolderButton = $true
        $start = $Initial
        while ($start -and -not (Test-Path -LiteralPath $start)) { $start = Split-Path -Parent $start }
        if ($start) { $dlg.SelectedPath = $start }
        $result = $dlg.ShowDialog($owner)
        $owner.Dispose()
        if ($result -eq [System.Windows.Forms.DialogResult]::OK) { return $dlg.SelectedPath }
        return ''
    } catch {
        return $null
    }
}

function Get-AcPowerTimeout([string]$Setting) {
    # Seconds before the PC sleeps/hibernates when plugged in (0 = never).
    $lines = powercfg.exe /q SCHEME_CURRENT SUB_SLEEP $Setting 2>$null
    $hex = @($lines | ForEach-Object { [regex]::Matches($_, '0x[0-9a-fA-F]{8}') | ForEach-Object { $_.Value } })
    if ($hex.Count -lt 2) { return $null }
    return [Convert]::ToInt64($hex[$hex.Count - 2], 16)
}

function New-Shortcut([string]$Path, [string]$Target, [string]$Arguments, [string]$Description, [string]$Icon) {
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut($Path)
    $lnk.TargetPath = $Target
    $lnk.Arguments = $Arguments
    $lnk.WorkingDirectory = $InstallDir
    $lnk.Description = $Description
    if ($Icon -and (Test-Path -LiteralPath $Icon)) { $lnk.IconLocation = "$Icon,0" }
    $lnk.Save()
}

Write-Host ""
Write-Host "=== VIOFO Sync v$Version - install ===" -ForegroundColor Cyan
Write-Host "Copies new dashcam footage to this PC automatically when the car is home."
Write-Host "Press Enter to accept the suggestion in [brackets]."

# 1. Copy files -------------------------------------------------------------
Write-Step "Step 1 of 7: Installing the program"
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
foreach ($f in 'viofo-sync.ps1', 'viofo-sync-ui.ps1', 'run-hidden.vbs', 'uninstall.ps1', 'Uninstall.cmd',
               'config.example.psd1', 'LICENSE', 'README.md', 'CHANGELOG.md', 'assets\logo.ico') {
    $src = Join-Path $PSScriptRoot $f
    if (Test-Path -LiteralPath $src) {
        Copy-Item -LiteralPath $src -Destination $InstallDir -Force
    }
}
# Files downloaded from the internet are marked as such; clear that so they run.
Get-ChildItem -LiteralPath $InstallDir -File | Unblock-File
Write-Host "Installed to $InstallDir"

# 2. Settings ---------------------------------------------------------------
Write-Step "Step 2 of 7: Settings"
$writeConfig = $true
if (Test-Path -LiteralPath $ConfigFile) {
    if (Ask-YesNo "You already have settings. Keep them?" $true) {
        $writeConfig = $false
        Write-Host "Keeping your settings. New options (date folders, incidents folder, update check) are in Start > VIOFO Sync > Settings."
    }
}

if ($writeConfig) {
    Write-Host ""
    Write-Host "Camera address: with the camera's Wi-Fi Station Mode on, look the camera up in your"
    Write-Host "router's list of connected devices. Reserve that address in the router so it never changes."
    $suggestIP = '192.168.1.50'
    Write-Host ""
    if (Ask-YesNo "Search this PC's network for the camera now? (The camera needs power - engine running - and Station Mode on.)" $true) {
        Write-Host "Searching (about 10 seconds)..."
        $findOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $InstallDir 'viofo-sync.ps1') -FindCamera 2>$null | Out-String
        $found = @()
        try { $found = @(($findOut.Substring($findOut.IndexOf('{')) | ConvertFrom-Json).Found) } catch { }
        if ($found.Count -gt 0) {
            $suggestIP = $found[0].IP
            Write-Host ("Found a VIOFO camera at {0}." -f (($found | ForEach-Object { $_.IP }) -join ', ')) -ForegroundColor Green
        } else {
            Write-Host "No camera found on this PC's network. That's expected if the camera is on a separate network" -ForegroundColor Yellow
            Write-Host "(such as an IoT network) - type its address from your router's list of devices." -ForegroundColor Yellow
        }
    }
    do {
        $camIP = Ask 'Camera address (IP)' $suggestIP
        if ($camIP -notmatch '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$') { Write-Host "  That doesn't look like an address. It should be four numbers, like 192.168.1.50." -ForegroundColor Yellow }
    } until ($camIP -match '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$')

    Write-Host ""
    $defaultDest = Join-Path ([Environment]::GetFolderPath('MyVideos')) 'Dashcam'
    if (Test-Path 'D:\') { $defaultDest = 'D:\Dashcam' }
    Write-Host "Footage folder: a window will open so you can choose (or create) a folder."
    $dest = $null
    do {
        $picked = Select-Folder $defaultDest
        if ($picked) {
            $dest = $picked
        } else {
            if ($null -eq $picked) { Write-Host "  (The folder window isn't available here, so type the path instead.)" }
            else { Write-Host "  No folder chosen. Type a path instead, or press Enter for the suggestion." }
            $dest = Ask 'Footage folder' $defaultDest
        }
        $ok = [IO.Path]::IsPathRooted($dest) -and ([IO.Path]::GetPathRoot($dest).TrimEnd('\') -ne $dest.TrimEnd('\'))
        if (-not $ok) { Write-Host "  Please choose a folder, not a whole drive (for example D:\Dashcam)." -ForegroundColor Yellow; continue }
        if ($dest -match 'OneDrive|Dropbox|Google Drive|iCloud') {
            Write-Host "  This looks like a cloud-synced folder. Old clips deleted here would also be deleted" -ForegroundColor Yellow
            Write-Host "  from the cloud, and uploading footage uses a lot of internet bandwidth." -ForegroundColor Yellow
            $ok = -not (Ask-YesNo '  Choose a different folder?' $true)
        }
        if ($ok -and (Test-Path -LiteralPath $dest) -and (Get-ChildItem -LiteralPath $dest -Force | Select-Object -First 1)) {
            Write-Host "  This folder already has files in it. An empty folder just for dashcam footage is best." -ForegroundColor Yellow
            Write-Host "  (Only clips with VIOFO-style names are ever deleted, so your other files are safe.)" -ForegroundColor Yellow
            $ok = -not (Ask-YesNo '  Choose a different folder?' $false)
        }
    } until ($ok)
    Write-Host "Footage folder: $dest"

    Write-Host ""
    Write-Host "How much footage to keep. Locked (emergency) clips are always kept."
    do {
        $maxGB = Ask 'Maximum size of the footage folder, in GB (0 = no limit)' '500'
    } until ($maxGB -match '^\d+$')
    do {
        $maxAge = Ask 'Delete clips older than this many days (0 = keep until the size limit)' '0'
    } until ($maxAge -match '^\d+$')
    do {
        $minFree = Ask 'Always leave this much free space on that drive, in GB (0 = off)' '20'
    } until ($minFree -match '^\d+$')
    $targetFree = [int]$minFree + [Math]::Max(5, [int]([int]$minFree * 0.2))
    if ([int]$minFree -eq 0) { $targetFree = 0 }

    Write-Host ""
    Write-Host "Clips are filed by date: <footage folder>\2026-12-28\Driving, Parking, Locked, Photos."
    $incidentDir = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Dashcam incidents'
    Write-Host "Incidents you save from File Explorer's right-click menu go to: $incidentDir"
    Write-Host "(You can change both in Start > VIOFO Sync > Settings.)"

    Write-Host ""
    Write-Host "VIOFO Sync can check this project's GitHub page once a week and tell you when a new"
    Write-Host "version is out. It never downloads or installs anything itself."
    $updates = Ask-YesNo "Check for new versions once a week?" $false

    New-Item -ItemType Directory -Force -Path $ConfigDir | Out-Null
    $content = @"
# viofo-sync settings. See config.example.psd1 in
# $InstallDir for what each setting does.
@{
    CamIP              = '$camIP'
    DestDir            = '$($dest -replace "'", "''")'
    FolderLayout       = 'ByDate'
    IncidentDir        = '$($incidentDir -replace "'", "''")'
    CheckForUpdates    = `$$updates
    MaxFolderGB        = $maxGB
    MaxAgeDays         = $maxAge
    MinFreeGB          = $minFree
    TargetFreeGB       = $targetFree
    StaleDays          = 5
    NotifyCopied       = `$true
    NotifyIncomplete   = `$true
    NotifyStale        = `$true
    PruneExtensions    = @('.MP4', '.TS')
    DownloadExtensions = @('.MP4', '.TS', '.JPG')
    MaxFileGB          = 4
    ReserveGB          = 5
    VerifyNewest       = 3
}
"@
    Set-Content -LiteralPath $ConfigFile -Value $content -Encoding UTF8
    Write-Host "Saved settings to $ConfigFile"
}

# 3. Sleep ------------------------------------------------------------------
Write-Step "Step 3 of 7: Keeping the PC awake"
$sleepSecs = Get-AcPowerTimeout 'STANDBYIDLE'
$hibSecs = Get-AcPowerTimeout 'HIBERNATEIDLE'
$first = @($sleepSecs, $hibSecs) | Where-Object { $_ -gt 0 } | Sort-Object | Select-Object -First 1
if ($null -eq $sleepSecs) {
    Write-Host "Couldn't read the power settings. Make sure the PC doesn't sleep while plugged in."
} elseif (-not $first) {
    Write-Host "Good: this PC doesn't sleep while plugged in."
} else {
    Write-Host ("When plugged in, this PC goes to sleep after {0} minutes. A sleeping PC can't notice" -f [int]($first / 60))
    Write-Host "the car arriving. The screen can still turn off and lock as usual."
    if (Ask-YesNo "Stop the PC sleeping while plugged in?" $true) {
        powercfg.exe /change standby-timeout-ac 0 2>$null | Out-Null
        $okSleep = ($LASTEXITCODE -eq 0)
        powercfg.exe /change hibernate-timeout-ac 0 2>$null | Out-Null
        if ($okSleep -and $LASTEXITCODE -eq 0) {
            Write-Host "Done: the PC no longer sleeps while plugged in (battery settings unchanged)."
        } else {
            Write-Host "Windows didn't allow that change. Set it yourself: Settings > System > Power > sleep: Never when plugged in." -ForegroundColor Yellow
        }
    } else {
        Write-Host "Left as it is. Syncs only happen while the PC is awake."
    }
}

# 4. Scheduled task ---------------------------------------------------------
Write-Step "Step 4 of 7: Automatic sync"
$syncScript = Join-Path $InstallDir 'viofo-sync.ps1'
$uiScript   = Join-Path $InstallDir 'viofo-sync-ui.ps1'
$vbs        = Join-Path $InstallDir 'run-hidden.vbs'
$icon       = Join-Path $InstallDir 'logo.ico'
$wscript    = Join-Path $env:SystemRoot 'System32\wscript.exe'
$vbsEngine  = Join-Path $env:SystemRoot 'System32\vbscript.dll'

# Windows is phasing out VBScript. wscript.exe can remain after the VBScript
# engine is removed, so check for the engine itself.
$useVbs = (Test-Path -LiteralPath $wscript) -and (Test-Path -LiteralPath $vbsEngine)
if ($useVbs) {
    # Runs with no window at all.
    $action = New-ScheduledTaskAction -Execute $wscript -Argument "`"$vbs`"" -WorkingDirectory $InstallDir
} else {
    # VBScript removed from this PC: fall back to a hidden PowerShell window
    # (may flash briefly).
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$syncScript`"" `
        -WorkingDirectory $InstallDir
}

$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) `
    -RepetitionInterval (New-TimeSpan -Minutes $IntervalMinutes)
$settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -StartWhenAvailable `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit (New-TimeSpan -Hours 6)
$principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) `
    -LogonType Interactive -RunLevel Limited

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings `
    -Principal $principal -Description 'Copies new VIOFO dashcam footage to this PC and deletes old clips past your limits.' `
    -Force | Out-Null
if ($IntervalMinutes -eq 1) { $every = 'every minute' } else { $every = "every $IntervalMinutes minutes" }
Write-Host "Automatic sync is on: the PC looks for the camera $every while you're signed in (also when locked)."

# 5. Shortcuts ----------------------------------------------------------------
Write-Step "Step 5 of 7: Start menu shortcuts"
if (Test-Path -LiteralPath $MenuDir) { Get-ChildItem -LiteralPath $MenuDir -Filter '*.lnk' | Remove-Item -Force }
New-Item -ItemType Directory -Force -Path $MenuDir | Out-Null

function Get-Launch([string]$Action) {
    if ($useVbs) { return @($wscript, ("`"{0}`" -Action {1}" -f $vbs, $Action)) }
    return @('powershell.exe', ("-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"{0}`" -Action {1}" -f $uiScript, $Action))
}
$items = @(
    @('VIOFO Sync',           'Status',       'See whether the camera is connected, what was copied and what is waiting'),
    @('Open dashcam footage', 'OpenFootage',  'Open the folder with your copied dashcam clips'),
    @('Sync now',             'SyncNow',      'Look for the camera and copy new clips right away'),
    @('Check setup',          'Check',        'Check the camera connection, footage folder, automatic sync and sleep settings, with tips'),
    @('Test copy speed',      'SpeedTest',    'Measure how fast clips copy from the camera (the camera must be on Wi-Fi)'),
    @('Settings',             'OpenSettings', 'Change the camera address, footage folder and limits'),
    @('View sync log',        'OpenLog',      'See exactly what each sync did')
)
foreach ($it in $items) {
    $launch = Get-Launch $it[1]
    New-Shortcut (Join-Path $MenuDir "$($it[0]).lnk") $launch[0] $launch[1] $it[2] $icon
}
New-Shortcut (Join-Path $MenuDir 'Uninstall VIOFO Sync.lnk') (Join-Path $env:SystemRoot 'System32\cmd.exe') `
    ("/c `"`"{0}`"`"" -f (Join-Path $InstallDir 'Uninstall.cmd')) 'Remove VIOFO Sync (your footage is kept)' $icon
Write-Host "Added to the Start menu: VIOFO Sync, Open dashcam footage, Sync now, Check setup, Test copy speed, Settings, View sync log."

$desktopLink = Join-Path ([Environment]::GetFolderPath('Desktop')) 'VIOFO Sync.lnk'
if (Ask-YesNo "Also put a VIOFO Sync shortcut on the desktop?" $true) {
    $launch = Get-Launch 'Status'
    New-Shortcut $desktopLink $launch[0] $launch[1] 'VIOFO Sync status' $icon
    Write-Host "Added a desktop shortcut."
} elseif (Test-Path -LiteralPath $desktopLink) {
    Remove-Item -LiteralPath $desktopLink -Force
}

# 6. Right-click "Save as dashcam incident" -------------------------------------
Write-Step "Step 6 of 7: File Explorer right-click menu"
if ($useVbs) { $incidentCmd = "`"$wscript`" `"$vbs`" -Action Incident -File `"%1`"" }
else { $incidentCmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$uiScript`" -Action Incident -File `"%1`"" }
foreach ($ext in '.mp4', '.ts', '.jpg') {
    # Per-user registry entries (no admin needed); Uninstall removes them.
    $key = "HKCU:\Software\Classes\SystemFileAssociations\$ext\shell\VIOFOSyncIncident"
    New-Item -Path $key -Force | Out-Null
    Set-Item -LiteralPath $key -Value 'Save as dashcam incident'
    Set-ItemProperty -LiteralPath $key -Name 'Icon' -Value $icon
    Set-ItemProperty -LiteralPath $key -Name 'MultiSelectModel' -Value 'Player'
    New-Item -Path "$key\command" -Force | Out-Null
    Set-Item -LiteralPath "$key\command" -Value $incidentCmd
}
Write-Host "Added 'Save as dashcam incident' when you right-click a video or photo."
Write-Host "(On Windows 11 it's under 'Show more options'.)"

# 7. Check --------------------------------------------------------------------
Write-Step "Step 7 of 7: Checking everything"
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $syncScript -Check
$checkCode = $LASTEXITCODE

Write-Host "All set." -ForegroundColor Green
if ($checkCode -ne 0) {
    Write-Host "Anything marked [FAIL] above needs fixing before clips can copy. If it's only the camera," -ForegroundColor Yellow
    Write-Host "that's expected when the car is away or the engine is off. Use 'Check setup' to check again." -ForegroundColor Yellow
}
Write-Host "Everything is in the Start menu under 'VIOFO Sync'."
if (Ask-YesNo "Open the VIOFO Sync window now?" $true) {
    $launch = Get-Launch 'Status'
    Start-Process -FilePath $launch[0] -ArgumentList $launch[1]
}
