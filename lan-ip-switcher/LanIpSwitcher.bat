@echo off
setlocal
cd /d "%~dp0"

where powershell.exe >nul 2>&1
if %errorLevel% neq 0 (
    echo This tool needs Windows PowerShell, which was not found.
    pause
    exit /b 1
)

rem --elevated means this process already asked for admin, so do not ask again.
if /I "%~1"=="--elevated" goto :run

net session >nul 2>&1
if %errorLevel%==0 goto :run

set "LAN_IP_SWITCHER_BAT=%~f0"
powershell.exe -NoProfile -WindowStyle Hidden -Command "try { Start-Process -FilePath $env:LAN_IP_SWITCHER_BAT -ArgumentList '--elevated' -Verb RunAs -ErrorAction Stop; exit 0 } catch { exit 1 }"
if %errorLevel%==0 exit /b 0

:run
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0Switch-LanIp.ps1"
exit /b 0
