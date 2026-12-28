# Changelog

All notable changes to this project are listed here. Versions follow
[Semantic Versioning](https://semver.org/).

## 1.3.2 (2026-12-28)

### Added
- **Transfer speed.** While copying, the status window shows the current
  speed ("87 MB so far, 9.4 MB/s"), and the result shows the total copied and
  the average speed. The Last sync row shows the average too.
- The log records each file's size and speed ("Saved to ... (208 MB at
  9.4 MB/s)") and the sync's total and average. This helps track down slow
  Wi-Fi.
- `last-run.json` and `progress.json` include `CopiedBytes` and
  `AvgBytesPerSec`.

### Removed
- **Pause/Resume button.** It wasn't needed day to day. Automatic sync can
  still be turned off in Task Scheduler. The status window and Check setup
  say so if it is, and running Install again turns it back on.

### Tests
- 66 end-to-end tests, plus self-test checks for the speed text.

## 1.3.1 (2026-12-28)

Fixes from the first round of hands-on testing on Windows.

### Changed
- **Sync now shows what's happening.** The status window shows live
  progress: looking for the camera, reading its list of clips, "Copying 3 of
  12: (clip name) (87 MB so far)" with a progress bar, then the result: how
  many clips were copied and how many are still waiting. If the camera isn't
  reachable, it says so and why. Automatic syncs show the same progress while
  the window is open.
- **"Test camera" is now "Check setup"**, since it checks the footage
  folder, automatic sync and sleep settings as well as the camera.
- **Pause/Resume updates straight away.** The window shows "Paused - not
  looking for the camera" or "On" as soon as you click, explains what pausing
  does, and says so if Windows refuses the change.

### Added
- The sync writes its progress to `progress.json` in the state folder
  (also included in `-StatusJson`).
- 2 more end-to-end tests (64 in total) and self-test checks for the progress
  messages.

## 1.3.0 (2026-12-28)

"Easy mode": everything can now be done without typing commands.

### Added
- **Double-click install and uninstall:** `Install.cmd` and `Uninstall.cmd`.
- **Folder picker** in the installer, with warnings for cloud-synced folders
  and folders that already have files in them.
- **Start menu shortcuts** (optional desktop shortcut): VIOFO Sync, Open
  dashcam footage, Sync now, Test camera, Settings, View sync log and
  Uninstall. They use the new project icon.
- **Status window** (`viofo-sync-ui.ps1`): camera connection, last sync,
  clips copied today, clips still waiting on the camera, storage and limits,
  with buttons for every action and Pause/Resume.
- **Test camera window** and `-Check` / `-CheckJson`: checks the settings,
  footage folder, PC network, camera, scheduled task and sleep setting, with
  plain-English tips for anything wrong. The installer runs it at the end.
- **Windows notifications** (toast, with a tray-balloon fallback): clips
  copied, sync cut short with clips waiting, drive almost full, no new
  footage. Each can be turned off (`NotifyCopied`, `NotifyIncomplete`,
  `NotifyStale`).
- **Sleep helper:** the installer offers to stop the PC sleeping while plugged
  in (battery settings unchanged).
- `-StatusJson` for the status window and other tools.

### Changed
- **Download order:** everything on the camera is listed first, then copied
  most important first: locked clips, newest driving clips, parking clips,
  photos. A short sync window gets the clips that matter.
- **Stops when the camera disappears** instead of trying each remaining file,
  and records how many clips are still waiting (the backlog).
- The status output shows the last sync and the backlog.
- Internal: the log function is now `Write-SyncLog`.

### Tests
- 62 tests (14 new): download order, the camera dropping mid-sync, the next
  trip finishing the backlog, status JSON, and the setup check (online and
  offline).
- All scripts pass PSScriptAnalyzer's Windows PowerShell 5.1 compatibility
  checks.
- `viofo-sync-ui.ps1 -Action SelfTest` builds both windows with sample data
  and checks their contents. GitHub Actions runs it on Windows.

## 1.2.1 (2026-12-28)

### Changed
- The installer now schedules the check every minute instead of every 5
  minutes, so short sync windows (such as a 90-second parking-mode delay)
  aren't missed. Use `-IntervalMinutes` to choose another interval.

### Documentation
- New Prerequisites section covering hardware (camera with Station Mode,
  hardwire kit with ACC, Wi-Fi coverage where you park), camera settings
  (official firmware, time, Station Mode, Enter Parking Mode Timer,
  geofencing), PC settings (stay signed in, no sleep, check interval) and
  ways to get a longer sync window.
- Setup now ends with a test step, and Notes has a troubleshooting tip.

## 1.2.0 (2026-12-28)

### Added
- `MaxAgeDays` setting (default 0, off). Deletes unlocked clips once they are
  older than this many days, by the recording time in the file name. It works
  together with `MaxFolderGB`: whichever limit is reached first deletes clips.
  Locked `RO` clips and non-VIOFO files are never deleted.
- Clips on the camera that are already older than `MaxAgeDays` aren't
  downloaded, since they would be deleted again straight away.
- The age limit also applies while the camera is away. Once every 24 hours,
  an offline run deletes expired clips, so footage expires even when the car
  is gone for days.
- The installer asks for an age limit, and `-Status` shows it.
- 9 more tests (48 in total) for the age limit, online and offline.

## 1.1.1 (2026-12-28)

Hardening from a security review. Everything the camera sends is now treated
as untrusted, in case a fake camera ever answers at its address.

### Security
- Downloads only allowed file types: `DownloadExtensions`, default `.MP4`,
  `.TS` and `.JPG`. Shortcuts (`.lnk`, `.url`), `desktop.ini`, scripts and
  programs are always refused, even if listed in the config. Some of these
  files act just by sitting in a folder opened in Explorer (for example by
  making Windows connect to a remote server).
- Refuses Windows device names (`NUL`, `COM1`, ...), hidden dot-files, and
  names ending in a dot or space.
- New `MaxFileGB` setting (default 4) skips oversized files. curl 8.4 and
  later stop the transfer at the limit. With older curl, the size is checked
  first, and files that don't report one are skipped.
- New `ReserveGB` setting (default 5). Free space is checked before every
  download, not just before and after the sync. Below the larger of
  `MinFreeGB` and `ReserveGB`, old clips are pruned (if allowed) and downloads
  stop for that run, so the drive can't be filled.

### Added
- 18 more tests (39 in total): hostile file names and types, the size cap
  with and without a reported size, the older-curl mode and the low-disk stop.

## 1.1.0 (2026-12-28)

Includes the fixes from a code review of 1.0.0.

### Changed
- Only video files with a VIOFO-style name (`2026_1228_131500_…` or
  `20261228131500_…`) count toward the size limit or can be deleted. Other
  videos in the footage folder are left alone, and `-Status` reports how many
  there are.
- Pruning now removes only folders it emptied itself, never other empty
  folders that were already there.
- The stale-footage check uses the time of the last download, so runs while
  the camera is away no longer scan the whole footage folder.
- Free space comes from `Scripting.FileSystemObject` instead of compiling a
  C# helper on every run.

### Added
- `CamPort` setting (default 80).
- Project logo (`assets/logo.svg`, `assets/logo-512.png`).
- `tests/Test-ViofoSync.ps1` and `tests/mock-camera.py`: 21 end-to-end tests
  against a simulated camera, plus a GitHub Actions workflow that runs them
  on Windows PowerShell 5.1 and PowerShell 7.

### Fixed
- Listings using single-quoted links, folder links ending in `/`, or links
  to the folder itself are handled correctly.
- Downloads use the camera's own link, so names with special characters
  work.
- The installer checks for the VBScript engine itself (`vbscript.dll`), not
  just `wscript.exe`, before choosing the windowless launcher.
- The installer warns if the chosen footage folder already has files in it.

## 1.0.0 (2026-12-28)

First version (not published). Windows port of
[viofo-sync](https://github.com/johanthoren/viofo-sync) by Johan Thorén.

### Added
- PowerShell sync script that uses the built-in `curl.exe`. It downloads new
  clips from the camera's `/DCIM` folders, saves through `.partial` files,
  and stops stalled transfers.
- A list of copied clips, so clips deleted on the PC aren't downloaded
  again.
- Re-checks clips copied while the camera was still recording.
- A size limit (`MaxFolderGB`) and a free-space floor (`MinFreeGB` /
  `TargetFreeGB`). Locked `RO` clips are never deleted.
- Windows notification for stale footage, a `-Status` switch, a
  single-instance lock and a self-trimming log.
- `install.ps1`, `uninstall.ps1`, `run-hidden.vbs` and a scheduled task
  that runs every 5 minutes.

### Fixed before release
- The status check and sync failed when the footage folder held zero or one
  clip.
