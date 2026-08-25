# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Recovery readiness: whether this machine can be recovered by someone
    authorised, before the day they need to.

.DESCRIPTION
    Answers four questions a technician should know the answer to BEFORE a
    machine fails:

      * If the TPM fails or firmware changes, is there a BitLocker recovery
        key, and is it anywhere other than this disk?
      * Is the TPM itself healthy enough to keep unlocking the volume?
      * Is there a working administrative account, and is its password
        managed rather than shared?
      * Is there a rollback point if a change goes wrong?

.NOTES
    THIS MODULE PROVIDES NO BYPASSES.

    It reports whether recovery material EXISTS and whether it is escrowed
    somewhere an authorised person could retrieve it. It does not read,
    display, export or reconstruct recovery passwords, it does not touch
    account passwords, and it does not weaken any protector. Those operations
    belong to the people who own the directory the keys are escrowed in, using
    tools that log who asked.

    A recovery key printed into a diagnostic report is a recovery key in every
    mailbox that report is forwarded to.

    Read-only throughout. There are no actions.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ResultPath,
    [ValidateRange(1, 90)][int]$Days = 14,
    [string]$ConfigPath,
    [string]$LedgerPath,
    [string]$Session
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'SilentlyContinue'

. (Join-Path $PSScriptRoot '_Common.ps1')

$FvePolicyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\FVE'

function Get-RegValue {
    param([string]$Key, [string]$Name)
    if (-not (Test-Path -LiteralPath $Key)) { return $null }
    return (Get-Prop (Get-ItemProperty -LiteralPath $Key -ErrorAction SilentlyContinue) $Name)
}

try {
    Initialize-Module -Name 'Recovery' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    # =====================================================================
    # BitLocker
    # =====================================================================
    Write-Progress-Line -Percent 12 -Message 'Checking BitLocker protection'

    $volumes = @()
    try { $volumes = @(Get-BitLockerVolume -ErrorAction Stop) } catch {
        Set-Degraded ("BitLocker status unavailable: {0}" -f $_.Exception.Message)
    }

    $volumeInventory = @()
    $encryptedCount  = 0

    foreach ($vol in $volumes) {
        $mount      = "$(Get-Prop $vol 'MountPoint')"
        $status     = "$(Get-Prop $vol 'ProtectionStatus')"
        $percent    = Get-Prop $vol 'EncryptionPercentage'
        $method     = "$(Get-Prop $vol 'EncryptionMethod')"
        $volumeType = "$(Get-Prop $vol 'VolumeType')"
        $lockStatus = "$(Get-Prop $vol 'LockStatus')"

        $protectors = @(Get-Prop $vol 'KeyProtector')
        $types = @()
        foreach ($kp in $protectors) { $types += "$(Get-Prop $kp 'KeyProtectorType')" }

        $hasRecoveryPassword = ($types -contains 'RecoveryPassword')
        $isProtected = ($status -eq 'On')
        if ($isProtected) { $encryptedCount++ }

        $volumeInventory += [ordered]@{
            mountPoint          = $mount
            volumeType          = $volumeType
            protectionStatus    = $status
            lockStatus          = $lockStatus
            encryptionPercent   = $percent
            encryptionMethod    = $method
            protectorTypes      = $types
            hasRecoveryPassword = $hasRecoveryPassword
        }

        # The failure that strands a machine: encrypted, unlocking from the TPM
        # alone, and no recovery password to fall back on. A firmware update or
        # a cleared TPM then makes the volume permanently unreadable.
        if ($isProtected -and -not $hasRecoveryPassword) {
            Add-Finding -Id 'recovery.bitlocker.no_recovery_password' `
                        -Title 'Encrypted volume has no recovery password' -Severity 'critical' `
                        -Summary ("{0} is protected by BitLocker but has no RecoveryPassword protector." -f $mount) `
                        -Evidence @{ mountPoint = $mount; protectors = $types; encryptionMethod = $method } `
                        -Remediation 'If this volume unlocks from the TPM alone, then a firmware update, a mainboard replacement or a cleared TPM leaves it unreadable with no way back - the data is gone, not locked. Add a recovery password protector and escrow it before any firmware or hardware work.' `
                        -DocUrl 'https://learn.microsoft.com/windows/security/operating-system-security/data-protection/bitlocker/' `
                        -Tags @('recovery', 'bitlocker', 'urgent')
        }

        if ($status -eq 'Off' -and $percent -and [int]$percent -gt 0) {
            Add-Finding -Id 'recovery.bitlocker.suspended' `
                        -Title 'BitLocker protection is suspended' -Severity 'warning' `
                        -Summary ("{0} is encrypted but protection is off, so the key is stored in the clear on disk." -f $mount) `
                        -Evidence @{ mountPoint = $mount; encryptionPercent = $percent } `
                        -Remediation 'Suspension is normal during a firmware update and is meant to last one reboot. Left suspended, the volume is encrypted but the key sits unprotected on the disk, which provides no protection at all. Resume it.' `
                        -Tags @('recovery', 'bitlocker')
        }
    }

    Set-Inventory -Key 'bitlocker' -Value $volumeInventory

    # ---- Is the key anywhere other than this machine? ----------------------
    Write-Progress-Line -Percent 30 -Message 'Checking recovery key escrow'

    if ($encryptedCount -gt 0) {
        $adBackup      = Get-RegValue -Key $FvePolicyKey -Name 'OSActiveDirectoryBackup'
        $adRequired    = Get-RegValue -Key $FvePolicyKey -Name 'OSRequireActiveDirectoryBackup'
        $recoveryToAd  = ($null -ne $adBackup -and [int]$adBackup -eq 1)

        # Event 845 in the BitLocker management log records a successful backup
        # to Active Directory. Its presence is real evidence; its absence is
        # not proof of failure, because Entra escrow is recorded elsewhere.
        $backupEvents = @()
        try {
            $backupEvents = @(Get-WinEvent -FilterHashtable @{
                LogName = 'Microsoft-Windows-BitLocker/BitLocker Management'
                Id      = 845, 846
            } -MaxEvents 20 -ErrorAction Stop)
        } catch { }

        $mdmEnrolled = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Enrollments')

        Set-Inventory -Key 'keyEscrow' -Value ([ordered]@{
            adBackupPolicy       = "$adBackup"
            adBackupRequired     = "$adRequired"
            adBackupEventsSeen   = $backupEvents.Count
            mdmEnrollmentPresent = $mdmEnrolled
        })

        if (-not $recoveryToAd -and $backupEvents.Count -eq 0 -and -not $mdmEnrolled) {
            Add-Finding -Id 'recovery.bitlocker.no_escrow_evidence' `
                        -Title 'No evidence the recovery key is stored anywhere else' -Severity 'critical' `
                        -Summary ("{0} volume(s) are encrypted, but no Active Directory backup policy, no successful backup event and no MDM enrolment could be found." -f $encryptedCount) `
                        -Evidence @{
                            encryptedVolumes = $encryptedCount
                            adBackupPolicy   = "$adBackup"
                            backupEvents     = $backupEvents.Count
                            mdmEnrolled      = $mdmEnrolled
                        } `
                        -Remediation 'A recovery key that exists only on the machine it unlocks is not a recovery key. Escrow it to Active Directory, Entra ID, or the organisation key store, and verify it arrived by looking it up from the directory side rather than trusting the machine. This module deliberately does not print the key.' `
                        -Tags @('recovery', 'bitlocker', 'urgent')
        } elseif ($backupEvents.Count -gt 0) {
            Add-Finding -Id 'recovery.bitlocker.escrow_recorded' `
                        -Title 'Recovery key backup to the directory was recorded' -Severity 'ok' `
                        -Summary ("{0} BitLocker key backup event(s) are present in the management log." -f $backupEvents.Count) `
                        -Evidence @{ events = $backupEvents.Count; mostRecent = $backupEvents[0].TimeCreated } `
                        -Remediation 'The machine believes the key was escrowed. Confirming it from the directory side is still worth doing once per fleet build - a backup event records the attempt succeeding, not that the object is still there today.' `
                        -Tags @('recovery', 'bitlocker')
        }
    } elseif ($volumes.Count -gt 0) {
        Add-Finding -Id 'recovery.bitlocker.not_enabled' `
                    -Title 'No volume is encrypted' -Severity 'info' `
                    -Summary 'BitLocker is not protecting any volume on this machine.' `
                    -Evidence @{ volumesSeen = $volumes.Count } `
                    -Remediation 'Whether that matters depends on the machine. On anything portable, or anything holding regulated data, an unencrypted disk means physical possession is full access - no password prompt survives the disk being moved to another machine.' `
                    -Tags @('recovery', 'bitlocker')
    }

    # =====================================================================
    # TPM
    # =====================================================================
    Write-Progress-Line -Percent 48 -Message 'Checking TPM state'

    $tpm = $null
    try { $tpm = Get-Tpm -ErrorAction Stop } catch { }

    if ($tpm) {
        $present   = [bool](Get-Prop $tpm 'TpmPresent' $false)
        $ready     = [bool](Get-Prop $tpm 'TpmReady' $false)
        $enabled   = [bool](Get-Prop $tpm 'TpmEnabled' $false)
        $activated = [bool](Get-Prop $tpm 'TpmActivated' $false)
        $owned     = [bool](Get-Prop $tpm 'TpmOwned' $false)
        $lockedOut = [bool](Get-Prop $tpm 'LockedOut' $false)

        Set-Inventory -Key 'tpm' -Value ([ordered]@{
            present   = $present
            ready     = $ready
            enabled   = $enabled
            activated = $activated
            owned     = $owned
            lockedOut = $lockedOut
            version   = "$(Get-Prop $tpm 'ManufacturerVersion')"
        })

        if ($lockedOut) {
            Add-Finding -Id 'recovery.tpm.locked_out' `
                        -Title 'The TPM is in lockout' -Severity 'critical' `
                        -Summary 'The TPM has locked itself after too many failed authorisation attempts.' `
                        -Evidence @{ lockedOut = $true; ready = $ready } `
                        -Remediation 'While locked out the TPM will not release keys, so a BitLocker volume relying on it needs the recovery password to start. Lockout clears itself over time, or with the owner authorisation. Repeated lockouts on a machine nobody is attacking usually mean failing TPM firmware.' `
                        -Tags @('recovery', 'tpm', 'urgent')
        }

        if ($present -and -not $ready) {
            Add-Finding -Id 'recovery.tpm.not_ready' `
                        -Title 'TPM is present but not ready for use' -Severity 'warning' `
                        -Summary ("TPM present but not ready (enabled: {0}, activated: {1}, owned: {2})." -f $enabled, $activated, $owned) `
                        -Evidence @{ enabled = $enabled; activated = $activated; owned = $owned } `
                        -Remediation 'A TPM that is present but not ready cannot hold BitLocker keys, so encryption falls back to a password or USB key. Usually fixed in firmware settings - the TPM may be disabled or need clearing. Clearing a TPM destroys the keys it holds, so make sure BitLocker recovery keys are escrowed FIRST.' `
                        -Tags @('recovery', 'tpm')
        }
    } else {
        Add-Finding -Id 'recovery.tpm.absent' `
                    -Title 'No TPM detected' -Severity 'info' `
                    -Summary 'This machine reports no usable TPM.' `
                    -Remediation 'Without a TPM, BitLocker needs a startup PIN or USB key, which means it cannot unlock unattended. Relevant to how this machine can be encrypted, and to Windows 11 eligibility.' `
                    -Tags @('recovery', 'tpm')
    }

    # =====================================================================
    # Administrative access
    # =====================================================================
    Write-Progress-Line -Percent 66 -Message 'Checking administrative accounts'

    $localAdmins = @()
    try {
        foreach ($member in (Get-LocalGroupMember -Group 'Administrators' -ErrorAction Stop)) {
            $localAdmins += [pscustomobject]@{
                Name        = "$(Get-Prop $member 'Name')"
                ObjectClass = "$(Get-Prop $member 'ObjectClass')"
                Source      = "$(Get-Prop $member 'PrincipalSource')"
            }
        }
    } catch {
        Set-Degraded ("Local administrators group could not be read: {0}" -f $_.Exception.Message)
    }

    $localUsers = @()
    try { $localUsers = @(Get-LocalUser -ErrorAction Stop) } catch { }

    $enabledLocalAdmins = @()
    foreach ($admin in $localAdmins) {
        if ($admin.Source -ne 'Local') { continue }
        $leaf = $admin.Name.Split('\')[-1]
        foreach ($user in $localUsers) {
            if ("$(Get-Prop $user 'Name')" -eq $leaf -and [bool](Get-Prop $user 'Enabled' $false)) {
                $enabledLocalAdmins += $leaf
            }
        }
    }

    Set-Inventory -Key 'administrators' -Value ([ordered]@{
        members            = @($localAdmins | ForEach-Object { "{0} ({1}, {2})" -f $_.Name, $_.ObjectClass, $_.Source })
        enabledLocalAdmins = $enabledLocalAdmins
    })

    if ($enabledLocalAdmins.Count -eq 0) {
        Add-Finding -Id 'recovery.admin.no_local_account' `
                    -Title 'No enabled local administrator account' -Severity 'warning' `
                    -Summary 'Every member of the local Administrators group is either a domain principal or a disabled local account.' `
                    -Evidence @{ members = @($localAdmins | ForEach-Object { $_.Name }) } `
                    -Remediation 'Correct hardening, and a real risk: if this machine loses its trust relationship or the domain is unreachable, there is no way to sign in with administrative rights. Keep one enabled local administrator with a unique, managed password - LAPS exists precisely so that account is not a shared secret.' `
                    -Tags @('recovery', 'accounts')
    }

    # ---- LAPS --------------------------------------------------------------
    $lapsWindows = Test-Path 'HKLM:\SOFTWARE\Microsoft\Policies\LAPS'
    $lapsLegacy  = Test-Path 'HKLM:\SOFTWARE\Policies\Microsoft Services\AdmPwd'
    $lapsState   = 'not configured'
    if ($lapsWindows) { $lapsState = 'Windows LAPS policy present' }
    elseif ($lapsLegacy) { $lapsState = 'legacy AdmPwd (Microsoft LAPS) policy present' }

    $partOfDomain = $false
    $cs = @(Get-CimSafe -ClassName 'Win32_ComputerSystem')
    if ($cs.Count -gt 0) { $partOfDomain = [bool](Get-Prop $cs[0] 'PartOfDomain' $false) }

    Set-Inventory -Key 'laps' -Value ([ordered]@{
        state        = $lapsState
        windowsLaps  = $lapsWindows
        legacyAdmPwd = $lapsLegacy
    })

    if (-not $lapsWindows -and -not $lapsLegacy -and $enabledLocalAdmins.Count -gt 0 -and $partOfDomain) {
        Add-Finding -Id 'recovery.laps.not_configured' `
                    -Title 'Local administrator passwords are not managed' -Severity 'warning' `
                    -Summary ("{0} enabled local administrator account(s) exist and no LAPS policy is configured." -f $enabledLocalAdmins.Count) `
                    -Evidence @{ enabledLocalAdmins = $enabledLocalAdmins; lapsState = $lapsState } `
                    -Remediation 'Without LAPS the local administrator password is almost always the same across the fleet, which turns one compromised machine into every machine - the standard lateral movement path. Windows LAPS is built into current Windows and stores a unique rotating password per device in Active Directory or Entra ID.' `
                    -DocUrl 'https://learn.microsoft.com/windows-server/identity/laps/laps-overview' `
                    -Tags @('recovery', 'accounts', 'security')
    }

    # =====================================================================
    # Rollback points
    # =====================================================================
    Write-Progress-Line -Percent 84 -Message 'Checking system restore'

    $restorePoints = @()
    try { $restorePoints = @(Get-ComputerRestorePoint -ErrorAction Stop) } catch { }

    $srDisabled = $false
    $srConfig = Get-RegValue -Key 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' -Name 'DisableSR'
    if ($null -ne $srConfig -and [int]$srConfig -eq 1) { $srDisabled = $true }

    $newest = $null
    if ($restorePoints.Count -gt 0) {
        $sorted = @($restorePoints | Sort-Object CreationTime -Descending)
        $newest = $sorted[0]
    }

    Set-Inventory -Key 'systemRestore' -Value ([ordered]@{
        disabled          = $srDisabled
        restorePointCount = $restorePoints.Count
        newestRestorePoint = $(if ($newest) { "$(Get-Prop $newest 'CreationTime')" } else { '' })
    })

    if ($srDisabled -or $restorePoints.Count -eq 0) {
        Add-Finding -Id 'recovery.system_restore.unavailable' `
                    -Title 'No system restore points are available' -Severity 'warning' `
                    -Summary $(if ($srDisabled) { 'System Protection is disabled, so no restore points can be created.' } else { 'System Protection may be on, but no restore points exist.' }) `
                    -Evidence @{ disabled = $srDisabled; restorePointCount = $restorePoints.Count } `
                    -Remediation 'There is no rollback point if a driver or update goes wrong. System Protection is off by default on many OEM images, and this toolkit tries to create a restore point before mutating actions - that attempt fails silently when protection is disabled. Enable it on the system drive.' `
                    -Tags @('recovery')
    }

    Complete-Module -ResultPath $ResultPath
    exit 0
}
catch {
    # Any unhandled error still produces a valid result file, so the core can
    # report a clean module failure rather than "engine wrote no result".
    Complete-Module -ResultPath $ResultPath -Failed -ErrorMessage $_.Exception.Message
    Write-Log ("FATAL: {0}" -f $_.Exception.Message)
    exit 1
}
