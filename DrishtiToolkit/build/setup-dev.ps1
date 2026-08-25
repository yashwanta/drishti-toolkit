# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    One-time developer machine setup for the Drishti Toolkit build.

.DESCRIPTION
    Installs Go, Node.js and the Wails CLI, then verifies the toolchain.
    Safe to re-run: anything already present is left alone.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\build\setup-dev.ps1
#>
[CmdletBinding()]
param(
    [switch]$SkipWinget
)

$ErrorActionPreference = 'Stop'

function Write-Step { param([string]$Message) Write-Host ''; Write-Host ('=== ' + $Message) -ForegroundColor Cyan }
function Write-Ok   { param([string]$Message) Write-Host ('  [ok]   ' + $Message) -ForegroundColor Green }
function Write-Warn { param([string]$Message) Write-Host ('  [warn] ' + $Message) -ForegroundColor Yellow }
function Write-Miss { param([string]$Message) Write-Host ('  [miss] ' + $Message) -ForegroundColor Red }

function Test-Command {
    param([string]$Name)
    return ($null -ne (Get-Command $Name -ErrorAction SilentlyContinue))
}

function Update-SessionPath {
    # Winget updates the machine and user PATH but not the copy this process
    # already has, so refresh it rather than failing on the next check.
    $machinePath = [System.Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath    = [System.Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path    = $machinePath + ';' + $userPath
}

function Install-WithWinget {
    param([string]$Id, [string]$Label)

    if ($SkipWinget) {
        Write-Warn ($Label + ' is missing. Winget install skipped by request.')
        return $false
    }
    if (-not (Test-Command 'winget')) {
        Write-Warn ($Label + ' is missing and winget is unavailable. Install it manually.')
        return $false
    }

    Write-Host ('  installing ' + $Label + ' via winget...')
    winget install --id $Id --exact --silent --accept-source-agreements --accept-package-agreements
    if ($LASTEXITCODE -ne 0) {
        Write-Warn ('winget returned exit code ' + $LASTEXITCODE + ' for ' + $Label + '.')
        return $false
    }

    Update-SessionPath
    return $true
}

Write-Host 'Drishti Toolkit - developer setup' -ForegroundColor White

# ---------------------------------------------------------------------------
Write-Step 'Go toolchain'
if (Test-Command 'go') {
    Write-Ok (go version)
} else {
    Write-Miss 'Go not found'
    if (Install-WithWinget -Id 'GoLang.Go' -Label 'Go') {
        if (Test-Command 'go') { Write-Ok (go version) }
    }
    Write-Host '  Manual download: https://go.dev/dl/'
}

# ---------------------------------------------------------------------------
Write-Step 'Node.js and npm'
if (Test-Command 'node') {
    Write-Ok ('node ' + (node -v))
} else {
    Write-Miss 'Node.js not found'
    if (Install-WithWinget -Id 'OpenJS.NodeJS.LTS' -Label 'Node.js LTS') {
        if (Test-Command 'node') { Write-Ok ('node ' + (node -v)) }
    }
    Write-Host '  Manual download: https://nodejs.org/en/download'
}

# ---------------------------------------------------------------------------
Write-Step 'Wails CLI'
if (Test-Command 'wails') {
    Write-Ok (wails version)
} elseif (Test-Command 'go') {
    Write-Host '  installing the Wails v2 CLI...'
    go install github.com/wailsapp/wails/v2/cmd/wails@latest

    # Go puts installed binaries in GOPATH\bin, which is frequently not on PATH
    # on a fresh machine. Add it for this session and tell the user to make it
    # permanent, rather than failing mysteriously at build time.
    $goPath = (go env GOPATH)
    $goBin  = Join-Path $goPath 'bin'

    if ($env:Path -notlike ('*' + $goBin + '*')) {
        $env:Path = $env:Path + ';' + $goBin
        Write-Warn ('Add this to your PATH permanently: ' + $goBin)
    }

    if (Test-Command 'wails') {
        Write-Ok (wails version)
    } else {
        Write-Miss 'Wails CLI still not on PATH'
    }
} else {
    Write-Warn 'Cannot install the Wails CLI until Go is available.'
}

# ---------------------------------------------------------------------------
Write-Step 'WebView2 runtime (needed to run the GUI, not to build it)'
$webviewKeys = @(
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
    'HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
)
$webviewFound = $false
foreach ($key in $webviewKeys) {
    if (Test-Path $key) {
        $version = (Get-ItemProperty -Path $key -ErrorAction SilentlyContinue).pv
        if ($version) {
            Write-Ok ('WebView2 runtime ' + $version)
            $webviewFound = $true
            break
        }
    }
}
if (-not $webviewFound) {
    Write-Warn 'WebView2 runtime not detected. Windows 11 ships it; some Windows 10 builds do not.'
    Write-Host '  Download: https://developer.microsoft.com/microsoft-edge/webview2/'
}

# ---------------------------------------------------------------------------
Write-Step 'Project dependencies'
$root = Split-Path -Parent $PSScriptRoot

if (Test-Command 'go') {
    Push-Location $root
    try {
        Write-Host '  go mod tidy...'
        go mod tidy
        if ($LASTEXITCODE -eq 0) {
            Write-Ok 'Go modules resolved'
        } else {
            Write-Warn 'go mod tidy reported a problem. Check your network or proxy settings.'
        }
    } finally {
        Pop-Location
    }
}

if (Test-Command 'npm') {
    $frontend = Join-Path $root 'frontend'
    Push-Location $frontend
    try {
        Write-Host '  npm install...'
        npm install --no-fund --no-audit
        if ($LASTEXITCODE -eq 0) {
            Write-Ok 'Frontend dependencies installed'
        } else {
            Write-Warn 'npm install reported a problem.'
        }
    } finally {
        Pop-Location
    }
}

# ---------------------------------------------------------------------------
Write-Step 'Summary'
$ready = (Test-Command 'go') -and (Test-Command 'npm') -and (Test-Command 'wails')

if ($ready) {
    Write-Host ''
    Write-Host '  Toolchain is ready.' -ForegroundColor Green
    Write-Host ''
    Write-Host '  Compile check           :  go build ./...'
    Write-Host '  Develop with live reload:  wails dev'
    Write-Host '  Build the portable exe  :  .\build\build.ps1'
    Write-Host ''
    Write-Host '  Open a NEW terminal first if anything was just installed.' -ForegroundColor Green
    Write-Host ''
} else {
    Write-Host ''
    Write-Host '  Setup is incomplete.' -ForegroundColor Yellow
    Write-Host '  Install whatever is marked [miss] above, open a NEW terminal so PATH' -ForegroundColor Yellow
    Write-Host '  changes take effect, then re-run this script.' -ForegroundColor Yellow
    Write-Host ''
}
