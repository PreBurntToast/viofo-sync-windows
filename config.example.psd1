# viofo-sync configuration (Windows)
# install.ps1 creates this for you at %APPDATA%\viofo-sync\config.psd1.
# To edit by hand: notepad "$env:APPDATA\viofo-sync\config.psd1"
@{
    # The camera's address on your HOME network (Wi-Fi Station Mode).
    # Find it in your router's list of connected devices, and set a DHCP
    # reservation there so it never changes. (192.168.1.254 is only the
    # address when your phone is connected to the camera's own hotspot.)
    CamIP = '192.168.1.50'

    # Camera web server port. VIOFO cameras use 80.
    CamPort = 80

    # Where footage is stored. A dedicated folder; an external drive or a
    # \\server\share path works too. Don't use a OneDrive/Dropbox folder:
    # clips deleted here would also be deleted from the cloud.
    DestDir = 'D:\Dashcam'

    # How clips are filed in the footage folder:
    #   'ByDate' - 2026-12-28\Driving, \Parking, \Locked, \Photos (new installs)
    #   'Camera' - the camera's own layout: Movie, Movie\RO, Movie\Parking, Photo
    # Settings > "By date" can move existing footage into date folders.
    FolderLayout = 'ByDate'

    # How long each automatic run keeps watching for the camera (seconds).
    # The task starts every minute; watching in between lets copying start
    # within a few seconds of the camera joining Wi-Fi. 0 = check once per run.
    WatchSeconds = 50

    # What to copy from the camera:
    #   'All'    - everything: locked clips first, then the newest (default)
    #   'Locked' - only locked (emergency) clips, including parking events, and
    #              photos. Driving clips stay on the camera's SD card until it
    #              records over them. Use this when the camera's Wi-Fi time is
    #              too short to copy every drive.
    SyncScope = 'All'

    # Where "Save as dashcam incident" (File Explorer right-click) puts copies.
    # Incidents are never counted toward the limits or deleted.
    IncidentDir = 'C:\Users\you\Documents\Dashcam incidents'

    # Check this project's GitHub releases once a week and say when a new
    # version is out. Never downloads or installs anything. Off unless you turn it on.
    CheckForUpdates = $false

    # Keep the footage folder at or under this size, deleting the oldest
    # unlocked clips first (like the camera's own loop recording). 0 = no limit.
    MaxFolderGB = 500

    # Delete unlocked clips once they are this many days old (by recording
    # time). Works together with MaxFolderGB: whichever limit is reached first
    # deletes clips. Clips older than this are not downloaded at all.
    # 0 = no age limit.
    MaxAgeDays = 0

    # Also delete oldest clips if the drive's free space drops below MinFreeGB,
    # until it is back up to TargetFreeGB. Set MinFreeGB = 0 to turn this off.
    MinFreeGB    = 20
    TargetFreeGB = 30

    # Show a Windows notification if no new footage arrives for this many days.
    StaleDays = 5

    # Windows notifications ($true = on, $false = off):
    NotifyCopied     = $true   # "Copied 6 new clips (1 locked)"
    NotifyIncomplete = $true   # camera went offline / drive full with clips still waiting
    NotifyStale      = $true   # no new footage for StaleDays days

    # File types that count as clips (for the size limit and deleting).
    PruneExtensions = @('.MP4', '.TS')

    # File types to download. Shortcuts, desktop.ini, scripts and programs are
    # always refused, even if listed here.
    DownloadExtensions = @('.MP4', '.TS', '.JPG')

    # Skip any single file larger than this (protects the drive from a
    # misbehaving or fake camera). VIOFO clips are well under 4 GB.
    MaxFileGB = 4

    # Always leave at least this much free space on the drive. Downloads stop
    # for the run below max(MinFreeGB, ReserveGB).
    ReserveGB = 5

    # Re-check the size of the newest N clips per folder on each run, in case
    # one was copied while the camera was still recording it.
    VerifyNewest = 3
}
