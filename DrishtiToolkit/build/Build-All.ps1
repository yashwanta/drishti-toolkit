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

.PARAMETER Version
    Version to stamp and to name the Distribute folder. Defaults to the
    productVersion in wails.json, or today's date if that can't be read.

.PARAMETER Zip
    Also produce a .zip of each Distribute folder.

.PARAMETER SkipProtected
    Skip the garble (obfuscated) build - dev + standard Distribute only.

.PARAMETER Trial
    Build the 14-day trial edition (DrishtiToolkit-Trial.exe).
    Reads the license signing secret from build\.build-secrets.ps1.
    Do NOT pass the secret on the command line.

.EXAMPLE
    .\build\Build-All.ps1
    .\build\Build-All.ps1 -Zip
    .\build\Build-All.ps1 -Trial
    .\build\Build-All.ps1 -Trial -Zip
#>
[CmdletBinding()]
param(
    [string]$Version,
    [switch]$Zip,
    [switch]$SkipProtected,
    [switch]$Trial
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

# --- Trial: load license secret from private file (never from command line) ---
$trialSecret = ''
if ($Trial) {
    $secretsFile = Join-Path $PSScriptRoot '.build-secrets.ps1'
    if (-not (Test-Path $secretsFile)) {
        Write-Host ''
        Write-Host '  ERROR: build\.build-secrets.ps1 not found.' -ForegroundColor Red
        Write-Host '  Create it with:  $DrishtiLicenseSecret = ''your-secret''' -ForegroundColor Yellow
        Write-Host '  This file is gitignored — never commit it.' -ForegroundColor Yellow
        exit 1
    }
    . $secretsFile
    if (-not $DrishtiLicenseSecret) {
        Write-Host '  ERROR: $DrishtiLicenseSecret not set in build\.build-secrets.ps1' -ForegroundColor Red
        exit 1
    }
    $trialSecret = $DrishtiLicenseSecret
    Write-Host '  Trial mode: license secret loaded from build\.build-secrets.ps1' -ForegroundColor DarkGray
}

# --- Version -------------------------------------------------------------
if (-not $Version) {
    try {
        $wj = Get-Content (Join-Path $root 'wails.json') -Raw | ConvertFrom-Json
        if ($wj.info.productVersion) { $Version = $wj.info.productVersion }
    } catch { }
}
if (-not $Version) { $Version = (Get-Date -Format 'yyyy.MM.dd') }

$binDir   = Join-Path $root 'build\bin'
$distRoot = Join-Path $root 'build\Distribute'
$exeName    = if ($Trial) { 'DrishtiToolkit-Trial.exe' } else { 'DrishtiToolkit.exe' }
$binExe     = Join-Path $binDir $exeName
$distSuffix = if ($Trial) { "$Version-Trial" } else { $Version }

Write-Host ''
Write-Host ("=== Drishti Toolkit :: Build-All ({0}) ===" -f $(if ($Trial) {'TRIAL EDITION'} else {'dev + Distribute'})) -ForegroundColor Cyan
Write-Host ("  Version : {0}" -f $Version)
if ($Trial) { Write-Host "  Edition : Trial (14-day, license key activation)" -ForegroundColor Yellow }

# --- Guard: a running instance locks the exe -----------------------------
$procName = if ($Trial) { 'DrishtiToolkit-Trial' } else { 'DrishtiToolkit' }
$live = Get-Process -Name $procName -ErrorAction SilentlyContinue
if ($live) {
    Write-Host ''
    Write-Host ("  {0} is RUNNING - it locks the exe." -f $exeName) -ForegroundColor Red
    Write-Host '  Close every open copy of the app, then run this again.' -ForegroundColor Yellow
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

$trialVersion = if ($Trial) { "$Version-Trial" } else { $Version }
$ldflags = "-s -w -X 'main.appVersion=$trialVersion' -X 'main.appCommit=$commit'"
if ($Trial) {
    $ldflags += " -X 'main.buildEdition=trial' -X 'main.licenseSecret=$trialSecret'"
}

function Invoke-WailsBuild {
    param([switch]$Obfuscate)
    Remove-Item $binExe -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $binDir 'Data') -Recurse -Force -ErrorAction SilentlyContinue
    $wargs = @('build', '-ldflags', $ldflags, '-trimpath')
    if ($Obfuscate) { $wargs += @('-compiler', 'garble') }
    Write-Host ''
    Write-Host ("Building {0} ..." -f $(if ($Obfuscate) {'PROTECTED (garble)'} else {'standard'})) -ForegroundColor Cyan
    $safeArgs = ($wargs -join ' ') -replace [regex]::Escape($trialSecret), '***'
    Write-Host ("Running: wails {0}" -f $safeArgs) -ForegroundColor DarkGray
    & wails @wargs
    if ($LASTEXITCODE -ne 0) { throw ("wails build failed.") }
    if ($Trial) {
        $defaultExe = Join-Path $binDir 'DrishtiToolkit.exe'
        if ((Test-Path $defaultExe) -and $defaultExe -ne $binExe) {
            Move-Item $defaultExe $binExe -Force
        }
    }
}

function Sync-Runtime {
    param([string]$Dest)
    foreach ($f in @('engines', 'tools')) {
        $src = Join-Path $root $f
        if (Test-Path $src) {
            $dst = Join-Path $Dest $f
            New-Item -ItemType Directory -Path $dst -Force | Out-Null
            Copy-Item (Join-Path $src '*') -Destination $dst -Recurse -Force
            if ($Trial) {
                Remove-Item (Join-Path $dst 'New-DrishtiLicense.ps1') -Force -ErrorAction SilentlyContinue
            }
        }
    }
}

function Assemble-Payload {
    param([string]$Dest)
    if (Test-Path $Dest) { Remove-Item $Dest -Recurse -Force }
    New-Item -ItemType Directory -Path $Dest -Force | Out-Null
    Copy-Item $binExe -Destination $Dest -Force
    Sync-Runtime -Dest $Dest
    foreach ($file in @('HOW-TO-USE.md', 'LICENSE')) {
        $src = Join-Path $root $file
        if (Test-Path $src) { Copy-Item $src -Destination $Dest -Force }
    }
    foreach ($junk in @('_testout', '_to_delete', 'Data')) {
        Get-ChildItem -Path $Dest -Recurse -Directory -Filter $junk -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
    Get-ChildItem -Path $Dest -Filter 'Test*.ps1' -Recurse -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue
}

New-Item -ItemType Directory -Path $distRoot -Force | Out-Null

Invoke-WailsBuild
Sync-Runtime -Dest $binDir
$standardDir = Join-Path $distRoot ("DrishtiToolkit-{0}" -f $distSuffix)
Assemble-Payload -Dest $standardDir
Write-Host ''
Write-Host ("  Build output   : {0}" -f $binExe) -ForegroundColor Green
Write-Host ("  Distribute     : {0}" -f $standardDir) -ForegroundColor Green

if ($Trial) {
    Write-Host ''
    Write-Host '  TRIAL SECURITY CHECK:' -ForegroundColor Yellow
    if (Test-Path (Join-Path $standardDir 'tools\New-DrishtiLicense.ps1')) {
        Write-Host '  !! ERROR: New-DrishtiLicense.ps1 in trial package!' -ForegroundColor Red
    } else {
        Write-Host '  OK: New-DrishtiLicense.ps1 correctly excluded.' -ForegroundColor Green
    }
}

$protectedDir = $null
if (-not $SkipProtected -and -not $Trial) {
    if (Get-Command garble -ErrorAction SilentlyContinue) {
        Invoke-WailsBuild -Obfuscate
        $protectedDir = Join-Path $distRoot ("DrishtiToolkit-{0}-protected" -f $distSuffix)
        Assemble-Payload -Dest $protectedDir
        Write-Host ("  Distribute prot: {0}" -f $protectedDir) -ForegroundColor Green
        Invoke-WailsBuild
        Sync-Runtime -Dest $binDir
    } else {
        Write-Host ''
        Write-Host "  garble not installed - skipping the protected build." -ForegroundColor Yellow
        Write-Host "  Install once:  go install mvdan.cc/garble@latest" -ForegroundColor Yellow
    }
}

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
if ($Trial) {
    Write-Host ("  Trial exe    : {0}" -f $binExe) -ForegroundColor White
    Write-Host ("  Ship to site : {0}" -f $standardDir) -ForegroundColor White
    Write-Host "  Generate keys: .\tools\New-DrishtiLicense.ps1 -CustomerID LPC001" -ForegroundColor Cyan
} else {
    Write-Host ("  Run/test on THIS computer:  {0}" -f $binExe) -ForegroundColor White
    Write-Host ("  Hand to clients:            {0}\" -f $distRoot) -ForegroundColor White
    Write-Host "Each Distribute folder is self-contained - ship the whole folder, not just the exe." -ForegroundColor Cyan
}
