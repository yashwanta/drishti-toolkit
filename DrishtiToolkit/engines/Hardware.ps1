# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Hardware and firmware inventory with health findings.

.DESCRIPTION
    Ported from HardwareAnalyzer.ps1 in the v2.1 toolkit. The collection logic
    is deliberately unchanged in spirit - vendor-agnostic CIM/WMI classes and
    PnP identifiers rather than a hard-coded hardware database - but the output
    now follows the engine contract in docs/SCHEMA.md instead of writing its
    own report files.

    Read-only. This module never accepts -Apply.

.NOTES
    Findings are evidence, not a diagnosis. Windows-reported driver dates
    reflect packaging metadata, and WMI data is incomplete when firmware does
    not publish it. Both caveats are surfaced to the technician rather than
    hidden behind confident-looking output.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ResultPath,
    [ValidateRange(1, 90)][int]$Days = 14,
    [string]$ConfigPath
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'SilentlyContinue'

. (Join-Path $PSScriptRoot '_Common.ps1')

try {
    Initialize-Module -Name 'Hardware' -Version '1.0.0' -ConfigPath $ConfigPath
    $since = (Get-Date).AddDays(-$Days)

    # ---------------------------------------------------------------------
    # System, board and firmware
    # ---------------------------------------------------------------------
    Write-Progress-Line -Percent 5 -Message 'Collecting system identity'

    $system   = @(Get-CimSafe 'Win32_ComputerSystem')        | Select-Object -First 1
    $product  = @(Get-CimSafe 'Win32_ComputerSystemProduct') | Select-Object -First 1
    $os       = @(Get-CimSafe 'Win32_OperatingSystem')       | Select-Object -First 1
    $board    = @(Get-CimSafe 'Win32_BaseBoard')             | Select-Object -First 1
    $bios     = @(Get-CimSafe 'Win32_BIOS')                  | Select-Object -First 1

    $biosDate = ConvertFrom-CimDate (Get-Prop $bios 'ReleaseDate')

    # The core reads inventory.system to enrich the report header. Key names
    # here are part of the contract with internal/cli/hostFromResults.
    Set-Inventory -Key 'system' -Value ([ordered]@{
        manufacturer  = Get-Prop $system  'Manufacturer'
        model         = Get-Prop $system  'Model'
        serialNumber  = Get-Prop $bios    'SerialNumber'
        uuid          = Get-Prop $product 'UUID'
        domain        = Get-Prop $system  'Domain'
        partOfDomain  = Get-Prop $system  'PartOfDomain'
        totalMemoryGB = ConvertTo-GB (Get-Prop $system 'TotalPhysicalMemory')
        osCaption     = Get-Prop $os      'Caption'
        osBuild       = Get-Prop $os      'BuildNumber'
        osVersion     = Get-Prop $os      'Version'
        lastBoot      = $(if (Get-Prop $os 'LastBootUpTime') { (Get-Prop $os 'LastBootUpTime').ToString('o') } else { $null })
        boardProduct  = Get-Prop $board   'Product'
        boardVendor   = Get-Prop $board   'Manufacturer'
        boardVersion  = Get-Prop $board   'Version'
        biosVendor    = Get-Prop $bios    'Manufacturer'
        biosVersion   = Get-Prop $bios    'SMBIOSBIOSVersion'
        biosDate      = $(if ($biosDate) { $biosDate.ToString('o') } else { $null })
    })

    if (-not (Test-Elevated)) {
        Add-Finding -Id 'hardware.privilege.not_elevated' `
                    -Title 'Running without administrative rights' `
                    -Severity 'warning' `
                    -Summary 'Some hardware and driver data is unavailable to a standard user, so this inventory is incomplete.' `
                    -Remediation 'Re-run the toolkit elevated for a complete picture.' `
                    -Tags @('privilege')
    }

    # BIOS age is a genuine signal - firmware more than a few years stale on a
    # machine with stability problems is worth checking against the OEM. It is
    # not on its own a fault, hence info/warning rather than critical.
    if ($biosDate) {
        $ageYears = [math]::Round(((Get-Date) - $biosDate).TotalDays / 365.25, 1)
        if ($ageYears -ge 3) {
            Add-Finding -Id 'hardware.firmware.stale_bios' `
                        -Title 'BIOS/UEFI firmware is several years old' `
                        -Severity 'info' `
                        -Summary ("Installed firmware dates from {0} ({1} years ago)." -f $biosDate.ToString('yyyy-MM-dd'), $ageYears) `
                        -Evidence @{ vendor = Get-Prop $bios 'Manufacturer'; version = Get-Prop $bios 'SMBIOSBIOSVersion'; releaseDate = $biosDate; ageYears = $ageYears } `
                        -Remediation 'Check the OEM support page for a newer release. Match the exact model or board revision, back up the BitLocker recovery key, and use AC power before flashing.' `
                        -Tags @('firmware')
        } else {
            Add-Finding -Id 'hardware.firmware.bios_current' `
                        -Title 'BIOS/UEFI firmware date is recent' `
                        -Severity 'ok' `
                        -Summary ("Firmware dates from {0}." -f $biosDate.ToString('yyyy-MM-dd')) `
                        -Evidence @{ version = Get-Prop $bios 'SMBIOSBIOSVersion'; releaseDate = $biosDate }
        }
    }

    # ---------------------------------------------------------------------
    # Processors
    # ---------------------------------------------------------------------
    Write-Progress-Line -Percent 18 -Message 'Enumerating processors'

    $processors = @(Get-CimSafe 'Win32_Processor')
    $cpuInventory = @()
    foreach ($cpu in $processors) {
        $cpuInventory += [ordered]@{
            name          = Get-Prop $cpu 'Name'
            manufacturer  = Get-Prop $cpu 'Manufacturer'
            socket        = Get-Prop $cpu 'SocketDesignation'
            cores         = Get-Prop $cpu 'NumberOfCores'
            threads       = Get-Prop $cpu 'NumberOfLogicalProcessors'
            maxClockMHz   = Get-Prop $cpu 'MaxClockSpeed'
            currentClock  = Get-Prop $cpu 'CurrentClockSpeed'
            l3CacheKB     = Get-Prop $cpu 'L3CacheSize'
            virtualisation = Get-Prop $cpu 'VirtualizationFirmwareEnabled'
        }
    }
    Set-Inventory -Key 'processors' -Value $cpuInventory

    if ($cpuInventory.Count -eq 0) {
        Set-Degraded 'No processor data returned by WMI.'
    } else {
        Add-Finding -Id 'hardware.cpu.detected' `
                    -Title 'Processors detected' `
                    -Severity 'ok' `
                    -Summary ("{0} processor package(s) present." -f $cpuInventory.Count) `
                    -Evidence @{ model = $cpuInventory[0].name; cores = $cpuInventory[0].cores; threads = $cpuInventory[0].threads }
    }

    # ---------------------------------------------------------------------
    # Graphics
    # ---------------------------------------------------------------------
    Write-Progress-Line -Percent 30 -Message 'Enumerating graphics adapters'

    $videoControllers = @(Get-CimSafe 'Win32_VideoController')
    $gpuInventory = @()
    foreach ($gpu in $videoControllers) {
        $name  = Get-Prop $gpu 'Name'
        $pnpId = Get-Prop $gpu 'PNPDeviceID'
        $text  = ("{0} {1}" -f $name, $pnpId).ToUpperInvariant()

        $vendor = 'Other/Unknown'
        if     ($text -match 'NVIDIA|VEN_10DE')          { $vendor = 'NVIDIA' }
        elseif ($text -match 'AMD|RADEON|ATI|VEN_1002')  { $vendor = 'AMD' }
        elseif ($text -match 'INTEL|VEN_8086')           { $vendor = 'Intel' }
        elseif ($text -match 'MICROSOFT BASIC DISPLAY')  { $vendor = 'Microsoft Basic Display' }

        $driverDate = ConvertFrom-CimDate (Get-Prop $gpu 'DriverDate')
        $gpuInventory += [ordered]@{
            name          = $name
            vendor        = $vendor
            driverVersion = Get-Prop $gpu 'DriverVersion'
            driverDate    = $(if ($driverDate) { $driverDate.ToString('o') } else { $null })
            infName       = Get-Prop $gpu 'InfFilename'
            pnpDeviceId   = $pnpId
            status        = Get-Prop $gpu 'Status'
        }

        # The Microsoft Basic Display Adapter means the real GPU driver is not
        # loaded. On a machine brought in for display or performance problems
        # this is very often the whole answer.
        if ($vendor -eq 'Microsoft Basic Display') {
            Add-Finding -Id 'hardware.gpu.basic_display_driver' `
                        -Title 'Generic display driver in use' `
                        -Severity 'warning' `
                        -Summary 'Windows is using the Microsoft Basic Display Adapter, so the vendor graphics driver is not loaded.' `
                        -Evidence @{ adapter = $name; pnpDeviceId = $pnpId } `
                        -Remediation 'Install the OEM or GPU vendor display driver. Expect poor performance, wrong resolutions and no hardware acceleration until then.' `
                        -DocUrl 'https://learn.microsoft.com/windows-hardware/drivers/display/' `
                        -Tags @('graphics', 'driver')
        }
    }
    Set-Inventory -Key 'graphics' -Value $gpuInventory

    # ---------------------------------------------------------------------
    # Memory
    # ---------------------------------------------------------------------
    Write-Progress-Line -Percent 42 -Message 'Enumerating memory modules'

    $memoryModules = @(Get-CimSafe 'Win32_PhysicalMemory')
    $memoryInventory = @()
    $speeds = @()
    foreach ($module in $memoryModules) {
        $speed = Get-Prop $module 'Speed'
        if ($speed) { $speeds += [int]$speed }
        $memoryInventory += [ordered]@{
            manufacturer = Get-Prop $module 'Manufacturer'
            partNumber   = ("{0}" -f (Get-Prop $module 'PartNumber')).Trim()
            capacityGB   = ConvertTo-GB (Get-Prop $module 'Capacity')
            speedMHz     = $speed
            slot         = Get-Prop $module 'DeviceLocator'
            bank         = Get-Prop $module 'BankLabel'
        }
    }
    Set-Inventory -Key 'memory' -Value $memoryInventory

    # Mismatched module speeds mean the whole bank clocks down to the slowest
    # stick. Common after a piecemeal upgrade and easy to miss.
    $distinctSpeeds = @($speeds | Sort-Object -Unique)
    if ($distinctSpeeds.Count -gt 1) {
        Add-Finding -Id 'hardware.memory.mixed_speeds' `
                    -Title 'Memory modules run at different rated speeds' `
                    -Severity 'info' `
                    -Summary ("Modules report {0} different speeds; the bank will run at the slowest." -f $distinctSpeeds.Count) `
                    -Evidence @{ speeds = ($distinctSpeeds -join ', ') + ' MHz'; moduleCount = $memoryInventory.Count } `
                    -Remediation 'Matched modules are preferable. This is a performance note, not a fault.' `
                    -Tags @('memory')
    }

    # ---------------------------------------------------------------------
    # Storage
    # ---------------------------------------------------------------------
    Write-Progress-Line -Percent 55 -Message 'Checking disks'

    $diskInventory = @()
    $physicalDisks = @()
    try { $physicalDisks = @(Get-PhysicalDisk -ErrorAction Stop) }
    catch { Set-Degraded 'Get-PhysicalDisk unavailable; falling back to Win32_DiskDrive only.' }

    foreach ($disk in $physicalDisks) {
        $health = Get-Prop $disk 'HealthStatus'
        $model  = Get-Prop $disk 'FriendlyName'
        $diskInventory += [ordered]@{
            model        = $model
            serialNumber = Get-Prop $disk 'SerialNumber'
            mediaType    = "$(Get-Prop $disk 'MediaType')"
            busType      = "$(Get-Prop $disk 'BusType')"
            sizeGB       = ConvertTo-GB (Get-Prop $disk 'Size')
            healthStatus = "$health"
            firmware     = Get-Prop $disk 'FirmwareVersion'
        }

        if ("$health" -and "$health" -ne 'Healthy') {
            Add-Finding -Id 'hardware.disk.unhealthy' `
                        -Title 'Disk reports a non-healthy state' `
                        -Severity 'critical' `
                        -Summary ("{0} reports health status '{1}'." -f $model, $health) `
                        -Evidence @{ model = $model; healthStatus = "$health"; sizeGB = ConvertTo-GB (Get-Prop $disk 'Size'); busType = "$(Get-Prop $disk 'BusType')" } `
                        -Remediation 'Back up immediately, then confirm with the drive vendor diagnostic before replacing. Windows health status is a summary, not a full SMART read.' `
                        -Tags @('storage', 'urgent')
        }
    }
    Set-Inventory -Key 'disks' -Value $diskInventory

    if ($diskInventory.Count -gt 0 -and -not ($script:Findings | Where-Object { $_.id -eq 'hardware.disk.unhealthy' })) {
        Add-Finding -Id 'hardware.disk.healthy' `
                    -Title 'All disks report healthy' `
                    -Severity 'ok' `
                    -Summary ("{0} physical disk(s) report a healthy status." -f $diskInventory.Count)
    }

    # Free space is the most common cause of "my computer got slow" and of
    # failed servicing operations, so it is checked here rather than left to a
    # separate module.
    Write-Progress-Line -Percent 65 -Message 'Checking free space'
    foreach ($volume in @(Get-CimSafe 'Win32_LogicalDisk' -Filter 'DriveType=3')) {
        $size = Get-Prop $volume 'Size'
        $free = Get-Prop $volume 'FreeSpace'
        if (-not $size -or [double]$size -le 0) { continue }

        $freePercent = [math]::Round((([double]$free / [double]$size) * 100), 1)
        $evidence = @{
            drive       = Get-Prop $volume 'DeviceID'
            freeGB      = ConvertTo-GB $free
            totalGB     = ConvertTo-GB $size
            freePercent = $freePercent
        }

        if ($freePercent -lt 5) {
            Add-Finding -Id 'hardware.volume.critical_free_space' `
                        -Title 'Volume is critically low on free space' `
                        -Severity 'critical' `
                        -Summary ("{0} has {1}% free." -f (Get-Prop $volume 'DeviceID'), $freePercent) `
                        -Evidence $evidence `
                        -Remediation 'Free space before attempting servicing operations. Windows Update, DISM and SFC all fail unpredictably below roughly 10% free.' `
                        -Tags @('storage', 'capacity')
        } elseif ($freePercent -lt 12) {
            Add-Finding -Id 'hardware.volume.low_free_space' `
                        -Title 'Volume is low on free space' `
                        -Severity 'warning' `
                        -Summary ("{0} has {1}% free." -f (Get-Prop $volume 'DeviceID'), $freePercent) `
                        -Evidence $evidence `
                        -Remediation 'Clear temporary files and old update caches before running repair operations.' `
                        -Tags @('storage', 'capacity')
        }
    }

    # ---------------------------------------------------------------------
    # Problem devices
    # ---------------------------------------------------------------------
    Write-Progress-Line -Percent 75 -Message 'Checking Device Manager for problem devices'

    $problemDevices = @(Get-CimSafe 'Win32_PnPEntity' | Where-Object {
        $code = Get-Prop $_ 'ConfigManagerErrorCode'
        $null -ne $code -and [int]$code -ne 0
    })

    $problemInventory = @()
    foreach ($device in $problemDevices) {
        $code = [int](Get-Prop $device 'ConfigManagerErrorCode')
        $problemInventory += [ordered]@{
            name        = Get-Prop $device 'Name'
            errorCode   = $code
            pnpDeviceId = Get-Prop $device 'PNPDeviceID'
            class       = Get-Prop $device 'PNPClass'
        }
    }
    Set-Inventory -Key 'problemDevices' -Value $problemInventory

    if ($problemInventory.Count -gt 0) {
        Add-Finding -Id 'hardware.device.problem_code' `
                    -Title 'Devices report a Device Manager problem code' `
                    -Severity 'warning' `
                    -Summary ("{0} device(s) are not working correctly." -f $problemInventory.Count) `
                    -Evidence @{
                        deviceCount = $problemInventory.Count
                        devices     = (($problemInventory | Select-Object -First 6 | ForEach-Object { "$($_.name) (code $($_.errorCode))" }) -join '; ')
                    } `
                    -Remediation 'Install the correct driver for each device. Code 28 means no driver installed; code 43 means the device reported a failure to Windows.' `
                    -DocUrl 'https://learn.microsoft.com/windows-hardware/drivers/install/device-manager-error-messages' `
                    -Tags @('driver')
    } else {
        Add-Finding -Id 'hardware.device.no_problems' `
                    -Title 'No Device Manager problem codes' `
                    -Severity 'ok' `
                    -Summary 'Every enumerated device reports a working state.'
    }

    # ---------------------------------------------------------------------
    # Platform security
    # ---------------------------------------------------------------------
    Write-Progress-Line -Percent 85 -Message 'Checking TPM and Secure Boot'

    $tpm = @(Get-CimSafe -ClassName 'Win32_Tpm' -Namespace 'root/cimv2/Security/MicrosoftTpm') | Select-Object -First 1
    if ($tpm) {
        $ready = Get-Prop $tpm 'IsEnabled_InitialValue'
        Set-Inventory -Key 'tpm' -Value ([ordered]@{
            present        = $true
            enabled        = $ready
            activated      = Get-Prop $tpm 'IsActivated_InitialValue'
            specVersion    = Get-Prop $tpm 'SpecVersion'
            manufacturerId = Get-Prop $tpm 'ManufacturerIdTxt'
        })
        if (-not $ready) {
            Add-Finding -Id 'hardware.tpm.disabled' `
                        -Title 'TPM is present but not enabled' `
                        -Severity 'warning' `
                        -Summary 'A TPM was detected but is not enabled in firmware.' `
                        -Remediation 'Enable the TPM in UEFI setup. BitLocker, Credential Guard and Windows 11 servicing all depend on it.' `
                        -Tags @('security', 'firmware')
        }
    } else {
        Set-Inventory -Key 'tpm' -Value ([ordered]@{ present = $false })
        Add-Finding -Id 'hardware.tpm.absent' `
                    -Title 'No TPM detected' `
                    -Severity 'info' `
                    -Summary 'No TPM was reported. It may be absent, disabled in firmware, or hidden from the OS.' `
                    -Tags @('security')
    }

    try {
        $secureBoot = Confirm-SecureBootUEFI -ErrorAction Stop
        Set-Inventory -Key 'secureBoot' -Value ([ordered]@{ supported = $true; enabled = [bool]$secureBoot })
        if (-not $secureBoot) {
            Add-Finding -Id 'hardware.secureboot.disabled' `
                        -Title 'Secure Boot is disabled' `
                        -Severity 'warning' `
                        -Summary 'The system supports Secure Boot but it is currently off.' `
                        -Remediation 'Enable Secure Boot in UEFI setup once you have confirmed no legacy boot dependency. Back up the BitLocker recovery key first - changing boot configuration can trigger recovery.' `
                        -Tags @('security', 'firmware')
        } else {
            Add-Finding -Id 'hardware.secureboot.enabled' `
                        -Title 'Secure Boot is enabled' -Severity 'ok' `
                        -Summary 'Secure Boot is active.'
        }
    } catch {
        # Throws on legacy BIOS systems. That is a fact about the platform, not
        # an error worth reporting as a failure.
        Set-Inventory -Key 'secureBoot' -Value ([ordered]@{ supported = $false; enabled = $false })
    }

    # ---------------------------------------------------------------------
    # Hardware error events
    # ---------------------------------------------------------------------
    Write-Progress-Line -Percent 92 -Message ("Scanning {0} days of hardware error events" -f $Days)

    $wheaEvents = @()
    try {
        $wheaEvents = @(Get-WinEvent -FilterHashtable @{
            LogName      = 'System'
            ProviderName = 'Microsoft-Windows-WHEA-Logger'
            StartTime    = $since
        } -ErrorAction Stop)
    } catch {
        # No matching events is the normal case and surfaces here as an
        # exception rather than an empty set.
    }

    if ($wheaEvents.Count -gt 0) {
        $latest = $wheaEvents | Sort-Object TimeCreated -Descending | Select-Object -First 1
        Add-Finding -Id 'hardware.whea.errors_logged' `
                    -Title 'Machine check / hardware error events logged' `
                    -Severity 'critical' `
                    -Summary ("{0} WHEA hardware error event(s) in the last {1} days." -f $wheaEvents.Count, $Days) `
                    -Evidence @{
                        eventCount = $wheaEvents.Count
                        windowDays = $Days
                        mostRecent = $latest.TimeCreated
                        eventId    = $latest.Id
                    } `
                    -Remediation 'WHEA events indicate the hardware itself reported a fault - commonly CPU, memory, PCIe or thermal. Correlate with a memory test and check for a firmware update before replacing components.' `
                    -DocUrl 'https://learn.microsoft.com/windows-hardware/drivers/whea/' `
                    -Tags @('stability', 'urgent')
    } else {
        Add-Finding -Id 'hardware.whea.clean' `
                    -Title 'No hardware error events' `
                    -Severity 'ok' `
                    -Summary ("No WHEA events in the last {0} days." -f $Days)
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
