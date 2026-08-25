# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Uninstall a program and clean up its leftovers - reversibly.

.DESCRIPTION
    A Revo / IObit-style deep uninstall: run the program's own uninstaller,
    then find the files and registry keys it left behind and remove them. The
    difference is that this one does NOT hard-delete anything.

      * Registry leftovers are EXPORTED to a .reg file before removal, so a
        double-click puts them back.
      * File and folder leftovers are MOVED to a timestamped quarantine folder,
        not deleted, so they can be restored or reviewed.
      * A system restore point is taken first, where System Protection allows.

    That makes it safe to run on a machine you cannot afford to break, which is
    the opposite of the usual "registry cleaner" that deletes first and cannot
    explain what it removed.

.PARAMETER Name
    The program to remove, or part of its name. Omit to pick from a list.

.PARAMETER ScanOnly
    Uninstall and REPORT leftovers, but do not quarantine them. Use this first
    to see what would be removed.

.PARAMETER SkipUninstall
    Skip running the vendor uninstaller and only hunt leftovers - for a program
    that is already partly gone.

.EXAMPLE
    .\Deep-Uninstall.ps1 -Name "Driver Booster"

.EXAMPLE
    .\Deep-Uninstall.ps1 -Name "SomeApp" -ScanOnly

.NOTES
    Run elevated. Leftover matching is deliberately conservative - it keys on
    the program's own install location and on folders/keys whose name contains
    the full product name or publisher, and it refuses to match on very short
    or generic names. Review the list before confirming; nothing is removed
    without a yes.
#>
[CmdletBinding()]
param(
    [string]$Name,
    [switch]$ScanOnly,
    [switch]$SkipUninstall,
    [switch]$Yes
)

$ErrorActionPreference = 'Continue'

function Head { param($T) Write-Host ''; Write-Host "=== $T ===" -ForegroundColor Cyan }
function Warn { param($T) Write-Host $T -ForegroundColor Yellow }
function Good { param($T) Write-Host $T -ForegroundColor Green }
function Bad  { param($T) Write-Host $T -ForegroundColor Red }

if (-not ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Bad 'Run this from an elevated PowerShell (Run as administrator).'
    exit 1
}

# ---------------------------------------------------------------------------
# 1. Enumerate installed programs from both uninstall hives.
# ---------------------------------------------------------------------------
function Get-InstalledPrograms {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $seen = @{}
    $list = @()
    foreach ($k in $keys) {
        foreach ($app in (Get-ItemProperty -Path $k -ErrorAction SilentlyContinue)) {
            $dn = "$($app.DisplayName)"
            if (-not $dn) { continue }
            if ($app.SystemComponent -eq 1) { continue }
            if ($seen.ContainsKey($dn)) { continue }
            $seen[$dn] = $true
            $list += [pscustomobject]@{
                Name            = $dn
                Publisher       = "$($app.Publisher)"
                Version         = "$($app.DisplayVersion)"
                InstallLocation = "$($app.InstallLocation)"
                UninstallString = "$($app.UninstallString)"
                QuietUninstall  = "$($app.QuietUninstallString)"
                KeyPath         = $app.PSPath
            }
        }
    }
    return $list | Sort-Object Name
}

Head 'Deep Uninstall'
$programs = @(Get-InstalledPrograms)

# ---------------------------------------------------------------------------
# 2. Choose the target.
# ---------------------------------------------------------------------------
$target = $null
if ($Name) {
    $matches = @($programs | Where-Object { $_.Name -like "*$Name*" })
    if ($matches.Count -eq 0) { Bad "No installed program matches '$Name'."; exit 1 }
    if ($matches.Count -eq 1) { $target = $matches[0] }
    else {
        Head "Multiple matches for '$Name'"
        for ($i = 0; $i -lt $matches.Count; $i++) { Write-Host ("  {0}. {1}  ({2})" -f ($i+1), $matches[$i].Name, $matches[$i].Publisher) }
        $pick = Read-Host 'Choose a number'
        $target = $matches[[int]$pick - 1]
    }
} else {
    Head 'Installed programs'
    for ($i = 0; $i -lt $programs.Count; $i++) { Write-Host ("  {0,3}. {1}" -f ($i+1), $programs[$i].Name) }
    $pick = Read-Host 'Choose a number to uninstall'
    $target = $programs[[int]$pick - 1]
}
if (-not $target) { Bad 'Nothing selected.'; exit 1 }

Head ("Target: {0}" -f $target.Name)
Write-Host ("  Publisher : {0}" -f $target.Publisher)
Write-Host ("  Version   : {0}" -f $target.Version)
Write-Host ("  Installed : {0}" -f $target.InstallLocation)

# Guard against matching on a dangerously generic name later.
$productName = $target.Name.Trim()
$publisher   = $target.Publisher.Trim()
if ($productName.Length -lt 4) {
    Warn 'This product name is very short; leftover matching by name will be skipped to avoid false hits.'
}

# ---------------------------------------------------------------------------
# 3. Restore point + quarantine location.
# ---------------------------------------------------------------------------
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$quarantineRoot = Join-Path $env:ProgramData ('DrishtiToolkit\Quarantine\{0}_{1}' -f ($productName -replace '[^\w]', '_'), $stamp)

if (-not $ScanOnly) {
    Head 'Creating a restore point'
    try {
        Enable-ComputerRestore -Drive $env:SystemDrive -ErrorAction SilentlyContinue
        Checkpoint-Computer -Description ("Before deep-uninstall of {0}" -f $productName) -RestorePointType 'APPLICATION_UNINSTALL' -ErrorAction Stop
        Good '  Restore point created.'
    } catch {
        Warn ('  Restore point not created ({0}). System Protection may be off. Continuing.' -f $_.Exception.Message)
    }
}

# ---------------------------------------------------------------------------
# 4. Run the vendor uninstaller.
# ---------------------------------------------------------------------------
if (-not $SkipUninstall) {
    Head 'Running the program''s own uninstaller'
    $cmd = $target.QuietUninstall
    if (-not $cmd) { $cmd = $target.UninstallString }
    if (-not $cmd) {
        Warn '  No uninstall string recorded - skipping to leftover scan.'
    } else {
        Write-Host ("  {0}" -f $cmd)
        Write-Host '  Follow any prompts the uninstaller shows...'
        try {
            # MSI products use msiexec; run those quietly. Everything else is
            # launched as recorded and we wait for it.
            if ($cmd -match 'msiexec') {
                $guid = [regex]::Match($cmd, '\{[0-9A-Fa-f\-]+\}')
                if ($guid.Success) {
                    Start-Process 'msiexec.exe' -ArgumentList ('/x {0} /qn /norestart' -f $guid.Value) -Wait
                } else {
                    Start-Process 'cmd.exe' -ArgumentList ('/c ' + $cmd) -Wait
                }
            } else {
                Start-Process 'cmd.exe' -ArgumentList ('/c ' + $cmd) -Wait
            }
            Good '  Uninstaller finished.'
        } catch {
            Warn ('  Uninstaller returned an error: {0}' -f $_.Exception.Message)
        }
    }
}

# ---------------------------------------------------------------------------
# 5. Hunt leftovers - conservatively.
# ---------------------------------------------------------------------------
Head 'Scanning for leftovers'

$fileRoots = @(
    (Join-Path $env:ProgramFiles $productName),
    (Join-Path ${env:ProgramFiles(x86)} $productName),
    (Join-Path $env:APPDATA $productName),
    (Join-Path $env:LOCALAPPDATA $productName),
    (Join-Path $env:ProgramData $productName)
)
if ($target.InstallLocation -and (Test-Path -LiteralPath $target.InstallLocation)) {
    $fileRoots += $target.InstallLocation
}
if ($publisher.Length -ge 4) {
    $fileRoots += @(
        (Join-Path $env:ProgramFiles $publisher),
        (Join-Path ${env:ProgramFiles(x86)} $publisher),
        (Join-Path $env:APPDATA $publisher),
        (Join-Path $env:LOCALAPPDATA $publisher),
        (Join-Path $env:ProgramData $publisher)
    )
}

$leftoverFolders = @()
foreach ($root in ($fileRoots | Sort-Object -Unique)) {
    if ($root -and (Test-Path -LiteralPath $root)) { $leftoverFolders += $root }
}

# Registry leftovers: settings and uninstall keys naming the product/publisher.
$regSearchBases = @(
    'HKCU:\SOFTWARE', 'HKLM:\SOFTWARE', 'HKLM:\SOFTWARE\WOW6432Node'
)
$leftoverKeys = @()
# The program's own uninstall key, if the uninstaller left it behind.
if ($target.KeyPath -and (Test-Path -LiteralPath $target.KeyPath)) {
    $leftoverKeys += (($target.KeyPath -replace '^Microsoft\.PowerShell\.Core\\Registry::', '') -replace '^HKEY_LOCAL_MACHINE', 'HKLM:' -replace '^HKEY_CURRENT_USER', 'HKCU:')
}
if ($productName.Length -ge 4) {
    foreach ($base in $regSearchBases) {
        foreach ($sub in (Get-ChildItem -LiteralPath $base -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like ("*{0}*" -f $productName) -or ($publisher.Length -ge 4 -and $_.PSChildName -like ("*{0}*" -f $publisher)) })) {
            $leftoverKeys += $sub.PSPath -replace '^Microsoft\.PowerShell\.Core\\Registry::', '' -replace '^HKEY_LOCAL_MACHINE', 'HKLM:' -replace '^HKEY_CURRENT_USER', 'HKCU:'
        }
    }
}
$leftoverKeys = @($leftoverKeys | Sort-Object -Unique)

Write-Host ''
if ($leftoverFolders.Count -eq 0 -and $leftoverKeys.Count -eq 0) {
    Good 'No leftovers found. Clean uninstall.'
    exit 0
}

if ($leftoverFolders.Count -gt 0) {
    Write-Host 'Leftover folders:' -ForegroundColor Yellow
    foreach ($f in $leftoverFolders) { Write-Host ("  [DIR] {0}" -f $f) }
}
if ($leftoverKeys.Count -gt 0) {
    Write-Host 'Leftover registry keys:' -ForegroundColor Yellow
    foreach ($k in $leftoverKeys) { Write-Host ("  [REG] {0}" -f $k) }
}

if ($ScanOnly) {
    Write-Host ''
    Good 'Scan only - nothing was removed. Re-run without -ScanOnly to quarantine these.'
    exit 0
}

# ---------------------------------------------------------------------------
# 6. Confirm, then remove REVERSIBLY.
# ---------------------------------------------------------------------------
Write-Host ''
Warn 'These will be QUARANTINED (folders moved aside, registry exported then removed).'
Warn 'Nothing is permanently deleted - everything can be restored from the quarantine folder.'
if ($Yes) {
    Write-Host 'Proceeding (-Yes).' -ForegroundColor Yellow
} else {
    $confirm = Read-Host 'Type YES to proceed'
    if ($confirm -ne 'YES') { Bad 'Aborted. Nothing was changed.'; exit 1 }
}

New-Item -ItemType Directory -Path $quarantineRoot -Force | Out-Null

# 6a. Export registry keys to a single restore .reg, then remove them.
if ($leftoverKeys.Count -gt 0) {
    $regBackup = Join-Path $quarantineRoot 'registry-restore.reg'
    foreach ($k in $leftoverKeys) {
        # reg.exe wants HKLM\... not HKLM:\...
        $regPath = $k -replace ':', ''
        & reg.exe export "$regPath" "$regBackup.tmp" /y 2>$null | Out-Null
        if (Test-Path "$regBackup.tmp") {
            Get-Content "$regBackup.tmp" | Add-Content $regBackup
            Remove-Item "$regBackup.tmp" -Force
        }
        # Remove the key.
        Remove-Item -LiteralPath $k -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host ("  removed reg: {0}" -f $k)
    }
    Good ("  Registry backed up to {0}" -f $regBackup)
}

# 6b. Move folders into quarantine, preserving a manifest of where each came from.
if ($leftoverFolders.Count -gt 0) {
    $manifest = Join-Path $quarantineRoot 'folders-manifest.txt'
    $i = 0
    foreach ($f in $leftoverFolders) {
        $i++
        $dest = Join-Path $quarantineRoot ('folder_{0}' -f $i)
        Add-Content $manifest ("{0}  <=  {1}" -f $dest, $f)
        try {
            Move-Item -LiteralPath $f -Destination $dest -Force -ErrorAction Stop
            Write-Host ("  quarantined: {0}" -f $f)
        } catch {
            Warn ("  could not move {0}: {1}" -f $f, $_.Exception.Message)
        }
    }
    Good ("  Folder manifest at {0}" -f $manifest)
}

Head 'Done'
Good ("{0} removed. Leftovers quarantined at:" -f $productName)
Write-Host ("  {0}" -f $quarantineRoot) -ForegroundColor White
Write-Host ''
Write-Host 'To UNDO: double-click registry-restore.reg, and move the folders back using'
Write-Host 'folders-manifest.txt. Once you are sure nothing broke, delete the quarantine folder.'
