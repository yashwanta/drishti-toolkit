# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Builds a bootable WinPE USB / ISO with the Drishti Toolkit and its BitLocker
    recovery tools baked in.

.DESCRIPTION
    Produces a rescue environment that boots on a machine that will not start
    Windows, or on which you need to work on a secondary drive offline - which
    is exactly the BitLocker-recovery situation this was built around.

    It adds the optional components the toolkit needs that a bare WinPE lacks:

      * WinPE-SecureStartup  - manage-bde and the BitLocker driver, so the
                               unlock and key-hunt tools work.
      * WinPE-WMI            - the WMI classes most engines read.
      * WinPE-NetFx + PowerShell - so the engines and tools run at all.
      * WinPE-StorageWMI, WinPE-Scripting, WinPE-DismCmdlets.

    REQUIRES the Windows ADK and the "Windows PE add-on for the ADK", both free
    from Microsoft. Run this from the "Deployment and Imaging Tools Environment"
    prompt that the ADK installs (it sets up DISM and copype on PATH).

.PARAMETER Payload
    Folder to copy onto the media as X:\Drishti - defaults to build\bin, so the
    exe, the engines\ folder and the tools\ folder all come along.

.PARAMETER Work
    Scratch folder for the WinPE build. Defaults to C:\WinPE_Drishti.

.PARAMETER MakeIso
    Also produce a bootable .iso next to the USB layout.

.EXAMPLE
    .\winpe\Build-WinPE.ps1 -MakeIso
#>
[CmdletBinding()]
param(
    [string]$Payload = (Join-Path (Split-Path -Parent $PSScriptRoot) 'build\bin'),
    [string]$Work    = 'C:\WinPE_Drishti',
    [switch]$MakeIso
)

$ErrorActionPreference = 'Stop'

function Need($name) {
    if (-not (Get-Command $name -ErrorAction SilentlyContinue)) {
        Write-Host "'$name' is not on PATH." -ForegroundColor Red
        Write-Host "Run this from the ADK 'Deployment and Imaging Tools Environment' prompt." -ForegroundColor Yellow
        exit 1
    }
}
Need copype
Need dism

if (-not (Test-Path $Payload)) {
    Write-Host "Payload not found: $Payload" -ForegroundColor Red
    Write-Host "Build the toolkit first (build\Build-Release.ps1)." -ForegroundColor Yellow
    exit 1
}

Write-Host "=== Building Drishti WinPE ===" -ForegroundColor Cyan

# 1. Fresh WinPE working set.
if (Test-Path $Work) {
    Write-Host "  Removing previous work folder..." -ForegroundColor DarkGray
    Remove-Item $Work -Recurse -Force
}
Write-Host "  copype amd64..." -ForegroundColor DarkGray
& copype amd64 $Work | Out-Null

$mount = Join-Path $Work 'mount'
$wim   = Join-Path $Work 'media\sources\boot.wim'
New-Item -ItemType Directory -Path $mount -Force | Out-Null

Write-Host "  Mounting boot.wim..." -ForegroundColor DarkGray
& dism /Mount-Image /ImageFile:"$wim" /Index:1 /MountDir:"$mount" | Out-Null

# 2. Optional components. Order matters: WinPE-WMI and NetFx before PowerShell.
$adkRoot = "${env:ProgramFiles(x86)}\Windows Kits\10\Assessment and Deployment Kit\Windows Preinstallation Environment\amd64\WinPE_OCs"
$packages = @(
    'WinPE-WMI.cab'
    'WinPE-NetFx.cab'
    'WinPE-Scripting.cab'
    'WinPE-PowerShell.cab'
    'WinPE-StorageWMI.cab'
    'WinPE-DismCmdlets.cab'
    'WinPE-SecureStartup.cab'
    'WinPE-EnhancedStorage.cab'
)

foreach ($pkg in $packages) {
    $cab = Join-Path $adkRoot $pkg
    if (-not (Test-Path $cab)) {
        Write-Host "  MISSING: $pkg - is the WinPE add-on installed?" -ForegroundColor Yellow
        continue
    }
    Write-Host ("  Adding {0}" -f $pkg) -ForegroundColor DarkGray
    & dism /Image:"$mount" /Add-Package /PackagePath:"$cab" | Out-Null

    # Language pack for the package, if present.
    $lang = Join-Path $adkRoot ('en-us\' + ($pkg -replace '\.cab$', '_en-us.cab'))
    if (Test-Path $lang) { & dism /Image:"$mount" /Add-Package /PackagePath:"$lang" | Out-Null }
}

# 3. Copy the toolkit payload in.
$dest = Join-Path $mount 'Drishti'
Write-Host "  Copying toolkit payload..." -ForegroundColor DarkGray
New-Item -ItemType Directory -Path $dest -Force | Out-Null
Copy-Item -Path (Join-Path $Payload '*') -Destination $dest -Recurse -Force

# 4. A startnet that lands the technician in the toolkit folder with a banner.
$startnet = @"
wpeinit
cd /d X:\Drishti
echo ============================================================
echo   Drishti NOC - Rescue Environment
echo   Lexington PC Clinic  -  https://www.drishtinoc.com
echo ============================================================
echo.
echo   Toolkit and tools are in this folder (X:\Drishti).
echo   BitLocker:  powershell -ExecutionPolicy Bypass X:\Drishti\tools\BitLocker-KeyHunt.ps1
echo.
"@
Set-Content -Path (Join-Path $mount 'Windows\System32\startnet.cmd') -Value $startnet -Encoding Ascii

# 5. Commit.
Write-Host "  Unmounting and committing..." -ForegroundColor DarkGray
& dism /Unmount-Image /MountDir:"$mount" /Commit | Out-Null

Write-Host ""
Write-Host "WinPE media staged at: $Work\media" -ForegroundColor Green
Write-Host "  To a USB stick: MakeWinPEMedia /UFD $Work <USB drive letter:>" -ForegroundColor Cyan

if ($MakeIso) {
    $iso = Join-Path $Work 'Drishti-WinPE.iso'
    Write-Host "  Building ISO..." -ForegroundColor DarkGray
    & MakeWinPEMedia /ISO $Work $iso
    Write-Host ("ISO: {0}" -f $iso) -ForegroundColor Green
}

Write-Host ""
Write-Host "Boot a target from this media, then in the console:" -ForegroundColor Cyan
Write-Host "  cd X:\Drishti" -ForegroundColor White
Write-Host "  powershell -ExecutionPolicy Bypass .\tools\BitLocker-KeyHunt.ps1 -Drive D:" -ForegroundColor White
