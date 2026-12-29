<#
.SYNOPSIS
    End-to-end tests for viofo-sync.ps1 against a simulated camera.

.DESCRIPTION
    Needs Python 3 (for tests/mock-camera.py). Runs in Windows PowerShell 5.1
    or PowerShell 7 on Windows, macOS or Linux. Nothing outside a temporary
    folder is touched.

    powershell -ExecutionPolicy Bypass -File .\tests\Test-ViofoSync.ps1
#>
$ErrorActionPreference = 'Stop'

$repo   = Split-Path -Parent $PSScriptRoot
$script = Join-Path $repo 'viofo-sync.ps1'
$mock   = Join-Path $PSScriptRoot 'mock-camera.py'
$port   = 8099
$shell  = (Get-Process -Id $PID).Path

$python = $null
foreach ($p in 'python3', 'python', 'py') {
    $cmd = Get-Command $p -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $python = $cmd.Source; break }
}
if (-not $python) { throw 'Python 3 is needed to run the mock camera.' }

$work = Join-Path ([IO.Path]::GetTempPath()) ("viofo-sync-test-" + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$cam  = Join-Path $work 'camera'
$dest = Join-Path $work 'footage'
$reqLog = Join-Path $work 'requests.log'
New-Item -ItemType Directory -Force -Path $work, $dest | Out-Null
New-Item -ItemType File -Force -Path $reqLog | Out-Null

$script:passed = 0
$script:failed = 0
function Assert([bool]$Condition, [string]$Name) {
    if ($Condition) { Write-Host "  PASS  $Name" -ForegroundColor Green; $script:passed++ }
    else            { Write-Host "  FAIL  $Name" -ForegroundColor Red;   $script:failed++ }
}

function New-CamFile([string]$RelPath, [int]$Bytes) {
    $full = Join-Path $cam $RelPath
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $full) | Out-Null
    $data = New-Object byte[] $Bytes
    (New-Object Random).NextBytes($data)
    [IO.File]::WriteAllBytes($full, $data)
}

function Write-Config([double]$MaxFolderGB, [string]$Extra = '', [string]$Dest = $dest, [int]$Port = $port) {
    $cfg = Join-Path $work 'config.psd1'
    @"
@{
    CamIP        = '127.0.0.1'
    CamPort      = $Port
    DestDir      = '$($Dest -replace "'", "''")'
    MaxFolderGB  = $MaxFolderGB
    MinFreeGB    = 0
    TargetFreeGB = 0
    StaleDays    = 5
    WatchSeconds = 0
$Extra
}
"@ | Set-Content -LiteralPath $cfg -Encoding UTF8
    return $cfg
}

function Invoke-Sync([string]$Config, [switch]$Status, [string[]]$Extra = @()) {
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script, '-ConfigPath', $Config)
    if ($Status) { $argList += '-Status' }
    $argList += $Extra
    $out = & $shell @argList 2>&1 | Out-String
    return [pscustomobject]@{ Output = $out; ExitCode = $LASTEXITCODE }
}

function Get-ClipName([int]$DaysAgo, [string]$Suffix = '0001F') {
    return (Get-Date).AddDays(-$DaysAgo).ToString('yyyy_MMdd_HHmmss') + "_$Suffix.MP4"
}

function Start-MockCamera([string]$Root, [int]$Port, [int]$DropAfter = 0) {
    $a = @("`"$mock`"", "`"$Root`"", $Port, "`"$reqLog`"")
    if ($DropAfter -gt 0) { $a += $DropAfter }
    $spArgs = @{ FilePath = $python; ArgumentList = $a; PassThru = $true }
    if ([Environment]::OSVersion.Platform -eq 'Win32NT') { $spArgs.WindowStyle = 'Hidden' }
    $p = Start-Process @spArgs
    Start-Sleep -Seconds 2
    return $p
}

function Get-Progress {
    $f = Join-Path $env:LOCALAPPDATA 'viofo-sync/progress.json'
    if (Test-Path $f) { return (Get-Content $f -Raw | ConvertFrom-Json) }
    return $null
}

function Get-LastRun {
    $f = Join-Path $env:LOCALAPPDATA 'viofo-sync/last-run.json'
    if (Test-Path $f) { return (Get-Content $f -Raw | ConvertFrom-Json) }
    return $null
}

function Get-Footage([string]$Filter = '*') {
    return @(Get-ChildItem -LiteralPath $dest -Recurse -File -Filter $Filter | ForEach-Object { $_.Name })
}

# Keep state (log, downloaded list) inside the temp folder.
$savedEnv = @{ LOCALAPPDATA = $env:LOCALAPPDATA; APPDATA = $env:APPDATA }
$env:LOCALAPPDATA = Join-Path $work 'state'
$env:APPDATA      = Join-Path $work 'appdata'

$server = $null
try {
    # Camera contents: 3 MB clips, both VIOFO name styles, a locked clip,
    # a parking clip and a photo.
    foreach ($t in '080000', '081000', '082000', '083000', '084000') { New-CamFile "DCIM/Movie/2026_1220_${t}_0001F.MP4" 3000000 }
    New-CamFile 'DCIM/Movie/20261228090000_000002F.MP4' 3000000
    New-CamFile 'DCIM/Movie/20261228091000_000003F.MP4' 3000000
    New-CamFile 'DCIM/Movie/RO/2026_1201_120000_0003F.MP4' 3000000
    New-CamFile 'DCIM/Movie/Parking/2026_1215_220000_0004P.MP4' 3000000
    New-CamFile 'DCIM/Photo/2026_1228_090500_0001F.JPG' 50000

    # Hostile entries a fake camera could list. Never written to disk here.
    @('desktop.ini|200', 'invoice.lnk|300', 'update.exe|5000', 'photo.url|100', 'NUL.MP4|1000',
      'COM1.JPG|1000', '.hidden.MP4|1000') |
        Set-Content -LiteralPath (Join-Path $cam 'DCIM/Movie/_virtual.txt')

    # Things already in the footage folder that must never be touched.
    New-Item -ItemType Directory -Force -Path (Join-Path $dest 'My empty folder') | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $dest 'holiday.MP4'), (New-Object byte[] 4000000))

    $spArgs = @{ FilePath = $python; ArgumentList = @("`"$mock`"", "`"$cam`"", $port, "`"$reqLog`""); PassThru = $true }
    if ([Environment]::OSVersion.Platform -eq 'Win32NT') { $spArgs.WindowStyle = 'Hidden' }
    $server = Start-Process @spArgs
    Start-Sleep -Seconds 2

    Write-Host "`nStatus on an empty footage folder"
    $cfg = Write-Config 0
    $r = Invoke-Sync $cfg -Status
    Assert ($r.ExitCode -eq 0 -and $r.Output -match 'No clips yet') 'status works with no clips'
    Assert ($r.Output -match '1 video file\(s\) without a VIOFO-style name') 'status reports ignored non-VIOFO videos'

    Write-Host "`nFirst sync (no size limit)"
    $r = Invoke-Sync $cfg
    Assert ($r.ExitCode -eq 0) 'exit code 0'
    Assert ((Get-Footage '*.MP4').Count -eq 10) 'all 9 clips downloaded (plus holiday.MP4)'
    Assert ((Get-Footage '*.JPG').Count -eq 1) 'photo downloaded'
    Assert (Test-Path (Join-Path $dest 'Movie/RO/2026_1201_120000_0003F.MP4')) 'camera folder layout kept'
    Assert (@(Get-ChildItem $dest -Recurse -Filter '*.partial').Count -eq 0) 'no .partial files left'
    $camBytes = [IO.File]::ReadAllBytes((Join-Path $cam 'DCIM/Movie/20261228091000_000003F.MP4'))
    $pcBytes  = [IO.File]::ReadAllBytes((Join-Path $dest 'Movie/20261228091000_000003F.MP4'))
    Assert ([Convert]::ToBase64String($camBytes) -eq [Convert]::ToBase64String($pcBytes)) 'downloaded clip matches camera byte for byte'

    Write-Host "`nFile-type allowlist"
    $all = Get-Footage
    foreach ($bad in 'desktop.ini', 'invoice.lnk', 'update.exe', 'photo.url', 'NUL.MP4', 'COM1.JPG', '.hidden.MP4') {
        Assert ($all -notcontains $bad) "refused $bad"
    }
    Assert ($r.Output -match 'Ignored 4 file\(s\)') 'logged the ignored file types'
    $cfgBad = Write-Config 0 "    DownloadExtensions = @('.MP4', '.LNK')"
    $r = Invoke-Sync $cfgBad
    Assert ($r.ExitCode -eq 1 -and $r.Output -match "'.LNK' is not allowed") 'dangerous type in config is rejected'
    $cfg = Write-Config 0

    Write-Host "`nSize limit (about 21 MB, 27 MB of clips)"
    $cfg = Write-Config 0.02
    $r = Invoke-Sync $cfg
    $left = Get-Footage '*.MP4'
    Assert ($left -contains '2026_1201_120000_0003F.MP4') 'locked RO clip kept'
    Assert ($left -contains 'holiday.MP4') 'non-VIOFO video never deleted'
    Assert ($left -notcontains '2026_1215_220000_0004P.MP4') 'oldest unlocked clip (parking) deleted first'
    Assert ($left -notcontains '2026_1220_080000_0001F.MP4') 'next oldest clip deleted'
    Assert ($left -contains '20261228091000_000003F.MP4') 'newest clip kept'
    Assert (Test-Path (Join-Path $dest 'My empty folder')) 'unrelated empty folder kept'

    Write-Host "`nSecond sync"
    $r = Invoke-Sync $cfg
    Assert ($r.Output -match '\(0 downloaded, 0 failed') 'deleted clips are not downloaded again'

    Write-Host "`nCamera records a new clip; an old one loops off the card"
    New-CamFile 'DCIM/Movie/20261228092000_000004F.MP4' 3000000
    Remove-Item -LiteralPath (Join-Path $cam 'DCIM/Movie/2026_1220_080000_0001F.MP4')
    $r = Invoke-Sync $cfg
    Assert ($r.Output -match 'Downloading: 20261228092000_000004F.MP4') 'new clip downloaded'

    Write-Host "`nClip was copied while still recording"
    $grow = Join-Path $cam 'DCIM/Movie/20261228092000_000004F.MP4'
    $fs = [IO.File]::Open($grow, 'Append'); $fs.Write((New-Object byte[] 500000), 0, 500000); $fs.Close()
    $r = Invoke-Sync $cfg
    Assert ($r.Output -match 'fetching again: 20261228092000_000004F.MP4') 'grown clip fetched again'
    Assert ((Get-Item (Join-Path $dest 'Movie/20261228092000_000004F.MP4')).Length -eq (Get-Item $grow).Length) 'local copy is now complete'

    Write-Host "`nFile size cap"
    $cfg = Write-Config 0.02 "    MaxFileGB = 0.004"
    New-CamFile 'DCIM/Movie/20261228093000_000005F.MP4' 6000000
    Add-Content -LiteralPath (Join-Path $cam 'DCIM/Movie/_virtual.txt') -Value '20261228094000_000006F.MP4|9000000|nolen'
    $r = Invoke-Sync $cfg
    Assert ((Get-Footage) -notcontains '20261228093000_000005F.MP4') 'oversized clip (size reported) skipped'
    Assert ((Get-Footage) -notcontains '20261228094000_000006F.MP4') 'oversized clip (no size reported) skipped'
    Assert (@(Get-ChildItem $dest -Recurse -Filter '*.partial').Count -eq 0) 'no partial left behind'
    Assert ($r.Output -match 'SKIPPED: larger than MaxFileGB') 'size skip logged'

    Write-Host "`nOlder curl mode (checks the size before downloading)"
    New-CamFile 'DCIM/Movie/20261228095000_000007F.MP4' 1000000
    $env:VIOFO_SYNC_TEST_OLD_CURL = '1'
    try { $r = Invoke-Sync $cfg } finally { Remove-Item Env:VIOFO_SYNC_TEST_OLD_CURL }
    Assert ((Get-Footage) -contains '20261228095000_000007F.MP4') 'normal clip still downloads'
    Assert ($r.Output -match 'did not report the file size') 'clip without a reported size skipped'

    Write-Host "`nLow disk space"
    $cfg = Write-Config 0.02 "    ReserveGB = 1000000"
    New-CamFile 'DCIM/Movie/20261228096000_000008F.MP4' 1000000
    $before = @(Get-Footage).Count
    $r = Invoke-Sync $cfg
    Assert ($r.Output -match 'Stopping downloads for this run') 'downloads stop below the reserve'
    Assert ((Get-Footage) -notcontains '20261228096000_000008F.MP4') 'nothing downloaded while low on space'
    Assert (@(Get-Footage).Count -eq $before) 'no clips deleted because of the reserve alone'
    $cfg = Write-Config 0.02

    Write-Host "`nAge limit (MaxAgeDays = 30)"
    $cfg = Write-Config 0 "    MaxAgeDays = 30"
    $oldLocal  = Get-ClipName 45 'A001F'
    $oldLocked = Get-ClipName 60 'A002F'
    [IO.File]::WriteAllBytes((Join-Path $dest "Movie/$oldLocal"), (New-Object byte[] 1000))
    [IO.File]::WriteAllBytes((Join-Path $dest "Movie/RO/$oldLocked"), (New-Object byte[] 1000))
    $oldOnCam = Get-ClipName 40 'A003F'
    $newOnCam = Get-ClipName 2 'A004F'
    New-CamFile "DCIM/Movie/$oldOnCam" 1000000
    New-CamFile "DCIM/Movie/$newOnCam" 1000000
    $r = Invoke-Sync $cfg
    $now = Get-Footage
    Assert ($now -notcontains $oldLocal) 'clip older than 30 days deleted'
    Assert ($now -contains $oldLocked) 'old locked (RO) clip kept'
    Assert ($now -contains 'holiday.MP4') 'non-VIOFO video kept'
    Assert ($now -notcontains $oldOnCam) 'old clip on the camera not downloaded'
    Assert ($now -contains $newOnCam) 'recent clip downloaded'
    Assert ($r.Output -match 'Skipped 1 clip\(s\) on the camera older than MaxAgeDays') 'skipped old clip logged'
    $st = Invoke-Sync $cfg -Status
    Assert ($st.Output -match 'Max age:\s+30 days') 'status shows the age limit'

    Write-Host "`nStatus and check output"
    $r = Invoke-Sync $cfg -Extra @('-StatusJson', '-SkipCamera')
    $st = $r.Output | ConvertFrom-Json
    Assert ($st.ClipCount -gt 0 -and $st.DestDir -and $st.Version) 'status JSON has clip count, folder and version'
    Assert ($null -ne $st.LastRun -and $null -ne $st.LastRun.Backlog) 'status JSON includes the last run and backlog'
    $r = Invoke-Sync $cfg -Extra @('-CheckJson')
    $ck = $r.Output | ConvertFrom-Json
    # Exit code isn't checked here: on a test machine without the scheduled
    # task, Check setup rightly reports that as a problem.
    Assert (@($ck | Where-Object { $_.Name -eq 'Camera' -and $_.Result -eq 'OK' }).Count -eq 1) 'check finds the camera'
    Assert (@($ck | Where-Object { $_.Name -eq 'Footage folder' -and $_.Result -eq 'OK' }).Count -eq 1) 'check confirms the footage folder'

    Write-Host "`nSafety"
    $requests = Get-Content -LiteralPath $reqLog
    Assert (@($requests | Where-Object { $_ -match '\?' }).Count -eq 0) 'never requested a ?del= (delete) link'
    Assert (@($requests | Where-Object { $_ -match '^(GET|HEAD) /(\s|$)' }).Count -eq 0) 'never followed the parent-folder link'

    Write-Host "`nCamera offline"
    Stop-Process -Id $server.Id -Force; $server = $null
    Start-Sleep -Milliseconds 500
    $old1 = Get-ClipName 50 'B001F'
    [IO.File]::WriteAllBytes((Join-Path $dest "Movie/$old1"), (New-Object byte[] 1000))
    $r = Invoke-Sync $cfg
    Assert ($r.ExitCode -eq 0 -and $r.Output -notmatch 'starting sync') 'exits quietly when the camera is away'
    Assert ((Get-Progress).Phase -eq 'offline') 'live progress says the camera was not found'

    $r = Invoke-Sync $cfg -Extra @('-CheckJson')
    $ck = $r.Output | ConvertFrom-Json
    $camCheck = @($ck | Where-Object { $_.Name -eq 'Camera' })[0]
    Assert ($r.ExitCode -eq 2 -and $camCheck.Result -eq 'Problem' -and @($camCheck.Hints).Count -ge 3) 'check explains an unreachable camera'
    $r = Invoke-Sync $cfg -Extra @('-Check')
    Assert ($r.Output -match '\[FAIL\] Camera' -and $r.Output -match 'engine running') 'plain-text check lists hints'

    Write-Host "`nAge limit while the camera is away (once a day)"
    Assert ((Get-Footage) -notcontains $old1) 'old clip deleted on an offline run'
    $old2 = Get-ClipName 50 'B002F'
    [IO.File]::WriteAllBytes((Join-Path $dest "Movie/$old2"), (New-Object byte[] 1000))
    $r = Invoke-Sync $cfg
    Assert ((Get-Footage) -contains $old2) 'no second scan within 24 hours'

    Write-Host "`nDownload order and an interrupted sync"
    $cam2 = Join-Path $work 'camera2'
    $dest2 = Join-Path $work 'footage2'
    New-Item -ItemType Directory -Force -Path $dest2 | Out-Null
    $roOld    = Get-ClipName 6 'C001F'
    $drive1   = Get-ClipName 3 'C002F'
    $drive2   = Get-ClipName 2 'C003F'
    $drive3   = Get-ClipName 1 'C004F'
    $parkNew  = (Get-Date).AddHours(-1).ToString('yyyy_MMdd_HHmmss') + '_C005P.MP4'
    foreach ($pair in @(@("Movie/RO/$roOld"), @("Movie/$drive1"), @("Movie/$drive2"), @("Movie/$drive3"), @("Movie/Parking/$parkNew"))) {
        $full = Join-Path $cam2 "DCIM/$($pair[0])"
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $full) | Out-Null
        [IO.File]::WriteAllBytes($full, (New-Object byte[] 200000))
    }
    New-Item -ItemType Directory -Force -Path (Join-Path $cam2 'DCIM/Photo') | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $cam2 "DCIM/Photo/$((Get-ClipName 0 'C006F') -replace '\.MP4$', '.JPG')"), (New-Object byte[] 1000))
    $port2 = $port + 1
    $server = Start-MockCamera $cam2 $port2 3      # Wi-Fi "drops" after 3 files
    $cfg2 = Write-Config 0 '' $dest2 $port2
    $r = Invoke-Sync $cfg2
    $got = @(Get-ChildItem -LiteralPath $dest2 -Recurse -File | ForEach-Object { $_.Name })
    Assert ($got.Count -eq 3) 'copied 3 files before the camera went away'
    Assert ($got -contains $roOld) 'locked clip copied first, even though it is oldest'
    Assert ($got -contains $drive3 -and $got -contains $drive2) 'then the newest driving clips'
    Assert ($got -notcontains $drive1 -and $got -notcontains $parkNew) 'older driving and parking clips left for next time'
    $lr = Get-LastRun
    Assert ($lr.CameraLost -eq $true -and $lr.Backlog -eq 3 -and $lr.Downloaded -eq 3 -and $lr.DownloadedLocked -eq 1) 'last run records camera lost, 3 waiting, 1 locked copied'
    Assert ($r.Output -match 'Camera went offline - stopping') 'stops instead of retrying every file'
    $pg = Get-Progress
    Assert ($pg.CopiedBytes -eq 600000 -and $pg.AvgBytesPerSec -gt 0 -and $lr.AvgBytesPerSec -gt 0) 'progress and last run record bytes copied and average speed'
    Assert ($pg.Phase -eq 'done' -and $pg.Downloaded -eq 3 -and $pg.Backlog -eq 3 -and $pg.CameraLost -eq $true -and $pg.Total -eq 6) 'live progress ends as done with copied, waiting and total'

    Write-Host "`nNext trip finishes the backlog"
    $server = Start-MockCamera $cam2 $port2
    $r = Invoke-Sync $cfg2
    $got = @(Get-ChildItem -LiteralPath $dest2 -Recurse -File | ForEach-Object { $_.Name })
    Assert ($got.Count -eq 6) 'all 6 files present after the next trip'
    Assert ($r.Output -match 'Saved to .+ \(\d+ MB at [\d.,]+ MB/s\)' -and $r.Output -match 'average [\d.,]+ MB/s') 'log shows each file speed and the average'
    $lr = Get-LastRun
    Assert ($lr.Backlog -eq 0 -and $lr.CameraLost -eq $false -and $lr.Downloaded -eq 3 -and $lr.TodayCopied -ge 6) 'backlog cleared, today count adds up'
    Assert ((Get-Progress).CurrentSize -eq 1000) 'progress records the size of the clip being copied (last: the 1000-byte photo)'

    Write-Host "`nDate folders (FolderLayout = ByDate)"
    if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue; $server = $null }
    $cam3 = Join-Path $work 'camera3'
    $dest3 = Join-Path $work 'footage3'
    New-Item -ItemType Directory -Force -Path $dest3 | Out-Null
    $d1 = (Get-Date).AddDays(-2); $d2 = (Get-Date).AddDays(-1)
    $lockedName = $d1.ToString('yyyy_MMdd_HHmmss') + '_D001F.MP4'
    $driveName  = $d2.ToString('yyyy_MMdd_HHmmss') + '_D002F.MP4'
    $driveRear  = $d2.ToString('yyyy_MMdd_HHmmss') + '_D002R.MP4'
    $parkName   = $d2.AddHours(1).ToString('yyyy_MMdd_HHmmss') + '_D003P.MP4'
    $photoName  = $d2.ToString('yyyy_MMdd_HHmmss') + '_D004F.JPG'
    foreach ($rel in @("Movie/RO/$lockedName", "Movie/$driveName", "Movie/$driveRear", "Movie/Parking/$parkName", "Photo/$photoName")) {
        $full = Join-Path $cam3 "DCIM/$rel"
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $full) | Out-Null
        [IO.File]::WriteAllBytes($full, (New-Object byte[] 300000))
    }
    '{"tag_name":"v9.9.9","html_url":"https://github.com/PreBurntToast/viofo-sync-windows/releases/tag/v9.9.9"}' |
        Set-Content -LiteralPath (Join-Path $cam3 'latest.json') -Encoding ASCII
    $port3 = $port + 2
    $server = Start-MockCamera $cam3 $port3
    $incidents = Join-Path $dest3 'My incidents'
    New-Item -ItemType Directory -Force -Path $incidents | Out-Null
    $savedIncident = (Get-Date).AddDays(-90).ToString('yyyy_MMdd_HHmmss') + '_I001F.MP4'
    [IO.File]::WriteAllBytes((Join-Path $incidents $savedIncident), (New-Object byte[] 5000000))
    $cfg3 = Write-Config 0 "    FolderLayout = 'ByDate'`r`n    IncidentDir = '$($incidents -replace "'", "''")'`r`n    MaxAgeDays = 30" $dest3 $port3
    $r = Invoke-Sync $cfg3
    $day1 = $d1.ToString('yyyy-MM-dd'); $day2 = $d2.ToString('yyyy-MM-dd')
    Assert (Test-Path (Join-Path $dest3 "$day1/Locked/$lockedName")) 'locked clip goes to <date>\Locked'
    Assert ((Test-Path (Join-Path $dest3 "$day2/Driving/$driveName")) -and (Test-Path (Join-Path $dest3 "$day2/Driving/$driveRear"))) 'front and rear clips go to <date>\Driving'
    Assert (Test-Path (Join-Path $dest3 "$day2/Parking/$parkName")) 'parking clip goes to <date>\Parking'
    Assert (Test-Path (Join-Path $dest3 "$day2/Photos/$photoName")) 'photo goes to <date>\Photos'
    Assert (-not (Test-Path (Join-Path $dest3 'Movie'))) 'no camera-style Movie folder created'
    Assert (Test-Path (Join-Path $incidents $savedIncident)) 'saved incident older than MaxAgeDays is never deleted'
    $st = (Invoke-Sync $cfg3 -Extra @('-StatusJson', '-SkipCamera')).Output | ConvertFrom-Json
    Assert ($st.ClipCount -eq 4 -and $st.LockedCount -eq 1 -and $st.FolderLayout -eq 'ByDate') 'status counts date-layout clips and locked clips, not incidents'

    Write-Host "`nSize limit in date folders removes emptied day folders"
    $cfg3b = Write-Config 0.0008 "    FolderLayout = 'ByDate'`r`n    IncidentDir = '$($incidents -replace "'", "''")'" $dest3 $port3
    $r = Invoke-Sync $cfg3b
    Assert (Test-Path (Join-Path $dest3 "$day1/Locked/$lockedName")) 'locked clip kept in date layout'
    Assert (-not (Test-Path (Join-Path $dest3 "$day2/Driving"))) 'emptied Driving folder removed'
    Assert (Test-Path (Join-Path $incidents $savedIncident)) 'incident untouched by the size limit'

    Write-Host "`nMove existing footage into date folders"
    $dest4 = Join-Path $work 'footage4'
    foreach ($rel in @("Movie/RO/$lockedName", "Movie/$driveName", "Movie/Parking/$parkName", "Photo/$photoName")) {
        $full = Join-Path $dest4 $rel
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $full) | Out-Null
        [IO.File]::WriteAllBytes($full, (New-Object byte[] 1000))
    }
    [IO.File]::WriteAllBytes((Join-Path $dest4 'notes.MP4'), (New-Object byte[] 10))
    $cfg4 = Write-Config 0 "    FolderLayout = 'ByDate'" $dest4 $port3
    $r = Invoke-Sync $cfg4 -Extra @('-Reorganize')
    $ro = $r.Output.Substring($r.Output.IndexOf('{')) | ConvertFrom-Json
    Assert ($ro.Moved -eq 4 -and $ro.Skipped -eq 0) 'moved all 4 clips'
    Assert ((Test-Path (Join-Path $dest4 "$day1/Locked/$lockedName")) -and (Test-Path (Join-Path $dest4 "$day2/Parking/$parkName")) -and (Test-Path (Join-Path $dest4 "$day2/Photos/$photoName"))) 'RO, Parking and Photo mapped to Locked, Parking and Photos'
    Assert (-not (Test-Path (Join-Path $dest4 'Movie')) -and -not (Test-Path (Join-Path $dest4 'Photo'))) 'old camera folders removed once empty'
    Assert (Test-Path (Join-Path $dest4 'notes.MP4')) 'files without a VIOFO-style name left alone'
    $r = Invoke-Sync (Write-Config 0 '' $dest4 $port3) -Extra @('-Reorganize')
    # (Windows PowerShell 5.1 writes the apostrophes in JSON as \u0027, so match the words.)
    Assert ($r.ExitCode -eq 1 -and $r.Output -match "Set it to") 'refuses to reorganize while the camera layout is selected'

    Write-Host "`nCamera finder"
    $r = Invoke-Sync (Join-Path $work 'no-such-config.psd1') -Extra @('-FindCamera', '-ScanPrefix', '127.0.0', '-ScanPort', "$port3")
    $fc = $r.Output | ConvertFrom-Json
    Assert (@($fc.Found | Where-Object { $_.IP -eq '127.0.0.1' -and $_.Port -eq $port3 }).Count -eq 1) 'finds the camera without any settings'

    Write-Host "`nUpdate check (opt-in)"
    $cfg5 = Write-Config 0 "    FolderLayout = 'ByDate'`r`n    CheckForUpdates = `$true" $dest3 ($port3 + 50)
    $env:VIOFO_SYNC_TEST_UPDATE_URL = "http://127.0.0.1:$port3/latest.json"
    $env:VIOFO_SYNC_TEST_UPDATE_NOW = '1'
    try { $r = Invoke-Sync $cfg5 } finally { Remove-Item Env:VIOFO_SYNC_TEST_UPDATE_URL; Remove-Item Env:VIOFO_SYNC_TEST_UPDATE_NOW }
    $st = (Invoke-Sync $cfg5 -Extra @('-StatusJson', '-SkipCamera')).Output | ConvertFrom-Json
    Assert ($st.Update.Available -eq $true -and $st.Update.Latest -eq '9.9.9' -and $st.Update.Url -like 'https://github.com/PreBurntToast/viofo-sync-windows/*') 'finds a newer release and its page'
    $ck = (Invoke-Sync $cfg5 -Extra @('-CheckJson')).Output | ConvertFrom-Json
    Assert (@($ck | Where-Object { $_.Name -eq 'Updates' -and $_.Result -eq 'Warning' -and $_.Detail -match '9\.9\.9' }).Count -eq 1) 'Check setup mentions the new version'
    $reqs = Get-Content -LiteralPath $reqLog
    Assert (@($reqs | Where-Object { $_ -match 'latest\.json' }).Count -eq 1) 'checked once'
    $env:VIOFO_SYNC_TEST_UPDATE_URL = "http://127.0.0.1:$port3/latest.json"
    try { $r = Invoke-Sync $cfg5 } finally { Remove-Item Env:VIOFO_SYNC_TEST_UPDATE_URL }
    $reqs = Get-Content -LiteralPath $reqLog
    Assert (@($reqs | Where-Object { $_ -match 'latest\.json' }).Count -eq 1) 'not checked again within a week'
    $env:VIOFO_SYNC_TEST_UPDATE_URL = "http://127.0.0.1:$port3/latest.json"
    $env:VIOFO_SYNC_TEST_UPDATE_NOW = '1'
    try { $r = Invoke-Sync (Write-Config 0 "    FolderLayout = 'ByDate'" $dest3 ($port3 + 50)) } finally { Remove-Item Env:VIOFO_SYNC_TEST_UPDATE_URL; Remove-Item Env:VIOFO_SYNC_TEST_UPDATE_NOW }
    $reqs = Get-Content -LiteralPath $reqLog
    Assert (@($reqs | Where-Object { $_ -match 'latest\.json' }).Count -eq 1) 'never checks when the setting is off'

    Write-Host "`nA camera that refuses HEAD requests (like some real VIOFO firmware)"
    if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue; $server = $null }
    $cam6 = Join-Path $work 'camera6'
    $dest6 = Join-Path $work 'footage6'
    New-Item -ItemType Directory -Force -Path (Join-Path $cam6 'DCIM/Movie'), $dest6 | Out-Null
    $nh = (Get-Date).AddHours(-2).ToString('yyyy_MMdd_HHmmss') + '_N001F.MP4'
    [IO.File]::WriteAllBytes((Join-Path $cam6 "DCIM/Movie/$nh"), (New-Object byte[] 3000000))
    $port6 = $port + 6
    $env:MOCK_NO_HEAD = '1'
    try { $server = Start-MockCamera $cam6 $port6 } finally { Remove-Item Env:MOCK_NO_HEAD }
    $cfg6 = Write-Config 0 '' $dest6 $port6
    $r = Invoke-Sync $cfg6
    Assert (Test-Path (Join-Path $dest6 "Movie/$nh")) 'clip still downloads'
    $pg = Get-Progress
    Assert ($pg.CurrentSize -eq 2097152 -and $pg.SizeApprox -eq $true) 'clip size taken from the file list (approximate)'
    Assert (@(Get-ChildItem -LiteralPath $dest6 -Recurse -File | Where-Object { $_.Name -like '*.hdr' -or $_.Name -like '*.partial*' }).Count -eq 0) 'no header or partial files left behind'
    $fs = [IO.File]::Open((Join-Path $cam6 "DCIM/Movie/$nh"), 'Append'); $fs.Write((New-Object byte[] 3000000), 0, 3000000); $fs.Close()
    $r = Invoke-Sync $cfg6
    Assert ($r.Output -match 'fetching again' -and (Get-Item (Join-Path $dest6 "Movie/$nh")).Length -eq 6000000) 'a grown clip is still fetched again, using the file list size'
    Write-Host "`nWhat to copy: only locked clips and photos"
    if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue; $server = $null }
    $cam7 = Join-Path $work 'camera7'
    $dest7 = Join-Path $work 'footage7'
    New-Item -ItemType Directory -Force -Path $dest7 | Out-Null
    $t7 = (Get-Date).AddHours(-3)
    $lk7 = $t7.ToString('yyyy_MMdd_HHmmss') + '_L001F.MP4'
    $dr7 = $t7.AddMinutes(1).ToString('yyyy_MMdd_HHmmss') + '_D001F.MP4'
    $pk7 = $t7.AddMinutes(2).ToString('yyyy_MMdd_HHmmss') + '_P001P.MP4'
    $ph7 = $t7.AddMinutes(3).ToString('yyyy_MMdd_HHmmss') + '_F001F.JPG'
    foreach ($rel in @("Movie/RO/$lk7", "Movie/$dr7", "Movie/Parking/$pk7", "Photo/$ph7")) {
        $full = Join-Path $cam7 "DCIM/$rel"
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $full) | Out-Null
        [IO.File]::WriteAllBytes($full, (New-Object byte[] 200000))
    }
    $port7 = $port + 7
    $server = Start-MockCamera $cam7 $port7
    $cfg7 = Write-Config 0 "    SyncScope = 'Locked'" $dest7 $port7
    $r = Invoke-Sync $cfg7
    Assert ($r.ExitCode -eq 0) 'locked-only sync runs'
    Assert ((Test-Path (Join-Path $dest7 "Movie/RO/$lk7")) -and (Test-Path (Join-Path $dest7 "Photo/$ph7"))) 'locked clip and photo copied'
    Assert (-not (Test-Path (Join-Path $dest7 "Movie/$dr7")) -and -not (Test-Path (Join-Path $dest7 "Movie/Parking/$pk7"))) 'driving and parking clips left on the camera'
    Assert ($r.Output -match 'Left 2 driving/parking clip') 'log says what was left on the camera'
    $lr = Get-LastRun
    Assert ($lr.Backlog -eq 0) 'left-behind clips are not counted as waiting'
    $r = Invoke-Sync $cfg7 -Status -Extra @('-StatusJson')
    Assert ($r.Output -match '"SyncScope"\s*:\s*"Locked"') 'status reports the setting'
    $newFlag = Join-Path $env:LOCALAPPDATA 'viofo-sync/last-new-footage'
    Remove-Item -LiteralPath $newFlag -Force -ErrorAction SilentlyContinue
    $dr7b = $t7.AddMinutes(5).ToString('yyyy_MMdd_HHmmss') + '_D002F.MP4'
    [IO.File]::WriteAllBytes((Join-Path $cam7 "DCIM/Movie/$dr7b"), (New-Object byte[] 200000))
    $r = Invoke-Sync $cfg7
    Assert (Test-Path -LiteralPath $newFlag) 'new driving clips on the camera keep the "nothing new" notice quiet'
    $cfg7b = Write-Config 0 "    SyncScope = 'Everything'" $dest7 $port7
    $r = Invoke-Sync $cfg7b
    Assert (Test-Path (Join-Path $dest7 "Movie/$dr7")) 'an unknown value falls back to copying everything'
    Write-Host "`nWatching for the camera between scheduled runs"
    if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue; $server = $null }
    $dest8 = Join-Path $work 'footage8'
    New-Item -ItemType Directory -Force -Path $dest8 | Out-Null
    Remove-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'viofo-sync/downloaded.txt') -Force -ErrorAction SilentlyContinue   # clips copied to footage7 earlier
    $cfg8 = Write-Config 0 '' $dest8 $port7
    (Get-Content -LiteralPath $cfg8) -replace 'WatchSeconds = 0', 'WatchSeconds = 25' | Set-Content -LiteralPath $cfg8
    $job = Start-Job -ScriptBlock {
        param($py, $mk, $root, $pt, $lg)
        Start-Sleep -Seconds 6
        $spArgs = @{ FilePath = $py; ArgumentList = @("`"$mk`"", "`"$root`"", $pt, "`"$lg`""); PassThru = $true }
        if ([Environment]::OSVersion.Platform -eq 'Win32NT') { $spArgs.WindowStyle = 'Hidden' }
        (Start-Process @spArgs).Id
    } -ArgumentList $python, $mock, $cam7, $port7, $reqLog
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-Sync $cfg8
    $took = $sw.Elapsed.TotalSeconds
    Assert ((Test-Path (Join-Path $dest8 "Movie/$dr7")) -and $r.Output -match 'Camera detected') 'a camera that appears during the watch is synced right away'
    Assert ($took -lt 22) "sync starts within seconds of the camera appearing ($([int]$took) s)"
    $lateId = Receive-Job $job -Wait -AutoRemoveJob
    if ($lateId) { Stop-Process -Id $lateId -Force -ErrorAction SilentlyContinue }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    (Get-Content -LiteralPath $cfg8) -replace 'WatchSeconds = 25', 'WatchSeconds = 4' | Set-Content -LiteralPath $cfg8
    (Get-Content -LiteralPath $cfg8) -replace "CamPort      = $port7", "CamPort      = $($port7 + 50)" | Set-Content -LiteralPath $cfg8
    $r = Invoke-Sync $cfg8
    Assert ($r.ExitCode -eq 0 -and $sw.Elapsed.TotalSeconds -ge 4 -and $sw.Elapsed.TotalSeconds -lt 15) 'with no camera, a run watches for WatchSeconds and exits quietly'
    Write-Host "`nResuming a clip that was cut off mid-copy"
    if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue; $server = $null }
    $cam9 = Join-Path $work 'camera9'
    $dest9 = Join-Path $work 'footage9'
    New-Item -ItemType Directory -Force -Path (Join-Path $cam9 'DCIM/Movie'), $dest9 | Out-Null
    $rs = (Get-Date).AddHours(-1).ToString('yyyy_MMdd_HHmmss') + '_R001F.MP4'
    $rsBytes = New-Object byte[] 3000000
    (New-Object Random 9).NextBytes($rsBytes)
    [IO.File]::WriteAllBytes((Join-Path $cam9 "DCIM/Movie/$rs"), $rsBytes)
    $port9 = $port + 9
    $cfg9 = Write-Config 0 '' $dest9 $port9
    $env:MOCK_CUT_AFTER = '1000000'
    try { $server = Start-MockCamera $cam9 $port9 } finally { Remove-Item Env:MOCK_CUT_AFTER }
    $r = Invoke-Sync $cfg9
    $part = Join-Path $dest9 "Movie/$rs.partial"
    Assert ((Test-Path -LiteralPath $part) -and (Get-Item -LiteralPath $part).Length -eq 1000000) 'a cut-off copy keeps its partial file'
    Assert ($r.Output -match 'Interrupted after') 'log says the copy was interrupted'
    Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue
    $server = Start-MockCamera $cam9 $port9
    Remove-Item -LiteralPath $reqLog -Force -ErrorAction SilentlyContinue
    $r = Invoke-Sync $cfg9
    $final = Join-Path $dest9 "Movie/$rs"
    Assert ($r.Output -match 'Resuming from' -and $r.Output -match 'resumed\)') 'next sync resumes the clip'
    Assert ((Test-Path -LiteralPath $final) -and [Convert]::ToBase64String([IO.File]::ReadAllBytes($final)) -eq [Convert]::ToBase64String($rsBytes)) 'resumed clip matches the camera byte for byte'
    Assert (-not (Test-Path -LiteralPath $part)) 'partial file is gone after resuming'
    $lr = Get-LastRun
    Assert ($lr.CopiedBytes -eq 2000000) "only the missing part was copied again ($($lr.CopiedBytes) bytes)"

    Write-Host "`nA camera that ignores range requests"
    Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $final -Force
    Remove-Item -LiteralPath (Join-Path $env:LOCALAPPDATA 'viofo-sync/downloaded.txt') -Force -ErrorAction SilentlyContinue
    [IO.File]::WriteAllBytes($part, $rsBytes[0..499999])
    $env:MOCK_NO_RANGE = '1'
    try { $server = Start-MockCamera $cam9 $port9 } finally { Remove-Item Env:MOCK_NO_RANGE }
    $r = Invoke-Sync $cfg9
    Assert ($r.Output -match 'copying the clip from the start') 'falls back to copying from the start'
    Assert ((Test-Path -LiteralPath $final) -and [Convert]::ToBase64String([IO.File]::ReadAllBytes($final)) -eq [Convert]::ToBase64String($rsBytes)) 'clip is complete and correct after the fallback'

    Write-Host "`nOld partial files are cleaned up"
    $oldPart = Join-Path $dest9 'Movie/2020_0101_000000_0001F.MP4.partial'
    Set-Content -LiteralPath $oldPart -Value 'x'
    (Get-Item -LiteralPath $oldPart).LastWriteTime = (Get-Date).AddDays(-4)
    $r = Invoke-Sync $cfg9
    Assert (-not (Test-Path -LiteralPath $oldPart)) 'a partial file untouched for 3+ days is removed'
    Write-Host "`nSD card import"
    if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue; $server = $null }
    $card = Join-Path $work 'sdcard'
    $dest10 = Join-Path $work 'footage10'
    New-Item -ItemType Directory -Force -Path $dest10 | Out-Null
    $tc = (Get-Date).AddHours(-5)
    $cLock = $tc.ToString('yyyy_MMdd_HHmmss') + '_C001F.MP4'
    $cDrive = $tc.AddMinutes(1).ToString('yyyy_MMdd_HHmmss') + '_C002F.MP4'
    $cRear = $tc.AddMinutes(1).ToString('yyyy_MMdd_HHmmss') + '_C003R.MP4'
    $cPark = $tc.AddMinutes(2).ToString('yyyy_MMdd_HHmmss') + '_C004P.MP4'
    $cPhoto = $tc.AddMinutes(3).ToString('yyyy_MMdd_HHmmss') + '_C005F.JPG'
    $cOld = (Get-Date).AddDays(-40).ToString('yyyy_MMdd_HHmmss') + '_C006F.MP4'
    $cardFiles = @("Movie/RO/$cLock", "Movie/$cDrive", "Movie/$cRear", "Movie/Parking/$cPark", "Photo/$cPhoto", "Movie/$cOld", 'Movie/evil.LNK')
    foreach ($rel in $cardFiles) {
        $full = Join-Path $card "DCIM/$rel"
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $full) | Out-Null
        $b = New-Object byte[] 300000; (New-Object Random).NextBytes($b)
        [IO.File]::WriteAllBytes($full, $b)
    }
    $cardBefore = @(Get-ChildItem -LiteralPath $card -Recurse -File | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }) -join ';'
    $cfg10 = Write-Config 0 "    FolderLayout = 'ByDate'`r`n    MaxAgeDays = 30`r`n    SyncScope = 'Locked'" $dest10 ($port + 10)

    $r = Invoke-Sync $cfg10 -Extra @('-ImportCard', '-ImportScan', '-CardPath', $card)
    $scan = ($r.Output.Substring($r.Output.IndexOf('{')) | ConvertFrom-Json)
    $c0 = @($scan.Cards)[0]
    Assert ($r.ExitCode -eq 0 -and @($scan.Cards).Count -eq 1) 'scan finds the card'
    Assert ($c0.New -eq 5 -and $c0.NewLocked -eq 1 -and $c0.TooOld -eq 1 -and $c0.NewBytes -eq 1500000) "scan counts what would be copied ($($c0.New) new, $($c0.TooOld) too old)"
    Assert (@(Get-ChildItem -LiteralPath $dest10 -Recurse -File).Count -eq 0) 'scan copies nothing'

    $r = Invoke-Sync $cfg10 -Extra @('-ImportCard', '-CardPath', $card)
    $day = $tc.ToString('yyyy-MM-dd')
    Assert ($r.ExitCode -eq 0) 'import runs'
    Assert ((Test-Path (Join-Path $dest10 "$day/Locked/$cLock")) -and (Test-Path (Join-Path $dest10 "$day/Driving/$cDrive")) -and
            (Test-Path (Join-Path $dest10 "$day/Driving/$cRear")) -and (Test-Path (Join-Path $dest10 "$day/Parking/$cPark")) -and
            (Test-Path (Join-Path $dest10 "$day/Photos/$cPhoto"))) 'import copies all clips (not just locked) into date folders'
    Assert (@(Get-ChildItem -LiteralPath $dest10 -Recurse -File -Filter $cOld).Count -eq 0) 'clips older than the age limit are skipped'
    Assert (@(Get-ChildItem -LiteralPath $dest10 -Recurse -File -Filter '*.LNK').Count -eq 0) 'non-media files on the card are ignored'
    Assert (@(Get-ChildItem -LiteralPath $dest10 -Recurse -File -Filter '*.partial').Count -eq 0) 'no partial files left'
    $srcB = [IO.File]::ReadAllBytes((Join-Path $card "DCIM/Movie/$cDrive")); $dstB = [IO.File]::ReadAllBytes((Join-Path $dest10 "$day/Driving/$cDrive"))
    Assert ([Convert]::ToBase64String($srcB) -eq [Convert]::ToBase64String($dstB)) 'imported clip matches the card byte for byte'
    $cardAfter = @(Get-ChildItem -LiteralPath $card -Recurse -File | ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }) -join ';'
    Assert ($cardBefore -eq $cardAfter) 'the card is left exactly as it was'
    $pg = Get-Progress
    Assert ($pg.Phase -eq 'done' -and $pg.Source -eq 'card' -and $pg.Downloaded -eq 5) 'progress reports the finished import'

    $r = Invoke-Sync $cfg10 -Extra @('-ImportCard', '-CardPath', $card)
    Assert ($r.Output -match '"Copied":\s*0') 'importing again copies nothing new'
    $r = Invoke-Sync $cfg10
    $pg = Get-Progress
    Assert ($pg.Source -eq 'card' -and $pg.Phase -eq 'done') "an automatic run with no camera doesn't hide the import result"

    Remove-Item -LiteralPath (Join-Path $dest10 "$day/Parking/$cPark")
    $r = Invoke-Sync $cfg10 -Extra @('-ImportCard', '-ImportScan', '-CardPath', $card)
    $c0 = @(($r.Output.Substring($r.Output.IndexOf('{')) | ConvertFrom-Json).Cards)[0]
    Assert ($c0.New -eq 0 -and $c0.DeletedOnPC -eq 1) 'a clip you deleted on the PC is not imported again'
    Assert ($c0.DeletedBytes -eq 300000) 'scan reports the size of the deleted clips'
    $r = Invoke-Sync $cfg10 -Extra @('-ImportCard', '-CardPath', $card, '-ImportDeleted')
    Assert ((Test-Path (Join-Path $dest10 "$day/Parking/$cPark")) -and $r.Output -match '"Copied":\s*1') '-ImportDeleted copies deleted clips again'

    Write-Host "`nImport after a card was imported: Wi-Fi sync skips the same clips"
    $cam11 = Join-Path $work 'camera11'
    Copy-Item -LiteralPath (Join-Path $card 'DCIM') -Destination (Join-Path $cam11 'DCIM') -Recurse
    Remove-Item -LiteralPath (Join-Path $cam11 'DCIM/Movie/evil.LNK')
    $port11 = $port + 11
    $server = Start-MockCamera $cam11 $port11
    $cfg11 = Write-Config 0 "    FolderLayout = 'ByDate'`r`n    MaxAgeDays = 30" $dest10 $port11
    Remove-Item -LiteralPath $reqLog -Force -ErrorAction SilentlyContinue
    $r = Invoke-Sync $cfg11
    $gets = @(Get-Content -LiteralPath $reqLog -ErrorAction SilentlyContinue | Where-Object { $_ -match '^GET .*\.(MP4|JPG)$' })
    Assert ($gets.Count -eq 0) "Wi-Fi sync doesn't download what the card import already copied ($($gets.Count) downloads)"

    Write-Host "`nImport while the automatic run is watching for the camera"
    Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue; $server = $null
    $cfg12 = Write-Config 0 "    FolderLayout = 'ByDate'`r`n    MaxAgeDays = 30" $dest10 ($port + 12)
    (Get-Content -LiteralPath $cfg12) -replace 'WatchSeconds = 0', 'WatchSeconds = 40' | Set-Content -LiteralPath $cfg12
    $watcher = Start-Job -ScriptBlock { param($sh, $sc, $cf) & $sh -NoProfile -ExecutionPolicy Bypass -File $sc -ConfigPath $cf } -ArgumentList $shell, $script, $cfg12
    Start-Sleep -Seconds 6
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-Sync $cfg12 -Extra @('-ImportCard', '-CardPath', $card)
    Assert ($r.ExitCode -eq 0 -and $sw.Elapsed.TotalSeconds -lt 20) "import doesn't wait for the watcher to time out ($([int]$sw.Elapsed.TotalSeconds) s)"
    Receive-Job $watcher -Wait -AutoRemoveJob | Out-Null
    Assert (-not (Test-Path (Join-Path $env:LOCALAPPDATA 'viofo-sync/yield-request'))) 'the step-aside request is cleared afterwards'

    $r = Invoke-Sync $cfg10 -Extra @('-ImportCard', '-CardPath', (Join-Path $work 'nocard'))
    Assert ($r.ExitCode -eq 1 -and $r.Output -match 'No VIOFO SD card found') 'clear message when no card is found'
}
finally {
    if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
    $env:LOCALAPPDATA = $savedEnv.LOCALAPPDATA
    $env:APPDATA      = $savedEnv.APPDATA
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ("`n{0} passed, {1} failed" -f $script:passed, $script:failed)
if ($script:failed -gt 0) { exit 1 }
exit 0   # the last test ran the engine with a deliberate error; don't pass its exit code on
