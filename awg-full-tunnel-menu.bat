@echo off
chcp 65001 >nul
title AWG Full Tunnel Toggle

set "SCRIPT_URL=https://raw.githubusercontent.com/MiF3/awg-full-tunnel-toggle/master/awg-full-tunnel-menu.ps1"
set "SCRIPT=%TEMP%\awg-full-tunnel-menu.ps1"

echo =======================================================
echo              AWG FULL TUNNEL TOGGLE
echo =======================================================
echo Downloading latest script from GitHub...
echo.

where powershell >nul 2>&1
if not "%errorlevel%"=="0" (
    echo ERROR: PowerShell was not found.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Invoke-WebRequest -Uri '%SCRIPT_URL%' -OutFile '%SCRIPT%' -UseBasicParsing; exit 0 } catch { Write-Host $_.Exception.Message; exit 1 }"
if not "%errorlevel%"=="0" (
    echo.
    echo ERROR: Failed to download script.
    echo URL: %SCRIPT_URL%
    pause
    exit /b 1
)

echo Starting tool...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File ""%SCRIPT%""'"
