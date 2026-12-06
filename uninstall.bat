@echo off
rem SPDX-License-Identifier: GPL-3.0-only
rem Copyright (C) 2026 OhMyCPU contributors
setlocal
cd /d "%~dp0"
title OhMyCPU Uninstall

powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1"
echo.
pause
