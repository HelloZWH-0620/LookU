# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 OhMyCPU contributors

<#
.SYNOPSIS
    Installs the OhMyCPU local server and its boot-time scheduled task.
.DESCRIPTION
    Adds the required AppContainer loopback exemption for OhMyLockScreen,
    registers a boot-time task that runs server.ps1 as SYSTEM, and verifies
    the local HTTP endpoint.
.PARAMETER PackageName
    The OhMyLockScreen package name used to detect its AppContainer SID.
.PARAMETER PackageFamilyName
    Override the detected package family name.
.PARAMETER SkipLoopbackExemption
    Do not add the OhMyLockScreen loopback exemption (for other WebView2 hosts).
#>

[CmdletBinding()]
param(
    [string]$PackageName = "HelloWRC.Dev.OhMyLockScreen",
    [string]$PackageFamilyName = "",
    [switch]$SkipLoopbackExemption
)

$ErrorActionPreference = "Stop"
$taskName = "OhMyCPU Server"
$legacyTaskName = "OhMyLockScreen CPU Monitor"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$installDir = Join-Path $env:ProgramData "OhMyCPU"
$appDir = Join-Path $installDir "app"
$versionPath = Join-Path $root "VERSION"
$healthUrl = "http://127.0.0.2:8765/health"

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-IsAdministrator)) {
    Write-Host "OhMyCPU setup needs administrator privileges."
    Write-Host "A new elevated setup window will open. Approve the UAC prompt to continue."
    $psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    $argumentLine = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
    if ($PackageFamilyName) {
        $argumentLine += ' -PackageFamilyName "{0}"' -f $PackageFamilyName
    }
    if ($SkipLoopbackExemption) {
        $argumentLine += " -SkipLoopbackExemption"
    }
    Start-Process -FilePath $psExe -ArgumentList $argumentLine -Verb RunAs
    return
}

$sourceFiles = @("server.ps1", "index.html", "VERSION", "LICENSE.txt")
foreach ($file in $sourceFiles) {
    if (-not (Test-Path -LiteralPath (Join-Path $root $file))) {
        throw "$file was not found next to setup.ps1."
    }
}

$version = if (Test-Path -LiteralPath $versionPath) {
    (Get-Content -LiteralPath $versionPath -Raw).Trim()
}
else {
    "dev"
}

Write-Host ""
Write-Host "OhMyCPU $version setup" -ForegroundColor Cyan
Write-Host "Project directory: $root"
Write-Host ""

# ---------------------------------------------------------------------------
# 1. AppContainer loopback exemption
# ---------------------------------------------------------------------------
if (-not $SkipLoopbackExemption) {
    $familyName = $PackageFamilyName
    if (-not $familyName) {
        $package = Get-AppxPackage -Name $PackageName -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($package) {
            $familyName = $package.PackageFamilyName
        }
    }

    if ($familyName) {
        $checkNetIsolation = Join-Path $env:SystemRoot "System32\CheckNetIsolation.exe"
        $exemptions = & $checkNetIsolation LoopbackExempt -s 2>&1 | Out-String
        if ($exemptions -match [regex]::Escape($familyName)) {
            Write-Host "[OK] Loopback exemption already present: $familyName" -ForegroundColor Green
        }
        else {
            $output = & $checkNetIsolation LoopbackExempt -a "-n=$familyName" 2>&1 | Out-String
            if ($LASTEXITCODE -eq 0) {
                Write-Host "[OK] Loopback exemption added: $familyName" -ForegroundColor Green
            }
            else {
                Write-Warning "Could not add the loopback exemption for $familyName."
                Write-Warning $output.Trim()
                Write-Warning "OhMyLockScreen may not be able to load http://127.0.0.2:8765/."
            }
        }
    }
    else {
        Write-Warning "OhMyLockScreen package '$PackageName' was not found."
        Write-Warning "The server will still be installed. If you use another WebView2 host, run setup with -PackageFamilyName <name>."
    }
}
else {
    Write-Host "[SKIP] Loopback exemption was skipped by request." -ForegroundColor Yellow
}

# ---------------------------------------------------------------------------
# 2. Replace old tasks and register the boot-time task
# ---------------------------------------------------------------------------
foreach ($oldTaskName in @($taskName, $legacyTaskName)) {
    $oldTask = Get-ScheduledTask -TaskName $oldTaskName -ErrorAction SilentlyContinue
    if ($oldTask) {
        Stop-ScheduledTask -TaskName $oldTaskName -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 300
        Unregister-ScheduledTask -TaskName $oldTaskName -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host "[OK] Removed old task: $oldTaskName" -ForegroundColor Green
    }
}

for ($i = 0; $i -lt 20; $i++) {
    $listening = Get-NetTCPConnection -LocalPort 8765 -State Listen -ErrorAction SilentlyContinue
    if (-not $listening) {
        break
    }
    Start-Sleep -Milliseconds 250
}

$listening = Get-NetTCPConnection -LocalPort 8765 -State Listen -ErrorAction SilentlyContinue
if ($listening) {
    Write-Warning "Port 8765 is already in use by another process."
    Write-Warning "Stop the other server before starting the OhMyCPU service, or change the port in both server.ps1 and the scene URL."
}

# Install a protected runtime copy. The scheduled task runs as SYSTEM, so it
# must not execute scripts from a user-writable folder such as Downloads.
New-Item -ItemType Directory -Path $appDir -Force | Out-Null
foreach ($file in $sourceFiles) {
    Copy-Item -LiteralPath (Join-Path $root $file) -Destination $appDir -Force
}

$icacls = Join-Path $env:SystemRoot "System32\icacls.exe"

# Protect the installation directory. The ACL is first applied to the folder,
# then the copied children are reset so they inherit the new folder ACL.
& $icacls $installDir /inheritance:r /grant:r `
    "*S-1-5-18:(OI)(CI)F" `
    "*S-1-5-32-544:(OI)(CI)F" `
    "*S-1-5-32-545:(OI)(CI)RX" `
    /Q | Out-Null
$folderAclExitCode = $LASTEXITCODE
& $icacls (Join-Path $installDir "*") /reset /T /C /Q | Out-Null
$childAclExitCode = $LASTEXITCODE

if ($folderAclExitCode -ne 0 -or $childAclExitCode -ne 0) {
    Write-Warning "Failed to apply restrictive ACLs to $installDir."
    Write-Warning "The boot-time task may execute a writable script."
}
else {
    Write-Host "[OK] Runtime installed to $appDir" -ForegroundColor Green
}

$psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
$installedServerPath = Join-Path $appDir "server.ps1"
$actionArgs = '-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -NoBrowser' -f $installedServerPath

$action = New-ScheduledTaskAction `
    -Execute $psExe `
    -Argument $actionArgs `
    -WorkingDirectory $appDir

$trigger = New-ScheduledTaskTrigger -AtStartup

$principal = New-ScheduledTaskPrincipal `
    -UserId "SYSTEM" `
    -LogonType ServiceAccount `
    -RunLevel Highest

$settings = New-ScheduledTaskSettingsSet `
    -StartWhenAvailable `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -RestartCount 999 `
    -RestartInterval (New-TimeSpan -Minutes 1) `
    -MultipleInstances IgnoreNew

Register-ScheduledTask `
    -TaskName $taskName `
    -Action $action `
    -Trigger $trigger `
    -Principal $principal `
    -Settings $settings `
    -Description "OhMyCPU local CPU monitor server. Serves http://127.0.0.2:8765/ for OhMyLockScreen WebView2." `
    -Force | Out-Null

Write-Host "[OK] Boot-time task installed: $taskName" -ForegroundColor Green

Start-ScheduledTask -TaskName $taskName

# ---------------------------------------------------------------------------
# 3. Verify the endpoint
# ---------------------------------------------------------------------------
$healthy = $false
for ($i = 0; $i -lt 20; $i++) {
    Start-Sleep -Milliseconds 500
    try {
        $health = Invoke-RestMethod -Uri $healthUrl -TimeoutSec 2
        if ($health.status -eq "ok") {
            $healthy = $true
            break
        }
    }
    catch {
        # The task may still be starting.
    }
}

if ($healthy) {
    Write-Host ""
    Write-Host "Setup complete." -ForegroundColor Green
    Write-Host "Installed runtime: $appDir"
    Write-Host "Page:  http://127.0.0.2:8765/"
    Write-Host "Health: $healthUrl"
    Write-Host ""
    Write-Host "The boot task no longer depends on the extracted folder. Keep it if you"
    Write-Host "want to run uninstall.bat or upgrade to a newer release later."
    Write-Host "In OhMyLockScreen, set the WebView2 component URL to the page address above,"
    Write-Host "set its size to 400 x 100, and disable interaction."
}
else {
    Write-Warning "The service was installed but did not answer on $healthUrl within 10 seconds."
    Write-Warning "Run 'Get-ScheduledTask -TaskName `"$taskName`"' as administrator and inspect its state."
    Write-Warning "You can also start server.ps1 manually to see any error message."
}
