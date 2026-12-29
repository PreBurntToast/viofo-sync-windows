#Requires -Version 5.1
<#
.SYNOPSIS
    VIOFO dashcam sync for Windows.

.DESCRIPTION
    Downloads new footage from a VIOFO dashcam (A229 Plus, A229 Pro, A329, ...)
    when the camera is on your home Wi-Fi in Station Mode, then deletes the
    oldest unlocked clips on the PC so the footage folder never grows past
    your limit. Locked/emergency clips (the RO folder) are never deleted.

    Windows port of viofo-sync by Johan Thoren, who designed the original
    approach (poll the camera's HTTP listing, download with .partial files,
    prune oldest non-RO clips, stale-footage alerts, --status). MIT License.
    Original: https://github.com/johanthoren/viofo-sync

.PARAMETER Status
    Show camera, storage and last-sync status instead of syncing.

.PARAMETER StatusJson
    Print status as JSON (used by the status window). Add -SkipCamera to
    leave out the camera check.

.PARAMETER Check
    Run a connection and setup check and print a plain-English checklist.
    -CheckJson prints the same as JSON (used by the Check setup window).

.PARAMETER ImportCard
    Copy clips from the camera's SD card in a card reader into the footage
    folder, in the same folder layout as Wi-Fi syncing. Copies every clip and
    photo (not just locked ones) newer than MaxAgeDays, skipping what is
    already on the PC. Never changes or deletes anything on the card.
    -CardPath picks the card (default: find it). -ImportScan only reports what
    would be copied, as JSON. Clips copied before and since deleted on the PC
    are skipped unless -ImportDeleted is given.

.PARAMETER FindCamera
    Search this PC's local networks (and the configured camera's network) for
    a VIOFO camera and print what was found as JSON. Works before setup.

.PARAMETER Reorganize
    Move clips stored in the camera's folder layout (Movie, Movie\RO, ...)
    into date folders (2026-12-28\Driving, ...\Locked, ...). Only when
    FolderLayout is 'ByDate'. Prints a JSON summary.

.PARAMETER ConfigPath
    Use this config file instead of the default
    (%APPDATA%\viofo-sync\config.psd1, then config.psd1 next to this script).

.EXAMPLE
    .\viofo-sync.ps1            # run one sync
    .\viofo-sync.ps1 -Status    # show status
#>
[CmdletBinding()]
param(
    [switch]$Status,
    [switch]$StatusJson,
    [switch]$SkipCamera,
    [switch]$Check,
    [switch]$CheckJson,
    [switch]$FindCamera,
    [switch]$Reorganize,
    [switch]$ImportCard,        # copy clips from a VIOFO SD card in a card reader
    [switch]$ImportScan,        # with -ImportCard: only report what would be copied (JSON)
    [string]$CardPath,          # with -ImportCard: the card's drive or folder (default: find it)
    [switch]$ImportDeleted,     # with -ImportCard: also copy clips that were deleted on the PC before
    [string[]]$ScanPrefix,      # -FindCamera: extra /24 networks to scan, e.g. 192.168.10
    [int]$ScanPort = 0,         # -FindCamera: port to try (default: CamPort or 80)
    [string]$ConfigPath
)

$ViofoSyncVersion = '1.7.0'

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

if ($env:APPDATA) { $AppDataDir = Join-Path $env:APPDATA 'viofo-sync' }
else              { $AppDataDir = Join-Path $HOME '.config/viofo-sync' }        # non-Windows testing
if ($env:LOCALAPPDATA) { $StateDir = Join-Path $env:LOCALAPPDATA 'viofo-sync' }
else                   { $StateDir = Join-Path $HOME '.local/state/viofo-sync' }

if (-not $ConfigPath) {
    $ConfigPath = Join-Path $AppDataDir 'config.psd1'
    if (-not (Test-Path -LiteralPath $ConfigPath)) {
        $ConfigPath = Join-Path $PSScriptRoot 'config.psd1'
    }
}
# ---------------------------------------------------------------------------
# Camera finder (works without settings, so the installer can use it)
# ---------------------------------------------------------------------------

function Test-ViofoListing([string]$Ip, [int]$Port) {
    try {
        $req = [System.Net.WebRequest]::Create("http://${Ip}:$Port/DCIM/")
        $req.Proxy = $null
        $req.Timeout = 4000
        $req.ReadWriteTimeout = 4000
        $resp = $req.GetResponse()
        try {
            $reader = New-Object System.IO.StreamReader($resp.GetResponseStream())
            $body = $reader.ReadToEnd()
        } finally { $resp.Close() }
        return ($body -match '(?i)<td' -and $body -match '(?i)Movie|Photo')
    } catch { return $false }
}

function Find-ViofoCamera([string[]]$Prefixes, [int]$Port) {
    # Try a TCP connection to every address of each /24 network at once, then
    # ask the ones that answer for a VIOFO-style /DCIM listing.
    $found = New-Object System.Collections.Generic.List[object]
    foreach ($prefix in ($Prefixes | Select-Object -Unique)) {
        $attempts = @()
        foreach ($i in 1..254) {
            $ip = "$prefix.$i"
            $client = New-Object System.Net.Sockets.TcpClient
            $attempts += [pscustomobject]@{ Ip = $ip; Client = $client; Task = $client.ConnectAsync($ip, $Port) }
        }
        $deadline = (Get-Date).AddMilliseconds(1500)
        while ((Get-Date) -lt $deadline -and @($attempts | Where-Object { -not $_.Task.IsCompleted }).Count -gt 0) {
            Start-Sleep -Milliseconds 50
        }
        $open = @($attempts | Where-Object { $_.Task.IsCompleted -and -not $_.Task.IsFaulted -and -not $_.Task.IsCanceled -and $_.Client.Connected })
        foreach ($a in $attempts) { try { $a.Client.Close() } catch { } }
        foreach ($a in $open) {
            if (Test-ViofoListing $a.Ip $Port) { $found.Add([pscustomobject]@{ IP = $a.Ip; Port = $Port }) }
        }
    }
    return $found.ToArray()
}

if ($FindCamera) {
    $prefixes = @()
    $port = 80
    if (Test-Path -LiteralPath $ConfigPath) {
        try {
            $c = Import-PowerShellDataFile -LiteralPath $ConfigPath
            if ($c.CamPort) { $port = [int]$c.CamPort }
            if ("$($c.CamIP)" -match '^(\d{1,3}\.\d{1,3}\.\d{1,3})\.\d{1,3}$') { $prefixes += $Matches[1] }
        } catch { }
    }
    if ($ScanPort -gt 0) { $port = $ScanPort }
    if ([Environment]::OSVersion.Platform -eq 'Win32NT' -and (Get-Command Get-NetIPAddress -ErrorAction SilentlyContinue)) {
        foreach ($a in @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue)) {
            if ($a.IPAddress -like '127.*' -or $a.IPAddress -like '169.254.*') { continue }
            if ($a.IPAddress -match '^(\d{1,3}\.\d{1,3}\.\d{1,3})\.\d{1,3}$') { $prefixes += $Matches[1] }
        }
    }
    foreach ($p in @($ScanPrefix)) { if ($p -match '^\d{1,3}\.\d{1,3}\.\d{1,3}$') { $prefixes += $p } }
    $result = @(Find-ViofoCamera $prefixes $port)
    ConvertTo-Json -InputObject ([pscustomobject]@{ Scanned = @($prefixes | Select-Object -Unique | ForEach-Object { "$_.0/24" }); Found = $result }) -Depth 4
    exit 0
}

if (-not (Test-Path -LiteralPath $ConfigPath)) {
    if ($StatusJson -or $CheckJson -or $Reorganize) {
        [pscustomobject]@{ Error = "Settings file not found. Run the installer first." } | ConvertTo-Json
        exit 1
    }
    Write-Host "ERROR: Config file not found."
    Write-Host "Expected: $(Join-Path $AppDataDir 'config.psd1')"
    Write-Host "Run install.ps1, or copy config.example.psd1 to that location and edit it."
    exit 1
}

$Config = Import-PowerShellDataFile -LiteralPath $ConfigPath

function Get-Setting([string]$Name, $Default) {
    if ($Config.ContainsKey($Name) -and $null -ne $Config[$Name] -and "$($Config[$Name])" -ne '') {
        return $Config[$Name]
    }
    if ($null -eq $Default) {
        Write-Host "ERROR: $Name not set in $ConfigPath"
        exit 1
    }
    return $Default
}

$CamIP           = [string](Get-Setting 'CamIP' $null)
$CamPort         = [int](Get-Setting 'CamPort' 80)
$DestDir         = [string](Get-Setting 'DestDir' $null)
$MaxFolderGB     = [double](Get-Setting 'MaxFolderGB' 0)
$MaxAgeDays      = [double](Get-Setting 'MaxAgeDays' 0)
$MinFreeGB       = [double](Get-Setting 'MinFreeGB' 20)
$TargetFreeGB    = [double](Get-Setting 'TargetFreeGB' 30)
$StaleDays       = [int](Get-Setting 'StaleDays' 5)
# How long each run keeps watching for the camera before giving up. The task
# starts every minute; watching in between means copying starts within a few
# seconds of the camera joining Wi-Fi instead of up to a minute later.
$WatchSeconds    = [int](Get-Setting 'WatchSeconds' 50)
if ($WatchSeconds -lt 0) { $WatchSeconds = 0 }
if ($WatchSeconds -gt 600) { $WatchSeconds = 600 }
$PruneExtensions = @(Get-Setting 'PruneExtensions' @('.MP4', '.TS'))
$VerifyNewest    = [int](Get-Setting 'VerifyNewest' 3)
$DownloadExtensions = @(Get-Setting 'DownloadExtensions' @('.MP4', '.TS', '.JPG'))
$MaxFileGB       = [double](Get-Setting 'MaxFileGB' 4)
$ReserveGB       = [double](Get-Setting 'ReserveGB' 5)
$NotifyCopied    = [bool](Get-Setting 'NotifyCopied' $true)
$NotifyIncomplete = [bool](Get-Setting 'NotifyIncomplete' $true)
$NotifyStale     = [bool](Get-Setting 'NotifyStale' $true)
# 'ByDate' (2026-12-28\Driving, ...\Locked) or 'Camera' (Movie, Movie\RO).
# Settings files from before 1.4 have no FolderLayout and keep the camera layout.
$FolderLayout    = [string](Get-Setting 'FolderLayout' 'Camera')
if (@('ByDate', 'Camera') -notcontains $FolderLayout) { $FolderLayout = 'Camera' }
$IncidentDir     = [string](Get-Setting 'IncidentDir' ' ')
$IncidentDir     = $IncidentDir.Trim()
$CheckForUpdates = [bool](Get-Setting 'CheckForUpdates' $false)
# What to copy: 'All' (everything, locked first then newest) or 'Locked'
# (only locked/emergency clips - including parking events - and photos; for
# short sync windows that can't keep up with all driving footage).
$SyncScope       = [string](Get-Setting 'SyncScope' 'All')
if (@('All', 'Locked') -notcontains $SyncScope) { $SyncScope = 'All' }

# Only plain media files are ever downloaded. File types that Windows or
# Explorer can act on just by being in a folder (shortcuts, desktop.ini, ...)
# or that can run code are refused even if added to DownloadExtensions.
$BlockedExtensions = @('.LNK', '.URL', '.SCF', '.INI', '.LIBRARY-MS', '.SEARCHCONNECTOR-MS', '.EXE', '.COM',
    '.SCR', '.PIF', '.BAT', '.CMD', '.PS1', '.PSM1', '.PSD1', '.VBS', '.VBE', '.JS', '.JSE', '.WSF', '.WSH',
    '.HTA', '.HTM', '.HTML', '.SVG', '.DLL', '.CPL', '.MSI', '.MSP', '.REG', '.JAR', '.LIB', '.ZIP', '.ISO',
    '.IMG', '.VHD', '.VHDX', '.APPX', '.MSIX', '.SETTINGCONTENT-MS', '.DESKTOP', '.THEME', '.THEMEPACK')
$AllowedDownload = @()
foreach ($e in $DownloadExtensions) {
    $u = ([string]$e).ToUpperInvariant()
    if ($u -notmatch '^\.[A-Z0-9]{1,6}$' -or $BlockedExtensions -contains $u) {
        Write-Host "ERROR: DownloadExtensions entry '$e' is not allowed. Use media types such as .MP4, .TS, .JPG."
        exit 1
    }
    $AllowedDownload += $u
}
$ReservedNames = @('CON', 'PRN', 'AUX', 'NUL', 'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
                   'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9')

if ($CamIP -notmatch '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$') {
    Write-Host "ERROR: Invalid CamIP format: $CamIP"
    exit 1
}
if ($TargetFreeGB -lt $MinFreeGB) { $TargetFreeGB = $MinFreeGB }

# Destination must be an absolute path and not a drive root or system folder.
if (-not [IO.Path]::IsPathRooted($DestDir)) {
    Write-Host "ERROR: DestDir must be a full path (like D:\Dashcam): $DestDir"
    exit 1
}
$DestDir = [IO.Path]::GetFullPath($DestDir).TrimEnd('\', '/')
$DestRoot = [IO.Path]::GetPathRoot($DestDir)
$forbidden = @($DestRoot.TrimEnd('\', '/'), $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)},
               $env:ProgramData, $env:USERPROFILE, '/', '/etc', '/usr', '/var', '/home') |
             Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\', '/') }
foreach ($f in $forbidden) {
    if ($DestDir -ieq $f -or $DestDir -eq '') {
        Write-Host "ERROR: Refusing to use '$DestDir' as DestDir. Use a dedicated folder like D:\Dashcam."
        exit 1
    }
}

$CamBase     = "http://$CamIP"
if ($CamPort -ne 80) { $CamBase = "http://${CamIP}:$CamPort" }
$CamUrl      = "$CamBase/DCIM"
$LogFile     = Join-Path $StateDir 'sync.log'
$StaleMarker = Join-Path $StateDir 'stale-notified'
$SeenFile    = Join-Path $StateDir 'downloaded.txt'   # camera paths already copied
$LastNewFile = Join-Path $StateDir 'last-new-footage' # touched whenever a clip is downloaded
$NewestFile  = Join-Path $StateDir 'newest-on-camera' # newest clip name the camera listed (locked-only mode)
$AgePruneMarker = Join-Path $StateDir 'last-age-prune'
$LastRunFile = Join-Path $StateDir 'last-run.json'      # summary of the last sync, for the status window
$ProgressFile = Join-Path $StateDir 'progress.json'     # what the current/last run is doing, for live progress
$UpdateFile  = Join-Path $StateDir 'update.json'        # result of the weekly update check (opt-in)
$ProjectRepo = 'PreBurntToast/viofo-sync-windows'
$UpdateUrl   = "https://api.github.com/repos/$ProjectRepo/releases/latest"
if ($env:VIOFO_SYNC_TEST_UPDATE_URL) { $UpdateUrl = $env:VIOFO_SYNC_TEST_UPDATE_URL }
$Timeout     = 5
$NullDevice  = if ([Environment]::OSVersion.Platform -eq 'Win32NT') { 'NUL' } else { '/dev/null' }

New-Item -ItemType Directory -Force -Path $StateDir | Out-Null

# curl.exe ships with Windows 10 (1803+) and Windows 11. Use the real binary,
# not PowerShell's "curl" alias for Invoke-WebRequest.
$Curl = $null
$curlCandidates = @('curl.exe', 'curl')
if ($env:SystemRoot) { $curlCandidates = @((Join-Path $env:SystemRoot 'System32\curl.exe')) + $curlCandidates }
foreach ($candidate in $curlCandidates) {
    $cmd = Get-Command $candidate -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $Curl = $cmd.Source; break }
}
if (-not $Curl) {
    Write-Host "ERROR: curl.exe not found. It is built into Windows 10 (version 1803 or later) and Windows 11."
    exit 1
}

# curl 8.4+ enforces --max-filesize even when the server doesn't send a size.
# With older curl, ask the camera for the size first and skip files that
# don't report one.
$CurlVersion = [version]'0.0'
$verLine = (& $Curl --version 2>$null | Select-Object -First 1)
if ($verLine -match '^curl (\d+\.\d+)') { $CurlVersion = [version]$Matches[1] }
$CheckSizeFirst = ($CurlVersion -lt [version]'8.4') -or ($env:VIOFO_SYNC_TEST_OLD_CURL -eq '1')

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

function Write-SyncLog([string]$Message) {
    $line = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Write-Host $line
    try {
        # Keep the log from growing forever: trim to the last ~2000 lines past 5 MB.
        if ((Test-Path -LiteralPath $LogFile) -and (Get-Item -LiteralPath $LogFile).Length -gt 5MB) {
            $tail = Get-Content -LiteralPath $LogFile -Tail 2000
            Set-Content -LiteralPath $LogFile -Value $tail -Encoding UTF8
        }
        Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8
    } catch { }
}

# Free space in bytes for a drive letter or a \\server\share root.
# Scripting.FileSystemObject handles both and needs no compiled helper.
function Get-FreeBytes([string]$Path) {
    if ([Environment]::OSVersion.Platform -eq 'Win32NT') {
        try {
            $fso = New-Object -ComObject Scripting.FileSystemObject
            return [double]$fso.GetDrive($Path).FreeSpace
        } catch { }
    }
    try { return [double](New-Object IO.DriveInfo $Path).AvailableFreeSpace } catch { return $null }
}

function Format-Rate([double]$BytesPerSecond) {
    return ('{0:N1} MB/s' -f ($BytesPerSecond / 1MB))
}

function Format-GB($Bytes) {
    if ($null -eq $Bytes) { return '?' }
    return ('{0:N1}GB' -f ($Bytes / 1GB))
}

# VIOFO clip names start with the recording date and time, either
# 2026_1228_131500_... or 20261228131500_... Only files named like this are
# counted toward the size limit or ever deleted, so other videos that happen
# to be in the folder are left alone.
$ClipNamePattern = '^(\d{4})_?(\d{2})(\d{2})_?(\d{2})(\d{2})(\d{2})'

# Recording time from a clip name, or $null if the name has no valid date.
function Get-NameTime([string]$Name) {
    if ($Name -match $ClipNamePattern) {
        try {
            return New-Object DateTime ([int]$Matches[1]), ([int]$Matches[2]), ([int]$Matches[3]),
                                       ([int]$Matches[4]), ([int]$Matches[5]), ([int]$Matches[6])
        } catch { }
    }
    return $null
}

# Recording time of a clip, from its name (download time is meaningless).
function Get-RecordTime([IO.FileInfo]$File) {
    $t = Get-NameTime $File.Name
    if ($null -ne $t) { return $t }
    return $File.LastWriteTime
}

# Saved incidents must never count toward the limits or be deleted, even if
# the incidents folder was put inside the footage folder.
$IncidentFull = $null
if ($IncidentDir -and [IO.Path]::IsPathRooted($IncidentDir)) {
    $IncidentFull = [IO.Path]::GetFullPath($IncidentDir).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
}

function Get-VideoFiles {
    if (-not (Test-Path -LiteralPath $DestDir)) { return @() }
    $exts = $PruneExtensions | ForEach-Object { $_.ToUpperInvariant() }
    return @(Get-ChildItem -LiteralPath $DestDir -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $exts -contains $_.Extension.ToUpperInvariant() -and
                       -not ($IncidentFull -and $_.FullName.StartsWith($IncidentFull, [StringComparison]::OrdinalIgnoreCase)) })
}

# Dashcam clips managed by this tool (video files with a VIOFO-style name).
function Get-Clips {
    return @(Get-VideoFiles | Where-Object { $_.Name -match $ClipNamePattern })
}

function Get-TotalBytes($Files) {
    $total = [double]0
    foreach ($f in $Files) { $total += $f.Length }
    return $total
}

function Test-IsLocked([IO.FileInfo]$File) {
    # Anything inside a folder named RO (camera layout) or Locked (date
    # layout) is an emergency/locked clip.
    $rel = $File.FullName.Substring($DestDir.Length)
    return @($rel -split '[\\/]' | Where-Object { $_ -ieq 'RO' -or $_ -ieq 'Locked' }).Count -gt 0
}

# Where a clip is stored on the PC. Group: 0 locked, 1 driving, 2 parking, 3 photos/other.
$GroupFolders = @('Locked', 'Driving', 'Parking', 'Photos')
function Get-DateTarget([string]$Name, [int]$Group, $FallbackTime = $null) {
    $t = Get-NameTime $Name
    if ($null -eq $t) { $t = $FallbackTime }
    $day = 'Undated'
    if ($null -ne $t) { $day = $t.ToString('yyyy-MM-dd') }
    return Join-Path (Join-Path (Join-Path $DestDir $day) $GroupFolders[$Group]) $Name
}

function Get-ClipGroup([string[]]$Segments, [string]$Name) {
    $up = @($Segments | ForEach-Object { $_.ToUpperInvariant() })
    $ext = [IO.Path]::GetExtension($Name).ToUpperInvariant()
    if ($up -contains 'RO' -or $up -contains 'LOCKED') { return 0 }
    if ($PruneExtensions -notcontains $ext) { return 3 }
    if ($up -contains 'PARKING') { return 2 }
    return 1
}

function Test-SafePath([string]$Target) {
    $full = [IO.Path]::GetFullPath($Target)
    return $full.StartsWith($DestDir + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)
}

# Windows notification. Uses a toast (stays in the notification centre) on
# Windows PowerShell, and falls back to a tray balloon.
function Send-Notification([string]$Title, [string]$Message, [string]$Kind = 'Info') {
    if ([Environment]::OSVersion.Platform -ne 'Win32NT') { return }
    Write-SyncLog "Notification: $Title - $Message"
    try {
        $null = Invoke-Expression '[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]'
        $null = Invoke-Expression '[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]'
        $esc = { param($t) [Security.SecurityElement]::Escape($t) }
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml("<toast><visual><binding template=`"ToastGeneric`"><text>$(& $esc $Title)</text><text>$(& $esc $Message)</text></binding></visual></toast>")
        $toast = New-Object Windows.UI.Notifications.ToastNotification $xml
        # Shown under the Windows PowerShell app identity, which is registered on every PC.
        $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show($toast)
        return
    } catch { }
    try {
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        $icon = New-Object System.Windows.Forms.NotifyIcon
        $icon.Icon = ('System.Drawing.SystemIcons' -as [type])::$Kind
        $icon.BalloonTipTitle = $Title
        $icon.BalloonTipText = $Message
        $icon.BalloonTipIcon = $Kind
        $icon.Visible = $true
        $icon.ShowBalloonTip(10000)
        Start-Sleep -Seconds 8
        $icon.Dispose()
    } catch { }
}

function Invoke-CamGet([string]$Url) {
    # Returns the page body as one string, or $null on failure.
    $out = & $Curl -s -f --connect-timeout $Timeout --max-time 30 -- $Url 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    return ($out -join "`n")
}

# Quick check: does anything answer on the camera's port? (about 1 second)
function Test-CameraPort([int]$TimeoutMs = 1000) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $task = $client.ConnectAsync($CamIP, $CamPort)
        return ($task.Wait($TimeoutMs) -and $client.Connected)
    } catch { return $false }
    finally { $client.Close() }
}

# Waits up to $Seconds for the camera to appear, checking every few seconds.
function Wait-ForCamera([int]$Seconds) {
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        $started = Get-Date
        if (Test-YieldRequested) { return $false }
        if ((Test-CameraPort) -and (Test-CameraOnline)) { return $true }
        Set-SyncProgress @{ Phase = 'offline' }   # keeps "Sync now" answers current
        $pause = 3 - ((Get-Date) - $started).TotalSeconds
        if ($pause -gt 0) { Start-Sleep -Milliseconds ([int]($pause * 1000)) }
    }
    return $false
}

function Test-CameraOnline {
    $null = & $Curl -s -f -o $NullDevice --connect-timeout $Timeout --max-time 15 -- "$CamUrl/" 2>$null
    return ($LASTEXITCODE -eq 0)
}

function Get-RemoteLength([string]$Url) {
    $headers = & $Curl -s -f -I --connect-timeout $Timeout --max-time 15 -- $Url 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    foreach ($h in $headers) {
        if ($h -match '^\s*Content-Length:\s*(\d+)') { return [int64]$Matches[1] }
    }
    return $null
}

function Get-NewestClip {
    $clips = @(Get-Clips)
    if ($clips.Count -eq 0) { return $null }
    return $clips | Sort-Object @{ Expression = { Get-RecordTime $_ } } -Descending | Select-Object -First 1
}

# ---------------------------------------------------------------------------
# Status and checks (read-only; safe to run while a sync is in progress)
# ---------------------------------------------------------------------------

function Get-RunStateEarly {
    if (Test-Path -LiteralPath $LastRunFile) {
        try { return (Get-Content -LiteralPath $LastRunFile -Raw | ConvertFrom-Json) } catch { }
    }
    return $null
}

function Get-UpdateInfoEarly {
    if (-not (Test-Path -LiteralPath $UpdateFile)) { return $null }
    try { $u = Get-Content -LiteralPath $UpdateFile -Raw | ConvertFrom-Json } catch { return $null }
    $avail = $false
    if ("$($u.Latest)" -match '^\d+\.\d+(\.\d+)?$' -and "$ViofoSyncVersion" -match '^\d+\.\d+(\.\d+)?$') {
        $avail = ([version]$u.Latest) -gt ([version]$ViofoSyncVersion)
    }
    return [pscustomobject]@{ Checked = $u.Checked; Latest = $u.Latest; Url = $u.Url; Available = $avail }
}

function Get-ProgressEarly {
    if (Test-Path -LiteralPath $ProgressFile) {
        try { return (Get-Content -LiteralPath $ProgressFile -Raw | ConvertFrom-Json) } catch { }
    }
    return $null
}

function Get-StatusObject([bool]$CheckCamera) {
    $clips = @(Get-Clips)
    $newest = $null
    if ($clips.Count -gt 0) { $newest = Get-NewestClip }
    $online = $null
    if ($CheckCamera) { $online = [bool](Test-CameraOnline) }
    $free = $null
    $storageOk = Test-Path -LiteralPath $DestRoot
    if ($storageOk) { $free = Get-FreeBytes $DestRoot }
    $newestTime = $null
    if ($newest) { $newestTime = (Get-RecordTime $newest).ToString('o') }
    $newestName = $null
    if ($newest) { $newestName = $newest.Name }
    return [pscustomobject]@{
        Version          = $ViofoSyncVersion
        ConfigPath       = $ConfigPath
        CamIP            = $CamIP
        CamPort          = $CamPort
        CameraOnline     = $online
        DestDir          = $DestDir
        StorageAvailable = [bool]$storageOk
        FreeBytes        = $free
        ClipCount        = $clips.Count
        LockedCount      = @($clips | Where-Object { Test-IsLocked $_ }).Count
        FootageBytes     = Get-TotalBytes $clips
        OtherVideos      = @(Get-VideoFiles).Count - $clips.Count
        NewestClip       = $newestName
        NewestClipTime   = $newestTime
        MaxFolderGB      = $MaxFolderGB
        MaxAgeDays       = $MaxAgeDays
        MinFreeGB        = $MinFreeGB
        LogFile          = $LogFile
        LastRun          = Get-RunStateEarly
        Progress         = Get-ProgressEarly
        FolderLayout     = $FolderLayout
        IncidentDir      = $IncidentDir
        CheckForUpdates  = $CheckForUpdates
        SyncScope        = $SyncScope
        Update           = Get-UpdateInfoEarly
    }
}

function Get-HexSettingPair([string[]]$Lines) {
    # powercfg output is translated, but the values are always 0x........; the
    # last two on a setting are the plugged-in (AC) and battery (DC) values.
    $hex = @($Lines | ForEach-Object { [regex]::Matches($_, '0x[0-9a-fA-F]{8}') | ForEach-Object { $_.Value } })
    if ($hex.Count -lt 2) { return $null }
    return @([Convert]::ToInt64($hex[$hex.Count - 2], 16), [Convert]::ToInt64($hex[$hex.Count - 1], 16))
}

function New-CheckResult([string]$Name, [string]$Result, [string]$Detail, [string[]]$Hints = @()) {
    return [pscustomobject]@{ Name = $Name; Result = $Result; Detail = $Detail; Hints = @($Hints) }
}

function Invoke-SetupCheck {
    $results = New-Object System.Collections.Generic.List[object]
    $onWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'

    $results.Add((New-CheckResult 'Settings' 'OK' "Loaded from $ConfigPath"))

    # Footage folder
    if (-not (Test-Path -LiteralPath $DestRoot)) {
        $results.Add((New-CheckResult 'Footage folder' 'Problem' "Drive $DestRoot isn't available." @(
            'If the footage folder is on an external or network drive, connect it.',
            'Or choose another folder in Settings (DestDir).')))
    } else {
        try {
            New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
            $probe = Join-Path $DestDir '.viofo-sync-write-test'
            Set-Content -LiteralPath $probe -Value 'test'
            Remove-Item -LiteralPath $probe -Force
            $free = Get-FreeBytes $DestRoot
            if ($null -ne $free -and $free -lt [Math]::Max($MinFreeGB, $ReserveGB) * 1GB) {
                $results.Add((New-CheckResult 'Footage folder' 'Warning' ("{0} - only {1} free" -f $DestDir, (Format-GB $free)) @(
                    'Free up space on that drive, or lower MaxFolderGB / MaxAgeDays so old clips are removed sooner.')))
            } else {
                $results.Add((New-CheckResult 'Footage folder' 'OK' ("{0} ({1} free)" -f $DestDir, (Format-GB $free))))
            }
        } catch {
            $results.Add((New-CheckResult 'Footage folder' 'Problem' "Can't write to $DestDir" @(
                'Choose a folder you own, such as one under Videos or on a data drive.')))
        }
    }

    # This PC's network
    if ($onWindows -and (Get-Command Get-NetIPAddress -ErrorAction SilentlyContinue)) {
        $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                 Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' })
        if ($ips.Count -eq 0) {
            $results.Add((New-CheckResult 'PC network' 'Problem' 'This PC has no network connection.' @('Connect the PC to your network.')))
        } else {
            $results.Add((New-CheckResult 'PC network' 'OK' ("This PC: {0}" -f (($ips | ForEach-Object { $_.IPAddress }) -join ', '))))
        }
    }

    # Camera
    $camHints = @(
        "Is the car's engine running (or within the parking-mode delay)? With standard firmware the camera only has Wi-Fi then.",
        "Is Wi-Fi Station Mode on? The camera announces 'Wi-Fi connected' when it joins your network.",
        "Is $CamIP still the camera's address? Check your router's list of connected devices, and reserve the address there.",
        'Is the car within range of your Wi-Fi?',
        'If the camera is on a separate network, does the router allow this PC to reach it on TCP port 80?')
    $null = & $Curl -s -o $NullDevice --connect-timeout $Timeout --max-time 10 -- "$CamUrl/" 2>$null
    $code = $LASTEXITCODE
    if ($code -eq 0 -or $code -eq 22) {
        $listing = Invoke-CamGet "$CamUrl/"
        if ($listing -and $listing -match '(?i)<td' -and $listing -match '(?i)Movie|Photo') {
            $results.Add((New-CheckResult 'Camera' 'OK' "Found a VIOFO camera at $CamIP and read its file list."))
        } else {
            $results.Add((New-CheckResult 'Camera' 'Problem' "Something answers at $CamIP, but it doesn't look like a VIOFO camera's file list." @(
                "Check that $CamIP is the camera's address in your router's list of connected devices.",
                'Make sure Wi-Fi Station Mode is on (not the camera''s own hotspot).')))
        }
    } elseif ($code -eq 28) {
        $results.Add((New-CheckResult 'Camera' 'Problem' "No answer from $CamIP (timed out)." $camHints))
    } else {
        $results.Add((New-CheckResult 'Camera' 'Problem' "Couldn't connect to $CamIP (curl error $code)." $camHints))
    }

    # Scheduled task
    if ($onWindows -and (Get-Command Get-ScheduledTask -ErrorAction SilentlyContinue)) {
        $task = Get-ScheduledTask -TaskName 'VIOFO Sync' -ErrorAction SilentlyContinue
        if (-not $task) {
            $results.Add((New-CheckResult 'Automatic sync' 'Problem' "The 'VIOFO Sync' scheduled task is missing." @('Run Install again.')))
        } elseif ($task.State -eq 'Disabled') {
            $results.Add((New-CheckResult 'Automatic sync' 'Warning' 'Turned off (the scheduled task is disabled).' @('Run Install again to turn automatic sync back on.')))
        } else {
            $info = Get-ScheduledTaskInfo -TaskName 'VIOFO Sync' -ErrorAction SilentlyContinue
            $next = ''
            if ($info -and $info.NextRunTime) { $next = " Next check: $($info.NextRunTime.ToString('t'))." }
            $results.Add((New-CheckResult 'Automatic sync' 'OK' "Scheduled task is ready.$next"))
        }
    }

    # Sleep
    if ($onWindows -and (Get-Command powercfg.exe -ErrorAction SilentlyContinue)) {
        $sleep = Get-HexSettingPair (powercfg.exe /q SCHEME_CURRENT SUB_SLEEP STANDBYIDLE 2>$null)
        $hib   = Get-HexSettingPair (powercfg.exe /q SCHEME_CURRENT SUB_SLEEP HIBERNATEIDLE 2>$null)
        $acSleep = 0; $acHib = 0
        if ($sleep) { $acSleep = $sleep[0] }
        if ($hib) { $acHib = $hib[0] }
        $first = @($acSleep, $acHib) | Where-Object { $_ -gt 0 } | Sort-Object | Select-Object -First 1
        if ($first) {
            $results.Add((New-CheckResult 'PC sleep' 'Warning' ("When plugged in, this PC sleeps after {0} minutes of inactivity." -f [int]($first / 60)) @(
                'A sleeping PC misses the camera arriving. In Settings > System > Power, set sleep to Never when plugged in (turning the screen off is fine).')))
        } elseif ($sleep) {
            $results.Add((New-CheckResult 'PC sleep' 'OK' 'Never sleeps when plugged in.'))
        }
    }

    # What to copy
    if ($SyncScope -eq 'Locked') {
        $results.Add((New-CheckResult 'What to copy' 'Info' 'Only locked clips and photos. Driving clips stay on the camera (change in Settings).'))
    } else {
        $results.Add((New-CheckResult 'What to copy' 'Info' 'Everything: locked clips first, then the newest.'))
    }

    # Updates (opt-in)
    if (-not $CheckForUpdates) {
        $results.Add((New-CheckResult 'Updates' 'Info' 'Update check is off (turn it on in Settings to be told about new versions).'))
    } else {
        $u = Get-UpdateInfoEarly
        if ($u -and $u.Available) {
            $results.Add((New-CheckResult 'Updates' 'Warning' "Version $($u.Latest) is available (you have $ViofoSyncVersion)." @("Download it from $($u.Url), then run Install.cmd again (your settings are kept).")))
        } elseif ($u -and $u.Checked) {
            $results.Add((New-CheckResult 'Updates' 'OK' ("Up to date (checked {0})." -f ([datetime]$u.Checked).ToString('d'))))
        } else {
            $results.Add((New-CheckResult 'Updates' 'Info' 'Will check once a week while the car is away.'))
        }
    }

    # Recent activity
    $last = Get-RunStateEarly
    if ($last) {
        $results.Add((New-CheckResult 'Last sync' 'Info' ("{0}: copied {1}, {2} waiting on the camera." -f ([datetime]$last.Time).ToString('g'), $last.Downloaded, $last.Backlog)))
    } else {
        $results.Add((New-CheckResult 'Last sync' 'Info' 'No sync yet.'))
    }
    return $results.ToArray()
}

if ($StatusJson) {
    Get-StatusObject (-not $SkipCamera) | ConvertTo-Json -Depth 4
    exit 0
}

if ($Check -or $CheckJson) {
    $results = @(Invoke-SetupCheck)
    if ($CheckJson) {
        ConvertTo-Json -InputObject $results -Depth 4
    } else {
        Write-Host "=== VIOFO Sync check (v$ViofoSyncVersion) ==="
        Write-Host ""
        foreach ($r in $results) {
            $tag = @{ OK = '[ OK ]'; Warning = '[WARN]'; Problem = '[FAIL]'; Info = '[INFO]' }[$r.Result]
            Write-Host ("{0} {1}: {2}" -f $tag, $r.Name, $r.Detail)
            foreach ($h in $r.Hints) { Write-Host "         - $h" }
        }
        Write-Host ""
    }
    if (@($results | Where-Object { $_.Result -eq 'Problem' }).Count -gt 0) { exit 2 }
    exit 0
}

# ---------------------------------------------------------------------------
# Status
# ---------------------------------------------------------------------------

if ($Status) {
    Write-Host "=== VIOFO Sync Status (v$ViofoSyncVersion) ==="
    Write-Host ""
    if (Test-Path -LiteralPath $DestRoot) {
        Write-Host ("Storage:    {0} ({1} free)" -f $DestDir, (Format-GB (Get-FreeBytes $DestRoot)))
    } else {
        Write-Host "Storage:    NOT AVAILABLE ($DestRoot)"
    }
    if (Test-CameraOnline) { Write-Host "Camera:     Online at $CamIP" } else { Write-Host "Camera:     Offline ($CamIP)" }

    $lastRun = Get-RunStateEarly
    if ($lastRun) {
        Write-Host ("Last sync:  {0} - copied {1}, {2} still waiting on the camera" -f ([datetime]$lastRun.Time).ToString('g'), $lastRun.Downloaded, $lastRun.Backlog)
    } else {
        Write-Host "Last sync:  Never"
    }

    $clips = @(Get-Clips)
    if ($clips.Count -gt 0) {
        $newest = Get-NewestClip
        $age = [int][Math]::Floor(((Get-Date) - (Get-RecordTime $newest)).TotalDays)
        $size = Get-TotalBytes $clips
        $locked = @($clips | Where-Object { Test-IsLocked $_ }).Count
        Write-Host ("Newest:     {0} ({1}d ago)" -f $newest.Name, $age)
        Write-Host ("Total:      {0} clips, {1} ({2} locked)" -f $clips.Count, (Format-GB $size), $locked)
        if ($MaxFolderGB -gt 0) { Write-Host ("Limit:      {0}GB" -f $MaxFolderGB) }
        if ($MaxAgeDays -gt 0)  { Write-Host ("Max age:    {0} days (locked clips kept)" -f $MaxAgeDays) }
    } else {
        Write-Host "Newest:     No clips yet"
    }
    $other = @(Get-VideoFiles).Count - $clips.Count
    if ($other -gt 0) {
        Write-Host ("Note:       {0} video file(s) without a VIOFO-style name are ignored (never deleted)." -f $other)
    }
    Write-Host "Log:        $LogFile"
    Write-Host ""
    exit 0
}

# Live progress for the status window: a small file rewritten at each step.
$script:QuietProgress = $false
$script:Progress = [ordered]@{
    Started = (Get-Date).ToString('o'); Updated = $null; Phase = 'checking'
    Index = 0; Total = 0; CurrentFile = $null; Partial = $null
    Downloaded = 0; DownloadedLocked = 0; Backlog = 0; CameraLost = $false; StoppedLowSpace = $false; Seconds = 0
    CopyStarted = $null; CopiedBytes = 0; AvgBytesPerSec = 0; CurrentSize = $null; SizeApprox = $false
}
function Set-SyncProgress([hashtable]$Changes) {
    foreach ($k in $Changes.Keys) { $script:Progress[$k] = $Changes[$k] }
    # Don't cover up a card import's result with "camera not found".
    if ($script:QuietProgress -and @('checking', 'offline') -contains $script:Progress['Phase']) { return }
    $script:Progress['Updated'] = (Get-Date).ToString('o')
    try {
        $tmp = "$ProgressFile.tmp"
        ([pscustomobject]$script:Progress) | ConvertTo-Json | Set-Content -LiteralPath $tmp -Encoding UTF8
        Move-Item -LiteralPath $tmp -Destination $ProgressFile -Force
    } catch { }
}

# ---------------------------------------------------------------------------
# Single-instance lock (a named mutex is released automatically if we crash)
# ---------------------------------------------------------------------------

$mutexName = 'viofo-sync-' + [Environment]::UserName
$mutex = New-Object System.Threading.Mutex -ArgumentList $false, $mutexName
$haveLock = $false
# Things you start yourself (an SD card import, moving footage into date
# folders) ask the automatic run to step aside: it stops watching for the
# camera, or stops after its current clip, and they wait for it (up to 2
# minutes). A card scan only reads, so it needs no lock.
$YieldFile = Join-Path $StateDir 'yield-request'
function Test-YieldRequested {
    if (-not (Test-Path -LiteralPath $YieldFile)) { return $false }
    return ((Get-Date) - (Get-Item -LiteralPath $YieldFile).LastWriteTime).TotalMinutes -lt 10
}
$userTask = $Reorganize -or ($ImportCard -and -not $ImportScan)
if ($ImportScan) {
    $haveLock = $true
} else {
    $lockWait = 0
    if ($userTask) {
        Set-Content -LiteralPath $YieldFile -Value (Get-Date -Format o)
        $lockWait = 120000
    } elseif (Test-YieldRequested) {
        Write-Host 'Another task asked to run first; skipping this sync.'
        exit 0
    }
    try { $haveLock = $mutex.WaitOne($lockWait) } catch [System.Threading.AbandonedMutexException] { $haveLock = $true }
}
if (-not $haveLock -and $userTask) {
    Remove-Item -LiteralPath $YieldFile -Force -ErrorAction SilentlyContinue
    [pscustomobject]@{ Error = 'A sync is still copying from the camera. Try again in a few minutes.' } | ConvertTo-Json
    exit 2
}
if (-not $haveLock) {
    Write-Host "Another sync is already running."
    exit 0
}

# ---------------------------------------------------------------------------
# Stale check, prune, sync
# ---------------------------------------------------------------------------

function Invoke-StaleCheck {
    # Uses the time of the last download, so offline runs (every minute)
    # don't have to scan the whole footage folder or wake a sleeping drive.
    if (Test-Path -LiteralPath $LastNewFile) {
        $lastNew = (Get-Item -LiteralPath $LastNewFile).LastWriteTime
    } else {
        $newest = Get-NewestClip
        if (-not $newest) { return }
        $lastNew = Get-RecordTime $newest
        Set-Content -LiteralPath $LastNewFile -Value 'viofo-sync'
        (Get-Item -LiteralPath $LastNewFile).LastWriteTime = $lastNew
    }
    $ageDays = [int][Math]::Floor(((Get-Date) - $lastNew).TotalDays)
    if ($ageDays -ge $StaleDays) {
        if (Test-Path -LiteralPath $StaleMarker) {
            if (((Get-Date) - (Get-Item -LiteralPath $StaleMarker).LastWriteTime).TotalDays -lt 1) { return }
        }
        Write-SyncLog "WARNING: No new dashcam footage for $ageDays days"
        Set-Content -LiteralPath $StaleMarker -Value (Get-Date -Format o)
        if ($NotifyStale) {
            Send-Notification 'VIOFO Sync: no new footage' "Nothing new has been copied for $ageDays days. Open 'Check setup' from the Start menu to find out why." 'Warning'
        }
    } elseif (Test-Path -LiteralPath $StaleMarker) {
        Remove-Item -LiteralPath $StaleMarker -Force
    }
}

# Removes folders left empty by deleting or moving clips, and their parents up
# to (never including) the footage folder. Other empty folders are left alone.
function Remove-EmptiedFolders($Dirs) {
    foreach ($start in ($Dirs | Sort-Object Length -Descending)) {
        $d = $start
        while ($d -and (Test-SafePath $d) -and (Test-Path -LiteralPath $d) -and
               -not (Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath $d -Force -ErrorAction SilentlyContinue
            $d = Split-Path -Parent $d
        }
    }
}

function Remove-Clip([IO.FileInfo]$Clip, $TouchedDirs) {
    Write-SyncLog ("Deleting old clip: {0} ({1:N0}MB)" -f $Clip.Name, ($Clip.Length / 1MB))
    try {
        Remove-Item -LiteralPath $Clip.FullName -Force
        [void]$TouchedDirs.Add($Clip.DirectoryName)
        return $true
    } catch {
        Write-SyncLog "  -> could not delete: $($_.Exception.Message)"
        return $false
    }
}

function Invoke-Prune {
    if (-not (Test-Path -LiteralPath $DestDir)) { return }

    $clips = @(Get-Clips)
    $unlocked = @($clips | Where-Object { -not (Test-IsLocked $_) } |
                  Sort-Object @{ Expression = { Get-RecordTime $_ } }, Name)
    $deleted = 0
    $touchedDirs = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $gone = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)

    # 1. Age limit: delete unlocked clips recorded more than MaxAgeDays ago.
    if ($MaxAgeDays -gt 0) {
        $cutoff = (Get-Date).AddDays(-$MaxAgeDays)
        $old = @($unlocked | Where-Object { (Get-RecordTime $_) -lt $cutoff })
        if ($old.Count -gt 0) {
            Write-SyncLog ("{0} clip(s) recorded before {1:yyyy-MM-dd HH:mm} are older than {2} days - deleting" -f $old.Count, $cutoff, $MaxAgeDays)
            foreach ($c in $old) {
                if (Remove-Clip $c $touchedDirs) { $deleted++; [void]$gone.Add($c.FullName) }
            }
        }
    }

    # 2. Size limit and free-space floor, oldest first.
    $remaining = @($clips | Where-Object { -not $gone.Contains($_.FullName) })
    $folderBytes = Get-TotalBytes $remaining
    $free = Get-FreeBytes $DestRoot

    $freeTriggered = ($MinFreeGB -gt 0) -and ($null -ne $free) -and ($free -lt $MinFreeGB * 1GB)
    $capTriggered  = ($MaxFolderGB -gt 0) -and ($folderBytes -gt $MaxFolderGB * 1GB)

    if ($freeTriggered) { Write-SyncLog ("Free space {0} is below {1}GB - deleting oldest clips" -f (Format-GB $free), $MinFreeGB) }
    if ($capTriggered)  { Write-SyncLog ("Footage folder {0} is over the {1}GB limit - deleting oldest clips" -f (Format-GB $folderBytes), $MaxFolderGB) }

    if ($freeTriggered -or $capTriggered) {
        foreach ($c in ($unlocked | Where-Object { -not $gone.Contains($_.FullName) })) {
            $needFree = $freeTriggered -and ($null -ne $free) -and ($free -lt $TargetFreeGB * 1GB)
            $needCap  = $capTriggered  -and ($folderBytes -gt $MaxFolderGB * 1GB)
            if (-not $needFree -and -not $needCap) { break }
            if (Remove-Clip $c $touchedDirs) {
                $deleted++
                $folderBytes -= $c.Length
                if ($freeTriggered) { $free = Get-FreeBytes $DestRoot }
            }
        }

        $stillOver = ($capTriggered -and $folderBytes -gt $MaxFolderGB * 1GB) -or
                     ($freeTriggered -and $null -ne $free -and $free -lt $TargetFreeGB * 1GB)
        if ($stillOver) {
            Write-SyncLog "WARNING: Ran out of unlocked clips to delete. Locked (RO) clips are never deleted - clear some by hand."
        }
    }

    if ($deleted -eq 0 -and -not $freeTriggered -and -not $capTriggered) { return }

    # Remove folders that this prune emptied (never DestDir itself, never any
    # other empty folder that was already there).
    Remove-EmptiedFolders $touchedDirs

    Write-SyncLog ("Deleted {0} clip(s). Folder: {1}, free space: {2}" -f $deleted, (Format-GB $folderBytes), (Format-GB (Get-FreeBytes $DestRoot)))
}

# While the camera is away, still delete clips past MaxAgeDays, but only once
# a day so the footage folder isn't scanned on every run.
function Invoke-DailyAgePrune {
    if ($MaxAgeDays -le 0) { return }
    if ((Test-Path -LiteralPath $AgePruneMarker) -and
        ((Get-Date) - (Get-Item -LiteralPath $AgePruneMarker).LastWriteTime).TotalHours -lt 24) { return }
    Invoke-Prune
    Set-Content -LiteralPath $AgePruneMarker -Value (Get-Date -Format o)
}

# Remember every clip we have copied, so a clip deleted from the PC to stay under
# the size limit (or deleted by you) is not downloaded again while it is still
# on the camera's SD card.
$script:Seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$script:OnCamera = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$script:ListingFailed = $false
if (Test-Path -LiteralPath $SeenFile) {
    foreach ($line in Get-Content -LiteralPath $SeenFile) { if ($line) { [void]$script:Seen.Add($line) } }
}

function Add-Seen([string]$Key) {
    if ($script:Seen.Add($Key)) { Add-Content -LiteralPath $SeenFile -Value $Key -Encoding UTF8 }
}

$MaxFileBytes = [int64]($MaxFileGB * 1GB)
$FloorBytes   = [Math]::Max($MinFreeGB, $ReserveGB) * 1GB
$script:StopDownloads = $false
$script:SkippedTypes = 0
$script:SkippedOld = 0
$script:SkippedScope = 0
$script:NewestName = ''

# Called before every download so the drive can never be filled: if free space
# is below max(MinFreeGB, ReserveGB), delete old clips (if allowed) and stop
# downloading for this run if that doesn't free enough.
function Test-RoomToDownload {
    if ($script:StopDownloads) { return $false }
    $free = Get-FreeBytes $DestRoot
    if ($null -eq $free -or $free -ge $FloorBytes) { return $true }
    Invoke-Prune
    $free = Get-FreeBytes $DestRoot
    if ($null -ne $free -and $free -lt $FloorBytes) {
        Write-SyncLog ("WARNING: Only {0} free on {1} (minimum {2}GB). Stopping downloads for this run." -f (Format-GB $free), $DestRoot, ($FloorBytes / 1GB))
        $script:StopDownloads = $true
        $script:ListingFailed = $true   # incomplete pass: keep the downloaded-clips list as is
        return $false
    }
    return $true
}

function Save-CamFile([string]$Url, [string]$LocalFile, [string]$Label, [string]$RemoteKey) {
    # Returns 'ok', 'skipped' (refused: too big / no size) or 'failed'.
    $tmp = "$LocalFile.partial"
    Write-SyncLog "Downloading: $Label"
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $LocalFile) | Out-Null
    if ($CheckSizeFirst) {
        $len = Get-RemoteLength $Url
        if ($null -eq $len -or $len -gt $MaxFileBytes) {
            if ($null -eq $len) { Write-SyncLog "  -> SKIPPED: camera did not report the file size (needed with curl older than 8.4)" }
            else { Write-SyncLog ("  -> SKIPPED: larger than MaxFileGB ({0}GB)" -f $MaxFileGB) }
            $script:Failed++
            return 'skipped'
        }
    }
    # -R keeps the camera's file time. The speed limit aborts a stalled transfer
    # (car driven away mid-download) instead of hanging forever.
    # --max-filesize refuses oversized files up front when the camera reports
    # the size, and stops the transfer once it passes the limit otherwise.
    $fileStart = Get-Date
    # -D saves the response headers as the download starts, so the status
    # window can read the clip's size (Content-Length) even from cameras that
    # don't answer HEAD requests.
    $hdr = "$tmp.hdr"
    # Resume a clip that was partly copied last time (the Wi-Fi dropped
    # mid-clip), if the camera supports range requests. Recordings only ever
    # grow at the end, so the bytes already copied are still valid.
    $resumeFrom = [int64]0
    if (Test-Path -LiteralPath $tmp) {
        $resumeFrom = (Get-Item -LiteralPath $tmp).Length
        if ($resumeFrom -ge $MaxFileBytes) { Remove-Item -LiteralPath $tmp -Force; $resumeFrom = 0 }
    }
    $code = 0
    $speedOut = $null
    foreach ($attempt in 1, 2) {
        $curlArgs = @('-s', '-f', '-R', '--connect-timeout', $Timeout, '--speed-limit', 10240, '--speed-time', 60,
                      '--max-filesize', $MaxFileBytes, '-w', '%{speed_download}', '-D', $hdr, '-o', $tmp)
        if ($resumeFrom -gt 0) {
            $curlArgs += @('-C', '-')
            Write-SyncLog ("  Resuming from {0:N0} MB already copied" -f ($resumeFrom / 1MB))
        }
        $speedOut = & $Curl @curlArgs -- $Url 2>$null
        $code = $LASTEXITCODE
        # 33: the camera ignored the range request. 22 (HTTP 416): the part we
        # have doesn't fit the clip on the camera any more. Start that clip over.
        if ($resumeFrom -gt 0 -and ($code -eq 33 -or $code -eq 22)) {
            Write-SyncLog '  Could not resume; copying the clip from the start'
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            $resumeFrom = 0
            continue
        }
        break
    }
    # A resumed copy must end at the total size the camera gave (Content-Range).
    $expected = $null
    if (Test-Path -LiteralPath $hdr) {
        $hdrText = Get-Content -LiteralPath $hdr -Raw -ErrorAction SilentlyContinue
        if ($hdrText -match '(?im)^\s*Content-Range:\s*bytes\s+\d+-\d+/(\d+)') { $expected = [int64]$Matches[1] }
    }
    Remove-Item -LiteralPath $hdr -Force -ErrorAction SilentlyContinue
    $ok = ($code -eq 0) -and (Test-Path -LiteralPath $tmp) -and ((Get-Item -LiteralPath $tmp).Length -gt 0)
    if ($ok -and $null -ne $expected -and (Get-Item -LiteralPath $tmp).Length -ne $expected) {
        Write-SyncLog '  Resumed copy has the wrong size; it will be copied again from the start'
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        $ok = $false
    }
    if ($ok -and (Get-Item -LiteralPath $tmp).Length -gt $MaxFileBytes) { $ok = $false; $code = 63 }
    if ($code -eq 63) {
        Write-SyncLog ("  -> SKIPPED: larger than MaxFileGB ({0}GB)" -f $MaxFileGB)
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        $script:Failed++
        return 'skipped'
    }
    if ($ok) {
        $size = (Get-Item -LiteralPath $tmp).Length
        Move-Item -LiteralPath $tmp -Destination $LocalFile -Force
        # curl reports bytes per second; fall back to our own timing.
        $bps = 0.0
        if (-not [double]::TryParse(("$speedOut").Trim(), [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$bps) -or $bps -le 0) {
            $secs = [Math]::Max(0.001, ((Get-Date) - $fileStart).TotalSeconds)
            $bps = $size / $secs
        }
        $resumed = ''
        if ($resumeFrom -gt 0) { $resumed = ', resumed' }
        Write-SyncLog ("  -> Saved to {0} ({1:N0} MB at {2}{3})" -f $LocalFile, ($size / 1MB), (Format-Rate $bps), $resumed)
        $script:CopiedBytes += ($size - $resumeFrom)
        $script:Downloaded++
        Add-Seen $RemoteKey
        return 'ok'
    }
    if ((Test-Path -LiteralPath $tmp) -and (Get-Item -LiteralPath $tmp).Length -gt 0) {
        $got = (Get-Item -LiteralPath $tmp).Length
        $script:CopiedBytes += [Math]::Max(0, $got - $resumeFrom)
        Write-SyncLog ("  -> Interrupted after {0:N0} MB; the rest copies next time" -f ($got / 1MB))
    } else {
        Write-SyncLog "  -> FAILED to download $Label"
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
    $script:Failed++
    return 'failed'
}

# Approximate size from the camera's file list row (e.g. "208MB"), used when
# the camera doesn't report sizes in other ways. $null if none is shown.
function Get-ListedSize([string]$Row) {
    $cells = @([regex]::Matches($Row, '(?i)<td[^>]*>(.*?)</td>') | ForEach-Object { $_.Groups[1].Value -replace '<[^>]+>', '' })
    foreach ($c in ($cells | Select-Object -Skip 1)) {
        if ($c.Trim() -match '^([\d]+(?:[.,]\d+)?)\s*(B|KB|MB|GB)$') {
            $n = [double]::Parse($Matches[1].Replace(',', '.'), [Globalization.CultureInfo]::InvariantCulture)
            $mult = @{ B = 1; KB = 1KB; MB = 1MB; GB = 1GB }[$Matches[2].ToUpperInvariant()]
            if ($n -gt 0) { return [int64]($n * $mult) }
        }
    }
    return $null
}

# Walks the camera's folders and returns every file it offers, without
# downloading anything. Everything is listed first so the download queue can
# be put in priority order and the backlog counted.
function Get-CamFiles([string]$RemotePath, [string]$LocalPath, [int]$Depth = 0) {
    # $RemotePath is a server path such as /DCIM/Movie
    if ($Depth -gt 6) { return }

    $listing = Invoke-CamGet "$CamBase$RemotePath/"
    if (-not $listing) {
        Write-SyncLog "WARNING: Empty listing for $RemotePath"
        $script:ListingFailed = $true
        return
    }

    $rows = $listing -split '(?i)<tr>'
    foreach ($row in $rows) {
        if ($row -notmatch '(?i)<td') { continue }
        # First link in the row is the item itself. Later links can be the
        # camera's delete action (e.g. ?del=1) and must never be requested.
        if ($row -notmatch '(?i)href\s*=\s*["'']([^"'']+)["'']') { continue }
        $href = $Matches[1]
        if ($href.Contains('?') -or $href.Contains('#')) { continue }
        if (-not $href.StartsWith('/')) { $href = "$RemotePath/$href" }
        # Only follow links that are inside the folder we are listing.
        if (-not $href.StartsWith("$RemotePath/", [StringComparison]::OrdinalIgnoreCase)) { continue }

        $isFolder = ($row -match '(?i)<i>\s*folder\s*</i>') -or $href.EndsWith('/')
        $href = $href.TrimEnd('/')
        if ($href.Length -le $RemotePath.Length + 1) { continue }   # link to the folder itself
        $item = [Uri]::UnescapeDataString($href.Substring($RemotePath.Length + 1))
        if (-not $item -or $item -eq '.' -or $item -eq '..' -or $item.Contains('/') -or $item.Contains('\') -or
            $item.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) {
            Write-SyncLog "WARNING: Skipping suspicious name: $item"
            continue
        }

        if ($ReservedNames -contains ($item.Split('.')[0].Trim().ToUpperInvariant()) -or
            $item.StartsWith('.') -or $item.EndsWith('.') -or $item.EndsWith(' ')) {
            Write-SyncLog "WARNING: Skipping unsafe name: $item"
            continue
        }

        $target = Join-Path $LocalPath $item
        if (-not (Test-SafePath $target)) {
            Write-SyncLog "WARNING: Skipping path outside destination: $target"
            continue
        }

        if ($isFolder) {
            Get-CamFiles $href $target ($Depth + 1)
        } elseif ($AllowedDownload -notcontains [IO.Path]::GetExtension($item).ToUpperInvariant()) {
            $script:SkippedTypes++
        } else {
            # Download priority: locked clips, then driving, then parking, then photos.
            $group = Get-ClipGroup @($RemotePath -split '/') $item
            if ($FolderLayout -eq 'ByDate') {
                $target = Get-DateTarget $item $group
                if (-not (Test-SafePath $target)) { continue }
            }
            $t = Get-NameTime $item
            if ($null -eq $t) { $t = [datetime]::MinValue }
            [pscustomobject]@{
                Name = $item; Url = "$CamBase$href"; Local = $target; Key = "$RemotePath/$item"; ListedBytes = Get-ListedSize $row
                Folder = $RemotePath; Group = $group; Time = $t; Refetch = $false
            }
        }
    }
}

# Decides what to download this run, most important first.
function Get-DownloadQueue($Files) {
    $queue = New-Object System.Collections.Generic.List[object]
    $cutoff = $null
    if ($MaxAgeDays -gt 0) { $cutoff = (Get-Date).AddDays(-$MaxAgeDays) }

    foreach ($folder in ($Files | Group-Object Folder)) {
        # The newest few clips in each folder may have been copied while the
        # camera was still writing them. Re-check their size.
        $recent = @($folder.Group | Sort-Object Name -Descending | Select-Object -First $VerifyNewest | ForEach-Object { $_.Name })
        foreach ($f in $folder.Group) {
            [void]$script:OnCamera.Add($f.Key)
            if ($f.Name -gt $script:NewestName) { $script:NewestName = $f.Name }
            if (Test-Path -LiteralPath $f.Local) {
                Add-Seen $f.Key
                if ($recent -contains $f.Name) {
                    $remoteLen = Get-RemoteLength $f.Url
                    $localLen = (Get-Item -LiteralPath $f.Local).Length
                    # Cameras that don't answer HEAD: use the file list's (rounded) size,
                    # with a margin for the rounding.
                    if ($null -eq $remoteLen -and $f.ListedBytes -and $f.ListedBytes -gt $localLen + 2MB) { $remoteLen = $f.ListedBytes }
                    if ($null -ne $remoteLen -and $remoteLen -gt $localLen) {
                        $f.Refetch = $true
                        $queue.Add($f)
                    }
                }
                continue
            }
            if ($script:Seen.Contains($f.Key)) { continue }   # copied before, since deleted on the PC
            if ($SyncScope -eq 'Locked' -and $f.Group -ne 0 -and $f.Group -ne 3) {
                $script:SkippedScope++
                continue   # driving/parking clip: left on the camera's SD card
            }
            if ($null -ne $cutoff -and $f.Group -ne 0 -and $f.Time -ne [datetime]::MinValue -and
                $f.Time -lt $cutoff -and $f.Group -ne 3) {
                $script:SkippedOld++
                continue   # would be deleted again straight away
            }
            $queue.Add($f)
        }
    }
    return @($queue | Sort-Object Group, @{ Expression = 'Time'; Descending = $true }, @{ Expression = 'Name'; Descending = $true })
}

function Get-RunState {
    if (Test-Path -LiteralPath $LastRunFile) {
        try { return (Get-Content -LiteralPath $LastRunFile -Raw | ConvertFrom-Json) } catch { }
    }
    return $null
}

function Send-SyncNotification($Run) {
    $lockedNote = ''
    if ($Run.DownloadedLocked -gt 0) { $lockedNote = " ($($Run.DownloadedLocked) locked)" }
    $waiting = ''
    if ($Run.Backlog -gt 0) { $waiting = " $($Run.Backlog) still waiting on the camera." }

    if ($Run.StoppedLowSpace -and $NotifyIncomplete) {
        Send-Notification 'VIOFO Sync: drive almost full' ("Downloads stopped because the footage drive is low on space. Copied {0} clip(s){1}.{2}" -f $Run.Downloaded, $lockedNote, $waiting) 'Warning'
    } elseif ($Run.CameraLost -and $Run.Backlog -gt 0 -and $NotifyIncomplete) {
        $span = [TimeSpan]::FromSeconds($Run.Seconds)
        Send-Notification 'VIOFO Sync: partly done' ("Copied {0} clip(s){1}. The camera went offline after {2}m {3:00}s; {4} clip(s) will copy next time." -f $Run.Downloaded, $lockedNote, [int][Math]::Floor($span.TotalMinutes), $span.Seconds, $Run.Backlog) 'Info'
    } elseif ($Run.Downloaded -gt 0 -and $NotifyCopied) {
        Send-Notification 'VIOFO Sync' ("Copied {0} new clip(s){1}.{2}" -f $Run.Downloaded, $lockedNote, $waiting) 'Info'
    }
}

# ---------------------------------------------------------------------------
# Update check (opt-in, at most once a week; only reads GitHub's release info)
# ---------------------------------------------------------------------------

function ConvertTo-VersionOrNull([string]$Text) {
    if ("$Text" -match '(\d+)\.(\d+)(?:\.(\d+))?') {
        $patch = 0
        if ($Matches[3]) { $patch = [int]$Matches[3] }
        return New-Object Version ([int]$Matches[1]), ([int]$Matches[2]), $patch
    }
    return $null
}

function Invoke-UpdateCheck {
    if (-not $CheckForUpdates) { return }
    $state = $null
    if (Test-Path -LiteralPath $UpdateFile) {
        try { $state = Get-Content -LiteralPath $UpdateFile -Raw | ConvertFrom-Json } catch { }
    }
    $force = $env:VIOFO_SYNC_TEST_UPDATE_NOW -eq '1'
    if (-not $force -and $state -and $state.Checked -and ((Get-Date) - [datetime]$state.Checked).TotalDays -lt 7) { return }

    $json = & $Curl -s -f --max-time 15 -H 'Accept: application/vnd.github+json' -- $UpdateUrl 2>$null
    $checked = (Get-Date).ToString('o')
    $notified = $null
    if ($state -and $state.PSObject.Properties['NotifiedVersion']) { $notified = $state.NotifiedVersion }
    if ($LASTEXITCODE -ne 0 -or -not $json) {
        # Offline or GitHub unreachable: try again next week, keep what we knew.
        $latest = $null; $url = $null
        if ($state) { $latest = $state.Latest; $url = $state.Url }
        [pscustomobject]@{ Checked = $checked; Latest = $latest; Url = $url; NotifiedVersion = $notified; Error = 'unreachable' } |
            ConvertTo-Json | Set-Content -LiteralPath $UpdateFile -Encoding UTF8
        return
    }
    try { $rel = ($json -join "`n") | ConvertFrom-Json } catch { return }
    $latestVersion = ConvertTo-VersionOrNull $rel.tag_name
    $url = "https://github.com/$ProjectRepo/releases"
    # Only ever point people at this project's own release pages.
    if ("$($rel.html_url)".StartsWith("https://github.com/$ProjectRepo/", [StringComparison]::OrdinalIgnoreCase)) { $url = $rel.html_url }
    $latestText = $null
    if ($latestVersion) { $latestText = $latestVersion.ToString() }
    if ($latestVersion -and $latestVersion -gt (ConvertTo-VersionOrNull $ViofoSyncVersion) -and $notified -ne $latestText) {
        Write-SyncLog "Update available: VIOFO Sync $latestText ($url)"
        Send-Notification 'VIOFO Sync update available' "Version $latestText is available. Open VIOFO Sync from the Start menu for the download page." 'Info'
        $notified = $latestText
    }
    [pscustomobject]@{ Checked = $checked; Latest = $latestText; Url = $url; NotifiedVersion = $notified } |
        ConvertTo-Json | Set-Content -LiteralPath $UpdateFile -Encoding UTF8
}

# ---------------------------------------------------------------------------
# Move clips from the camera layout into date folders (-Reorganize)
# ---------------------------------------------------------------------------

function Invoke-Reorganize {
    $moved = 0; $skipped = 0
    $touched = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $exts = $AllowedDownload
    $files = @(Get-ChildItem -LiteralPath $DestDir -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $exts -contains $_.Extension.ToUpperInvariant() -and $_.Name -match $ClipNamePattern -and
                       -not ($IncidentFull -and $_.FullName.StartsWith($IncidentFull, [StringComparison]::OrdinalIgnoreCase)) })
    foreach ($f in $files) {
        $rel = $f.FullName.Substring($DestDir.Length).TrimStart('\', '/')
        $segments = @($rel -split '[\\/]')
        # Already in date layout (first folder is a date or Undated): leave it.
        if ($segments.Count -gt 1 -and ($segments[0] -match '^\d{4}-\d{2}-\d{2}$' -or $segments[0] -ieq 'Undated')) { continue }
        $group = Get-ClipGroup $segments[0..([Math]::Max(0, $segments.Count - 2))] $f.Name
        $target = Get-DateTarget $f.Name $group $f.LastWriteTime
        if (-not (Test-SafePath $target)) { $skipped++; continue }
        if (Test-Path -LiteralPath $target) {
            Write-SyncLog "Reorganize: $($f.Name) already exists in $(Split-Path -Parent $target) - left where it is"
            $skipped++
            continue
        }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
        Move-Item -LiteralPath $f.FullName -Destination $target
        [void]$touched.Add($f.DirectoryName)
        $moved++
    }
    Remove-EmptiedFolders $touched
    Write-SyncLog ("Reorganize: moved {0} file(s) into date folders, left {1} where they were" -f $moved, $skipped)
    return [pscustomobject]@{ Moved = $moved; Skipped = $skipped }
}

# ---------------------------------------------------------------------------
# SD card import
# ---------------------------------------------------------------------------

# Drives (or the folder given with -CardPath) that look like a VIOFO card:
# a DCIM folder with Movie or Photo inside.
function Find-SdCards {
    $roots = @()
    if ($CardPath) {
        $p = $CardPath.Trim().Trim('"')
        if ($p -match '^[A-Za-z]:$') { $p += '\' }
        $roots = @($p)
    } else {
        foreach ($d in [IO.DriveInfo]::GetDrives()) {
            try { if (-not $d.IsReady) { continue } } catch { continue }
            if ($d.DriveType -eq [IO.DriveType]::Network -or $d.DriveType -eq [IO.DriveType]::CDRom) { continue }
            $roots += $d.RootDirectory.FullName
        }
    }
    $found = @()
    foreach ($r in $roots) {
        $dcim = Join-Path $r 'DCIM'
        if ((Test-Path -LiteralPath (Join-Path $dcim 'Movie')) -or (Test-Path -LiteralPath (Join-Path $dcim 'Photo'))) {
            $label = ''
            try { $label = ([IO.DriveInfo]::new([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($r)))).VolumeLabel } catch { }
            $found += [pscustomobject]@{ Path = [IO.Path]::GetFullPath($r); Label = $label }
        }
    }
    return $found
}

# Everything on the card that would be imported, in the same shape as the
# camera's file list (so priorities, folders and "already copied" all match).
function Get-CardFiles([string]$Dir, [string]$RemotePath, [string]$LocalPath, [int]$Depth = 0) {
    if ($Depth -gt 6) { return }
    $items = @()
    try { $items = @(Get-ChildItem -LiteralPath $Dir -Force -ErrorAction Stop) } catch { Write-SyncLog "WARNING: Can't read $Dir on the card"; return }
    foreach ($it in $items) {
        if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($it.Attributes -band [IO.FileAttributes]::Hidden -or $it.Attributes -band [IO.FileAttributes]::System) { continue }
        $item = $it.Name
        if ($ReservedNames -contains ($item.Split('.')[0].Trim().ToUpperInvariant()) -or
            $item.StartsWith('.') -or $item.EndsWith('.') -or $item.EndsWith(' ') -or
            $item.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) { continue }
        $target = Join-Path $LocalPath $item
        if (-not (Test-SafePath $target)) { continue }
        if ($it.PSIsContainer) {
            Get-CardFiles $it.FullName "$RemotePath/$item" $target ($Depth + 1)
            continue
        }
        if ($AllowedDownload -notcontains $it.Extension.ToUpperInvariant()) { continue }
        $group = Get-ClipGroup @($RemotePath -split '/') $item
        if ($FolderLayout -eq 'ByDate') {
            $target = Get-DateTarget $item $group $it.LastWriteTime
            if (-not (Test-SafePath $target)) { continue }
        }
        $time = Get-NameTime $item
        if ($null -eq $time) { $time = $it.LastWriteTime }
        [pscustomobject]@{ Name = $item; Source = $it.FullName; Bytes = $it.Length; SourceTime = $it.LastWriteTime
                           Local = $target; Key = "$RemotePath/$item"; Group = $group; Time = $time }
    }
}

# Sorts the card's files into: to copy, already on the PC, deleted on the PC
# earlier (left alone, like Wi-Fi sync), and too old for MaxAgeDays.
function Get-CardPlan([string]$Root) {
    $files = @(Get-CardFiles (Join-Path $Root 'DCIM') '/DCIM' $DestDir)
    $cutoff = $null
    if ($MaxAgeDays -gt 0) { $cutoff = (Get-Date).AddDays(-$MaxAgeDays) }
    $plan = [pscustomobject]@{ Root = $Root; ToCopy = @(); OnPC = 0; DeletedOnPC = 0; DeletedBytes = [int64]0; TooOld = 0; TooBig = 0; Total = $files.Count }
    $copy = New-Object System.Collections.Generic.List[object]
    foreach ($f in $files) {
        if ($null -ne $cutoff -and $f.Group -ne 0 -and $f.Time -lt $cutoff) { $plan.TooOld++; continue }
        if ($f.Bytes -gt $MaxFileBytes) { $plan.TooBig++; continue }
        if (Test-Path -LiteralPath $f.Local) {
            if ((Get-Item -LiteralPath $f.Local).Length -ge $f.Bytes) { $plan.OnPC++; continue }
        } elseif ($script:Seen.Contains($f.Key) -and -not $ImportDeleted) {
            $plan.DeletedOnPC++; $plan.DeletedBytes += $f.Bytes; continue
        }
        $copy.Add($f)
    }
    $plan.ToCopy = @($copy | Sort-Object @{ Expression = { $_.Group } }, @{ Expression = { $_.Time }; Descending = $true })
    return $plan
}

function Get-CardScan {
    $cards = @(Find-SdCards)
    $out = @()
    foreach ($c in $cards) {
        $plan = Get-CardPlan $c.Path
        $newBytes = [int64]0
        foreach ($f in @($plan.ToCopy)) { $newBytes += $f.Bytes }
        $out += [pscustomobject]@{
            Path = $c.Path; Label = $c.Label; Files = $plan.Total
            New = @($plan.ToCopy).Count; NewBytes = $newBytes
            NewLocked = @($plan.ToCopy | Where-Object { $_.Group -eq 0 }).Count
            OnPC = $plan.OnPC; DeletedOnPC = $plan.DeletedOnPC; DeletedBytes = $plan.DeletedBytes; TooOld = $plan.TooOld; TooBig = $plan.TooBig
            FreeBytes = Get-FreeBytes $DestRoot; MaxFolderGB = $MaxFolderGB; MaxAgeDays = $MaxAgeDays
        }
    }
    return [pscustomobject]@{ Cards = $out; DestDir = $DestDir; StorageAvailable = [bool](Test-Path -LiteralPath $DestRoot) }
}

# Copies one file from the card through a .partial file. Returns $true on success.
function Copy-CardFile($F) {
    $tmp = "$($F.Local).partial"
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $F.Local) | Out-Null
    $in = $null; $out = $null
    try {
        $in = [IO.File]::Open($F.Source, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        $out = [IO.File]::Open($tmp, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::Read)
        $in.CopyTo($out, 4MB)
        $out.Close(); $out = $null
        $in.Close(); $in = $null
        if ((Get-Item -LiteralPath $tmp).Length -ne $F.Bytes) { throw 'size does not match the card' }
        (Get-Item -LiteralPath $tmp).LastWriteTime = $F.SourceTime
        Move-Item -LiteralPath $tmp -Destination $F.Local -Force
        return $true
    } catch {
        Write-SyncLog ("  -> FAILED: {0}" -f $_.Exception.Message)
        if ($out) { $out.Dispose() }
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        return $false
    } finally {
        if ($in) { $in.Dispose() }
    }
}

function Invoke-CardImport {
    $script:Progress['Source'] = 'card'
    Set-SyncProgress @{ Phase = 'checking' }
    if (-not (Test-Path -LiteralPath $DestRoot)) {
        Set-SyncProgress @{ Phase = 'storage-missing' }
        return [pscustomobject]@{ Error = "The footage drive ($DestRoot) isn't available." }
    }
    $cards = @(Find-SdCards)
    if ($cards.Count -eq 0) {
        Set-SyncProgress @{ Phase = 'done'; Downloaded = 0; Backlog = 0; CardMissing = $true }
        return [pscustomobject]@{ Error = 'No VIOFO SD card found (looking for a drive with DCIM\Movie or DCIM\Photo).' }
    }
    $card = $cards[0]
    New-Item -ItemType Directory -Force -Path $DestDir | Out-Null
    $plan = Get-CardPlan $card.Path
    $queue = @($plan.ToCopy)
    Write-SyncLog ("SD card import from {0}: {1} to copy, {2} already on this PC, {3} older than {4} days" -f $card.Path, $queue.Count, $plan.OnPC, $plan.TooOld, $MaxAgeDays)
    Invoke-Prune

    $copied = 0; $copiedLocked = 0; $failed = 0; $cardLost = $false
    $script:CopiedBytes = 0
    $copyStart = Get-Date
    Set-SyncProgress @{ Phase = 'copying'; Total = $queue.Count; Index = 0; CopyStarted = $copyStart.ToString('o'); CopiedBytes = 0; Downloaded = 0 }
    $index = 0
    foreach ($f in $queue) {
        if (-not (Test-RoomToDownload)) { break }
        if (-not (Test-Path -LiteralPath $card.Path)) { $cardLost = $true; break }
        $index++
        Set-SyncProgress @{ Index = $index; CurrentFile = $f.Name; Partial = "$($f.Local).partial"; CurrentSize = $f.Bytes; SizeApprox = $false
                            Downloaded = $copied; DownloadedLocked = $copiedLocked; CopiedBytes = $script:CopiedBytes }
        Write-SyncLog "Importing: $($f.Name)"
        if (Copy-CardFile $f) {
            $copied++
            if ($f.Group -eq 0) { $copiedLocked++ }
            $script:CopiedBytes += $f.Bytes
            Add-Seen $f.Key
        } else {
            $failed++
            if (-not (Test-Path -LiteralPath $f.Source)) { $cardLost = $true; Write-SyncLog 'The SD card was removed - stopping.'; break }
        }
    }
    $left = $queue.Count - $copied - $failed
    if ($left -lt 0) { $left = 0 }
    $secs = ((Get-Date) - $copyStart).TotalSeconds
    $avg = 0
    if ($secs -gt 0 -and $script:CopiedBytes -gt 0) { $avg = [Math]::Round($script:CopiedBytes / $secs) }
    Set-SyncProgress @{ Phase = 'finishing' }
    Invoke-Prune
    Write-SyncLog ("SD card import finished: {0} copied ({1:N0} MB, average {2}), {3} failed, {4} not copied" -f $copied, ($script:CopiedBytes / 1MB), (Format-Rate $avg), $failed, $left)
    if ($copied -gt 0) { Set-Content -LiteralPath $LastNewFile -Value (Get-Date -Format o) }
    Set-SyncProgress @{ Phase = 'done'; Downloaded = $copied; DownloadedLocked = $copiedLocked; Backlog = $left; CameraLost = $false
                        StoppedLowSpace = [bool]$script:StopDownloads; CardLost = $cardLost; CopiedBytes = $script:CopiedBytes; AvgBytesPerSec = $avg }
    if ($NotifyCopied -and $copied -gt 0) {
        Send-Notification 'Dashcam card imported' ("Copied {0} clip(s) from the SD card. It's safe to remove the card." -f $copied)
    }
    return [pscustomobject]@{ Card = $card.Path; Copied = $copied; CopiedLocked = $copiedLocked; Failed = $failed; NotCopied = $left
                              CardLost = $cardLost; StoppedLowSpace = [bool]$script:StopDownloads; CopiedBytes = $script:CopiedBytes }
}

if ($Reorganize) {
    try {
        if ($FolderLayout -ne 'ByDate') {
            [pscustomobject]@{ Error = "FolderLayout is '$FolderLayout'. Set it to 'ByDate' first." } | ConvertTo-Json
            exit 1
        }
        Invoke-Reorganize | ConvertTo-Json
        exit 0
    } finally {
        Remove-Item -LiteralPath $YieldFile -Force -ErrorAction SilentlyContinue
        $mutex.ReleaseMutex()
        $mutex.Dispose()
    }
}

if ($ImportCard) {
    if ($ImportScan) {
        Get-CardScan | ConvertTo-Json -Depth 4
        exit 0
    }
    try {
        $res = Invoke-CardImport
        $res | ConvertTo-Json -Depth 3
        if ($res.PSObject.Properties['Error']) { exit 1 }
        exit 0
    } finally {
        Remove-Item -LiteralPath $YieldFile -Force -ErrorAction SilentlyContinue
        $mutex.ReleaseMutex()
        $mutex.Dispose()
    }
}

try {
    $script:QuietProgress = $false
    $prev = Get-ProgressEarly
    if ($prev -and $prev.PSObject.Properties['Source'] -and $prev.Source -eq 'card' -and $prev.Updated -and
        ((Get-Date) - [datetime]$prev.Updated).TotalMinutes -lt 15) { $script:QuietProgress = $true }
    Set-SyncProgress @{ Phase = 'checking' }
    if (-not (Test-Path -LiteralPath $DestRoot)) {
        Write-SyncLog "ERROR: Storage not available ($DestRoot) - is the drive plugged in? Skipping sync."
        Set-SyncProgress @{ Phase = 'storage-missing' }
        exit 1
    }
    New-Item -ItemType Directory -Force -Path $DestDir | Out-Null

    if (-not (Test-CameraOnline)) {
        Set-SyncProgress @{ Phase = 'offline' }
        Invoke-DailyAgePrune
        Invoke-StaleCheck
        Invoke-UpdateCheck
        if ($WatchSeconds -le 0 -or -not (Wait-ForCamera $WatchSeconds)) { exit 0 }
        $script:WaitedForCamera = $true
    }
    $script:QuietProgress = $false
    Set-SyncProgress @{ Phase = 'listing' }

    Write-SyncLog "Camera detected at $CamIP - starting sync (viofo-sync v$ViofoSyncVersion)"
    $script:SyncStarted = Get-Date

    # Partly copied clips are kept so they can be resumed. Clean up leftover
    # header files, and partial clips untouched for 3 days (the camera has
    # probably recorded over them by now).
    $staleCutoff = (Get-Date).AddDays(-3)
    Get-ChildItem -LiteralPath $DestDir -Recurse -File -Filter '*.partial*' -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like '*.hdr' -or $_.LastWriteTime -lt $staleCutoff } |
        Remove-Item -Force -ErrorAction SilentlyContinue

    # Make room first so a full disk doesn't fail the downloads.
    Invoke-Prune

    $script:Downloaded = 0
    $script:Failed = 0
    $downloadedLocked = 0
    $cameraLost = $false
    $start = Get-Date

    $camFiles = @(Get-CamFiles '/DCIM' $DestDir)
    $queue = @(Get-DownloadQueue $camFiles)
    if ($queue.Count -gt 0) { Write-SyncLog ("{0} file(s) to copy (locked first, then newest)" -f $queue.Count) }

    $done = 0
    $index = 0
    $script:CopiedBytes = 0
    $copyStart = Get-Date
    Set-SyncProgress @{ Phase = 'copying'; Total = $queue.Count; Index = 0; CopyStarted = $copyStart.ToString('o'); CopiedBytes = 0 }
    foreach ($f in $queue) {
        if (-not (Test-RoomToDownload)) { break }
        if (Test-YieldRequested) { Write-SyncLog 'Stopping for now so another task can run.'; break }
        $index++
        # The clip's size (from the camera) lets the window show "X of Y MB" and time left.
        $currentSize = Get-RemoteLength $f.Url
        $sizeApprox = $false
        if ($null -eq $currentSize -and $f.ListedBytes) { $currentSize = $f.ListedBytes; $sizeApprox = $true }
        Set-SyncProgress @{ Index = $index; CurrentFile = $f.Name; Partial = "$($f.Local).partial"; CurrentSize = $currentSize; SizeApprox = $sizeApprox
                            Downloaded = $script:Downloaded; DownloadedLocked = $downloadedLocked; CopiedBytes = $script:CopiedBytes }
        if ($f.Refetch) {
            Write-SyncLog "Clip changed on camera since last copy, fetching again: $($f.Name)"
            Remove-Item -LiteralPath "$($f.Local).partial" -Force -ErrorAction SilentlyContinue
        }
        $result = Save-CamFile $f.Url $f.Local $f.Name $f.Key
        if ($result -eq 'ok') {
            $done++
            if ($f.Group -eq 0) { $downloadedLocked++ }
        } elseif ($result -eq 'skipped') {
            $done++
        } elseif (-not (Test-CameraOnline)) {
            # Wi-Fi dropped (engine off, parking mode, driven away): stop trying.
            $cameraLost = $true
            $script:ListingFailed = $true
            Write-SyncLog "Camera went offline - stopping for now."
            break
        } else {
            $done++
        }
    }
    $backlog = $queue.Count - $done
    if ($backlog -lt 0) { $backlog = 0 }
    $copySecs = ((Get-Date) - $copyStart).TotalSeconds
    $avgBps = 0
    if ($script:CopiedBytes -gt 0 -and $copySecs -gt 0) { $avgBps = [Math]::Round($script:CopiedBytes / $copySecs) }

    $secs = [int]((Get-Date) - $start).TotalSeconds
    Write-SyncLog ("Sync completed in {0} seconds ({1} downloaded, {2} failed, {3} waiting)" -f $secs, $script:Downloaded, $script:Failed, $backlog)
    if ($script:CopiedBytes -gt 0) {
        Write-SyncLog ("Copied {0:N0} MB, average {1}" -f ($script:CopiedBytes / 1MB), (Format-Rate $avgBps))
    }
    if ($script:SkippedScope -gt 0) {
        Write-SyncLog ("Left {0} driving/parking clip(s) on the camera (What to copy: locked clips and photos only)" -f $script:SkippedScope)
    }
    if ($script:SkippedOld -gt 0) {
        Write-SyncLog ("Skipped {0} clip(s) on the camera older than MaxAgeDays ({1})" -f $script:SkippedOld, $MaxAgeDays)
    }
    if ($script:SkippedTypes -gt 0) {
        Write-SyncLog ("Ignored {0} file(s) on the camera that are not in DownloadExtensions" -f $script:SkippedTypes)
    }
    if ($script:Downloaded -gt 0) { Set-Content -LiteralPath $LastNewFile -Value (Get-Date -Format o) }
    elseif ($SyncScope -eq 'Locked' -and $script:NewestName) {
        # Locked-only mode copies nothing on most days. New clips on the camera
        # still show it is recording and reachable, so they count as new footage
        # for the "nothing new for N days" notice.
        $prevNewest = ''
        if (Test-Path -LiteralPath $NewestFile) { $prevNewest = [string](Get-Content -LiteralPath $NewestFile -TotalCount 1) }
        if ($script:NewestName -ne $prevNewest) {
            Set-Content -LiteralPath $NewestFile -Value $script:NewestName
            Set-Content -LiteralPath $LastNewFile -Value (Get-Date -Format o)
        }
    }

    # Forget clips the camera has already looped over, so the list stays small.
    if (-not $script:ListingFailed -and $script:OnCamera.Count -gt 0) {
        $keep = @($script:Seen | Where-Object { $script:OnCamera.Contains($_) } | Sort-Object)
        Set-Content -LiteralPath $SeenFile -Value $keep -Encoding UTF8
    }

    # Remember this run for the status window and notifications.
    $prev = Get-RunState
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $todayCopied = $script:Downloaded
    if ($prev -and $prev.TodayDate -eq $today) { $todayCopied += [int]$prev.TodayCopied }
    $run = [pscustomobject]@{
        Time             = (Get-Date).ToString('o')
        Seconds          = $secs
        Downloaded       = $script:Downloaded
        DownloadedLocked = $downloadedLocked
        Failed           = $script:Failed
        Backlog          = $backlog
        CameraLost       = $cameraLost
        StoppedLowSpace  = [bool]$script:StopDownloads
        SkippedOld       = $script:SkippedOld
        SkippedTypes     = $script:SkippedTypes
        SkippedScope     = $script:SkippedScope
        TodayDate        = $today
        TodayCopied      = $todayCopied
        CopiedBytes      = $script:CopiedBytes
        AvgBytesPerSec   = $avgBps
    }
    $run | ConvertTo-Json | Set-Content -LiteralPath $LastRunFile -Encoding UTF8

    Set-SyncProgress @{ Phase = 'finishing'; CurrentFile = $null; Partial = $null }
    Invoke-Prune
    Invoke-StaleCheck
    Set-SyncProgress @{ Phase = 'done'; Downloaded = $script:Downloaded; DownloadedLocked = $downloadedLocked; Backlog = $backlog;
                        CameraLost = $cameraLost; StoppedLowSpace = [bool]$script:StopDownloads; Seconds = $secs; Index = $index;
                        CopiedBytes = $script:CopiedBytes; AvgBytesPerSec = $avgBps }
    Send-SyncNotification $run
    Write-SyncLog '---'
}
finally {
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}
