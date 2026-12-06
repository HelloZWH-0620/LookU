@echo off
rem SPDX-License-Identifier: GPL-3.0-only
rem Copyright (C) 2026 OhMyCPU contributors
setlocal
cd /d "%~dp0"
title OhMyCPU Setup

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1"
if errorlevel 1 (
    echo.
    echo Setup failed. Please check the messages above.
    pause
)
