# Contributing to VIOFO Sync for Windows

Thanks for helping. VIOFO Sync is a Windows port of
[viofo-sync](https://github.com/johanthoren/viofo-sync) by Johan Thorén.
Bug reports, reports from other VIOFO camera models and pull requests are all
welcome.

## Project layout

| File | What it is |
|---|---|
| `viofo-sync.ps1` | The sync engine: downloads, limits, status (`-StatusJson`), setup check (`-CheckJson`), camera finder (`-FindCamera`), moving clips into date folders (`-Reorganize`) |
| `viofo-sync-ui.ps1` | The windows: status, Check setup, Settings, Save as incident |
| `install.ps1` / `uninstall.ps1` | Installer and uninstaller (`Install.cmd` / `Uninstall.cmd` run them) |
| `run-hidden.vbs` | Starts the sync and windows without a console window |
| `tests/` | End-to-end tests and the simulated camera |

Everything targets **Windows PowerShell 5.1** (built into Windows 10/11), so
avoid PowerShell 7-only syntax. Keep script files ASCII-only.

## Testing

`tests/Test-ViofoSync.ps1` runs the script against a simulated camera
(`tests/mock-camera.py`, which needs Python 3). The tests cover downloading,
the download order, interrupted syncs and the backlog, status and check
output, date folders and moving existing footage into them, the camera
finder, the update check, the size and age limits, locked-clip and incident
protection, not downloading again, re-fetching
grown clips, never calling delete links, refusing hostile files, the
file-size cap, the low-disk stop and offline behaviour.

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\Test-ViofoSync.ps1
```

`tests/Find-ParamClash.ps1` is a quick static check (no camera needed) for
a variable that accidentally overwrites a function parameter: PowerShell
names are case-insensitive, so `$runIt = { ... }` breaks a `[switch]$RunIt`.

GitHub Actions runs the same tests on Windows for every push, in both
Windows PowerShell 5.1 and PowerShell 7. It also runs
`viofo-sync-ui.ps1 -Action SelfTest`, which builds the status, Check setup,
Settings and Save as incident windows with sample data (without showing
them), checks what they would display, and tests saving settings and
incidents.

## Releasing

Releases are automatic. Bump the version in `viofo-sync.ps1`
(`$ViofoSyncVersion`), `install.ps1` (`$Version`) and README ("Current
version"), add a `## x.y.z` section to CHANGELOG.md, and push to `main`. If
the Windows tests pass, GitHub Actions creates the `vx.y.z` tag and the
release with the ZIP and notes.


## Pictures of the windows

The self-test on GitHub Actions also saves a picture of each window
(`-ScreenshotDir`). Download **window-pictures** from a run's summary page to
check how a design change looks.
