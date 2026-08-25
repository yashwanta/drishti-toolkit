# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    One command: build the toolkit, assemble the Drishti WinPE, and write it to a
    USB stick (or an ISO). Run from the ADK "Deployment and Imaging Tools
    Environment" prompt, as Administrator.

.DESCRIPTION
    Wraps the whole rescue-media chain so you do not have to run three scripts:

      1. Builds the toolkit payload (build\bin) if it is missing or -Rebuild is
         given and 'wails' is on PATH. Otherwise it uses the existing build\bin.
      2. Assembles WinPE with the toolkit + BitLocker + password-reset tools
         baked in (winpe\Build-WinPE.ps1).
      3. Writes it to your USB stick (-Usb E:) and/or makes an ISO (-Iso).

    PREREQUISITES (free from Microsoft, one-time, on THIS build machine):
      * Windows ADK
      * Windows PE add-on for the ADK
    Install both, then launch "Deployment and Imaging Tools Environment" as
    Administrator and run this from there (that prompt puts copype / dism /
    MakeWinPEMedia on PATH).

.PARAMETER Usb
    Drive letter of the USB stick to make bootable, e.g. E:  (THE STICK IS WIPED).

.PARAMETER Iso
    Also produce a bootable Drishti-WinPE.iso.

.PARAMETER Rebuild
    Force a fresh toolkit build even if build\bin already exists (needs 'wails').

.PARAMETER Version
    Version to stamp when building the toolkit. Defaults to wails.json / date.

.EXAMPLE
    .\winpe\Make-Drishti-WinPE.ps1 -Usb E:
    .\winpe\Make-Drishti-WinPE.ps1 -Iso
    .\winpe\Make-Drishti-WinPE.ps1 -Usb E: -Iso -Rebuild
#>
[CmdletBinding()]
param(
    [string]$Usb,
    [switch]$Iso,
    [switch]$Rebuild,
    [string]$Version
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot   # project root
Set-Location $root

function Fail($msg) { Write-Host "ERROR: $msg" -ForegroundColor Red; exit 1 }
function Have($name) { [bool](Get-Command $name -ErrorAction SilentlyContinue) }

Write-Host "=== Drishti WinPE :: Make (all-in-one) ===" -ForegroundColor Cyan

# --- 0. Must be run as Administrator ---------------------------------------
$admin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { Fail "Run this prompt as Administrator." }

# --- 1. ADK tools must be on PATH ------------------------------------------
foreach ($t in @('copype', 'dism', 'MakeWinPEMedia')) {
    if (-not (Have $t)) {
        Write-Host ""
        Write-Host "'$t' is not on PATH - the ADK / WinPE add-on is missing or this is the wrong prompt." -ForegroundColor Red
        Write-Host "Fix:" -ForegroundColor Yellow
        Write-Host "  1. Install the Windows ADK and the 'Windows PE add-on for the ADK':" -ForegroundColor Yellow
        Write-Host "     https://learn.microsoft.com/windows-hardware/get-started/adk-install" -ForegroundColor Yellow
        Write-Host "  2. Launch 'Deployment and Imaging Tools Environment' as Administrator," -ForegroundColor Yellow
        Write-Host "     and run this script from THAT prompt." -ForegroundColor Yellow
        exit 1
    }
}

# --- 2. Ensure the toolkit payload (build\bin) exists ----------------------
$binExe = Join-Path $root 'build\bin\DrishtiToolkit.exe'
$needBuild = $Rebuild -or -not (Test-Path $binExe)

if ($needBuild) {
    if (Have 'wails') {
        Write-Host "  Building toolkit payload..." -ForegroundColor DarkGray
        $rel = Join-Path $root 'build\Build-Release.ps1'
        if (Test-Path $rel) {
            if ($Version) { & $rel -Version $Version } else { & $rel }
        } else {
            Fail "build\Build-Release.ps1 not found."
        }
    } elseif (Test-Path $binExe) {
        Write-Host "  'wails' not on PATH - using the existing build\bin (not rebuilt)." -ForegroundColor Yellow
    } else {
        Fail "No build\bin and 'wails' is not on PATH. In a NORMAL terminal run:  .\build\Build-All.ps1   then re-run this."
    }
} else {
    Write-Host "  Using existing toolkit payload: build\bin" -ForegroundColor DarkGray
}
if (-not (Test-Path $binExe)) { Fail "Toolkit payload still missing after build step." }

# --- 3. Assemble WinPE ------------------------------------------------------
Write-Host "  Assembling WinPE (this takes a few minutes)..." -ForegroundColor DarkGray
$buildWinpe = Join-Path $PSScriptRoot 'Build-WinPE.ps1'
if (-not (Test-Path $buildWinpe)) { Fail "winpe\Build-WinPE.ps1 not found." }
if ($Iso) { & $buildWinpe -MakeIso } else { & $buildWinpe }

$media = 'C:\WinPE_Drishti'
if (-not (Test-Path (Join-Path $media 'media'))) { Fail "WinPE media was not staged at $media." }

# --- 4. Write the USB, if asked --------------------------------------------
if ($Usb) {
    $drive = $Usb.TrimEnd('\')
    if ($drive -notmatch '^[A-Za-z]:$') { Fail "Usb must be a drive letter like E:" }
    if (-not (Test-Path $drive)) { Fail "$drive is not present - plug in the USB stick and check the letter." }

    Write-Host ""
    Write-Host ("  About to WIPE {0} and make it bootable Drishti WinPE." -f $drive) -ForegroundColor Yellow
    $ans = Read-Host ("  Type the drive letter again to confirm (e.g. {0})" -f $drive)
    if ($ans.TrimEnd('\').ToUpper() -ne $drive.ToUpper()) { Fail "Confirmation did not match - nothing was written." }

    Write-Host ("  Writing WinPE to {0} ..." -f $drive) -ForegroundColor DarkGray
    & MakeWinPEMedia /UFD $media $drive
    Write-Host ("  Bootable USB ready: {0}" -f $drive) -ForegroundColor Green
}

# --- 5. Summary -------------------------------------------------------------
Write-Host ""
Write-Host "Done." -ForegroundColor Green
Write-Host ("  WinPE staged at: {0}\media" -f $media) -ForegroundColor White
if ($Iso) { Write-Host ("  ISO:             {0}\Drishti-WinPE.iso" -f $media) -ForegroundColor White }
if ($Usb) { Write-Host ("  Bootable USB:    {0}" -f $Usb) -ForegroundColor White }
if (-not $Usb) {
    Write-Host ""
    Write-Host "To write the USB now:  MakeWinPEMedia /UFD $media <USB letter:>" -ForegroundColor Cyan
    Write-Host "or re-run:             .\winpe\Make-Drishti-WinPE.ps1 -Usb E:" -ForegroundColor Cyan
}
Write-Host ""
Write-Host "Boot the target from it, then in X:\Drishti:" -ForegroundColor Cyan
Write-Host "  powershell -ExecutionPolicy Bypass .\tools\Reset-LocalPassword.ps1 -List" -ForegroundColor White
Write-Host "  powershell -ExecutionPolicy Bypass .\tools\BitLocker-KeyHunt.ps1 -Drive D:" -ForegroundColor White
