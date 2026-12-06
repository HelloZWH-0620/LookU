# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 OhMyCPU contributors

param(
    [string]$Address = "127.0.0.2",
    [int]$Port = 8765,
    [switch]$NoBrowser
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$indexPath = Join-Path $scriptDir "index.html"
$versionPath = Join-Path $scriptDir "VERSION"

if (Test-Path -LiteralPath $versionPath) {
    $script:appVersion = (Get-Content -LiteralPath $versionPath -Raw).Trim()
}
else {
    $script:appVersion = "dev"
}

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class CpuSampler
{
    [StructLayout(LayoutKind.Sequential)]
    private struct FILETIME
    {
        public uint Low;
        public uint High;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetSystemTimes(
        out FILETIME idleTime,
        out FILETIME kernelTime,
        out FILETIME userTime);

    private static ulong lastIdle;
    private static ulong lastKernel;
    private static ulong lastUser;
    private static bool primed;

    private static ulong ToUInt64(FILETIME value)
    {
        return ((ulong)value.High << 32) | value.Low;
    }

    // Returns total CPU usage (all cores) since the previous call.
    public static double Sample()
    {
        FILETIME idleTime;
        FILETIME kernelTime;
        FILETIME userTime;

        if (!GetSystemTimes(out idleTime, out kernelTime, out userTime))
        {
            return 0.0;
        }

        ulong idle = ToUInt64(idleTime);
        ulong kernel = ToUInt64(kernelTime);
        ulong user = ToUInt64(userTime);

        if (!primed)
        {
            lastIdle = idle;
            lastKernel = kernel;
            lastUser = user;
            primed = true;
            return 0.0;
        }

        ulong idleDelta = idle - lastIdle;
        ulong kernelDelta = kernel - lastKernel;
        ulong userDelta = user - lastUser;

        lastIdle = idle;
        lastKernel = kernel;
        lastUser = user;

        ulong totalDelta = kernelDelta + userDelta;
        if (totalDelta == 0)
        {
            return 0.0;
        }

        // Kernel time includes idle time, so busy time is total - idle.
        double percent = (1.0 - ((double)idleDelta / (double)totalDelta)) * 100.0;

        if (percent < 0.0) { return 0.0; }
        if (percent > 100.0) { return 100.0; }
        return percent;
    }
}
"@

if (-not (Test-Path -LiteralPath $indexPath)) {
    Write-Host "ERROR: index.html was not found next to server.ps1." -ForegroundColor Red
    exit 1
}

function Get-CpuUsage {
    $now = [DateTime]::UtcNow
    $elapsedMs = ($now - $script:lastSampleAt).TotalMilliseconds

    if ($script:lastSampleAt -ne [DateTime]::MinValue -and $elapsedMs -lt 200) {
        return $script:lastUsage
    }

    # Discard a stale baseline after an idle period, so the first value sent to
    # a newly opened page reflects the current load instead of a long average.
    if ($script:lastSampleAt -eq [DateTime]::MinValue -or $elapsedMs -gt 2000) {
        [CpuSampler]::Sample() | Out-Null
        Start-Sleep -Milliseconds 200
    }

    $value = [CpuSampler]::Sample()
    $value = [Math]::Round($value, 1)
    $script:lastUsage = $value
    $script:lastSampleAt = $now
    return $value
}

# Prime the counter, then take a real sample over a short interval.
[CpuSampler]::Sample() | Out-Null
Start-Sleep -Milliseconds 300
$script:lastUsage = [Math]::Round([CpuSampler]::Sample(), 1)
$script:lastSampleAt = [DateTime]::UtcNow

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://$Address`:$Port/")

try {
    $listener.Start()
}
catch {
    Write-Host ""
    Write-Host "ERROR: Cannot listen on http://$Address`:$Port/" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host "The address/port may already be in use. Stop the other server or choose another port, e.g.:" -ForegroundColor Yellow
    Write-Host "  powershell -NoProfile -ExecutionPolicy Bypass -File server.ps1 -Port 8766" -ForegroundColor Yellow
    exit 1
}

$url = "http://$Address`:$Port/"
Write-Host ""
Write-Host "OhMyCPU $($script:appVersion) is running." -ForegroundColor Green
Write-Host "URL: $url"
Write-Host "Listening on the loopback interface only. Press Ctrl+C or close this window to stop."
Write-Host ""

if (-not $NoBrowser) {
    try {
        Start-Process $url
    }
    catch {
        Write-Host "Open the URL above in a browser or WebView2." -ForegroundColor Yellow
    }
}

try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        $request = $context.Request
        $response = $context.Response

        try {
            $method = $request.HttpMethod
            $path = $request.Url.AbsolutePath

            $response.Headers["Cache-Control"] = "no-store, no-cache, must-revalidate, max-age=0"
            $response.Headers["Pragma"] = "no-cache"
            $response.Headers["X-Content-Type-Options"] = "nosniff"
            $response.Headers["Access-Control-Allow-Origin"] = "*"
            $response.Headers["Access-Control-Allow-Methods"] = "GET, OPTIONS"
            $response.Headers["Access-Control-Allow-Headers"] = "Content-Type"

            if ($method -eq "OPTIONS") {
                $response.StatusCode = 204
            }
            elseif ($method -ne "GET") {
                $response.StatusCode = 405
                $response.ContentType = "text/plain; charset=utf-8"
                $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes("Method Not Allowed")
                $response.ContentLength64 = $bodyBytes.Length
                $response.OutputStream.Write($bodyBytes, 0, $bodyBytes.Length)
            }
            elseif ($path -eq "/health") {
                $json = '{"status":"ok","version":"' + $script:appVersion.Replace('\', '\\').Replace('"', '\"') + '"}'
                $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($json)
                $response.StatusCode = 200
                $response.ContentType = "application/json; charset=utf-8"
                $response.ContentLength64 = $bodyBytes.Length
                $response.OutputStream.Write($bodyBytes, 0, $bodyBytes.Length)
            }
            elseif ($path -eq "/api/cpu") {
                $usage = Get-CpuUsage
                $usageText = $usage.ToString("0.0", [System.Globalization.CultureInfo]::InvariantCulture)
                $json = '{"usage":' + $usageText + ',"unit":"percent"}'
                $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes($json)
                $response.StatusCode = 200
                $response.ContentType = "application/json; charset=utf-8"
                $response.ContentLength64 = $bodyBytes.Length
                $response.OutputStream.Write($bodyBytes, 0, $bodyBytes.Length)
            }
            elseif ($path -eq "/" -or $path -eq "/index.html") {
                $bodyBytes = [System.IO.File]::ReadAllBytes($indexPath)
                $response.StatusCode = 200
                $response.ContentType = "text/html; charset=utf-8"
                $response.ContentLength64 = $bodyBytes.Length
                $response.OutputStream.Write($bodyBytes, 0, $bodyBytes.Length)
            }
            elseif ($path -eq "/favicon.ico") {
                $response.StatusCode = 204
            }
            else {
                $response.StatusCode = 404
                $response.ContentType = "text/plain; charset=utf-8"
                $bodyBytes = [System.Text.Encoding]::UTF8.GetBytes("Not Found")
                $response.ContentLength64 = $bodyBytes.Length
                $response.OutputStream.Write($bodyBytes, 0, $bodyBytes.Length)
            }
        }
        catch {
            Write-Host ("Request error: " + $_.Exception.Message) -ForegroundColor DarkYellow
        }
        finally {
            try { $response.Close() } catch { }
        }
    }
}
finally {
    try { $listener.Stop() } catch { }
    try { $listener.Close() } catch { }
    Write-Host "OhMyCPU stopped."
}
