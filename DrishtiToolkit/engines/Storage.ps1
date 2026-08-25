# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Storage reliability: wear, temperature, error counters, SMART attributes,
    filesystem integrity and the power settings that make drives misbehave.

.DESCRIPTION
    The Hardware module reports that a disk exists and what Windows thinks of
    it in one word. This module asks the drive itself.

    Five sources, because a drive can be dying while any one of them still
    says "Healthy":

      * Storage reliability counters - wear, temperature, and the read/write
        error totals the drive maintains internally.
      * SMART attributes - for ATA/SATA devices, the raw attribute table,
        where reallocated and pending sectors live.
      * Filesystem state - the dirty bit, which is Windows recording that a
        volume needs chkdsk and then never telling anybody.
      * The event log - disk, Ntfs, stornvme and volmgr errors, which appear
        long before a health status changes.
      * Power configuration - aggressive link power management, which makes a
        perfectly good NVMe drive vanish mid-operation.

    Read-only throughout. This module never writes to a disk it suspects.

.NOTES
    "Healthy" from Windows is not a clean bill of health. Get-PhysicalDisk
    reports HealthStatus from a coarse summary that stays Healthy until a
    drive is nearly gone. Reallocated sectors climbing, uncorrected read
    errors, and a wear indicator at 90% are all invisible to it. That is the
    entire reason this module exists, and why it reports the counters rather
    than a verdict.

    Where a drive exposes nothing useful, this module says so rather than
    reporting silence as good news. USB enclosures in particular hide SMART
    behind a bridge chip that does not pass the commands through.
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

# ---------------------------------------------------------------------------
# SMART attributes worth naming.
#
# Only the ones that change a decision are listed. A technician does not need
# to be told the airflow temperature attribute exists; they need to be told
# the drive has 40 pending sectors.
# ---------------------------------------------------------------------------
# PCI Express -> Link State Power Management, in the active power scheme.
# Named here because they appear in the detection, the repair and the undo
# command, and a mistyped GUID in any one of those fails silently - powercfg
# returns success for a setting nobody has ever heard of.
$AspmSubGroup = '501a4d13-42af-4429-9fd1-a8218c268e20'
$AspmSetting  = 'ee12f906-d277-404b-b6da-e5fa1a576df5'
$AspmNames    = @{ 0 = 'Off'; 1 = 'Moderate power savings'; 2 = 'Maximum power savings' }

$SmartAttributes = @{
    0x05 = @{ Name = 'Reallocated sectors';        Critical = $true;  Note = 'Sectors that failed and were swapped for spares. Any non-zero value means the media is degrading; a rising count means it is degrading now.' }
    0x0A = @{ Name = 'Spin retry count';           Critical = $true;  Note = 'The motor failed to reach speed on the first attempt. Mechanical, and rarely recovers.' }
    0xB8 = @{ Name = 'End-to-end error';           Critical = $true;  Note = 'Data was corrupted inside the drive between the cache and the media.' }
    0xBB = @{ Name = 'Reported uncorrectable';     Critical = $true;  Note = 'Errors the drive could not correct with its own ECC. Data was lost.' }
    0xBC = @{ Name = 'Command timeout';            Critical = $false; Note = 'Commands that timed out. A handful is normal; hundreds points at cable or power.' }
    0xC4 = @{ Name = 'Reallocation events';        Critical = $false; Note = 'How many times the drive has attempted to remap a sector.' }
    0xC5 = @{ Name = 'Pending sectors';            Critical = $true;  Note = 'Sectors that read badly and are waiting to be remapped. These are unread data right now.' }
    0xC6 = @{ Name = 'Offline uncorrectable';      Critical = $true;  Note = 'Sectors that could not be read even offline. Unrecoverable.' }
    0xC7 = @{ Name = 'Interface CRC errors';       Critical = $false; Note = 'Corruption on the cable between drive and controller. This is a CABLE fault, not a drive fault - reseat or replace the data cable before condemning the disk.' }
    0xE7 = @{ Name = 'SSD life left';              Critical = $false; Note = 'Normalised remaining endurance. This one counts DOWN from 100.' }
    0xE9 = @{ Name = 'Media wearout indicator';    Critical = $false; Note = 'Normalised remaining endurance. Counts DOWN from 100.' }
}

# Storage-relevant event sources. volmgr 161 is here deliberately: it means a
# crash dump could not be initialised, which is why a machine that bugchecks
# leaves no dump behind, and it is a storage fault rather than a crash one.
$StorageEventSources = @(
    'disk', 'Disk',
    'Ntfs', 'Microsoft-Windows-Ntfs',
    'storahci', 'stornvme', 'iaStorA', 'iaStorAC', 'storvsc',
    'volmgr', 'Microsoft-Windows-Volume', 'partmgr'
)

function Get-SmartAttributeTable {
    <#
        Decodes the raw SMART attribute table for one device.

        MSStorageDriver_FailurePredictData returns the 512-byte ATA SMART data
        structure. Attributes begin at offset 2 and are 12 bytes each:

            +0  attribute id      +1..2  status flags
            +3  current value     +4     worst value
            +5..10  raw value (48-bit little endian)
            +11 reserved

        NVMe devices generally do not implement this class at all - they report
        health through the reliability counters instead - so an empty result
        here is expected on a modern laptop and is not a fault.
    #>
    param([Parameter(Mandatory = $true)]$Data)

    $rows = @()

    # VendorSpecific arrives as a byte array on a normal ATA device, but a
    # bridge chip can return a scalar or nothing at all. Under StrictMode,
    # asking a scalar for .Count is a terminating error rather than a zero, so
    # the value is normalised to a real array before anything touches it and
    # .Length is used, which every array has.
    $rawBytes = Get-Prop $Data 'VendorSpecific'
    if ($null -eq $rawBytes) { return $rows }
    $bytes = $null
    try { $bytes = [byte[]]@($rawBytes) } catch { return $rows }
    if ($bytes.Length -lt 362) { return $rows }

    for ($i = 0; $i -lt 30; $i++) {
        $base = 2 + ($i * 12)
        if (($base + 11) -ge $bytes.Length) { break }

        $id = [int]$bytes[$base]
        if ($id -eq 0) { continue }

        $raw = [uint64]0
        for ($b = 5; $b -ge 0; $b--) {
            $raw = ($raw * 256) + [uint64]$bytes[$base + $b + 5]
        }

        $rows += [pscustomobject]@{
            Id      = $id
            Current = [int]$bytes[$base + 3]
            Worst   = [int]$bytes[$base + 4]
            Raw     = $raw
        }
    }
    return $rows
}

function Get-PowerSettingIndex {
    <#
        Reads one power setting from the active scheme.

        powercfg has no structured output, so the value is scraped. The AC line
        is the one that matters for a desk machine; both are returned because a
        laptop that only misbehaves on battery is a different conversation.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$SubGroup,
        [Parameter(Mandatory = $true)][string]$Setting
    )
    $result = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/query', 'SCHEME_CURRENT', $SubGroup, $Setting)
    if (-not $result.Success) { return $null }

    $ac = [regex]::Match($result.Output, '(?im)Current AC Power Setting Index:\s*0x([0-9a-f]+)')
    $dc = [regex]::Match($result.Output, '(?im)Current DC Power Setting Index:\s*0x([0-9a-f]+)')
    if (-not $ac.Success) { return $null }

    $acValue = [convert]::ToInt64($ac.Groups[1].Value, 16)
    $dcValue = $null
    if ($dc.Success) { $dcValue = [convert]::ToInt64($dc.Groups[1].Value, 16) }

    return [pscustomobject]@{ AC = $acValue; DC = $dcValue }
}

try {
    Initialize-Module -Name 'Storage' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    $since = (Get-Date).AddDays(-$Days)

    # =====================================================================
    # Repair action
    #
    # The only thing this module changes. It does not touch a disk, a volume
    # or a filesystem - it relaxes a power policy, which is reversible in one
    # command and costs a little battery life rather than any data.
    # =====================================================================

    if ($Apply -and $ActionId) {

        if (Assert-ActionAllowed -ActionId 'storage.pcie_aspm_moderate' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {

            $before = Get-PowerSettingIndex -SubGroup $AspmSubGroup -Setting $AspmSetting
            if ($null -eq $before) {
                Add-Finding -Id 'storage.action.aspm_unreadable' `
                            -Title 'Repair aborted: the current link power setting could not be read' -Severity 'warning' `
                            -Summary 'powercfg did not return a value for PCI Express link state power management, so there is nothing to safely change back to.' `
                            -Remediation 'This setting is hidden on some OEM power schemes. Unhide it with: powercfg /attributes 501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5 -ATTRIB_HIDE'
            } else {
                $beforeAc = [int]$before.AC
                $beforeDc = $beforeAc
                if ($null -ne $before.DC) { $beforeDc = [int]$before.DC }

                # Recorded BEFORE the change, so a crash between the two leaves
                # a usable undo rather than an unexplained setting.
                Add-LedgerEntry -ActionId 'storage.pcie_aspm_moderate' `
                                -Summary 'Set PCIe link state power management to Moderate' `
                                -UndoCommand ("powercfg /setacvalueindex SCHEME_CURRENT {0} {1} {2} & powercfg /setdcvalueindex SCHEME_CURRENT {0} {1} {3} & powercfg /setactive SCHEME_CURRENT" -f $AspmSubGroup, $AspmSetting, $beforeAc, $beforeDc) `
                                -Before @{ aspmAC = $beforeAc; aspmDC = $beforeDc } `
                                -After  @{ aspmAC = 1; aspmDC = 1 }

                $null = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/setacvalueindex', 'SCHEME_CURRENT', $AspmSubGroup, $AspmSetting, '1')
                $null = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/setdcvalueindex', 'SCHEME_CURRENT', $AspmSubGroup, $AspmSetting, '1')
                $null = Invoke-Native -FilePath 'powercfg.exe' -Arguments @('/setactive', 'SCHEME_CURRENT')

                # Read it back. powercfg exits 0 for a setting it silently
                # ignored, so the exit code proves nothing on its own.
                $after = Get-PowerSettingIndex -SubGroup $AspmSubGroup -Setting $AspmSetting
                $applied = ($null -ne $after -and [int]$after.AC -eq 1)

                if ($applied) {
                    Add-Finding -Id 'storage.action.aspm_relaxed' `
                                -Title 'PCIe link power management set to Moderate' -Severity 'info' `
                                -Summary ("Changed from '{0}' to 'Moderate power savings' on both AC and battery." -f $AspmNames[$beforeAc]) `
                                -Evidence @{ previousAC = $AspmNames[$beforeAc]; previousDC = $AspmNames[$beforeDc]; now = 'Moderate power savings' } `
                                -Remediation 'Now leave the machine to sleep normally for a few days and re-run this module. If the Ntfs delayed-write failures and dump-initialisation errors stop, the drive was failing to resume and this was the cause. If they continue, set the same value to Off for a definitive test, and check the drive vendor for a firmware update.'
                } else {
                    Add-Finding -Id 'storage.action.aspm_failed' `
                                -Title 'Link power management change did not take effect' -Severity 'warning' `
                                -Summary 'powercfg accepted the command but the setting read back unchanged.' `
                                -Evidence @{ requested = 'Moderate power savings'; readBack = $(if ($after) { $AspmNames[[int]$after.AC] } else { 'unreadable' }) } `
                                -Remediation 'A management policy or an OEM power tool is overriding the scheme. Check for Group Policy under Power Management, and for a vendor utility such as a Dell/Lenovo/HP power manager that owns the active plan.'
                }
            }
        }
    }

    # =====================================================================
    # Physical disks and their reliability counters
    # =====================================================================
    Write-Progress-Line -Percent 10 -Message 'Enumerating physical disks'

    $physicalDisks = @()
    try { $physicalDisks = @(Get-PhysicalDisk -ErrorAction Stop) }
    catch { Set-Degraded ("Get-PhysicalDisk failed: {0}" -f $_.Exception.Message) }

    if ($physicalDisks.Count -eq 0) {
        Add-Finding -Id 'storage.enumeration.failed' `
                    -Title 'No physical disks could be enumerated' -Severity 'warning' `
                    -Summary 'The Storage subsystem returned no disks, so nothing below could be checked.' `
                    -Remediation 'This usually means the Storage Spaces service is stopped or the WMI repository is damaged. Run the WMI repository module first.' `
                    -Tags @('storage')
    }

    Write-Progress-Line -Percent 25 -Message 'Reading drive reliability counters'

    $diskInventory = @()

    foreach ($disk in $physicalDisks) {
        $model  = "$(Get-Prop $disk 'FriendlyName')"
        $media  = "$(Get-Prop $disk 'MediaType')"
        $bus    = "$(Get-Prop $disk 'BusType')"
        $health = "$(Get-Prop $disk 'HealthStatus')"
        $sizeGB = ConvertTo-GB (Get-Prop $disk 'Size')
        $label  = $model
        if (-not $label) { $label = "Disk $(Get-Prop $disk 'DeviceId')" }

        $counter = $null
        try { $counter = $disk | Get-StorageReliabilityCounter -ErrorAction Stop }
        catch { }

        $wear     = $null
        $temp     = $null
        $tempMax  = $null
        $hours    = $null
        $readUnc  = $null
        $writeUnc = $null
        $readCorr = $null

        if ($counter) {
            $wear     = Get-Prop $counter 'Wear'
            $temp     = Get-Prop $counter 'Temperature'
            $tempMax  = Get-Prop $counter 'TemperatureMax'
            $hours    = Get-Prop $counter 'PowerOnHours'
            $readUnc  = Get-Prop $counter 'ReadErrorsUncorrected'
            $writeUnc = Get-Prop $counter 'WriteErrorsUncorrected'
            $readCorr = Get-Prop $counter 'ReadErrorsCorrected'
        } else {
            # Worth saying plainly. A USB enclosure or a RAID controller that
            # hides the drive means every check below is blind, and silence
            # would read as "nothing wrong".
            Set-Degraded ("{0} exposes no reliability counters ({1} bus)." -f $label, $bus)
        }

        $diskInventory += [ordered]@{
            model           = $model
            serialNumber    = "$(Get-Prop $disk 'SerialNumber')"
            firmware        = "$(Get-Prop $disk 'FirmwareVersion')"
            mediaType       = $media
            busType         = $bus
            sizeGB          = $sizeGB
            healthStatus    = $health
            wearPercentUsed = $wear
            temperatureC    = $temp
            temperatureMaxC = $tempMax
            powerOnHours    = $hours
            readErrorsUncorrected  = $readUnc
            writeErrorsUncorrected = $writeUnc
            readErrorsCorrected    = $readCorr
        }

        # ---- Health status ------------------------------------------------
        if ($health -and $health -ne 'Healthy') {
            Add-Finding -Id 'storage.disk.unhealthy' `
                        -Title 'Drive reports a non-healthy state' -Severity 'critical' `
                        -Summary ("{0} reports health status '{1}'." -f $label, $health) `
                        -Evidence @{ drive = $label; healthStatus = $health; sizeGB = $sizeGB; busType = $bus } `
                        -Remediation 'Back up now, before any further diagnosis. Windows only moves off Healthy when a drive is in serious trouble, so treat this as urgent rather than as something to monitor.' `
                        -Tags @('storage', 'urgent')
        }

        # ---- Endurance ------------------------------------------------------
        # Wear is percentage CONSUMED, so it counts up. A drive at 100 has used
        # its rated endurance; it does not stop working at that point, but it
        # has left the window the manufacturer will stand behind.
        if ($null -ne $wear) {
            $wearValue = [int]$wear
            if ($wearValue -ge 90) {
                Add-Finding -Id 'storage.disk.wear_critical' `
                            -Title 'Solid-state drive is at the end of its rated endurance' -Severity 'critical' `
                            -Summary ("{0} reports {1}% of its write endurance consumed." -f $label, $wearValue) `
                            -Evidence @{ drive = $label; wearPercentUsed = $wearValue; powerOnHours = $hours; sizeGB = $sizeGB } `
                            -Remediation 'Plan replacement. A drive past its rated endurance can switch to read-only without warning, which looks exactly like a dead machine to the user.' `
                            -Tags @('storage', 'urgent')
            } elseif ($wearValue -ge 60) {
                Add-Finding -Id 'storage.disk.wear_high' `
                            -Title 'Solid-state drive endurance is well used' -Severity 'warning' `
                            -Summary ("{0} reports {1}% of its write endurance consumed." -f $label, $wearValue) `
                            -Evidence @{ drive = $label; wearPercentUsed = $wearValue; powerOnHours = $hours } `
                            -Remediation 'Not urgent, but worth putting in the replacement plan and worth checking what is writing so much - a misconfigured log or a pagefile on a small drive gets through endurance surprisingly fast.' `
                            -Tags @('storage')
            }
        }

        # ---- Temperature ------------------------------------------------------
        if ($null -ne $temp -and [int]$temp -gt 0) {
            $tempValue = [int]$temp
            if ($tempValue -ge 70) {
                Add-Finding -Id 'storage.disk.temperature_critical' `
                            -Title 'Drive is running hot' -Severity 'critical' `
                            -Summary ("{0} is at {1} degrees C." -f $label, $tempValue) `
                            -Evidence @{ drive = $label; temperatureC = $tempValue; temperatureMaxC = $tempMax } `
                            -Remediation 'NVMe drives throttle hard above 70C and corrupt nothing but slow to a crawl; sustained heat also shortens endurance. Check airflow, and fit the heatsink if the M.2 slot has one unused.' `
                            -Tags @('storage', 'thermal')
            } elseif ($tempValue -ge 60) {
                Add-Finding -Id 'storage.disk.temperature_high' `
                            -Title 'Drive temperature is elevated' -Severity 'warning' `
                            -Summary ("{0} is at {1} degrees C." -f $label, $tempValue) `
                            -Evidence @{ drive = $label; temperatureC = $tempValue; temperatureMaxC = $tempMax } `
                            -Remediation 'Fine under load, worth watching at idle. Confirm the machine is not sitting on something soft that blocks its intake.' `
                            -Tags @('storage', 'thermal')
            }
        }

        # ---- Uncorrected errors ------------------------------------------------
        # Corrected errors are the drive doing its job. UNcorrected errors are
        # the drive admitting it handed back something wrong, or nothing at all.
        $uncorrected = 0
        if ($null -ne $readUnc)  { $uncorrected += [int64]$readUnc }
        if ($null -ne $writeUnc) { $uncorrected += [int64]$writeUnc }

        if ($uncorrected -gt 0) {
            Add-Finding -Id 'storage.disk.uncorrected_errors' `
                        -Title 'Drive reported errors it could not correct' -Severity 'critical' `
                        -Summary ("{0} has {1} uncorrected read/write error(s). Data was not returned correctly." -f $label, $uncorrected) `
                        -Evidence @{
                            drive                  = $label
                            readErrorsUncorrected  = $readUnc
                            writeErrorsUncorrected = $writeUnc
                            readErrorsCorrected    = $readCorr
                            powerOnHours           = $hours
                        } `
                        -Remediation 'Back up immediately and verify the backup reads. Uncorrected errors mean the drive returned bad data or failed the request outright - this is the point at which a drive is replaced, not monitored.' `
                        -Tags @('storage', 'urgent', 'dataloss')
        }
    }

    Set-Inventory -Key 'disks' -Value $diskInventory

    # =====================================================================
    # SMART attribute table (ATA/SATA)
    # =====================================================================
    Write-Progress-Line -Percent 42 -Message 'Reading SMART attributes'

    # Get-CimSafe marks the module degraded when a class is missing, which is
    # right for a class that should be there. These two are absent on every
    # NVMe-only machine by design, so using it here reported a perfectly
    # complete scan as "partial" and taught the technician to ignore that word.
    $predictStatus = @()
    $predictData   = @()
    try { $predictStatus = @(Get-CimInstance -Namespace 'root\wmi' -ClassName 'MSStorageDriver_FailurePredictStatus' -ErrorAction Stop) } catch { }
    try { $predictData   = @(Get-CimInstance -Namespace 'root\wmi' -ClassName 'MSStorageDriver_FailurePredictData'   -ErrorAction Stop) } catch { }
    foreach ($status in $predictStatus) {
        if (Get-Prop $status 'PredictFailure') {
            Add-Finding -Id 'storage.smart.failure_predicted' `
                        -Title 'The drive predicts its own imminent failure' -Severity 'critical' `
                        -Summary ("SMART on {0} has set the failure prediction flag." -f (Get-Prop $status 'InstanceName')) `
                        -Evidence @{ device = "$(Get-Prop $status 'InstanceName')"; reason = "$(Get-Prop $status 'Reason')" } `
                        -Remediation 'This is the drive itself saying it is failing. Back up now and replace it. A machine in this state should not be left in service overnight.' `
                        -Tags @('storage', 'urgent', 'dataloss')
        }
    }

    $smartReported = 0

    foreach ($data in $predictData) {
        $instance = "$(Get-Prop $data 'InstanceName')"
        # @(...) because a single decoded attribute would otherwise arrive as a
        # bare object - PowerShell unrolls a one-element return - and .Count on
        # that is exactly the error this module died on.
        $rows = @(Get-SmartAttributeTable -Data $data)
        if ($rows.Count -eq 0) { continue }
        $smartReported++

        foreach ($row in $rows) {
            if (-not $SmartAttributes.ContainsKey($row.Id)) { continue }
            $meta = $SmartAttributes[$row.Id]

            # Endurance attributes count DOWN, so the interesting condition is
            # a low current value rather than a high raw one. Treating them the
            # same way as a defect counter would report a healthy new SSD as
            # having "100 errors".
            if ($row.Id -eq 0xE7 -or $row.Id -eq 0xE9) {
                if ($row.Current -le 10) {
                    Add-Finding -Id 'storage.smart.endurance_exhausted' `
                                -Title 'SSD endurance indicator is nearly exhausted' -Severity 'critical' `
                                -Summary ("{0} reports {1}% life remaining on {2}." -f $instance, $row.Current, $meta.Name) `
                                -Evidence @{ device = $instance; attribute = $meta.Name; remaining = $row.Current } `
                                -Remediation $meta.Note `
                                -Tags @('storage', 'urgent')
                }
                continue
            }

            if ($row.Raw -le 0) { continue }

            $severity = 'warning'
            if ($meta.Critical) { $severity = 'critical' }
            # A cable fault is worth flagging but is not a dying drive, and
            # saying "critical" here sends people to buy disks they do not need.
            if ($row.Id -eq 0xC7) { $severity = 'warning' }

            Add-Finding -Id ('storage.smart.attr_{0:x2}' -f $row.Id) `
                        -Title ("SMART: {0} is non-zero" -f $meta.Name) `
                        -Severity $severity `
                        -Summary ("{0} reports {1} = {2}." -f $instance, $meta.Name, $row.Raw) `
                        -Evidence @{
                            device       = $instance
                            attributeId  = ('0x{0:X2}' -f $row.Id)
                            attribute    = $meta.Name
                            rawValue     = [string]$row.Raw
                            currentValue = $row.Current
                            worstValue   = $row.Worst
                        } `
                        -Remediation $meta.Note `
                        -DocUrl 'https://learn.microsoft.com/windows/win32/wmisdk/msstoragedriver-failurepredictdata' `
                        -Tags @('storage', 'smart')
        }
    }

    if ($smartReported -eq 0 -and $physicalDisks.Count -gt 0) {
        Add-Finding -Id 'storage.smart.unavailable' `
                    -Title 'No SMART attribute data was available' -Severity 'info' `
                    -Summary 'No drive exposed a readable SMART attribute table, so sector-level defect counters could not be checked.' `
                    -Evidence @{ disksSeen = $physicalDisks.Count } `
                    -Remediation 'Normal for NVMe, which reports health through the reliability counters above instead. Also expected behind USB enclosures and RAID controllers, which do not pass SMART commands through. Use the drive vendor tool if sector-level detail is needed.' `
                    -Tags @('storage', 'coverage')
    }

    # =====================================================================
    # Volumes and filesystem integrity
    # =====================================================================
    Write-Progress-Line -Percent 58 -Message 'Checking volumes and filesystem state'

    $volumeInventory = @()
    $volumes = @()
    try { $volumes = @(Get-Volume -ErrorAction Stop | Where-Object { $_.DriveLetter }) }
    catch { Set-Degraded 'Get-Volume unavailable.' }

    foreach ($volume in $volumes) {
        $letter = "$(Get-Prop $volume 'DriveLetter')"
        $fs     = "$(Get-Prop $volume 'FileSystem')"
        $vHealth = "$(Get-Prop $volume 'HealthStatus')"
        $sizeGB  = ConvertTo-GB (Get-Prop $volume 'Size')
        $freeGB  = ConvertTo-GB (Get-Prop $volume 'SizeRemaining')

        # The dirty bit is Windows recording "this volume needs chkdsk" and
        # then never surfacing it anywhere a person would look.
        $dirty = $false
        $dirtyResult = Invoke-Native -FilePath 'fsutil.exe' -Arguments @('dirty', 'query', ("{0}:" -f $letter))
        if ($dirtyResult.Output -match 'is Dirty') { $dirty = $true }

        $volumeInventory += [ordered]@{
            driveLetter  = $letter
            label        = "$(Get-Prop $volume 'FileSystemLabel')"
            fileSystem   = $fs
            healthStatus = $vHealth
            sizeGB       = $sizeGB
            freeGB       = $freeGB
            dirtyBit     = $dirty
        }

        if ($vHealth -and $vHealth -ne 'Healthy') {
            Add-Finding -Id 'storage.volume.unhealthy' `
                        -Title 'Volume reports a non-healthy state' -Severity 'critical' `
                        -Summary ("Volume {0}: reports health status '{1}'." -f $letter, $vHealth) `
                        -Evidence @{ volume = $letter; healthStatus = $vHealth; fileSystem = $fs } `
                        -Remediation 'Run chkdsk on this volume from an elevated prompt, and back up first - chkdsk repairs the filesystem, which can mean discarding whatever it cannot reconcile.' `
                        -Tags @('storage', 'filesystem')
        }

        if ($dirty) {
            Add-Finding -Id 'storage.volume.dirty_bit' `
                        -Title 'Volume is marked dirty and needs chkdsk' -Severity 'warning' `
                        -Summary ("Volume {0}: has its dirty bit set, so Windows has recorded that the filesystem needs checking." -f $letter) `
                        -Evidence @{ volume = $letter; fileSystem = $fs } `
                        -Remediation 'Schedule a check with "chkdsk C: /f" and restart. The dirty bit is set after an unclean shutdown or a write error, and Windows will keep running on the volume without ever mentioning it.' `
                        -Tags @('storage', 'filesystem')
        }
    }

    Set-Inventory -Key 'volumes' -Value $volumeInventory

    # ---- TRIM ---------------------------------------------------------------
    $hasSSD = $false
    foreach ($entry in $diskInventory) {
        if ($entry.mediaType -match 'SSD' -or $entry.busType -match 'NVMe') { $hasSSD = $true }
    }

    if ($hasSSD) {
        $trim = Invoke-Native -FilePath 'fsutil.exe' -Arguments @('behavior', 'query', 'DisableDeleteNotify')
        # The output names each filesystem separately on current builds; a 1
        # against NTFS is the one that matters.
        if ($trim.Output -match '(?im)NTFS\s+DisableDeleteNotify\s*=\s*1' -or
            $trim.Output -match '(?im)^DisableDeleteNotify\s*=\s*1') {
            Add-Finding -Id 'storage.trim.disabled' `
                        -Title 'TRIM is disabled on a solid-state drive' -Severity 'warning' `
                        -Summary 'Windows is not sending delete notifications, so the SSD cannot reclaim freed blocks ahead of time.' `
                        -Evidence @{ fsutilOutput = ($trim.Output -replace '\s+', ' ') } `
                        -Remediation 'Re-enable with "fsutil behavior set DisableDeleteNotify 0". Without TRIM an SSD slows progressively as it fills and wears faster, because every write turns into a read-erase-write cycle.' `
                        -Tags @('storage', 'performance')
        }
    }

    # ---- Page file ----------------------------------------------------------
    # Established before the event scan, not after, so the dump-failure finding
    # below can say whether the page file is actually the cause instead of
    # reciting the textbook answer at a machine that has already ruled it out.
    $pageFiles = @(Get-CimSafe -ClassName 'Win32_PageFileUsage')
    $systemDrive = "$env:SystemDrive"
    $hasSystemPageFile = $false
    foreach ($pf in $pageFiles) {
        if ("$(Get-Prop $pf 'Name')" -like "$systemDrive*") { $hasSystemPageFile = $true }
    }

    $autoManaged = $false
    $computerSystem = @(Get-CimSafe -ClassName 'Win32_ComputerSystem')
    if ($computerSystem.Count -gt 0) {
        $autoManaged = [bool](Get-Prop $computerSystem[0] 'AutomaticManagedPagefile' $false)
    }

    Set-Inventory -Key 'pageFile' -Value ([ordered]@{
        onSystemDrive = $hasSystemPageFile
        autoManaged   = $autoManaged
        count         = $pageFiles.Count
    })

    # =====================================================================
    # Storage errors in the event log
    # =====================================================================
    Write-Progress-Line -Percent 72 -Message 'Scanning storage error events'

    $storageEvents = @()
    try {
        $storageEvents = @(Get-WinEvent -FilterHashtable @{
            LogName   = 'System'
            Level     = 1, 2, 3
            StartTime = $since
        } -ErrorAction Stop | Where-Object { $StorageEventSources -contains $_.ProviderName })
    } catch { }

    if ($storageEvents.Count -gt 0) {
        $grouped = @($storageEvents | Group-Object ProviderName, Id | Sort-Object Count -Descending)

        $breakdown = @()
        foreach ($group in $grouped) {
            $newest = ($group.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1)
            $breakdown += ("{0} (x{1}, last {2:yyyy-MM-dd HH:mm})" -f $group.Name, $group.Count, $newest.TimeCreated)
        }

        $severity = 'warning'
        if ($storageEvents.Count -ge 20) { $severity = 'critical' }

        Add-Finding -Id 'storage.events.errors_logged' `
                    -Title 'Storage errors are being logged' -Severity $severity `
                    -Summary ("{0} storage-related error event(s) in the last {1} days across {2} source/id combination(s)." -f $storageEvents.Count, $Days, $grouped.Count) `
                    -Evidence @{ total = $storageEvents.Count; windowDays = $Days; breakdown = $breakdown } `
                    -Remediation 'Read the breakdown by source: disk 7 is a bad block, disk 11 is a controller error, disk 51 is a failed paging read, Ntfs 55 is filesystem corruption. Controller and paging errors point at the cable, the port or the driver as often as at the drive.' `
                    -Tags @('storage', 'events')

        # volmgr 161 explains an entire class of confusing behaviour, so it is
        # called out rather than left inside a count.
        $dumpFailures = @($storageEvents | Where-Object { $_.ProviderName -eq 'volmgr' -and $_.Id -eq 161 })
        if ($dumpFailures.Count -gt 0) {
            Add-Finding -Id 'storage.events.dump_init_failed' `
                        -Title 'Crash dumps cannot be written' -Severity 'warning' `
                        -Summary ("volmgr logged {0} failure(s) to initialise the crash dump. Bugchecks on this machine leave no dump behind." -f $dumpFailures.Count) `
                        -Evidence @{
                            count             = $dumpFailures.Count
                            mostRecent        = $dumpFailures[0].TimeCreated
                            pageFileOnSystem  = $hasSystemPageFile
                            pageFileAutoSized = $autoManaged
                        } `
                        -Remediation $(if (-not $hasSystemPageFile) {
                            'There is no page file on the system drive, which is where the dump is staged. Restore a system-managed page file on the system drive and the dumps will start being written.'
                        } else {
                            'The usual cause - a missing or undersized page file - does not apply here: the system drive has a page file and Windows is sizing it. That leaves the dump device itself failing to respond when the crash handler needs it, which is what happens when the boot NVMe drops off the PCIe link. Treat this as the same fault as the link power management finding rather than as a separate dump problem.'
                        }) `
                        -Tags @('storage', 'diagnosability')
        }

        # Event 51 is a paging read that failed. It is the storage-side twin of
        # the STATUS_IN_PAGE_ERROR bugchecks the Crash module reports.
        $pagingErrors = @($storageEvents | Where-Object { $_.Id -eq 51 })
        if ($pagingErrors.Count -gt 0) {
            Add-Finding -Id 'storage.events.paging_errors' `
                        -Title 'Paging operations are failing' -Severity 'critical' `
                        -Summary ("{0} paging error(s) in the last {1} days. Windows could not read or write memory pages to disk." -f $pagingErrors.Count, $Days) `
                        -Evidence @{ count = $pagingErrors.Count; mostRecent = $pagingErrors[0].TimeCreated; windowDays = $Days } `
                        -Remediation 'This is the same underlying fault that produces STATUS_IN_PAGE_ERROR bugchecks and UNEXPECTED_STORE_EXCEPTION crashes. Check the drive health above, the cable, and the storage driver version before assuming the crashes are a software problem.' `
                        -Tags @('storage', 'urgent', 'stability')
        }
    } else {
        Add-Finding -Id 'storage.events.clean' `
                    -Title 'No storage errors logged' -Severity 'ok' `
                    -Summary ("No disk, filesystem or controller errors in the last {0} days." -f $Days)
    }

    # =====================================================================
    # Power settings that make healthy drives disappear
    # =====================================================================
    Write-Progress-Line -Percent 88 -Message 'Checking storage power management'

    # PCI Express Active State Power Management. On maximum savings, a drive
    # that is slow to come out of a low-power state gets treated as absent,
    # which surfaces as an I/O error or a bugcheck rather than as anything
    # recognisably power related.
    $aspm = Get-PowerSettingIndex -SubGroup $AspmSubGroup -Setting $AspmSetting
    if ($aspm) {
        $names = $AspmNames
        $acName = $names[[int]$aspm.AC]
        if (-not $acName) { $acName = "Unknown ($($aspm.AC))" }

        Set-Inventory -Key 'powerManagement' -Value ([ordered]@{
            pcieAspmAC = $acName
            pcieAspmDC = $(if ($null -ne $aspm.DC) { $names[[int]$aspm.DC] } else { '' })
        })

        if ([int]$aspm.AC -eq 2) {
            Add-Finding -Id 'storage.power.aspm_maximum' `
                        -Title 'PCIe link power management is set to maximum savings' -Severity 'warning' `
                        -Summary 'The PCI Express link is allowed to enter its deepest low-power state, which some NVMe drives do not resume from reliably.' `
                        -Evidence @{ onAC = $acName; onBattery = $(if ($null -ne $aspm.DC) { $names[[int]$aspm.DC] } else { 'n/a' }) } `
                        -Remediation 'If this machine crashes, loses writes, or drops its drive during sleep or idle, relax this as a test. It is the cheapest way to confirm or rule out a drive that will not wake, and it costs a little battery life rather than any stability.' `
                        -DocUrl 'https://learn.microsoft.com/windows-hardware/design/device-experiences/modern-standby' `
                        -ActionId 'storage.pcie_aspm_moderate' -Mutating `
                        -Tags @('storage', 'power', 'stability')
        }
    }

    # ---- Page file on the system drive --------------------------------------
    if (-not $hasSystemPageFile -and -not $autoManaged) {
        Add-Finding -Id 'storage.pagefile.not_on_system_drive' `
                    -Title 'No page file on the system drive' -Severity 'warning' `
                    -Summary 'The system drive has no page file and the page file is not system-managed.' `
                    -Evidence @{ systemDrive = $systemDrive; pageFileCount = $pageFiles.Count; autoManaged = $autoManaged } `
                    -Remediation 'A crash dump is written through the page file on the system drive, so without one a bugcheck leaves no dump to analyse. Moving the page file off C: to "save space" is the usual cause.' `
                    -Tags @('storage', 'diagnosability')
    }

    Write-Progress-Line -Percent 96 -Message 'Summarising'

    Set-Inventory -Key 'storageSummary' -Value ([ordered]@{
        physicalDisks   = $physicalDisks.Count
        volumes         = $volumeInventory.Count
        smartDevices    = $smartReported
        errorEvents     = $storageEvents.Count
        windowDays      = $Days
    })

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
