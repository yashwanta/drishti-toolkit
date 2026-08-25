# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Produces a shipping-ready DrishtiToolkit.exe.

.DESCRIPTION
    Differs from a plain "wails build" in three ways that matter for a product
    you hand to clients:

      * Version and commit are stamped into the binary at link time.
      * Debug symbols and the DWARF table are stripped (-s -w), which shrinks
        the binary and removes the easy road into reverse engineering.
      * Optionally runs the build through garble, which obfuscates names and
        literals so the compiled code is far harder to read.

    None of this makes the binary impossible to reverse engineer - nothing
    does - but it raises the effort from trivial to serious, and combined with
    the embedded ownership notices it makes a copied, re-branded build both
    hard to produce and easy to identify.

.PARAMETER Version
    Version string to stamp, e.g. 3.0.0. Defaults to the date.

.PARAMETER Obfuscate
    Build with garble instead of the stock Go compiler. Requires garble:
    go install mvdan.cc/garble@latest

.EXAMPLE
    .\build\Build-Release.ps1 -Version 3.0.0 -Obfuscate
#>
[CmdletBinding()]
param(
    [string]$Version = (Get-Date -Format 'yyyy.MM.dd'),
    [switch]$Obfuscate
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

Write-Host "=== Drishti Toolkit release build ===" -ForegroundColor Cyan
Write-Host ("  Version : {0}" -f $Version)

# Commit, if this is a git checkout.
$commit = ''
try { $commit = (git rev-parse --short HEAD 2>$null).Trim() } catch { }
if ($commit) { Write-Host ("  Commit  : {0}" -f $commit) }

# Stamp ownership into the Windows version resource before building, so the
# EXE's Properties > Details tab carries it too.
$env:WAILS_BUILD_VERSION = $Version

# Refresh copyright headers across source.
if (Test-Path (Join-Path $root 'build\Stamp-Headers.ps1')) {
    Write-Host "  Stamping source headers..." -ForegroundColor DarkGray
    & (Join-Path $root 'build\Stamp-Headers.ps1') -Root $root | Out-Null
}

# Link-time metadata. -s -w strips the symbol table and DWARF debug info.
$ldflags = "-s -w " +
           "-X 'main.appVersion=$Version' " +
           "-X 'main.appCommit=$commit'"

# NOT -clean: it deletes all of build\bin, engines included, which is what
# left a scan with every engine 'not found'. We remove only the exe.
Remove-Item (Join-Path $root 'build\bin\DrishtiToolkit.exe') -Force -ErrorAction SilentlyContinue
$buildArgs = @('build', '-ldflags', $ldflags, '-trimpath')

if ($Obfuscate) {
    $garble = Get-Command garble -ErrorAction SilentlyContinue
    if (-not $garble) {
        Write-Host "garble not found. Install it with:" -ForegroundColor Red
        Write-Host "  go install mvdan.cc/garble@latest" -ForegroundColor Yellow
        exit 1
    }
    Write-Host "  Obfuscation: ON (garble)" -ForegroundColor Green
    # Wails passes -compiler through to the Go toolchain.
    $buildArgs += @('-compiler', 'garble')
} else {
    Write-Host "  Obfuscation: off (pass -Obfuscate to enable)" -ForegroundColor DarkGray
}

Write-Host ""
Write-Host "Running: wails $($buildArgs -join ' ')" -ForegroundColor DarkGray
& wails @buildArgs
if ($LASTEXITCODE -ne 0) { Write-Host "Build failed." -ForegroundColor Red; exit 1 }

# Engines and tools must sit beside the exe at runtime. Copy them into
# build\bin every build, so a run from there can never be missing engines.
foreach ($f in @('engines', 'tools')) {
    $src = Join-Path $root $f
    if (Test-Path $src) {
        $dst = Join-Path $root ('build\bin\' + $f)
        New-Item -ItemType Directory -Path $dst -Force | Out-Null
        Copy-Item (Join-Path $src '*') -Destination $dst -Recurse -Force
    }
}

$exe = Join-Path $root 'build\bin\DrishtiToolkit.exe'
if (Test-Path $exe) {
    $size = [math]::Round((Get-Item $exe).Length / 1MB, 1)
    Write-Host ""
    Write-Host ("Built {0} ({1} MB)" -f $exe, $size) -ForegroundColor Green
    Write-Host "Ownership is embedded and shown in Help/About and the window footer." -ForegroundColor Green
    Write-Host ""
    Write-Host "REMINDER: the engines\ folder must ship ALONGSIDE the exe - the app reads" -ForegroundColor Yellow
    Write-Host "the .ps1 engines from a folder next to itself at runtime." -ForegroundColor Yellow
} else {
    Write-Host "Build reported success but the exe was not found." -ForegroundColor Red
    exit 1
}
