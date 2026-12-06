# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 OhMyCPU contributors

<#
.SYNOPSIS
    Builds a portable OhMyCPU release ZIP and SHA-256 checksum.
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\build-release.ps1
#>

[CmdletBinding()]
param(
    [string]$Version = ""
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$releaseDir = Join-Path $root "release"

if (-not $Version) {
    $versionPath = Join-Path $root "VERSION"
    if (-not (Test-Path -LiteralPath $versionPath)) {
        throw "VERSION was not found. Pass -Version explicitly."
    }
    $Version = (Get-Content -LiteralPath $versionPath -Raw).Trim()
}

if ($Version -notmatch '^\d+\.\d+\.\d+([.-][0-9A-Za-z.-]+)?$') {
    throw "Invalid version '$Version'."
}

$files = @(
    "index.html",
    "server.ps1",
    "setup.ps1",
    "setup.bat",
    "uninstall.ps1",
    "uninstall.bat",
    "start.bat",
    "README.md",
    "CHANGELOG.md",
    "CONTRIBUTING.md",
    "CODE_OF_CONDUCT.md",
    "SECURITY.md",
    "LICENSE.txt",
    "VERSION"
)

foreach ($file in $files) {
    $path = Join-Path $root $file
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Required release file is missing: $file"
    }
}

$stageParent = Join-Path $env:TEMP ("ohmycpu-release-" + [Guid]::NewGuid().ToString("N"))
$stage = Join-Path $stageParent ("OhMyCPU-v$Version")
New-Item -ItemType Directory -Path $stage -Force | Out-Null

try {
    foreach ($file in $files) {
        Copy-Item -LiteralPath (Join-Path $root $file) -Destination $stage -Force
    }

    $assets = Join-Path $root "assets"
    if (-not (Test-Path -LiteralPath $assets)) {
        throw "The assets directory is missing."
    }
    Copy-Item -LiteralPath $assets -Destination $stage -Recurse -Force

    # PowerShell and batch files should have Windows line endings in the ZIP.
    $scriptFiles = Get-ChildItem -LiteralPath $stage -Recurse -File |
        Where-Object { $_.Extension -in @(".ps1", ".bat") }
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    foreach ($scriptFile in $scriptFiles) {
        $text = [System.IO.File]::ReadAllText($scriptFile.FullName)
        $text = $text -replace "`r?`n", "`r`n"
        [System.IO.File]::WriteAllText($scriptFile.FullName, $text, $utf8)
    }

    New-Item -ItemType Directory -Path $releaseDir -Force | Out-Null
    $zipPath = Join-Path $releaseDir "OhMyCPU-v$Version.zip"
    if (Test-Path -LiteralPath $zipPath) {
        Remove-Item -LiteralPath $zipPath -Force
    }

    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $zipStream = [System.IO.File]::Open($zipPath, [System.IO.FileMode]::Create)
    $archive = [System.IO.Compression.ZipArchive]::new(
        $zipStream,
        [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        Get-ChildItem -LiteralPath $stageParent -Recurse -File | ForEach-Object {
            $relativePath = $_.FullName.Substring($stageParent.Length + 1)
            $entryName = $relativePath -replace "\\", "/"
            $entry = $archive.CreateEntry(
                $entryName,
                [System.IO.Compression.CompressionLevel]::Optimal)
            $entry.LastWriteTime = $_.LastWriteTime

            $inputStream = [System.IO.File]::OpenRead($_.FullName)
            $entryStream = $entry.Open()
            try {
                $inputStream.CopyTo($entryStream)
            }
            finally {
                $entryStream.Dispose()
                $inputStream.Dispose()
            }
        }
    }
    finally {
        $archive.Dispose()
        $zipStream.Dispose()
    }

    $hash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $checksumPath = "$zipPath.sha256"
    "$hash  $(Split-Path -Leaf $zipPath)" | Out-File -LiteralPath $checksumPath -Encoding ascii

    $size = [Math]::Round((Get-Item -LiteralPath $zipPath).Length / 1KB, 1)
    Write-Host ""
    Write-Host "Release built successfully." -ForegroundColor Green
    Write-Host "  ZIP:      $zipPath ($size KB)"
    Write-Host "  Checksum: $checksumPath"
    Write-Host "  SHA256:   $hash"
}
finally {
    if (Test-Path -LiteralPath $stageParent) {
        Remove-Item -LiteralPath $stageParent -Recurse -Force -ErrorAction SilentlyContinue
    }
}
