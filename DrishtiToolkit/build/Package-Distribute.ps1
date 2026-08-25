# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Produces both a standard and an obfuscated shipping build, each as a
    complete, self-contained folder under build\Distribute.

.DESCRIPTION
    "wails build" only leaves an exe in build\bin, and that exe cannot run
    without the engines\ folder beside it. This assembles the FULL deliverable
    twice:

      Distribute\DrishtiToolkit-<ver>\            standard release (stripped)
      Distribute\DrishtiToolkit-<ver>-protected\  obfuscated (garble), if available

    Each folder contains the exe, engines\, tools\, HOW-TO-USE.md and LICENSE -
    everything a client machine needs, nothing it does not. Optionally zips each.

.PARAMETER Version
    Version to stamp. Defaults to today's date.

.PARAMETER Zip
    Also produce a .zip of each folder.

.PARAMETER SkipProtected
    Only build the standard release (skip the garble build).

.EXAMPLE
    build\Package-Distribute.ps1 -Version 3.0.0 -Zip
#>
[CmdletBinding()]
param(
    [string]$Version = (Get-Date -Format 'yyyy.MM.dd'),
    [switch]$Zip,
    [switch]$SkipProtected
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$distRoot = Join-Path $root 'build\Distribute'
$binExe   = Join-Path $root 'build\bin\DrishtiToolkit.exe'

Write-Host "=== Drishti Distribute ===" -ForegroundColor Cyan
Write-Host ("  Version    : {0}" -f $Version)
Write-Host ("  Output     : {0}" -f $distRoot)

$commit = ''
try { $commit = (git rev-parse --short HEAD 2>$null).Trim() } catch { }

# Refresh source copyright headers once, up front.
$stamp = Join-Path $root 'build\Stamp-Headers.ps1'
if (Test-Path $stamp) { & $stamp -Root $root | Out-Null }

# A running instance locks its exe and audit log, which breaks the build.
$live = Get-Process -Name 'DrishtiToolkit' -ErrorAction SilentlyContinue
if ($live) {
    Write-Host ''
    Write-Host '  DrishtiToolkit is currently RUNNING and will lock files the build needs.' -ForegroundColor Red
    Write-Host '  Close every open copy of the app, then run this again.' -ForegroundColor Yellow
    Write-Host ('  (PID(s): {0})' -f ($live.Id -join ', ')) -ForegroundColor DarkGray
    exit 1
}

New-Item -ItemType Directory -Path $distRoot -Force | Out-Null

function Assemble-Payload {
    param([string]$Dest)

    if (Test-Path $Dest) { Remove-Item $Dest -Recurse -Force }
    New-Item -ItemType Directory -Path $Dest -Force | Out-Null

    Copy-Item $binExe -Destination $Dest -Force

    foreach ($folder in @('engines', 'tools')) {
        $src = Join-Path $root $folder
        if (Test-Path $src) {
            Copy-Item $src -Destination (Join-Path $Dest $folder) -Recurse -Force
        }
    }
    foreach ($file in @('HOW-TO-USE.md', 'LICENSE')) {
        $src = Join-Path $root $file
        if (Test-Path $src) { Copy-Item $src -Destination $Dest -Force }
    }

    # Strip anything that should never ship with a client build.
    foreach ($junk in @('_testout', '_to_delete')) {
        Get-ChildItem -Path $Dest -Recurse -Directory -Filter $junk -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
    # Loose dev/test scripts do not belong in tools\ on a client build.
    Get-ChildItem -Path $Dest -Filter 'Test*.ps1' -Recurse -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
}

function Build {
    param([switch]$Obfuscate)

    $ldflags = "-s -w -X 'main.appVersion=$Version' -X 'main.appCommit=$commit'"
    # Not -clean: it wipes build\bin including the runtime Data\ folder, which
    # a still-open app instance locks. We remove just the exe and the throwaway
    # runtime data ourselves, tolerating a lock rather than failing the build.
    Remove-Item $binExe -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $root 'build\bin\Data') -Recurse -Force -ErrorAction SilentlyContinue
    $args = @('build', '-ldflags', $ldflags, '-trimpath')
    if ($Obfuscate) { $args += @('-compiler', 'garble') }

    Write-Host ""
    Write-Host ("Building {0} ..." -f $(if ($Obfuscate) { 'PROTECTED (garble)' } else { 'standard' })) -ForegroundColor Cyan
    & wails @args
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $binExe)) {
        throw ("wails build failed ({0})." -f $(if ($Obfuscate) { 'protected' } else { 'standard' }))
    }
}

# --- 1. Standard release ---------------------------------------------------
Build
$standardDir = Join-Path $distRoot ("DrishtiToolkit-{0}" -f $Version)
Assemble-Payload -Dest $standardDir
Write-Host ("  Assembled: {0}" -f $standardDir) -ForegroundColor Green

# --- 2. Protected (obfuscated) release -------------------------------------
$protectedDir = $null
if (-not $SkipProtected) {
    if (Get-Command garble -ErrorAction SilentlyContinue) {
        Build -Obfuscate
        $protectedDir = Join-Path $distRoot ("DrishtiToolkit-{0}-protected" -f $Version)
        Assemble-Payload -Dest $protectedDir
        Write-Host ("  Assembled: {0}" -f $protectedDir) -ForegroundColor Green
    } else {
        Write-Host ""
        Write-Host "  garble not installed - skipping the protected build." -ForegroundColor Yellow
        Write-Host "  Install it once, then re-run:  go install mvdan.cc/garble@latest" -ForegroundColor Yellow
    }
}

# --- 3. Optional zips ------------------------------------------------------
if ($Zip) {
    Write-Host ""
    foreach ($dir in @($standardDir, $protectedDir)) {
        if ($dir -and (Test-Path $dir)) {
            $zipPath = "$dir.zip"
            if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
            Compress-Archive -Path $dir -DestinationPath $zipPath -Force
            Write-Host ("  Zipped: {0}" -f $zipPath) -ForegroundColor Green
        }
    }
}

Write-Host ""
Write-Host "Done. Both builds are under:" -ForegroundColor Green
Write-Host ("  {0}" -f $distRoot) -ForegroundColor White
Write-Host ""
Write-Host "Each folder is self-contained - hand the whole folder to a client, not just the exe." -ForegroundColor Cyan
Write-Host "Ownership (Lexington PC Clinic / drishtinoc.com) is embedded in both." -ForegroundColor Cyan
