# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Stages the built toolkit onto a USB stick and verifies it will actually work
    there.

.DESCRIPTION
    Copies dist\DrishtiToolkit to the target drive, then runs the checks that
    catch the two failure modes you only discover at a customer's desk: a stick
    that turns out to be read-only, and a signature that never got applied.

    Optionally keeps the v2.1 BAT toolkit alongside it as the WinPE fallback,
    since WebView2 does not exist in recovery environments.

.PARAMETER Drive
    Target drive letter or path, e.g. E: or E:\Tools

.PARAMETER IncludeLegacy
    Also copy the v2.1 console toolkit, for WinPE and Safe Mode use.

.EXAMPLE
    .\build\New-PortableDrive.ps1 -Drive E:

.EXAMPLE
    .\build\New-PortableDrive.ps1 -Drive E: -IncludeLegacy -Verify
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Drive,
    [switch]$IncludeLegacy,
    [switch]$Verify,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

function Step { param([string]$M) Write-Host "`n=== $M" -ForegroundColor Cyan }
function Ok   { param([string]$M) Write-Host "  [ok]   $M" -ForegroundColor Green }
function Warn { param([string]$M) Write-Host "  [warn] $M" -ForegroundColor Yellow }
function Bad  { param([string]$M) Write-Host "  [fail] $M" -ForegroundColor Red }

$root    = Split-Path -Parent $PSScriptRoot
$source  = Join-Path $root 'dist\DrishtiToolkit'
$target  = if ($Drive -match '^[A-Za-z]:?$') { (Join-Path ($Drive.TrimEnd(':') + ':\') 'DrishtiToolkit') } else { Join-Path $Drive 'DrishtiToolkit' }

# ---------------------------------------------------------------------------
Step 'Checking the build'

if (-not (Test-Path -LiteralPath $source)) {
    throw "No build found at $source. Run .\build\build.ps1 first."
}
$exe = Join-Path $source 'DrishtiToolkit.exe'
if (-not (Test-Path -LiteralPath $exe)) {
    throw "The build folder exists but has no DrishtiToolkit.exe. Re-run .\build\build.ps1."
}
if (-not (Test-Path -LiteralPath (Join-Path $source 'engines'))) {
    throw "The build has no engines folder. The toolkit cannot run without it."
}
Ok "Build found: $source"

$signature = Get-AuthenticodeSignature -FilePath $exe
if ($signature.Status -eq 'Valid') {
    Ok "Signed by $($signature.SignerCertificate.Subject)"
} else {
    # Not fatal, but the technician needs to know before they meet SmartScreen
    # in front of a customer.
    Warn "Executable is NOT signed (status: $($signature.Status))."
    Warn 'SmartScreen will warn on first run, and your EDR is more likely to flag it.'
    Warn 'Rebuild with: .\build\build.ps1 -Sign -CertSubject "Your Org"'
}

# ---------------------------------------------------------------------------
Step "Checking the target drive"

$driveRoot = Split-Path -Qualifier $target
if (-not (Test-Path -LiteralPath "$driveRoot\")) {
    throw "Drive $driveRoot is not available. Is the stick plugged in?"
}

$volume = Get-Volume -DriveLetter $driveRoot.TrimEnd(':') -ErrorAction SilentlyContinue
if ($volume) {
    $freeGB = [math]::Round($volume.SizeRemaining / 1GB, 2)
    $label = if ($volume.FileSystemLabel) { $volume.FileSystemLabel } else { '(no label)' }
    Ok ("{0} {1}, {2} GB free, {3}" -f $driveRoot, $label, $freeGB, $volume.FileSystem)
    if ($volume.SizeRemaining -lt 100MB) {
        throw "Only $freeGB GB free. Free some space first."
    }
    if ($volume.DriveType -ne 'Removable') {
        Warn "$driveRoot is not removable media. Continuing, but this script is meant for USB sticks."
    }
}

# The single most important check. A read-only stick means every session
# silently writes reports to the CUSTOMER's C:\ProgramData instead.
$probe = Join-Path "$driveRoot\" '.drishti-write-probe'
try {
    Set-Content -LiteralPath $probe -Value 'probe' -ErrorAction Stop
    Remove-Item -LiteralPath $probe -Force -ErrorAction Stop
    Ok 'Drive is writable'
} catch {
    Bad 'Drive is NOT writable.'
    Bad 'Reports and the audit ledger would be written to the customer machine instead.'
    throw 'Refusing to stage onto read-only media.'
}

# ---------------------------------------------------------------------------
Step 'Copying'

if (Test-Path -LiteralPath $target) {
    if (-not $Force) {
        $existing = Get-ChildItem -LiteralPath (Join-Path $target 'Data') -Recurse -File -ErrorAction SilentlyContinue
        if ($existing) {
            Warn "$target already has $($existing.Count) file(s) under Data\ (reports and audit history)."
            $answer = Read-Host 'Overwrite the application but KEEP Data? [Y/n]'
            if ($answer -and $answer -notmatch '^[Yy]') { Write-Host 'Cancelled.'; return }
        }
    }
    # Replace the app and engines; never touch Data.
    foreach ($item in @('DrishtiToolkit.exe', 'engines', 'docs', 'README.txt', 'SHA256SUMS.txt')) {
        $path = Join-Path $target $item
        if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force }
    }
} else {
    New-Item -ItemType Directory -Path $target -Force | Out-Null
}

Get-ChildItem -LiteralPath $source -Exclude 'Data' | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination $target -Recurse -Force
}
New-Item -ItemType Directory -Path (Join-Path $target 'Data') -Force | Out-Null
Ok "Copied to $target"

if ($IncludeLegacy) {
    # cmd.exe is present in every WinPE image; WebView2 is present in none.
    # Keeping the v2.1 console toolkit is what covers unmodified recovery media.
    $legacySource = Join-Path (Split-Path -Parent $root) 'Windows_Repair_Toolkit_Ultimate_v2.1'
    if (Test-Path -LiteralPath $legacySource) {
        $legacyTarget = Join-Path (Split-Path -Qualifier $target) '\Legacy_v2.1'
        Copy-Item -LiteralPath $legacySource -Destination $legacyTarget -Recurse -Force
        Ok "Legacy console toolkit copied to $legacyTarget (WinPE fallback)"
    } else {
        Warn "Legacy toolkit not found at $legacySource - skipped."
    }
}

# Files that came from a downloaded ZIP carry Mark of the Web. The Go runner
# passes -ExecutionPolicy Bypass so engines still run, but clearing it avoids
# surprises if anyone invokes an engine directly.
Get-ChildItem -LiteralPath $target -Recurse -File | Unblock-File -ErrorAction SilentlyContinue
Ok 'Cleared Mark of the Web'

# ---------------------------------------------------------------------------
if ($Verify) {
    Step 'Verifying it runs from the stick'

    $stagedExe = Join-Path $target 'DrishtiToolkit.exe'

    & $stagedExe version
    if ($LASTEXITCODE -ne 0) { Bad "version returned exit code $LASTEXITCODE" } else { Ok 'version' }

    & $stagedExe list | Out-Null
    if ($LASTEXITCODE -ne 0) { Bad "list returned exit code $LASTEXITCODE" } else { Ok 'list' }

    Write-Host '  running a Hardware scan...'
    & $stagedExe scan -modules Hardware -format text -out (Join-Path $target 'Data\reports\') -quiet
    $scanExit = $LASTEXITCODE

    # 0/1/2 all mean the scan ran; 3 and 4 mean it did not.
    if ($scanExit -le 2) { Ok "scan completed (exit $scanExit)" } else { Bad "scan failed with exit code $scanExit" }

    $written = Get-ChildItem -LiteralPath (Join-Path $target 'Data\reports') -File -ErrorAction SilentlyContinue
    if ($written) {
        Ok "Data\ is writable from the stick - $($written.Count) report(s) present"
    } else {
        Bad 'No report was written to the stick. Data would land on the customer machine.'
    }
}

# ---------------------------------------------------------------------------
Step 'Done'
Write-Host @"

  Portable toolkit ready at $target

  On a customer machine:
    Double-click DrishtiToolkit.exe and accept the administrator prompt.

  Headless:
    $target\DrishtiToolkit.exe scan -format html -out $target\Data\reports\

  Before you rely on it in the field, read docs\PORTABLE.md - in particular the
  sections on code signing, EDR allowlisting, and WinPE.

  Reports on this stick will contain hostnames, serial numbers and usernames.
  Encrypt the stick, or clear Data\reports\ into your ticket system daily.

"@ -ForegroundColor Green
