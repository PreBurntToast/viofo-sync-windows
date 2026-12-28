@echo off
title VIOFO Sync - Install
rem Double-click this file to install or update VIOFO Sync. No admin rights needed.
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0install.ps1" %*
echo.
pause
