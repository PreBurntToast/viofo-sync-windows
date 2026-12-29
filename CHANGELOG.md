# Changelog

All notable changes to this project are listed here. Versions follow
[Semantic Versioning](https://semver.org/).

## 1.7.0 (2026-12-28)

### Added

- **Import from SD card** (Start menu, and a button in the status window;
  `-ImportCard` on the command line). Finds the dashcam's SD card in a card
  reader, shows what it will copy, then copies every clip and photo into the
  same folders as Wi-Fi syncing, with progress in the status window. Skips
  clips already on the PC, clips older than the age limit, and clips deleted
  on the PC before. Never changes or deletes anything on the card. Clips it
  copies aren't downloaded again over Wi-Fi. If the only clips left are ones
  deleted on the PC before, it offers to copy those again (`-ImportDeleted`).

### Changed

- The live progress line keeps its numbers at a fixed width, so the text no
  longer jumps about as the percentage, speed and time left change.

### Fixed

- Moving footage into date folders (Settings) could say "another sync is
  already running" in 1.6.0, because the automatic run now spends most of
  each minute watching for the camera. Tasks you start yourself now ask the
  automatic run to step aside and wait for it.

## 1.6.0 (2026-12-28)

### Added

- **Faster start:** each automatic run now keeps watching for the camera for
  up to 50 seconds (`WatchSeconds`), checking every 3 seconds. Copying starts
  within a few seconds of the camera joining Wi-Fi instead of up to a minute
  later, which matters when the window is only a minute or two.
- **Resume partly copied clips.** When the camera drops off Wi-Fi mid-clip,
  the part already copied is kept and the next sync carries on from there
  (cameras that support range requests, such as the A229 Plus). Otherwise the
  clip starts over, as before. Partial files untouched for 3 days are cleaned
  up.

### Changed

- The status window says "On - watching for the camera" for automatic sync.
- The status window has a note at the bottom saying syncing runs in the
  background and the window can be closed at any time.

## 1.5.0 (2026-12-28)

### Added

- **What to copy** setting (Settings window, or `SyncScope` in `config.psd1`).
  "Only locked clips and photos" copies emergency clips (including parking
  events) and photos, and leaves driving clips on the camera's SD card. Meant
  for setups where the camera's Wi-Fi time is far too short to copy every
  drive. The default is still to copy everything.
- The status window shows what is being copied, and Check setup lists it.

### Changed

- In locked-only mode, new clips appearing on the camera count as new footage
  for the "nothing new for N days" notification, so it doesn't fire just
  because nothing was locked.
- README: "Getting more time to sync" now gives the rough numbers (recording
  rate versus Wi-Fi copy rate) and no longer suggests the backlog catches up
  over a few trips.

## 1.4.1 (2026-12-28)

Window fixes after reviewing 1.4.0 on Windows.

### Fixed
- Settings: the update-check option's text was cut off. It's now a short
  checkbox with a note underneath.
- Save as incident: the clip list shows each clip's name and folder
  (e.g. `2026-12-28\Driving`) instead of long full paths; the full path
  shows on hover. The window is taller, so the password fields aren't
  hidden.
- Windows started from the project folder (as in the tests) now find the
  logo under `assets\`.
- The self-test's window pictures are captured from the screen, so the
  Check setup window's text shows too.

### Documentation
- Testing and release notes moved from the README to `CONTRIBUTING.md`,
  so the README stays about using VIOFO Sync.

## 1.4.0 (2026-12-28)

### Added
- **Settings window** (Start menu > Settings, or the status window). It covers
  the camera address with **Find camera**, footage folder, folder layout,
  size/age/free-space limits, incidents folder, notifications and the update
  check, and checks each value before saving. Settings it doesn't show are
  kept. **Edit settings file...** opens the file for advanced options.
- **Date folders.** New installs file clips as `2026-12-28\Driving`,
  `\Parking`, `\Locked` and `\Photos` (`FolderLayout = 'ByDate'`). Existing
  installs keep the camera layout until switched in Settings, which offers to
  move existing footage into date folders (`-Reorganize`). Nothing is
  deleted, and files without a VIOFO-style name are left alone. Pruning
  removes day folders it empties.
- **Save as dashcam incident** in File Explorer's right-click menu for
  `.mp4`, `.ts` and `.jpg`, added per user with no admin rights and removed on
  uninstall. It copies the chosen clips, optionally with the other cameras'
  clips from the same moment and the clips just before and after, plus a
  notes file, into the incidents folder (`IncidentDir`, default
  `Documents\Dashcam incidents`). Or it packs them into a password-protected
  7-Zip archive (AES-256, file names hidden) if 7-Zip is installed. The
  password is never stored. Several selected files open one window. Incidents
  never count toward the limits and are never deleted, even if the incidents
  folder is inside the footage folder.
- **Camera finder** (`-FindCamera`): scans this PC's networks, and the
  configured camera's network, for a VIOFO file listing. Used by the
  installer and the Settings window. It works before setup.
- **Size and time left while copying.** The status window shows "Copying 10
  of 296 · (clip name)", then "165 of 208 MB (79%) · 2.6 MB/s · 17 s left for
  this clip · about 6 h for all 287 still to copy". The bar now also moves
  within each clip. The size comes from the camera: from a HEAD request,
  from the download's own headers (saved as `<clip>.partial.hdr` while
  copying) for cameras that refuse HEAD requests, or approximately from the
  camera's file list ("about 208 MB").
- **Opt-in update check** (`CheckForUpdates`, off by default). Once a week,
  while the car is away, it reads this project's latest GitHub release.
  When a newer version exists it shows a notification, a **Get update**
  button that opens only this project's release page, and a line in Check
  setup. It never downloads or installs anything.

### Changed
- **Modern look for the status window**, in a Windows 11 style:
  - a header with the icon, version and a coloured camera-status line,
  - white cards on a light background,
  - a slim blue progress bar (it slides while waiting, turns green when done),
  - a blue **Sync now** button and flat secondary buttons on one row,
  - quieter labels.

  The buttons are pinned to the bottom edge and stay visible when the window
  is made small; the cards scroll instead. The Refresh button is gone: the
  window updates itself every 30 seconds, and F5 still refreshes. The other windows use the same flat buttons on a
  white background.
- The installer can search for the camera, asks about the update check, and
  adds the right-click entry (7 steps).
- GitHub Actions: `actions/checkout@v5` and `actions/setup-python@v6`
  (Node.js 24).
- **Automatic releases.** When a new version reaches `main` and the Windows
  tests pass, GitHub Actions creates the `v<version>` tag and the release.
  It uses this version's CHANGELOG section as the notes and attaches a
  ready-to-install ZIP (without the tests and CI files). It first checks
  that the version matches in `viofo-sync.ps1`, `install.ps1`, README and
  CHANGELOG, and does nothing if that release already exists.

### Fixed
- **Cameras that refuse HEAD requests** (seen on an A229 Plus): the "clip
  grew while recording" check now falls back to the size in the camera's file
  list, so it works on these cameras too.

### Tests
- The simulated camera can refuse HEAD requests (`MOCK_NO_HEAD=1`), like the
  A229 Plus.
- 92 end-to-end tests (26 new): date folders, the size and age limits with
  date folders and an incidents folder, moving existing footage, the camera
  finder, and the update check (found, weekly, off). Self-test checks for the
  Settings window, saving settings, choosing incident clips, saving
  incidents and unique names. Encrypted incidents were tested against 7-Zip
  24.09 (contents encrypted, names hidden, wrong password refused).
- The Windows self-test also saves pictures of every window
  (`-ScreenshotDir`). GitHub Actions keeps them as the `window-pictures`
  download, so design changes can be checked.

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
