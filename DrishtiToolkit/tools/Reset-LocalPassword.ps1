# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Offline local-account password recovery, for a machine you are LOCKED OUT of.
    Run this from the Drishti WinPE rescue media, not inside a running Windows.

.DESCRIPTION
    Windows has no supported offline password editor, so this uses the standard,
    reversible technician method: on the offline Windows drive it swaps the
    Ease-of-Access button (utilman.exe) for a command prompt. On the NEXT boot,
    at the login screen, click Ease of Access (or press Win+U) and you get a
    SYSTEM command prompt, from which:

        net user "<account>" <newpassword>      (set a known password)
        net user "<account>" ""                  (blank the password)
        net user "<account>" /active:yes         (enable the account)

    Then run this tool again with -Revert to put utilman.exe back. ALWAYS revert:
    a login-screen command prompt left in place is a genuine backdoor.

.PARAMETER List
    Show offline Windows installs, their BitLocker state, and their local accounts.

.PARAMETER Target
    Drive letter of the offline Windows install to act on, e.g. D:

.PARAMETER Enable
    Install the login-screen command prompt on -Target (after the checks below).

.PARAMETER Revert
    Restore the original utilman.exe on -Target.

.PARAMETER IAmAuthorized
    Required for -Enable. Confirms you are authorised to reset passwords on this
    machine. Without it, -Enable refuses.

.NOTES
    HARD LIMITS - the same "recover, never bypass" rules as the BitLocker tools:
      * LOCAL accounts only. Domain passwords are reset on the domain controller.
      * NO encryption bypass. If the target volume is BitLocker-protected and
        locked, this REFUSES - unlock it first with the recovery key (see the
        BitLocker tools). Editing an encrypted volume's files is not possible
        without the key, and this tool will not pretend otherwise.
      * Data cost: blanking a password permanently loses that account's
        EFS-encrypted files, saved credentials and DPAPI secrets. Setting a
        known password avoids that.
#>
[CmdletBinding(DefaultParameterSetName = 'List')]
param(
    [Parameter(ParameterSetName = 'List')][switch]$List,
    [Parameter(ParameterSetName = 'Enable', Mandatory = $true)]
    [Parameter(ParameterSetName = 'Revert', Mandatory = $true)]
    [string]$Target,
    [Parameter(ParameterSetName = 'Enable', Mandatory = $true)][switch]$Enable,
    [Parameter(ParameterSetName = 'Enable')][switch]$IAmAuthorized,
    [Parameter(ParameterSetName = 'Revert', Mandatory = $true)][switch]$Revert
)

$ErrorActionPreference = 'Stop'

function Write-Head($t) { Write-Host ""; Write-Host "=== $t ===" -ForegroundColor Cyan }

# Is the given offline volume BitLocker-protected and currently locked? If so we
# must NOT touch it - the files are encrypted and there is nothing to edit.
function Test-VolumeLocked($drive) {
    try {
        $bde = & manage-bde.exe -status "$drive" 2>$null | Out-String
        if ($bde -match 'Lock Status:\s*Locked') { return $true }
        if ($bde -match 'Percentage Encrypted:\s*(100|[1-9])') {
            # Encrypted; if it is unlocked (mounted readable) we can proceed,
            # but if manage-bde also says Locked we already returned above.
            return $false
        }
    } catch { }
    return $false
}

function Get-OfflineWindows {
    $found = @()
    foreach ($d in (Get-PSDrive -PSProvider FileSystem)) {
        $root = "$($d.Root)"
        $sam  = Join-Path $root 'Windows\System32\config\SAM'
        if (Test-Path -LiteralPath $sam) {
            $letter = $root.TrimEnd('\')
            $found += [pscustomobject]@{ Drive = $letter; Sam = $sam; Locked = (Test-VolumeLocked $letter) }
        }
    }
    return $found
}

# Read local account NAMES from an offline SAM hive (no decryption - names only).
function Get-OfflineAccounts($samPath) {
    $names = @()
    $mount = 'HKLM\DRISHTI_OFFSAM'
    try {
        & reg.exe load $mount $samPath *>$null
        $base = 'HKLM:\DRISHTI_OFFSAM\SAM\Domains\Account\Users\Names'
        if (Test-Path $base) {
            foreach ($k in (Get-ChildItem $base)) { $names += $k.PSChildName }
        }
    } catch { } finally {
        & reg.exe unload $mount *>$null
    }
    return $names
}

if ($PSCmdlet.ParameterSetName -eq 'List' -or $List) {
    Write-Head 'Offline Windows installations'
    $installs = Get-OfflineWindows
    if (-not $installs) {
        Write-Host 'No offline Windows installation found on any mounted volume.' -ForegroundColor Yellow
        Write-Host 'If the disk is BitLocker-encrypted, unlock it first with the recovery key.' -ForegroundColor Yellow
        return
    }
    foreach ($i in $installs) {
        Write-Host ("  {0}" -f $i.Drive) -ForegroundColor White
        if ($i.Locked) {
            Write-Host '    BitLocker: LOCKED - cannot be used until unlocked with the recovery key.' -ForegroundColor Red
            continue
        }
        $accts = Get-OfflineAccounts $i.Sam
        if ($accts) {
            Write-Host ("    Local accounts: {0}" -f ($accts -join ', ')) -ForegroundColor Gray
        } else {
            Write-Host '    Local accounts: (could not read)' -ForegroundColor DarkGray
        }
    }
    Write-Host ""
    Write-Host 'Next: .\Reset-LocalPassword.ps1 -Target D: -Enable -IAmAuthorized' -ForegroundColor Cyan
    return
}

# ---- Enable / Revert both need a valid target ----------------------------
$Target = $Target.TrimEnd('\')
if ($Target -notmatch '^[A-Za-z]:$') { throw "Target must be a drive letter like D:" }
$sys32   = Join-Path ($Target + '\') 'Windows\System32'
$utilman = Join-Path $sys32 'Utilman.exe'
$backup  = Join-Path $sys32 'Utilman.exe.drishti-bak'
$cmdExe  = Join-Path $sys32 'cmd.exe'
if (-not (Test-Path -LiteralPath (Join-Path ($Target + '\') 'Windows\System32\config\SAM'))) {
    throw "$Target does not contain a Windows installation."
}

if ($Revert) {
    Write-Head "Reverting login-screen command prompt on $Target"
    if (Test-Path -LiteralPath $backup) {
        Copy-Item -LiteralPath $backup -Destination $utilman -Force
        Remove-Item -LiteralPath $backup -Force
        Write-Host 'Utilman.exe restored. The login-screen command prompt is removed.' -ForegroundColor Green
    } else {
        Write-Host 'No Drishti backup found - nothing to revert (already reverted, or never enabled here).' -ForegroundColor Yellow
    }
    return
}

if ($Enable) {
    Write-Head "Enable offline password recovery on $Target"

    if (Test-VolumeLocked $Target) {
        throw "$Target is BitLocker-LOCKED. Unlock it with the recovery key first (see the BitLocker tools). This tool will not, and cannot, bypass encryption."
    }
    if (-not $IAmAuthorized) {
        Write-Host 'REFUSED: pass -IAmAuthorized to confirm you are authorised to reset' -ForegroundColor Red
        Write-Host 'passwords on this machine. Resetting a password you are not authorised' -ForegroundColor Red
        Write-Host 'to change may be unlawful.' -ForegroundColor Red
        return
    }
    if (-not (Test-Path -LiteralPath $cmdExe)) { throw "cmd.exe not found under $sys32" }

    if (Test-Path -LiteralPath $backup) {
        Write-Host 'A backup already exists - recovery prompt appears to be enabled already.' -ForegroundColor Yellow
    } else {
        Copy-Item -LiteralPath $utilman -Destination $backup -Force
    }
    Copy-Item -LiteralPath $cmdExe -Destination $utilman -Force

    Write-Host 'Done.' -ForegroundColor Green
    Write-Host ""
    Write-Host 'NEXT STEPS:' -ForegroundColor Cyan
    Write-Host ("  1. Remove the WinPE media and boot {0} into Windows normally." -f $Target)
    Write-Host '  2. At the login screen, click Ease of Access (bottom-right) or press Win+U.'
    Write-Host '  3. A SYSTEM command prompt opens. Reset the LOCAL account:'
    Write-Host '        net user                         (lists accounts)' -ForegroundColor Gray
    Write-Host '        net user "Name" NewPass123!       (set a known password)' -ForegroundColor Gray
    Write-Host '        net user "Name" ""                (blank the password)' -ForegroundColor Gray
    Write-Host '        net user "Name" /active:yes       (enable the account)' -ForegroundColor Gray
    Write-Host '        net user "Name" /logonpasswordchg:yes  (force change at logon)' -ForegroundColor Gray
    Write-Host '  4. Close the prompt and log in.'
    Write-Host ""
    Write-Host 'THEN REVERT (important - do not leave the backdoor in place):' -ForegroundColor Yellow
    Write-Host ("  Boot WinPE again and run:  .\Reset-LocalPassword.ps1 -Target {0} -Revert" -f $Target) -ForegroundColor Yellow
    Write-Host '  (or from the SYSTEM prompt at step 3, before closing it:' -ForegroundColor DarkGray
    Write-Host ("     copy /y {0}\Utilman.exe.drishti-bak {0}\Utilman.exe )" -f (Join-Path $sys32 '')) -ForegroundColor DarkGray
    return
}
