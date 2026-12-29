<p align="center">
  <img src="assets/logo.svg" alt="viofo-sync for Windows logo" width="128" height="128">
</p>

# viofo-sync for Windows

Copies new footage from a VIOFO dashcam to your Windows PC over Wi-Fi when the
car is parked at home. It then deletes old clips on the PC once the footage
folder goes over the size you choose, or once clips pass an age you choose
(for example 30 days), like the camera's own loop recording.
Locked/emergency clips are never deleted.

> **Credit:** This is a Windows port of
> [**viofo-sync**](https://github.com/johanthoren/viofo-sync) by
> **Johan Thorén** ([@johanthoren](https://github.com/johanthoren)), released
> under the MIT License. The idea and the design are his. That includes
> watching for the camera on the home network, reading its built-in web file
> listing, downloading through `.partial` files, pruning the oldest non-locked
> clips, stale-footage alerts and the status command. This project rewrites
> that bash script in PowerShell for Windows and adds a few features. If you
> use macOS or Linux, use the original.

Current version: **1.7.0** ([changelog](CHANGELOG.md)). Tested with a VIOFO
A229 Plus. It should also work with other VIOFO cameras that support Wi-Fi
Station Mode (A229 Pro/Ultra, A329, A139, A119 Mini 2). Reports for other
models are welcome.

This project is heavily curated and created with AI tools.

This project isn't affiliated with or endorsed by VIOFO.

## Prerequisites

Automatic syncing only works if the camera is powered, on Wi-Fi and in range
of your network while the car is parked. Most of the setup is on the camera
and in the car, not on the PC.

### Hardware

| Item | Why |
|---|---|
| **A VIOFO dashcam with Wi-Fi Station Mode** | Station Mode lets the camera join a Wi-Fi network instead of only running its own hotspot. VIOFO lists it for the A329, A229 Ultra/Pro/Plus, A139/A139 Pro and A119 Mini 2 series. Check your model's manual or VIOFO's site. |
| **A VIOFO hardwire kit with an ACC wire** (for example the HK4 for the A229 series) | Gives the camera power after the engine is off, and tells it when the ignition turns off. The parking-mode delay below needs it. Use the kit VIOFO lists for your model, and set its low-voltage cut-off to protect the car battery. |
| **Wi-Fi coverage where you park** | Camera Wi-Fi only reaches a short distance (VIOFO quotes about 10 m for its phone connection). If the car parks out of range of the router, add an access point near the garage or driveway. A 5 GHz connection is much faster. |
| **A Windows PC that stays on** | The sync runs on the PC. See [PC settings](#pc-settings). |
| **Optional: a router that can isolate devices** | A separate IoT/guest network or VLAN with firewall rules, so the camera can be kept away from your other devices and the internet. See [Network security](#network-security). |
| **Optional: a dashcam battery pack** | Powers the camera while parked without drawing on the car battery. Useful for longer parking-mode recording. |

### Camera settings

Set these in the VIOFO app or on the camera's menu. Names can vary a little
between models and firmware versions.

1. **Update the firmware** to the latest official release, through the VIOFO
   app or from VIOFO's firmware page. Only use firmware from VIOFO.
2. **Set the date, time and time zone.** Clip names carry the recording time,
   and the size and age limits rely on it. Turning on GPS time sync helps.
3. **Turn on Wi-Fi Station Mode.** Enter the network name and password in the
   app's Wi-Fi Station settings, then use the button combination for your
   model (on the A229 series, hold **Wi-Fi + MIC** until it says "Wi-Fi
   Connected"). The camera then joins that network automatically when it's in
   range.
4. **Set "Enter Parking Mode Timer" to the longest option** (90 seconds on
   the A229 series; it needs the hardwire kit). With the timer, the camera
   stays in driving mode, with Wi-Fi on, for that long after the engine stops.
   With standard VIOFO firmware, Wi-Fi switches off when parking mode starts,
   so this delay, plus the time spent driving within Wi-Fi range, is the sync
   window.
5. **Check geofencing.** On models that have it, a geofenced zone powers the
   camera off instead of entering parking mode. Don't set a zone at home
   unless you're happy to lose the sync window.
6. **Use 5 GHz Wi-Fi** if both the camera and your network support it.

For longer sync windows, see [Getting more time to sync](#getting-more-time-to-sync).

### PC settings

- **Windows 10 (version 1803 or later) or Windows 11.** It uses the built-in
  Windows PowerShell 5.1 and `curl.exe`, so there's nothing else to install.
- **Stay signed in.** The task runs while you're signed in, including with the
  screen locked or when another user is using the PC. To run it while nobody
  is signed in, see [Notes](#notes).
- **Don't let the PC sleep.** In Settings → System → Power, set sleep to
  *Never* when plugged in. Turning the screen off is fine. A sleeping PC
  misses the camera's arrival.
- **Check every minute.** The installer schedules the check every minute by
  default, so the camera is found within moments of arriving. Checks while
  the car is away take a few seconds and do nothing else.
- **Reserve addresses** for the camera (and ideally the PC) in the router, so
  they don't change.

### Getting more time to sync

With standard firmware, most cameras give you only the drive within Wi-Fi
range plus the parking-mode delay: a minute or two at home. Do the sums
before expecting every drive to reach your PC:

- A front and rear camera at top quality records roughly **5 MB/s**, so an
  hour of driving a day is about **18 GB**.
- Over the camera's Wi-Fi, copying runs at roughly **2-4 MB/s**, so a two-minute
  window copies about **0.4 GB**. That's a few percent of the day's driving.
- While the engine runs, the camera records faster than it can copy. Leaving
  the car on longer never catches up; the backlog keeps growing.

So with standard firmware, VIOFO Sync is best used for the clips that matter.
Set **What to copy** to **Only locked clips and photos** (Settings, or
`SyncScope = 'Locked'`). Emergency clips, including parking events, and photos
then reliably reach your PC, and driving clips stay on the SD card until the
camera records over them. The card holds roughly the last one to two weeks,
so you can still pull a clip from it after the fact: put the card in a card
reader and use **Import from SD card** (see below). A lower recording
bitrate in the camera's settings also fits more into each window.

To copy everything, the camera has to stay reachable while it isn't
recording at full rate:

- **An off-delay module on the hardwire kit's ACC wire.** It keeps the camera
  in driving mode, with Wi-Fi on, for as long as you choose after the engine
  stops. You stay on official firmware, but it's car wiring, so have it
  installed professionally. It applies wherever you park.
- **Special firmware from VIOFO support.** VIOFO has made builds for some
  models that keep Wi-Fi on in parking mode, on request through
  support.viofo.com. Availability varies by model. Only accept firmware
  directly from VIOFO, ask for a build based on the current release, and be
  aware that Wi-Fi then stays on while parked everywhere, and the camera runs
  hotter.
- **Stop recording, then let it sync** (press the camera's record button, or
  use the VIOFO app). Then the camera isn't adding new clips, so a backlog can
  actually shrink. Fine for an occasional catch-up.

## Network security

The camera's web file server has **no password**. Any device on the same
network can download your footage, and the camera's built-in "Remove" links
can delete clips. Station Mode also stores the Wi-Fi password on the camera,
which sits in your car.

Recommended setup:

1. **Put the camera on its own network.** Use a separate IoT or guest network
   or VLAN with its own Wi-Fi name and password, not your main Wi-Fi.
2. **Block that network from the internet** and from your main network.
3. **Allow only your PC** to reach the camera, on TCP port 80, with one
   firewall rule. Give both the PC and the camera fixed (reserved) addresses.

This tool only reads from the camera. It never requests the camera's delete
links, and the test suite checks that. It also treats what the camera sends
as untrusted, in case something else ever answers at the camera's address:

- It downloads only media files (`.MP4`, `.TS`, `.JPG` by default).
  Shortcuts, `desktop.ini`, scripts and programs are always refused. Those
  files could act just by sitting in a folder you open in Explorer.
- It refuses unsafe names: Windows device names such as `NUL` or `COM1`,
  hidden files, and any name that tries to escape the footage folder.
- It skips any file larger than `MaxFileGB`.
- It checks free space before every download and stops for the run if the
  drive would drop below `ReserveGB`.

If the footage folder is on a PC that other people log in to, limit the
folder to your own account:

```powershell
icacls D:\Dashcam /inheritance:r /grant:r "${env:USERNAME}:(OI)(CI)F" "SYSTEM:(OI)(CI)F" "Administrators:(OI)(CI)F"
```

## Setup

1. **Set up the camera** as described in [Camera settings](#camera-settings),
   and find its address in your router's list of connected devices. Reserve
   that address in the router so it doesn't change. (192.168.1.254 is the
   address on the camera's *own* hotspot, not on your network.)
2. **Download VIOFO Sync.** On this page, choose **Code → Download ZIP** (or a
   release from the Releases section). Before unzipping, right-click the ZIP →
   **Properties** → tick **Unblock** → OK. This stops Windows asking about each
   file.
3. **Unzip it and double-click `Install.cmd`.** If Windows asks whether to run
   it, choose **Run**. The installer:
   - can search your network for the camera (or you type its address),
   - opens a window to choose (or create) the footage folder,
   - asks how much footage to keep (by size and/or age),
   - asks whether to check for new versions once a week (off unless you say yes),
   - offers to stop the PC sleeping while plugged in,
   - turns on automatic sync (checks every minute while you're signed in),
   - adds **VIOFO Sync** to the Start menu (and optionally the desktop),
   - adds **Save as dashcam incident** to File Explorer's right-click menu,
   - checks everything and explains anything that needs attention.

   No administrator rights are needed. To update later, download the new
   version and run `Install.cmd` again. It keeps your settings.
4. **Test it.** Drive in, switch the engine off and wait a few minutes. Then
   open **VIOFO Sync** from the Start menu. It shows what was copied and how
   many clips are still waiting on the camera.

## Everyday use

Everything is in the Start menu under **VIOFO Sync**:

| Shortcut | What it does |
|---|---|
| **VIOFO Sync** | Status window: whether the camera is connected, the last sync, clips copied today, clips still waiting on the camera, storage used and free. While a sync runs it shows live progress ("165 of 208 MB (79%) · 2.6 MB/s · 17 s left for this clip · about 6 h for all 287 still to copy") and then the result with the average speed. It has buttons for everything below. |
| **Open dashcam footage** | Opens the footage folder in File Explorer |
| **Sync now** | Looks for the camera and copies new clips straight away (progress shows in the status window) |
| **Import from SD card** | Copies every clip from the camera's SD card in a card reader, into the same folders (also a button in the status window) |
| **Check setup** | Checks the camera connection, footage folder, automatic sync and sleep settings, with plain-English tips for anything wrong |
| **Settings** | Settings window: camera address (with **Find camera**), footage folder, folder layout, size/age/free-space limits, incidents folder, notifications and the update check. **Edit settings file...** opens the full file for advanced options. |
| **View sync log** | Shows exactly what each sync did |
| **Uninstall VIOFO Sync** | Removes the program (your footage is kept) |

You never need to keep a window open. Syncing is done in the background by a
hidden scheduled task, whether or not the status window is open. Closing the
window, even during a **Sync now**, doesn't stop a copy. Syncing pauses only
while you're signed out of Windows or the PC is asleep or off.

Windows notifications tell you when clips are copied, when the camera went
offline before everything was copied (normal, since the rest copies on later
trips), and when no new footage has arrived for several days. Each can be
turned off in Settings.

### Where footage goes

New installs file clips by date:

```
D:\Dashcam\2026-12-28\Driving\   front and rear clips while driving
                     \Parking\   parking-mode clips
                     \Locked\    emergency (locked) clips - never deleted
                     \Photos\    photos
```

Installs from before 1.4 keep the camera's own layout (`Movie\`,
`Movie\RO\`, `Movie\Parking\`, `Photo\`). To switch, choose **By date** in
Settings. It offers to move your existing footage into date folders (nothing
is deleted).

### Importing from the SD card

Wi-Fi can't keep up with a full day's driving, but a card reader can copy a
week of footage in a few minutes.

1. Turn the camera off and take out the SD card.
2. Put it in a card reader on the PC. Wait for it to show up in File Explorer.
3. Open **Start → VIOFO Sync → Import from SD card**, or click **Import SD
   card** in the status window.
4. VIOFO Sync finds the card and says what it will copy: how many new clips,
   how big, and what's skipped. Click **Yes**.
5. Progress shows in the status window. When it says **You can remove the
   card**, eject the card and put it back in the camera.

What it copies and skips:

- **Copies every clip and photo**, not just locked ones (the **What to copy**
  setting only applies to Wi-Fi), into the same folders Wi-Fi syncing uses.
- **Skips** clips already on the PC, clips older than your age limit (they'd
  be deleted straight away), and clips you deleted on the PC before, so
  cleaning up doesn't bring them back. If those are all that's left on the
  card, it offers to copy them again.
- **Never changes or deletes anything on the card.** Formatting the card is
  still done in the camera.
- Clips it copies aren't downloaded again over Wi-Fi.
- Your size and age limits apply afterwards as usual. If the card holds more
  than your size limit, the import warns you first.

The card is found by its `DCIM\Movie` or `DCIM\Photo` folder. Other cards,
such as a phone's or a camera's, aren't touched.

### Saving an incident

Right-click one or more clips in File Explorer and choose **Save as dashcam
incident** (on Windows 11, under **Show more options**). The window:

- adds the other cameras' clips from the same moment (rear, interior) and the
  clip just before and after, if you want them,
- lets you add notes (what happened, where, other vehicles),
- **copies** the clips (the originals stay put) into your incidents folder,
  default `Documents\Dashcam incidents`, with a notes file,
- can instead pack them into a **password-protected 7-Zip archive
  (AES-256, file names hidden)** if [7-Zip](https://www.7-zip.org/) is
  installed. VIOFO Sync never stores the password, so keep it in your
  password manager.

Saved incidents never count toward the size or age limits and are never
deleted by VIOFO Sync.

### Updates

If you turn on **Check for new versions once a week** (installer or
Settings), VIOFO Sync reads this project's GitHub releases page once a week
while the car is away. When there's a new version, you get a notification and
a **Get update** button in the status window that opens the release page.
VIOFO Sync never downloads or installs anything itself: you download the
new version and run `Install.cmd`, which keeps your settings. It's off unless
you turn it on, and it's the only time VIOFO Sync contacts the internet.

To change the footage folder, choose a new one in Settings, then move your
existing footage into it while the car is away, so no sync runs in the
middle of the move.

<details>
<summary>Command-line equivalents</summary>

| What | Command |
|---|---|
| Status | `powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Programs\viofo-sync\viofo-sync.ps1" -Status` |
| Setup check | `... viofo-sync.ps1 -Check` (or `-CheckJson`) |
| Status as JSON | `... viofo-sync.ps1 -StatusJson` |
| Sync now | `Start-ScheduledTask -TaskName 'VIOFO Sync'` |
| Turn automatic sync off / on | `Disable-ScheduledTask -TaskName 'VIOFO Sync'` / `Enable-ScheduledTask -TaskName 'VIOFO Sync'` |
| Log | `notepad "$env:LOCALAPPDATA\viofo-sync\sync.log"` |
| Settings | `notepad "$env:APPDATA\viofo-sync\config.psd1"` |
| Find the camera on your network | `... viofo-sync.ps1 -FindCamera` |
| Move existing clips into date folders | `... viofo-sync.ps1 -Reorganize` (with `FolderLayout = 'ByDate'`) |
| Install with another interval | `powershell -ExecutionPolicy Bypass -File .\install.ps1 -IntervalMinutes 5` |

</details>

## How it works

Every minute, the script checks whether the camera answers. If it doesn't,
the script exits within seconds. The only exception is that once a day it
also deletes clips past `MaxAgeDays`, so old footage expires even while the
car is away.

When the camera is reachable, the script:

1. Deletes unlocked clips older than `MaxAgeDays`. Then it deletes the oldest
   unlocked clips if the folder is still over `MaxFolderGB`, or the drive is
   below `MinFreeGB` free. It does this before downloading, so a
   full drive doesn't make downloads fail.
2. Lists everything on the camera, then downloads what it hasn't copied
   before, **most important first**: locked clips, then the newest driving
   clips, then parking clips, then photos. Clips already older than
   `MaxAgeDays` are skipped. If the camera's Wi-Fi drops part-way (engine off,
   parking mode), it stops straight away and counts what's still waiting.
   The rest copies on later trips. Each file is saved as
   `.partial` and renamed only when complete. A stalled transfer (for example,
   when you drive away) is stopped after 60 seconds, and the part already
   copied is kept: the next sync resumes that clip where it stopped.
3. Re-checks the newest few clips in each folder. If one was copied while the
   camera was still recording it, the full clip is downloaded again.
4. Deletes old clips again, if needed, to get back under the limits.
5. Shows a Windows notification if nothing new has arrived for `StaleDays`
   days. This usually means the camera has lost Wi-Fi.

Clips are ranked by the recording time in their file name
(`2026_1228_131500_…` or `20261228131500_…`), not by download time.

The script keeps a list of clips it has copied, so a clip deleted on the PC
isn't downloaded again while it's still on the SD card.

Only video files with a VIOFO-style name count toward the size limit or are
ever deleted, and never ones in the incidents folder. Other files in the folder are left alone, and `-Status`
reports them.

The camera's SD card is never changed. The camera keeps managing it with its
own loop recording.

## Settings (`config.psd1`)

| Setting | Default | Meaning |
|---|---|---|
| `CamIP` | (required) | Camera address on your network |
| `CamPort` | `80` | Camera web server port |
| `DestDir` | (required) | Footage folder: a local drive, an external drive or a `\\server\share` path |
| `MaxFolderGB` | `0` (installer suggests 500) | Size limit for the footage folder. Oldest unlocked clips are deleted past it. `0` turns it off |
| `WatchSeconds` | `50` | How long each automatic run keeps watching for the camera, so copying starts within seconds of it joining Wi-Fi. `0` checks once per run |
| `SyncScope` | `'All'` | What to copy: `'All'` (everything, locked first, then newest) or `'Locked'` (only locked clips, including parking events, and photos) |
| `FolderLayout` | `'ByDate'` (new installs) / `'Camera'` (older installs) | How clips are filed: by date, or in the camera's own layout |
| `IncidentDir` | `Documents\Dashcam incidents` | Where saved incidents go. Never counted toward the limits or deleted |
| `CheckForUpdates` | `$false` | Check this project's GitHub releases once a week (never downloads anything) |
| `MaxAgeDays` | `0` | Delete unlocked clips older than this many days, by recording time. Works alongside `MaxFolderGB`. `0` turns it off |
| `MinFreeGB` / `TargetFreeGB` | `20` / `30` | If the drive's free space drops below `MinFreeGB`, delete oldest clips until it's back to `TargetFreeGB`. `MinFreeGB = 0` turns it off |
| `StaleDays` | `5` | Show a notification after this many days with no new footage |
| `NotifyCopied` | `$true` | Notification when clips are copied |
| `NotifyIncomplete` | `$true` | Notification when the camera went offline (or the drive filled) with clips still waiting |
| `NotifyStale` | `$true` | Notification after `StaleDays` with no new footage |
| `PruneExtensions` | `.MP4, .TS` | Video file types that count toward the limit and can be deleted |
| `DownloadExtensions` | `.MP4, .TS, .JPG` | File types to download. Shortcuts, scripts and programs are always refused |
| `MaxFileGB` | `4` | Skip any single file larger than this |
| `ReserveGB` | `5` | Always leave this much free space. Downloads stop for the run below the larger of `MinFreeGB` and `ReserveGB` |
| `VerifyNewest` | `3` | How many of the newest clips per folder to re-check each run |

See [`config.example.psd1`](config.example.psd1).

## Notes

- **Nothing downloads?** Run **Check setup** from the Start menu while the
  engine is running. It checks each part of the setup and explains what to
  fix.

- **Don't use a OneDrive, Dropbox or Google Drive folder.** Pruned clips
  would also be deleted from the cloud.
- **Locked clips are never deleted.** If the `RO` folder alone grows past the
  limit, the log shows a warning. Clear old locked clips yourself.
- **Photos** (`.JPG`) are copied but never pruned.
- **Network drives:** use a `\\server\share\Dashcam` path, not a mapped
  drive letter. Scheduled tasks don't always see mapped drives.
- **Running when logged out:** in Task Scheduler, open **VIOFO Sync** and
  choose *Run whether user is logged on or not*.
- **Speed:** expect roughly 9–19 MB/s over 5 GHz Wi-Fi. The first sync copies
  the whole SD card and can take hours. If it's interrupted, the next run
  carries on where it stopped.
- **No console window:** the task starts the script through `run-hidden.vbs`.
  If VBScript has been removed from Windows, the installer uses a hidden
  PowerShell window instead, which may flash briefly. Re-run `install.ps1`
  after VBScript is removed.

## Differences from the original

| | [viofo-sync](https://github.com/johanthoren/viofo-sync) (original) | This port |
|---|---|---|
| Platforms | macOS, Linux (bash, launchd/systemd) | Windows (PowerShell 5.1, Task Scheduler) |
| Pruning trigger | Free space on the volume | Folder size limit, clip age and/or free space |
| Clips deleted on the PC | Downloaded again on the next sync | Remembered and skipped |
| Clip age | File time | Recording time from the file name |
| Partly recorded clips | Kept as copied | Re-checked and fetched again |
| Non-dashcam files in the folder | Any `.MP4` can be pruned | Only VIOFO-named clips are pruned |

## License

[MIT](LICENSE). The original viofo-sync is © 2026 Johan Thorén. The Windows
port is © 2026 PreBurntToast. Both notices are in
`LICENSE` and must be kept in copies.
