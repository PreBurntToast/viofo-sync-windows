' Launcher used by the "VIOFO Sync" scheduled task and Start menu shortcuts,
' so no console window flashes up.
'   run-hidden.vbs                  -> runs a sync (viofo-sync.ps1) and waits
'   run-hidden.vbs -Action Status   -> opens a window (viofo-sync-ui.ps1)
Dim fso, shell, dir, args, i, cmd
Set fso = CreateObject("Scripting.FileSystemObject")
Set shell = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
If WScript.Arguments.Count = 0 Then
    WScript.Quit shell.Run("powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File """ & dir & "\viofo-sync.ps1""", 0, True)
Else
    args = ""
    For i = 0 To WScript.Arguments.Count - 1
        args = args & " """ & Replace(WScript.Arguments(i), """", "") & """"
    Next
    cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File """ & dir & "\viofo-sync-ui.ps1""" & args
    shell.Run cmd, 0, False
End If
