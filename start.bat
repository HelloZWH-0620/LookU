@echo off
rem SPDX-License-Identifier: GPL-3.0-only
rem Copyright (C) 2026 OhMyCPU contributors
setlocal EnableExtensions
cd /d "%~dp0"
set "URL=http://127.0.0.2:8765/"
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"

"%PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "try { $null = Invoke-WebRequest -UseBasicParsing -Uri '%URL%health' -TimeoutSec 2; exit 0 } catch { exit 1 }"
if not errorlevel 1 (
    start "" "%URL%"
    exit /b 0
)

title OhMyCPU Server
"%PS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0server.ps1"

echo.
echo Server stopped. Press any key to close this window.
pause >nul
