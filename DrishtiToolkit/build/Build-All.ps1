# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    THE build command. Produces the dev build for THIS computer and refreshes
    the Distribute folder in one go, so the two never drift apart.

.DESCRIPTION
    Run this instead of "wails build". It:

      1. Builds the standard release ONCE (stripped, version-stamped).
      2. Leaves it runnable in place at  build\bin\  with engines\ and tools\
         beside it - this is the copy you run and test on this machine.
      3. Copies that exact payload into
         build\Distribute\DrishtiToolkit-<ver>\   (the shippable folder).
      4. If garble is installed, also builds a PROTECTED (obfuscated) copy into
         build\Distribute\DrishtiToolkit-<ver>-protected\ .

    Because dev and Distribute come from the SAME compile, what you test is
    exactly what you ship.

.PARAMETER Version
    Version to stamp and to name the Distribute folder. Defaults to the
    productVersion in wails.json, or today's date if that can't be read.

.PARAMETER Zip
    Also produce a .zip of each Distribute folder.

.PARAMETER SkipProtected
    Skip the garble (obfuscated) build - dev + standard Distribute only.

.EXAMPLE
    .\build\Build-All.ps1
    .\build\Build-All.ps1 -Zip
#>
[CmdletBinding()]
param(
    [string]$Version,
    [switch]$Zip,
    [switch]$SkipProtected
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

# --- Version -------------------------------------------------------------
if (-not $Version) {
    try {
        $wj = Get-Content (Join-Path $root 'wails.json') -Raw | ConvertFrom-Json
        if ($wj.info.productVersion) { $Version = $wj.info.productVersion }
    } catch { }
}
if (-not $Version) { $Version = (Get-Date -Format 'yyyy.MM.dd') }

$binDir   = Join-Path $root 'build\bin'
$binExe   = Join-Path $binDir 'DrishtiToolkit.exe'
$distRoot = Join-Path $root 'build\Distribute'

Write-Host "=== Drishti Toolkit :: Build-All (dev + Distribute) ===" -ForegroundColor Cyan
Write-Host ("  Version : {0}" -f $Version)

# --- Guard: a running instance locks the exe -----------------------------
$live = Get-Process -Name 'DrishtiToolkit' -ErrorAction SilentlyContinue
if ($live) {
    Write-Host ''
    Write-Host '  DrishtiToolkit is RUNNING - it locks build\bin\DrishtiToolkit.exe.' -ForegroundColor Red
    Write-Host '  Close every open copy of the app, then run this again.' -ForegroundColor Yellow
    Write-Host ('  (PID(s): {0})' -f ($live.Id -join ', ')) -ForegroundColor DarkGray
    exit 1
}

# --- Commit + header stamp ----------------------------------------------
$commit = ''
try { $commit = (git rev-parse --short HEAD 2>$null).Trim() } catch { }
if ($commit) { Write-Host ("  Commit  : {0}" -f $commit) }

$env:WAILS_BUILD_VERSION = $Version
$stamp = Join-Path $root 'build\Stamp-Headers.ps1'
if (Test-Path $stamp) {
    Write-Host "  Stamping source headers..." -ForegroundColor DarkGray
    & $stamp -Root $root | Out-Null
}

$ldflags = "-s -w -X 'main.appVersion=$Version' -X 'main.appCommit=$commit'"

function Invoke-WailsBuild {
    param([switch]$Obfuscate)
    # Never -clean: it wipes build\bin (engines included). Remove only the exe
    # and throwaway runtime data.
    Remove-Item $binExe -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $binDir 'Data') -Recurse -Force -ErrorAction SilentlyContinue
    $wargs = @('build', '-ldflags', $ldflags, '-trimpath')
    if ($Obfuscate) { $wargs += @('-compiler', 'garble') }
    Write-Host ''
    Write-Host ("Building {0} ..." -f $(if ($Obfuscate) {'PROTECTED (garble)'} else {'standard'})) -ForegroundColor Cyan
    Write-Host ("Running: wails {0}" -f ($wargs -join ' ')) -ForegroundColor DarkGray
    & wails @wargs
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $binExe)) {
        throw ("wails build failed ({0})." -f $(if ($Obfuscate) {'protected'} else {'standard'}))
    }
}

# Copy engines\ and tools\ next to a target exe (needed at runtime).
function Sync-Runtime {
    param([string]$Dest)
    foreach ($f in @('engines','tools')) {
        $src = Join-Path $root $f
        if (Test-Path $src) {
            $dst = Join-Path $Dest $f
            New-Item -ItemType Directory -Path $dst -Force | Out-Null
            Copy-Item (Join-Path $src '*') -Destination $dst -Recurse -Force
        }
    }
}

# Assemble a clean, self-contained client folder from the current build\bin exe.
function Assemble-Payload {
    param([string]$Dest)
    if (Test-Path $Dest) { Remove-Item $Dest -Recurse -Force }
    New-Item -ItemType Directory -Path $Dest -Force | Out-Null
    Copy-Item $binExe -Destination $Dest -Force
    Sync-Runtime -Dest $Dest
    foreach ($file in @('HOW-TO-USE.md','LICENSE')) {
        $src = Join-Path $root $file
        if (Test-Path $src) { Copy-Item $src -Destination $Dest -Force }
    }
    # Strip anything that must never reach a client.
    foreach ($junk in @('_testout','_to_delete','Data')) {
        Get-ChildItem -Path $Dest -Recurse -Directory -Filter $junk -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
    Get-ChildItem -Path $Dest -Filter 'Test*.ps1' -Recurse -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

New-Item -ItemType Directory -Path $distRoot -Force | Out-Null

# --- 1. Standard build: serves BOTH dev (build\bin) and Distribute --------
Invoke-WailsBuild
Sync-Runtime -Dest $binDir          # dev copy runnable in place
$standardDir = Join-Path $distRoot ("DrishtiToolkit-{0}" -f $Version)
Assemble-Payload -Dest $standardDir # shippable copy from the same exe
Write-Host ''
Write-Host ("  DEV build      : {0}" -f $binExe) -ForegroundColor Green
Write-Host ("  Distribute std : {0}" -f $standardDir) -ForegroundColor Green

# --- 2. Protected (obfuscated) Distribute copy ----------------------------
$protectedDir = $null
if (-not $SkipProtected) {
    if (Get-Command garble -ErrorAction SilentlyContinue) {
        Invoke-WailsBuild -Obfuscate
        $protectedDir = Join-Path $distRoot ("DrishtiToolkit-{0}-protected" -f $Version)
        Assemble-Payload -Dest $protectedDir
        Write-Host ("  Distribute prot: {0}" -f $protectedDir) -ForegroundColor Green
        # Rebuild the dev/standard exe so build\bin is the plain (debuggable)
        # build, not the garbled one left behind by the protected compile.
        Invoke-WailsBuild
        Sync-Runtime -Dest $binDir
    } else {
        Write-Host ''
        Write-Host "  garble not installed - skipping the protected build." -ForegroundColor Yellow
        Write-Host "  Install once:  go install mvdan.cc/garble@latest" -ForegroundColor Yellow
    }
}

# --- 3. Optional zips -----------------------------------------------------
if ($Zip) {
    Write-Host ''
    foreach ($dir in @($standardDir, $protectedDir)) {
        if ($dir -and (Test-Path $dir)) {
            $zipPath = "$dir.zip"
            if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
            Compress-Archive -Path $dir -DestinationPath $zipPath -Force
            Write-Host ("  Zipped: {0}" -f $zipPath) -ForegroundColor Green
        }
    }
}

Write-Host ''
Write-Host "Done." -ForegroundColor Green
Write-Host ("  Run/test on THIS computer:  {0}" -f $binExe) -ForegroundColor White
Write-Host ("  Hand to clients:            {0}\" -f $distRoot) -ForegroundColor White
Write-Host "Each Distribute folder is self-contained - ship the whole folder, not just the exe." -ForegroundColor Cyan
