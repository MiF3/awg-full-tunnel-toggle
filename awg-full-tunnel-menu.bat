@echo off
chcp 65001 >nul
title AWG Full Tunnel Toggle

set "SCRIPT=%~dp0awg-full-tunnel-menu.ps1"

echo =======================================================
echo              AWG FULL TUNNEL TOGGLE
echo =======================================================
echo Starting tool...
echo.

powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File ""%SCRIPT%""'"

