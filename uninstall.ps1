# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 OhMyCPU contributors

<#
.SYNOPSIS
    Removes the OhMyCPU boot-time task.
.DESCRIPTION
    Stops and unregisters the OhMyCPU scheduled task. The optional
    -RemoveLoopbackExemption also removes the OhMyLockScreen loopback exemption
    that setup.ps1 may have added.
#>

[CmdletBinding()]
param(
    [string]$PackageName = "HelloWRC.Dev.OhMyLockScreen",
    [string]$PackageFamilyName = "",
    [switch]$RemoveLoopbackExemption,
    [switch]$RemoveFiles
)

$ErrorActionPreference = "Stop"
$taskName = "OhMyCPU Server"
$legacyTaskName = "OhMyLockScreen CPU Monitor"

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Test-IsAdministrator)) {
    Write-Host "OhMyCPU uninstall needs administrator privileges."
    Write-Host "A new elevated window will open. Approve the UAC prompt to continue."
    $psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    $argumentLine = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
    if ($PackageFamilyName) {
        $argumentLine += ' -PackageFamilyName "{0}"' -f $PackageFamilyName
    }
    if ($RemoveLoopbackExemption) {
        $argumentLine += " -RemoveLoopbackExemption"
    }
    if ($RemoveFiles) {
        $argumentLine += " -RemoveFiles"
    }
    Start-Process -FilePath $psExe -ArgumentList $argumentLine -Verb RunAs
    return
}

foreach ($name in @($taskName, $legacyTaskName)) {
    $task = Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
    if ($task) {
        Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 300
        Unregister-ScheduledTask -TaskName $name -Confirm:$false
        Write-Host "[OK] Removed scheduled task: $name" -ForegroundColor Green
    }
    else {
        Write-Host "[INFO] Scheduled task not found: $name"
    }
}

if ($RemoveLoopbackExemption) {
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
        $output = & $checkNetIsolation LoopbackExempt -d "-n=$familyName" 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0) {
            Write-Host "[OK] Loopback exemption removed: $familyName" -ForegroundColor Green
        }
        else {
            Write-Warning "Could not remove the loopback exemption for $familyName."
            Write-Warning $output.Trim()
        }
    }
    else {
        Write-Warning "OhMyLockScreen was not found, so no loopback exemption was removed."
    }
}

if ($RemoveFiles) {
    $installDir = Join-Path $env:ProgramData "OhMyCPU"
    $expected = [System.IO.Path]::GetFullPath($installDir).TrimEnd('\')
    if (Test-Path -LiteralPath $installDir) {
        $actual = (Resolve-Path -LiteralPath $installDir).Path.TrimEnd('\')
        if ($actual -eq $expected) {
            Remove-Item -LiteralPath $installDir -Recurse -Force
            Write-Host "[OK] Removed installed runtime: $installDir" -ForegroundColor Green
        }
        else {
            Write-Warning "Refusing to remove unexpected install path: $installDir"
        }
    }
}

Write-Host ""
Write-Host "OhMyCPU has been uninstalled from startup."
if (-not $RemoveFiles) {
    Write-Host "The installed runtime in $env:ProgramData\OhMyCPU was kept."
    Write-Host "Use -RemoveFiles to delete it."
}
