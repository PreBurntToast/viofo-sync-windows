#Requires -Version 5.1
<#
.SYNOPSIS
    Removes VIOFO Sync: the scheduled task, shortcuts and program files.
    Your footage is never touched. Easiest: double-click Uninstall.cmd, or use
    "Uninstall VIOFO Sync" in the Start menu.
#>
$ErrorActionPreference = 'Continue'
$TaskName   = 'VIOFO Sync'
$InstallDir = Join-Path $env:LOCALAPPDATA 'Programs\viofo-sync'
$ConfigDir  = Join-Path $env:APPDATA 'viofo-sync'
$StateDir   = Join-Path $env:LOCALAPPDATA 'viofo-sync'
$MenuDir    = Join-Path ([Environment]::GetFolderPath('Programs')) 'VIOFO Sync'
$Desktop    = Join-Path ([Environment]::GetFolderPath('Desktop')) 'VIOFO Sync.lnk'

Write-Host ""
Write-Host "=== VIOFO Sync - uninstall ===" -ForegroundColor Cyan
Write-Host "Your footage folder is kept as it is."
Write-Host ""

if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
    Write-Host "Removed automatic sync (scheduled task '$TaskName')."
}
if (Test-Path -LiteralPath $MenuDir) {
    Remove-Item -LiteralPath $MenuDir -Recurse -Force
    Write-Host "Removed the Start menu shortcuts."
}
foreach ($ext in '.mp4', '.ts', '.jpg') {
    $key = "HKCU:\Software\Classes\SystemFileAssociations\$ext\shell\VIOFOSyncIncident"
    if (Test-Path -LiteralPath $key) { Remove-Item -LiteralPath $key -Recurse -Force }
}
Write-Host "Removed 'Save as dashcam incident' from the right-click menu."
if (Test-Path -LiteralPath $Desktop) {
    Remove-Item -LiteralPath $Desktop -Force
    Write-Host "Removed the desktop shortcut."
}

$answer = Read-Host "Also delete your settings and the sync log? (y/N)"
if ($answer -match '^[Yy]') {
    Remove-Item -LiteralPath $ConfigDir -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $StateDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "Removed settings and log."
} else {
    Write-Host "Kept your settings, so reinstalling picks up where you left off."
}

Write-Host ""
Write-Host "VIOFO Sync has been removed. Your footage and saved incidents were left as they are." -ForegroundColor Green
Read-Host "Press Enter to close" | Out-Null

# This script runs from $InstallDir, so remove that folder after it exits.
if (Test-Path -LiteralPath $InstallDir) {
    Start-Process -WindowStyle Hidden -FilePath 'cmd.exe' -ArgumentList "/c timeout /t 3 >nul & rmdir /s /q `"$InstallDir`""
}
