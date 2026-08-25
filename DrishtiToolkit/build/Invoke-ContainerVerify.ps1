# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Runs the build checks inside a Podman container.

.DESCRIPTION
    Compiles the Go internal packages, vets them, typechecks and bundles the
    frontend - without installing Go or Node on this machine.

    This does NOT produce the shippable executable. Wails cannot generate its
    bindings when cross-compiling from Linux, so the GUI exe is built on
    Windows with build\build.ps1. Use this for fast feedback while editing.

.EXAMPLE
    .\build\Invoke-ContainerVerify.ps1

.EXAMPLE
    .\build\Invoke-ContainerVerify.ps1 -Rebuild
#>
[CmdletBinding()]
param(
    [switch]$Rebuild,
    [string]$Engine
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

if (-not $Engine) {
    foreach ($candidate in @('podman', 'docker')) {
        if (Get-Command $candidate -ErrorAction SilentlyContinue) { $Engine = $candidate; break }
    }
}
if (-not $Engine) {
    throw @"
No container engine found.

Install Podman Desktop:  winget install RedHat.Podman-Desktop
Then initialise the VM:  podman machine init; podman machine start

Or skip containers entirely and install the toolchain directly:
  .\build\setup-dev.ps1
"@
}

Write-Host "Using $Engine" -ForegroundColor Cyan

# Podman on Windows runs in a Linux VM, so the repo has to be reachable from
# inside it. Podman Desktop shares the user profile by default; a project
# outside it needs an explicit mount added to the machine.
if ($Engine -eq 'podman') {
    $machine = & podman machine list --format '{{.Name}} {{.Running}}' 2>$null
    if (-not $machine) {
        throw "No Podman machine. Run: podman machine init; podman machine start"
    }
    if ($machine -notmatch 'true') {
        Write-Host '  starting the Podman machine...' -ForegroundColor Yellow
        & podman machine start
    }
}

$image = 'drishti-verify'
$exists = & $Engine image exists $image 2>$null; $imagePresent = ($LASTEXITCODE -eq 0)

if ($Rebuild -or -not $imagePresent) {
    Write-Host "`n=== Building the verification image (first run takes a few minutes)" -ForegroundColor Cyan
    & $Engine build -t $image -f (Join-Path $root 'build\Containerfile') $root
    if ($LASTEXITCODE -ne 0) { throw 'Image build failed.' }
}

# A named volume for the Go and npm caches turns a slow cold check into a
# fast warm one.
& $Engine volume create drishti-cache 2>$null | Out-Null

Write-Host "`n=== Running checks" -ForegroundColor Cyan

# :Z relabels for SELinux hosts and is harmless elsewhere.
& $Engine run --rm `
    -v "${root}:/src:Z" `
    -v 'drishti-cache:/cache' `
    $image

$code = $LASTEXITCODE
Write-Host ''
if ($code -eq 0) {
    Write-Host 'Checks passed. Build the shippable exe on Windows:' -ForegroundColor Green
    Write-Host '  .\build\build.ps1 -Version 3.0.0 -Zip' -ForegroundColor Green
} else {
    Write-Host "Checks failed (exit $code)." -ForegroundColor Red
}
exit $code
