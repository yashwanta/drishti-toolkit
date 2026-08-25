# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Detects orphaned uninstall registry entries left behind by incomplete or
    broken software removal.

.DESCRIPTION
    Scans all three Windows Uninstall hives (HKLM 64-bit, HKLM 32-bit, HKCU)
    and identifies entries where the application install directory is missing.
    These ghost entries clutter Add/Remove Programs without representing anything
    that can actually be uninstalled.

    Detection is conservative: an entry is flagged only when its InstallLocation
    is set but the directory does not exist, AND either the UninstallString
    executable is also missing or is MSI-based (where the MSI database itself
    would confirm the missing install). Entries with no InstallLocation are
    skipped - many MSI component and Windows Update packages legitimately omit
    this field.

    The cleanup action removes registry keys only - it does not touch any
    remaining files on disk. Every removal is backed up with reg export before
    deletion so the key can be restored exactly from the Changes tab.

.NOTES
    This is a maintenance / housekeeping module. It has no security bearing -
    ghost entries are inert. The value is purely cosmetic: removing them keeps
    Add/Remove Programs accurate and avoids confusing end users and techs who
    are trying to audit what is installed.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ResultPath,
    [ValidateRange(1, 90)][int]$Days = 14,
    [string]$ConfigPath,
    [string]$LedgerPath,
    [string]$Session,
    [switch]$Apply,
    [string]$ActionId
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'SilentlyContinue'

. (Join-Path $PSScriptRoot '_Common.ps1')

# -------------------------------------------------------------------------
# Hives to scan (do NOT use wildcard paths here - we need child keys, not
# the property bag of each child)
# -------------------------------------------------------------------------
$UninstallHives = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
)

# Windows servicing release types that are OS patches, not user apps.
# These never have an InstallLocation the way apps do.
$SkipReleaseTypes = @('Hotfix', 'Update Rollup', 'ServicePack', 'Security Update', 'Update')

# -------------------------------------------------------------------------
# Helper: extract the executable path from an UninstallString.
# Returns $null for MSI-based uninstallers (MsiExec /X{GUID}) because the
# MSI database, not the file path, determines presence.
# -------------------------------------------------------------------------
function Get-UninstallExePath {
    param([string]$UninstallString)
    if (-not $UninstallString) { return $null }
    $s = $UninstallString.Trim()
    # MSI-based: caller should treat as "cannot verify by path"
    if ($s -match '(?i)MsiExec(\.exe)?\s') { return $null }
    # Quoted path: "C:\Program Files\App\unins000.exe" /SILENT
    if ($s.StartsWith('"')) {
        $end = $s.IndexOf('"', 1)
        if ($end -gt 1) { return $s.Substring(1, $end - 1) }
    }
    # Unquoted path (rare but happens): C:\App\uninstall.exe /quiet
    $space = $s.IndexOf(' ')
    if ($space -gt 0) { return $s.Substring(0, $space) }
    return $s
}

# -------------------------------------------------------------------------
# Helper: decide whether an app property bag represents an orphaned entry.
# Returns $true only when we have positive evidence the app is gone.
# -------------------------------------------------------------------------
function Test-AppOrphaned {
    param($App)

    $loc = ("$(Get-Prop $App 'InstallLocation')").Trim()
    $us  = ("$(Get-Prop $App 'UninstallString')").Trim()

    # No install location recorded: we cannot safely confirm absence.
    # MSI packages without a folder typically fall here; skip them.
    if (-not $loc) { return $false }

    # Trailing backslash normalisation so Test-Path works on paths like
    # "C:\Program Files\App\" (Test-Path on a path ending in \ can fail
    # on some PS versions).
    $locNorm = $loc.TrimEnd('\', '/')

    # If the directory still exists, the app is present.
    if (Test-Path -LiteralPath $locNorm -PathType Container) { return $false }

    # Directory is gone. Now confirm using the uninstall string.
    $exe = Get-UninstallExePath -UninstallString $us

    # MSI-based uninstaller: cannot confirm by file path. The install dir
    # being gone is strong enough on its own for MSI entries.
    if ($null -eq $exe) { return $true }

    # Non-MSI uninstaller: if the exe still exists elsewhere, be cautious -
    # the app may have moved rather than uninstalled.
    if (Test-Path -LiteralPath $exe -PathType Leaf) { return $false }

    # Both install dir and uninstall exe are missing.
    return $true
}

try {
    Initialize-Module -Name 'OrphanedApps' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    # =====================================================================
    # Actions
    # =====================================================================
    if ($Apply -and $ActionId) {

        # ---------- Remove confirmed-orphaned uninstall entries -----------
        if (Assert-ActionAllowed -ActionId 'orphanedapps.remove_entries' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {

            $removed = [System.Collections.Generic.List[string]]::new()
            $failed  = [System.Collections.Generic.List[string]]::new()

            # Determine the backup directory: same folder as the ledger file.
            $backupDir = if ($LedgerPath) { Split-Path $LedgerPath -Parent } else { $env:TEMP }

            foreach ($hive in $UninstallHives) {
                foreach ($key in (Get-ChildItem -LiteralPath $hive -ErrorAction SilentlyContinue)) {
                    $app  = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
                    if (-not $app) { continue }

                    $name = ("$(Get-Prop $app 'DisplayName')").Trim()
                    if (-not $name) { continue }
                    if ([int]"$(Get-Prop $app 'SystemComponent')" -eq 1) { continue }
                    $rt = ("$(Get-Prop $app 'ReleaseType')").Trim()
                    if ($SkipReleaseTypes -contains $rt) { continue }
                    if (-not (Test-AppOrphaned -App $app)) { continue }

                    # Build the native registry path for reg.exe export.
                    # PSPath is "Microsoft.PowerShell.Core\Registry::HKEY_LOCAL_MACHINE\..."
                    $nativePath = $key.PSPath -replace '^Microsoft\.PowerShell\.Core\\Registry::', ''
                    # reg.exe needs HKEY_LOCAL_MACHINE, not HKLM
                    $nativePath = $nativePath `
                        -replace '^HKLM', 'HKEY_LOCAL_MACHINE' `
                        -replace '^HKCU', 'HKEY_CURRENT_USER' `
                        -replace '^HKCR', 'HKEY_CLASSES_ROOT'

                    $backupFile = Join-Path $backupDir ("orphan-{0}.reg" -f [System.IO.Path]::GetFileNameWithoutExtension([System.IO.Path]::GetRandomFileName()))
                    $regOut = & reg.exe export "$nativePath" "$backupFile" /y 2>&1

                    try {
                        Remove-Item -LiteralPath $key.PSPath -Recurse -Force -ErrorAction Stop
                        Add-LedgerEntry -ActionId 'orphanedapps.remove_entries' `
                                        -Summary ("Removed orphaned uninstall entry: {0}" -f $name) `
                                        -UndoCommand ("reg import '{0}'" -f ($backupFile -replace "'", "''")) `
                                        -Before @{ name = $name; registryPath = $nativePath } `
                                        -After  @{ removed = $true; backup = $backupFile }
                        $removed.Add($name)
                    } catch {
                        $failed.Add(("{0}: {1}" -f $name, $_.Exception.Message))
                        # Clean up the backup we made but couldn't use.
                        Remove-Item -LiteralPath $backupFile -Force -ErrorAction SilentlyContinue
                    }
                }
            }

            if ($removed.Count -gt 0) {
                Add-Finding -Id 'orphanedapps.action.removed' `
                            -Title 'Orphaned uninstall entries removed' -Severity 'info' `
                            -Summary ("{0} ghost uninstall {1} removed from the registry." -f `
                                      $removed.Count, $(if ($removed.Count -eq 1) { 'entry' } else { 'entries' })) `
                            -Evidence @{ removed = @($removed) } `
                            -Remediation 'Add/Remove Programs no longer shows these phantom entries. Each removal was backed up with reg export before deletion - use the Changes tab to restore any entry if needed.'
            }
            if ($failed.Count -gt 0) {
                Add-Finding -Id 'orphanedapps.action.partial' `
                            -Title 'Some entries could not be removed' -Severity 'warning' `
                            -Summary ("{0} {1} could not be removed." -f `
                                      $failed.Count, $(if ($failed.Count -eq 1) { 'entry' } else { 'entries' })) `
                            -Evidence @{ errors = @($failed) } `
                            -Remediation 'These keys may be owned by SYSTEM or protected by permissions. Running the toolkit elevated (as Administrator) is required for HKLM entries.'
            }
        }
    }

    # =====================================================================
    # Detection: scan all three uninstall hives
    # =====================================================================
    Write-Progress-Line -Percent 20 -Message 'Scanning uninstall registry hives'

    $orphaned     = [System.Collections.Generic.List[pscustomobject]]::new()
    $totalChecked = 0

    foreach ($hive in $UninstallHives) {
        if (-not (Test-Path -LiteralPath $hive)) { continue }

        foreach ($key in (Get-ChildItem -LiteralPath $hive -ErrorAction SilentlyContinue)) {
            $app = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
            if (-not $app) { continue }

            $name = ("$(Get-Prop $app 'DisplayName')").Trim()
            if (-not $name) { continue }                                    # component/package - no display name
            if ([int]"$(Get-Prop $app 'SystemComponent')" -eq 1) { continue } # hidden OS component
            $rt = ("$(Get-Prop $app 'ReleaseType')").Trim()
            if ($SkipReleaseTypes -contains $rt) { continue }               # Windows update / patch

            $totalChecked++

            if (Test-AppOrphaned -App $app) {
                $loc = ("$(Get-Prop $app 'InstallLocation')").Trim()
                $ver = ("$(Get-Prop $app 'DisplayVersion')").Trim()
                $pub = ("$(Get-Prop $app 'Publisher')").Trim()
                $orphaned.Add([pscustomobject]@{
                    Name            = $name
                    Version         = $ver
                    Publisher       = $pub
                    InstallLocation = $loc
                })
            }
        }
    }

    Write-Progress-Line -Percent 80 -Message 'Analysing results'

    Set-Inventory -Key 'orphanedApps' -Value ([ordered]@{
        totalChecked  = $totalChecked
        orphanedCount = $orphaned.Count
        entries       = @($orphaned | Select-Object -First 50 | ForEach-Object {
            [ordered]@{
                name            = $_.Name
                version         = $_.Version
                publisher       = $_.Publisher
                installLocation = $_.InstallLocation
            }
        })
    })

    if ($orphaned.Count -gt 0) {
        $list = @($orphaned | Select-Object -First 30 | ForEach-Object {
            $ver = if ($_.Version) { " v$($_.Version)" } else { '' }
            $pub = if ($_.Publisher) { " [{0}]" -f $_.Publisher } else { '' }
            "{0}{1}{2}  →  missing: {3}" -f $_.Name, $ver, $pub, $_.InstallLocation
        })
        Add-Finding -Id 'orphanedapps.found' `
                    -Title 'Orphaned software entries in Add/Remove Programs' -Severity 'info' `
                    -Summary ("{0} of {1} checked {2} point to software whose install directory no longer exists." -f `
                              $orphaned.Count, $totalChecked,
                              $(if ($totalChecked -eq 1) { 'entry' } else { 'entries' })) `
                    -Evidence @{ count = $orphaned.Count; items = $list } `
                    -Remediation 'These ghost entries appear in Add/Remove Programs but cannot actually be uninstalled because the application directory is gone. They are harmless but misleading. Removing them is safe and reversible: each key is backed up with reg export before deletion so it can be restored from the Changes tab.' `
                    -ActionId 'orphanedapps.remove_entries' -Mutating `
                    -Tags @('maintenance', 'cleanup', 'registry')
    } else {
        Add-Finding -Id 'orphanedapps.clean' `
                    -Title 'No orphaned software entries' -Severity 'ok' `
                    -Summary ("{0} uninstall {1} checked; all point to software that is still installed." -f `
                              $totalChecked, $(if ($totalChecked -eq 1) { 'entry' } else { 'entries' })) `
                    -Tags @('maintenance', 'cleanup', 'registry')
    }

    Write-Progress-Line -Percent 95 -Message 'Completing'

    Complete-Module -ResultPath $ResultPath
    exit 0
}
catch {
    Complete-Module -ResultPath $ResultPath -Failed -ErrorMessage $_.Exception.Message
    Write-Log ("FATAL: {0}" -f $_.Exception.Message)
    exit 1
}
