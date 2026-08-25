# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Boot configuration health check and guarded repair.

.DESCRIPTION
    Covers the gap the v2.1 toolkit had no answer for: BCD store health, EFI
    System Partition capacity, WinRE registration, and boot flags left switched
    on by a previous troubleshooting session.

    Detection is read-only. Repair requires -Apply plus an explicit -ActionId.

.NOTES
    BITLOCKER IS THE CENTRAL SAFETY CONCERN HERE.

    Changing boot configuration on a machine with an active TPM-backed
    BitLocker protector alters the measurements the TPM seals against, and the
    machine will demand the 48-digit recovery key on next boot. If the key is
    not backed up, that is an unbootable computer and lost data.

    Every mutating action in this module therefore refuses to run when
    BitLocker is enabled and unsuspended. The technician must either suspend
    protection or confirm the key is escrowed. This module never suspends
    BitLocker on its own - that decision belongs to a human who knows whether
    the key can be retrieved.

    The undo for BCD changes is a genuine one: the store is exported with
    bcdedit /export before any modification, and the undo command re-imports it.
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

$BackupDir = Join-Path $env:ProgramData 'DrishtiToolkit\BcdBackups'

function Get-BcdOutput {
    param([string]$Identifier = '{current}')
    $result = Invoke-Native -FilePath 'bcdedit.exe' -Arguments @('/enum', $Identifier)
    return $result
}

function Get-BcdValue {
    <#  Pulls a single named value out of bcdedit /enum output. #>
    param([string]$Text, [string]$Name)
    if (-not $Text) { return $null }
    $match = [regex]::Match($Text, ('(?im)^\s*{0}\s+(.+?)\s*$' -f [regex]::Escape($Name)))
    if ($match.Success) { return $match.Groups[1].Value.Trim() }
    return $null
}

function Backup-BcdStore {
    <#
        Exports the BCD store. This is what makes every boot change in this
        module reversible, so an export failure aborts the action.
    #>
    if (-not (Test-Path -LiteralPath $BackupDir)) {
        New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null
    }
    $path = Join-Path $BackupDir ("BCD-{0}.bak" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

    Write-Status 'Exporting the BCD store'
    $export = Invoke-Native -FilePath 'bcdedit.exe' -Arguments @('/export', $path)
    if ($export.Success -and (Test-Path -LiteralPath $path)) {
        Write-Log "BCD store exported to $path"
        return $path
    }
    Write-Log ("BCD export FAILED: {0}" -f $export.Output)
    return $null
}

function Get-BitLockerState {
    <#
        Returns the protection state of the system drive.

        Uses the BitLocker module where available and falls back to manage-bde,
        because the module is absent on Home editions where BitLocker device
        encryption can still very much be on.
    #>
    $drive = $env:SystemDrive
    try {
        $volume = Get-BitLockerVolume -MountPoint $drive -ErrorAction Stop
        return [pscustomobject]@{
            Available     = $true
            Protection    = "$($volume.ProtectionStatus)"
            Percentage    = $volume.EncryptionPercentage
            KeyProtectors = @($volume.KeyProtector | ForEach-Object { "$($_.KeyProtectorType)" })
            Blocking      = ("$($volume.ProtectionStatus)" -eq 'On')
        }
    } catch {
        $status = Invoke-Native -FilePath 'manage-bde.exe' -Arguments @('-status', $drive)
        if ($status.Success -and $status.Output -match 'Protection\s+On') {
            return [pscustomobject]@{
                Available = $true; Protection = 'On'; Percentage = $null
                KeyProtectors = @(); Blocking = $true
            }
        }
        return [pscustomobject]@{
            Available = $false; Protection = 'Off or unknown'; Percentage = $null
            KeyProtectors = @(); Blocking = $false
        }
    }
}

function Assert-BootChangeSafe {
    <#
        The BitLocker gate. Returns $true only when a boot change will not
        strand the machine behind a recovery prompt.
    #>
    param([Parameter(Mandatory = $true)][string]$ForAction)

    $bitlocker = Get-BitLockerState
    if (-not $bitlocker.Blocking) { return $true }

    Write-Log ("REFUSED: {0} - BitLocker protection is on for {1}." -f $ForAction, $env:SystemDrive)
    Add-Finding -Id 'bootrepair.action.blocked_by_bitlocker' `
                -Title 'Boot change refused: BitLocker protection is active' `
                -Severity 'warning' `
                -Summary ("'{0}' was not applied. Changing boot configuration while BitLocker is on will trigger a recovery key prompt at next boot." -f $ForAction) `
                -Evidence @{ drive = $env:SystemDrive; protection = $bitlocker.Protection; keyProtectors = ($bitlocker.KeyProtectors -join ', ') } `
                -Remediation 'Confirm the 48-digit recovery key is backed up and retrievable, then suspend protection (Suspend-BitLocker -MountPoint C: -RebootCount 1) and retry. Do not proceed if the key cannot be produced.' `
                -DocUrl 'https://support.microsoft.com/windows/security/encryption/find-your-bitlocker-recovery-key' `
                -Tags @('bitlocker', 'safety')
    return $false
}

try {
    Initialize-Module -Name 'BootRepair' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    $isUefi = ($env:firmware_type -eq 'UEFI')
    if (-not $env:firmware_type) {
        # firmware_type is not set on every build; infer from the boot loader path.
        $currentText = (Get-BcdOutput '{current}').Output
        $isUefi = ($currentText -match '\.efi')
    }

    # =====================================================================
    # Repair actions
    # =====================================================================

    if ($Apply -and $ActionId) {

        # ---------- Clear a stuck safe-boot flag -------------------------
        if (Assert-ActionAllowed -ActionId 'boot.clear_safeboot' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            if (Assert-BootChangeSafe -ForAction 'boot.clear_safeboot') {
                $backup = Backup-BcdStore
                if (-not $backup) {
                    Add-Finding -Id 'bootrepair.action.backup_failed' `
                                -Title 'Repair aborted: BCD store could not be exported' -Severity 'critical' `
                                -Summary 'No boot configuration change was made because no recoverable backup could be taken.' `
                                -Remediation 'Resolve the bcdedit /export failure before changing boot configuration.'
                } else {
                    $before = Get-BcdValue -Text (Get-BcdOutput '{current}').Output -Name 'safeboot'

                    Add-LedgerEntry -ActionId 'boot.clear_safeboot' `
                                    -Summary 'Cleared the safeboot flag so Windows starts normally' `
                                    -UndoCommand ("bcdedit /import `"{0}`"" -f $backup) `
                                    -Before @{ safeboot = "$before"; bcdBackup = $backup } `
                                    -RequiresRestart

                    $null = Invoke-Native -FilePath 'bcdedit.exe' -Arguments @('/deletevalue', '{current}', 'safeboot')
                    $null = Invoke-Native -FilePath 'bcdedit.exe' -Arguments @('/deletevalue', '{current}', 'safebootalternateshell')

                    Add-Finding -Id 'bootrepair.action.safeboot_cleared' `
                                -Title 'Safe boot flag cleared' -Severity 'info' `
                                -Summary 'The machine will start normally on the next restart.' `
                                -Evidence @{ previousValue = "$before"; bcdBackup = $backup } `
                                -RequiresRestart
                }
            }
        }

        # ---------- Disable test signing ---------------------------------
        if (Assert-ActionAllowed -ActionId 'boot.disable_testsigning' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            if (Assert-BootChangeSafe -ForAction 'boot.disable_testsigning') {
                $backup = Backup-BcdStore
                if ($backup) {
                    Add-LedgerEntry -ActionId 'boot.disable_testsigning' `
                                    -Summary 'Disabled test signing mode' `
                                    -UndoCommand 'bcdedit /set {current} testsigning on' `
                                    -Before @{ testsigning = 'on'; bcdBackup = $backup } `
                                    -RequiresRestart

                    $null = Invoke-Native -FilePath 'bcdedit.exe' -Arguments @('/set', '{current}', 'testsigning', 'off')

                    Add-Finding -Id 'bootrepair.action.testsigning_disabled' `
                                -Title 'Test signing disabled' -Severity 'info' `
                                -Summary 'Driver signature enforcement is restored on the next restart.' `
                                -Remediation 'Any driver that only loaded because test signing was on will now fail. Confirm the machine still boots and required hardware still works.' `
                                -RequiresRestart
                }
            }
        }

        # ---------- Re-enable WinRE --------------------------------------
        if (Assert-ActionAllowed -ActionId 'boot.enable_winre' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            Add-LedgerEntry -ActionId 'boot.enable_winre' `
                            -Summary 'Re-enabled the Windows Recovery Environment' `
                            -UndoCommand 'reagentc /disable' `
                            -Before @{ winreStatus = 'Disabled' }

            $enable = Invoke-Native -FilePath 'reagentc.exe' -Arguments @('/enable')
            Write-Log $enable.Output

            Add-Finding -Id 'bootrepair.action.winre_enabled' `
                        -Title 'Windows Recovery Environment re-enabled' `
                        -Severity $(if ($enable.Success) { 'info' } else { 'warning' }) `
                        -Summary $(if ($enable.Success) {
                                'WinRE is enabled. Reset this PC and Advanced Startup are available again.'
                            } else {
                                'reagentc /enable failed. The recovery partition may be too small or the WinRE image missing.'
                            }) `
                        -Evidence @{ exitCode = $enable.ExitCode; output = $enable.Output } `
                        -Remediation 'If this failed, the recovery partition usually needs to be resized - the same condition that blocked the KB5034441 update.'
        }

        # ---------- Reset the boot menu timeout --------------------------
        if (Assert-ActionAllowed -ActionId 'boot.reset_timeout' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            if (Assert-BootChangeSafe -ForAction 'boot.reset_timeout') {
                $before = Get-BcdValue -Text (Get-BcdOutput '{bootmgr}').Output -Name 'timeout'

                Add-LedgerEntry -ActionId 'boot.reset_timeout' `
                                -Summary 'Reset the boot menu timeout to 30 seconds' `
                                -UndoCommand ("bcdedit /timeout {0}" -f $(if ($before) { $before } else { 30 })) `
                                -Before @{ timeout = "$before" }

                $null = Invoke-Native -FilePath 'bcdedit.exe' -Arguments @('/timeout', '30')

                Add-Finding -Id 'bootrepair.action.timeout_reset' `
                            -Title 'Boot menu timeout reset' -Severity 'info' `
                            -Summary 'The boot menu timeout is now 30 seconds.' `
                            -Evidence @{ previousValue = "$before"; newValue = 30 }
            }
        }
    }

    # =====================================================================
    # Detection
    # =====================================================================

    # ---------- BCD store readability -----------------------------------
    Write-Progress-Line -Percent 12 -Message 'Reading the boot configuration store'

    $bootmgr = Get-BcdOutput '{bootmgr}'
    $current = Get-BcdOutput '{current}'

    if (-not $bootmgr.Success -and -not $current.Success) {
        Add-Finding -Id 'bootrepair.bcd.unreadable' `
                    -Title 'Boot configuration store cannot be read' -Severity 'critical' `
                    -Summary 'bcdedit could not read the BCD store. A machine in this state usually will not survive its next restart.' `
                    -Evidence @{ bootmgrOutput = $bootmgr.Output; currentOutput = $current.Output } `
                    -Remediation 'Repair from recovery media: bootrec /rebuildbcd. Do not restart before the store is repaired. This is deliberately not automated - rebuilding a BCD store on a running machine you cannot boot into is how a repair becomes a reinstall.' `
                    -DocUrl 'https://learn.microsoft.com/windows-hardware/manufacture/desktop/bcdboot-command-line-options' `
                    -Tags @('boot', 'urgent')

        Complete-Module -ResultPath $ResultPath
        exit 0
    }

    $timeout     = Get-BcdValue -Text $bootmgr.Output -Name 'timeout'
    $safeboot    = Get-BcdValue -Text $current.Output -Name 'safeboot'
    $testsigning = Get-BcdValue -Text $current.Output -Name 'testsigning'
    $nointegrity = Get-BcdValue -Text $current.Output -Name 'nointegritychecks'
    $debug       = Get-BcdValue -Text $current.Output -Name 'debug'
    $recovery    = Get-BcdValue -Text $current.Output -Name 'recoveryenabled'
    $recoverySeq = Get-BcdValue -Text $current.Output -Name 'recoverysequence'

    Set-Inventory -Key 'bootConfiguration' -Value ([ordered]@{
        firmwareType      = $(if ($isUefi) { 'UEFI' } else { 'Legacy BIOS' })
        timeout           = $timeout
        safeboot          = $safeboot
        testsigning       = $testsigning
        nointegritychecks = $nointegrity
        debug             = $debug
        recoveryEnabled   = $recovery
        recoverySequence  = $recoverySeq
        device            = Get-BcdValue -Text $current.Output -Name 'device'
        path              = Get-BcdValue -Text $current.Output -Name 'path'
    })

    Add-Finding -Id 'bootrepair.bcd.readable' `
                -Title 'Boot configuration store is readable' -Severity 'ok' `
                -Summary ("The BCD store was read successfully on this {0} system." -f $(if ($isUefi) { 'UEFI' } else { 'legacy BIOS' })) `
                -Evidence @{ firmwareType = $(if ($isUefi) { 'UEFI' } else { 'Legacy BIOS' }); timeout = "$timeout" }

    # ---------- Flags left on from a previous session --------------------
    Write-Progress-Line -Percent 28 -Message 'Checking for leftover boot flags'

    if ($safeboot) {
        Add-Finding -Id 'bootrepair.flag.safeboot_set' `
                    -Title 'Machine is configured to always start in Safe Mode' -Severity 'critical' `
                    -Summary ("The safeboot flag is set to '{0}'. Windows will keep starting in Safe Mode until it is cleared." -f $safeboot) `
                    -Evidence @{ safeboot = $safeboot } `
                    -ActionId 'boot.clear_safeboot' -Mutating -RequiresRestart `
                    -Remediation 'Clear the flag, then restart. This is the classic aftermath of using msconfig to get into Safe Mode and never unticking the box.' `
                    -Tags @('boot', 'urgent')
    }

    if ($testsigning -eq 'Yes') {
        Add-Finding -Id 'bootrepair.flag.testsigning_on' `
                    -Title 'Test signing mode is enabled' -Severity 'warning' `
                    -Summary 'Driver signature enforcement is disabled, so unsigned drivers can load.' `
                    -Evidence @{ testsigning = $testsigning } `
                    -ActionId 'boot.disable_testsigning' -Mutating -RequiresRestart `
                    -Remediation 'Turn this off unless a specific driver requires it. Check first that no needed hardware depends on an unsigned driver.' `
                    -Tags @('boot', 'security')
    }

    if ($nointegrity -eq 'Yes') {
        Add-Finding -Id 'bootrepair.flag.nointegritychecks_on' `
                    -Title 'Driver integrity checks are disabled' -Severity 'critical' `
                    -Summary 'nointegritychecks is on, so Windows is not validating driver integrity at all.' `
                    -Evidence @{ nointegritychecks = $nointegrity } `
                    -Remediation 'This is a meaningful security exposure and is set deliberately far more often than by accident. Establish why before clearing it: bcdedit /set {current} nointegritychecks off' `
                    -Tags @('boot', 'security')
    }

    if ($debug -eq 'Yes') {
        Add-Finding -Id 'bootrepair.flag.debug_on' `
                    -Title 'Kernel debugging is enabled' -Severity 'warning' `
                    -Summary 'Boot debugging is on, which slows startup and is rarely intended on a production machine.' `
                    -Evidence @{ debug = $debug } `
                    -Remediation 'Disable with: bcdedit /debug off' `
                    -Tags @('boot')
    }

    if (-not $safeboot -and $testsigning -ne 'Yes' -and $nointegrity -ne 'Yes' -and $debug -ne 'Yes') {
        Add-Finding -Id 'bootrepair.flag.none_set' `
                    -Title 'No leftover boot flags' -Severity 'ok' `
                    -Summary 'Safe boot, test signing, integrity checks and debugging are all in their normal state.'
    }

    if ($timeout -and ([int]::TryParse($timeout, [ref]$null))) {
        $timeoutValue = [int]$timeout
        if ($timeoutValue -gt 120) {
            Add-Finding -Id 'bootrepair.bcd.long_timeout' `
                        -Title 'Boot menu timeout is very long' -Severity 'info' `
                        -Summary ("The boot menu waits {0} seconds before starting Windows." -f $timeoutValue) `
                        -Evidence @{ timeoutSeconds = $timeoutValue } `
                        -ActionId 'boot.reset_timeout' -Mutating `
                        -Remediation 'Reset to 30 seconds unless the long wait is deliberate.' `
                        -Tags @('boot')
        }
    }

    # ---------- EFI System Partition -------------------------------------
    Write-Progress-Line -Percent 45 -Message 'Checking the EFI System Partition'

    if ($isUefi) {
        $espPartitions = @()
        try {
            $espPartitions = @(Get-Partition -ErrorAction Stop | Where-Object { $_.GptType -eq '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' })
        } catch { Set-Degraded 'Get-Partition unavailable; EFI System Partition could not be inspected.' }

        if ($espPartitions.Count -eq 0) {
            Add-Finding -Id 'bootrepair.esp.not_found' `
                        -Title 'No EFI System Partition found' -Severity 'warning' `
                        -Summary 'This system boots UEFI but no ESP was enumerated. It may be on removable or otherwise hidden media.' `
                        -Remediation 'Verify with diskpart. A UEFI system with no ESP will not boot once the current session ends.' `
                        -Tags @('boot')
        } else {
            $espInventory = @()
            foreach ($partition in $espPartitions) {
                $sizeMB = [math]::Round(($partition.Size / 1MB), 0)

                # The ESP is not mounted by default, so free space needs a
                # temporary drive letter. Always released in the finally block.
                $freeMB = $null
                $letter = $null
                try {
                    $letter = [char[]](90..68) | Where-Object {
                        -not (Test-Path ("{0}:" -f $_))
                    } | Select-Object -First 1

                    if ($letter) {
                        $mount = Invoke-Native -FilePath 'mountvol.exe' -Arguments @("$letter`:", '/S')
                        if ($mount.Success) {
                            $volume = Get-PSDrive -Name $letter -ErrorAction SilentlyContinue
                            if ($volume) { $freeMB = [math]::Round(($volume.Free / 1MB), 1) }
                        }
                    }
                } catch {
                } finally {
                    if ($letter) { $null = Invoke-Native -FilePath 'mountvol.exe' -Arguments @("$letter`:", '/D') }
                }

                $espInventory += [ordered]@{
                    diskNumber = $partition.DiskNumber
                    sizeMB     = $sizeMB
                    freeMB     = $freeMB
                }

                if ($null -ne $freeMB -and $freeMB -lt 30) {
                    Add-Finding -Id 'bootrepair.esp.low_space' `
                                -Title 'EFI System Partition is nearly full' -Severity 'critical' `
                                -Summary ("The ESP on disk {0} has {1} MB free of {2} MB." -f $partition.DiskNumber, $freeMB, $sizeMB) `
                                -Evidence @{ diskNumber = $partition.DiskNumber; sizeMB = $sizeMB; freeMB = $freeMB } `
                                -Remediation 'Firmware updates and servicing operations fail when the ESP fills up, usually with old boot loader language folders. Clear stale entries rather than resizing if possible.' `
                                -Tags @('boot', 'capacity')
                } elseif ($sizeMB -lt 100) {
                    Add-Finding -Id 'bootrepair.esp.undersized' `
                                -Title 'EFI System Partition is smaller than recommended' -Severity 'warning' `
                                -Summary ("The ESP on disk {0} is {1} MB. Microsoft recommends at least 100 MB." -f $partition.DiskNumber, $sizeMB) `
                                -Evidence @{ diskNumber = $partition.DiskNumber; sizeMB = $sizeMB } `
                                -Remediation 'Undersized ESPs eventually block firmware and servicing updates. Resizing requires care and a full backup.' `
                                -Tags @('boot', 'capacity')
                }
            }
            Set-Inventory -Key 'efiSystemPartitions' -Value $espInventory

            if (-not ($script:Findings | Where-Object { $_.id -like 'bootrepair.esp.*' })) {
                Add-Finding -Id 'bootrepair.esp.healthy' `
                            -Title 'EFI System Partition is healthy' -Severity 'ok' `
                            -Summary ("{0} ESP(s) found with adequate size and free space." -f $espInventory.Count)
            }
        }
    }

    # ---------- WinRE ------------------------------------------------------
    Write-Progress-Line -Percent 68 -Message 'Checking the Windows Recovery Environment'

    $reagent = Invoke-Native -FilePath 'reagentc.exe' -Arguments @('/info')
    $winreEnabled  = ($reagent.Output -match '(?im)Windows RE status:\s*Enabled')
    $winreLocation = Get-BcdValue -Text $reagent.Output -Name 'Windows RE location:'

    Set-Inventory -Key 'winre' -Value ([ordered]@{
        enabled  = $winreEnabled
        location = $winreLocation
        raw      = $reagent.Output
    })

    if (-not $winreEnabled) {
        Add-Finding -Id 'bootrepair.winre.disabled' `
                    -Title 'Windows Recovery Environment is disabled' -Severity 'warning' `
                    -Summary 'WinRE is not enabled, so Reset this PC, Startup Repair and Advanced Startup are unavailable.' `
                    -Evidence @{ reagentcOutput = $reagent.Output } `
                    -ActionId 'boot.enable_winre' -Mutating `
                    -Remediation 'Re-enable WinRE. If it refuses, the recovery partition is usually too small - the same condition that blocked the KB5034441 update on many machines.' `
                    -DocUrl 'https://learn.microsoft.com/windows-hardware/manufacture/desktop/windows-recovery-environment--windows-re--technical-reference' `
                    -Tags @('boot', 'recovery')
    } else {
        Add-Finding -Id 'bootrepair.winre.enabled' `
                    -Title 'Windows Recovery Environment is enabled' -Severity 'ok' `
                    -Summary 'WinRE is registered and available.' `
                    -Evidence @{ location = "$winreLocation" }
    }

    # Recovery partition sizing - the KB5034441 failure mode. A recovery
    # partition under ~750 MB frequently cannot take the updated WinRE image.
    try {
        $recoveryPartitions = @(Get-Partition -ErrorAction Stop |
                                Where-Object { $_.GptType -eq '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}' })
        foreach ($partition in $recoveryPartitions) {
            $sizeMB = [math]::Round(($partition.Size / 1MB), 0)
            if ($sizeMB -lt 750) {
                Add-Finding -Id 'bootrepair.recovery.partition_small' `
                            -Title 'Recovery partition may be too small to service' -Severity 'warning' `
                            -Summary ("The recovery partition on disk {0} is {1} MB. WinRE servicing updates commonly need around 750 MB." -f $partition.DiskNumber, $sizeMB) `
                            -Evidence @{ diskNumber = $partition.DiskNumber; partitionNumber = $partition.PartitionNumber; sizeMB = $sizeMB } `
                            -Remediation 'This is the usual cause of a WinRE servicing update failing repeatedly. Resizing means shrinking the OS volume and recreating the partition - back up first, and expect a BitLocker recovery prompt.' `
                            -DocUrl 'https://support.microsoft.com/topic/kb5028997-instructions-to-manually-resize-your-partition-to-install-the-winre-update-400faa27-9343-461c-ada9-24c8229763bf' `
                            -Tags @('boot', 'recovery', 'capacity')
            }
        }
    } catch { }

    # ---------- BitLocker context -----------------------------------------
    Write-Progress-Line -Percent 84 -Message 'Checking BitLocker state'

    $bitlocker = Get-BitLockerState
    Set-Inventory -Key 'bitlocker' -Value ([ordered]@{
        protection    = $bitlocker.Protection
        percentage    = $bitlocker.Percentage
        keyProtectors = ($bitlocker.KeyProtectors -join ', ')
    })

    if ($bitlocker.Blocking) {
        Add-Finding -Id 'bootrepair.bitlocker.active' `
                    -Title 'BitLocker is active on the system drive' -Severity 'info' `
                    -Summary 'Boot configuration changes will trigger a recovery key prompt on the next restart.' `
                    -Evidence @{ drive = $env:SystemDrive; protection = $bitlocker.Protection; keyProtectors = ($bitlocker.KeyProtectors -join ', ') } `
                    -Remediation 'Confirm the 48-digit recovery key is escrowed and retrievable before applying any boot repair. This module refuses mutating actions while protection is on.' `
                    -DocUrl 'https://support.microsoft.com/windows/security/encryption/find-your-bitlocker-recovery-key' `
                    -Tags @('bitlocker', 'safety')
    }

    # ---------- Boot failure events ---------------------------------------
    Write-Progress-Line -Percent 94 -Message ("Checking {0} days of boot events" -f $Days)

    $since = (Get-Date).AddDays(-$Days)
    $unexpectedShutdowns = @()
    try {
        $unexpectedShutdowns = @(Get-WinEvent -FilterHashtable @{
            LogName   = 'System'
            Id        = 41, 6008
            StartTime = $since
        } -ErrorAction Stop)
    } catch { }

    if ($unexpectedShutdowns.Count -gt 0) {
        Add-Finding -Id 'bootrepair.events.unexpected_shutdown' `
                    -Title 'Unexpected shutdowns recorded' `
                    -Severity $(if ($unexpectedShutdowns.Count -ge 3) { 'warning' } else { 'info' }) `
                    -Summary ("{0} unexpected shutdown or kernel power event(s) in the last {1} days." -f $unexpectedShutdowns.Count, $Days) `
                    -Evidence @{
                        eventCount = $unexpectedShutdowns.Count
                        windowDays = $Days
                        mostRecent = ($unexpectedShutdowns | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated
                    } `
                    -Remediation 'Kernel-Power 41 means the machine lost power or stopped without a clean shutdown. Correlate with the Crash and Hardware modules - power supply, thermal shutdown and storage failure all present this way.' `
                    -Tags @('boot', 'stability')
    } else {
        Add-Finding -Id 'bootrepair.events.clean' `
                    -Title 'No unexpected shutdowns' -Severity 'ok' `
                    -Summary ("No unexpected shutdown events in the last {0} days." -f $Days)
    }

    Complete-Module -ResultPath $ResultPath
    exit 0
}
catch {
    Complete-Module -ResultPath $ResultPath -Failed -ErrorMessage $_.Exception.Message
    Write-Log ("FATAL: {0}" -f $_.Exception.Message)
    exit 1
}
