[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ReportRoot,

    [ValidateRange(1, 90)]
    [int]$Days = 14
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'SilentlyContinue'

$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$computer = $env:COMPUTERNAME
$reportDir = Join-Path $ReportRoot ("{0}_{1}_UniversalHardware" -f $computer, $stamp)
New-Item -ItemType Directory -Path $reportDir -Force | Out-Null
$startTime = (Get-Date).AddDays(-$Days)

function Get-CimSafe {
    param([Parameter(Mandatory = $true)][string]$ClassName, [string]$Namespace = 'root/cimv2')
    try { @(Get-CimInstance -Namespace $Namespace -ClassName $ClassName -ErrorAction Stop) }
    catch { @() }
}

function Convert-CimDate {
    param($Value)
    if ($null -eq $Value) { return $null }
    try {
        if ($Value -is [datetime]) { return $Value }
        return [System.Management.ManagementDateTimeConverter]::ToDateTime([string]$Value)
    } catch { return $null }
}

function Convert-BytesToGB {
    param($Value)
    if ($null -eq $Value) { return $null }
    try { [math]::Round(([double]$Value / 1GB), 2) } catch { $null }
}

function Get-SafeProperty {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Get-GpuVendor {
    param([string]$Name, [string]$PnpDeviceId)
    $text = (($Name + ' ' + $PnpDeviceId).ToUpperInvariant())
    if ($text -match 'NVIDIA|VEN_10DE') { return 'NVIDIA' }
    if ($text -match 'AMD|RADEON|ATI|VEN_1002') { return 'AMD' }
    if ($text -match 'INTEL|VEN_8086') { return 'Intel' }
    if ($text -match 'MICROSOFT BASIC DISPLAY') { return 'Microsoft Basic Display' }
    return 'Other/Unknown'
}

function Get-SupportUrls {
    param([string]$SystemManufacturer, [string]$BoardManufacturer, [string[]]$GpuVendors, [string[]]$CpuVendors)

    $urls = New-Object 'System.Collections.Generic.List[object]'
    $maker = (($SystemManufacturer + ' ' + $BoardManufacturer).ToLowerInvariant())

    if ($maker -match 'dell|alienware') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='Dell/Alienware'; Url='https://www.dell.com/support/home/en-us?app=drivers' })
    } elseif ($maker -match 'hewlett|\bhp\b') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='HP'; Url='https://support.hp.com/us-en/drivers' })
    } elseif ($maker -match 'lenovo') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='Lenovo'; Url='https://pcsupport.lenovo.com/' })
    } elseif ($maker -match 'asus|asustek') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='ASUS'; Url='https://www.asus.com/support/download-center/' })
    } elseif ($maker -match 'acer|gateway') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='Acer/Gateway'; Url='https://www.acer.com/us-en/support/drivers-and-manuals' })
    } elseif ($maker -match 'micro-star|\bmsi\b') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='MSI'; Url='https://www.msi.com/support/download' })
    } elseif ($maker -match 'gigabyte|aorus') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='GIGABYTE/AORUS'; Url='https://www.gigabyte.com/Support' })
    } elseif ($maker -match 'asrock') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='ASRock'; Url='https://www.asrock.com/support/index.asp' })
    } elseif ($maker -match 'microsoft') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='Microsoft Surface'; Url='https://support.microsoft.com/surface' })
    } elseif ($maker -match 'samsung') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='Samsung'; Url='https://www.samsung.com/us/support/downloads/' })
    } elseif ($maker -match 'dynabook|toshiba') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='Dynabook/Toshiba'; Url='https://support.dynabook.com/' })
    } elseif ($maker -match 'fujitsu') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='Fujitsu'; Url='https://support.ts.fujitsu.com/' })
    } elseif ($maker -match 'intel') {
        [void]$urls.Add([pscustomobject]@{ Type='OEM'; Vendor='Intel'; Url='https://www.intel.com/content/www/us/en/download-center/home.html' })
    }

    foreach ($vendor in @($CpuVendors | Sort-Object -Unique)) {
        switch -Regex ($vendor) {
            'Intel|GenuineIntel' { [void]$urls.Add([pscustomobject]@{ Type='CPU/Chipset'; Vendor='Intel'; Url='https://www.intel.com/content/www/us/en/download-center/home.html' }) }
            'AMD|AuthenticAMD'   { [void]$urls.Add([pscustomobject]@{ Type='CPU/Chipset'; Vendor='AMD'; Url='https://www.amd.com/en/support/download/drivers.html' }) }
        }
    }
    foreach ($vendor in @($GpuVendors | Sort-Object -Unique)) {
        switch ($vendor) {
            'NVIDIA' { [void]$urls.Add([pscustomobject]@{ Type='GPU'; Vendor='NVIDIA'; Url='https://www.nvidia.com/Download/index.aspx/' }) }
            'AMD'    { [void]$urls.Add([pscustomobject]@{ Type='GPU'; Vendor='AMD'; Url='https://www.amd.com/en/support/download/drivers.html' }) }
            'Intel'  { [void]$urls.Add([pscustomobject]@{ Type='GPU'; Vendor='Intel'; Url='https://www.intel.com/content/www/us/en/download-center/home.html' }) }
        }
    }
    return @($urls | Sort-Object Type, Vendor -Unique)
}

function Get-HealthLabel {
    param([int]$CriticalCount, [int]$WarningCount)
    if ($CriticalCount -gt 0) { return 'CRITICAL ATTENTION' }
    if ($WarningCount -gt 0) { return 'REVIEW REQUIRED' }
    return 'NO MAJOR HARDWARE ERROR FOUND'
}

# Core inventory. These classes are vendor-agnostic and work across most Windows 10/11 systems.
$computerSystem = @(Get-CimSafe Win32_ComputerSystem) | Select-Object -First 1
$computerProduct = @(Get-CimSafe Win32_ComputerSystemProduct) | Select-Object -First 1
$operatingSystem = @(Get-CimSafe Win32_OperatingSystem) | Select-Object -First 1
$baseboards = @(Get-CimSafe Win32_BaseBoard)
$biosRows = @(Get-CimSafe Win32_BIOS)
$processors = @(Get-CimSafe Win32_Processor)
$videoControllers = @(Get-CimSafe Win32_VideoController)
$memoryModules = @(Get-CimSafe Win32_PhysicalMemory)
$diskDrives = @(Get-CimSafe Win32_DiskDrive)
$batteries = @(Get-CimSafe Win32_Battery)
$pnpDrivers = @(Get-CimSafe Win32_PnPSignedDriver)
$pnpEntities = @(Get-CimSafe Win32_PnPEntity)
$pageFiles = @(Get-CimSafe Win32_PageFileUsage)

$systemInfo = [pscustomobject]@{
    ComputerName = $computer
    Manufacturer = Get-SafeProperty $computerSystem 'Manufacturer'
    Model = Get-SafeProperty $computerSystem 'Model'
    SystemType = Get-SafeProperty $computerSystem 'SystemType'
    TotalMemoryGB = Convert-BytesToGB (Get-SafeProperty $computerSystem 'TotalPhysicalMemory')
    SerialNumber = Get-SafeProperty $computerProduct 'IdentifyingNumber'
    UUID = Get-SafeProperty $computerProduct 'UUID'
    WindowsCaption = Get-SafeProperty $operatingSystem 'Caption'
    WindowsVersion = Get-SafeProperty $operatingSystem 'Version'
    WindowsBuild = Get-SafeProperty $operatingSystem 'BuildNumber'
    LastBoot = Get-SafeProperty $operatingSystem 'LastBootUpTime'
}

$boardInfo = foreach ($board in $baseboards) {
    [pscustomobject]@{
        Manufacturer = $board.Manufacturer
        Product = $board.Product
        Version = $board.Version
        SerialNumber = $board.SerialNumber
    }
}

$biosInfo = foreach ($bios in $biosRows) {
    $releaseDate = Convert-CimDate $bios.ReleaseDate
    [pscustomobject]@{
        Manufacturer = $bios.Manufacturer
        Name = $bios.Name
        Version = $bios.SMBIOSBIOSVersion
        ReleaseDate = $releaseDate
        SerialNumber = $bios.SerialNumber
        SMBIOSMajorVersion = Get-SafeProperty $bios 'SMBIOSMajorVersion'
        SMBIOSMinorVersion = Get-SafeProperty $bios 'SMBIOSMinorVersion'
    }
}

$cpuInfo = foreach ($cpu in $processors) {
    [pscustomobject]@{
        Name = (($cpu.Name -replace '\s+', ' ').Trim())
        Manufacturer = $cpu.Manufacturer
        Socket = $cpu.SocketDesignation
        Cores = $cpu.NumberOfCores
        LogicalProcessors = $cpu.NumberOfLogicalProcessors
        MaxClockMHz = $cpu.MaxClockSpeed
        CurrentClockMHz = $cpu.CurrentClockSpeed
        Status = $cpu.Status
        ProcessorId = $cpu.ProcessorId
        VirtualizationFirmwareEnabled = Get-SafeProperty $cpu 'VirtualizationFirmwareEnabled'
        SecondLevelAddressTranslationExtensions = Get-SafeProperty $cpu 'SecondLevelAddressTranslationExtensions'
    }
}

$displayDrivers = @($pnpDrivers | Where-Object { $_.DeviceClass -eq 'DISPLAY' })
$gpuInfo = foreach ($gpu in $videoControllers) {
    $matchingDriver = $displayDrivers | Where-Object {
        ($_.DeviceID -and $gpu.PNPDeviceID -and $_.DeviceID -eq $gpu.PNPDeviceID) -or
        ($_.DeviceName -and $gpu.Name -and $_.DeviceName -eq $gpu.Name)
    } | Select-Object -First 1
    [pscustomobject]@{
        Vendor = Get-GpuVendor -Name $gpu.Name -PnpDeviceId $gpu.PNPDeviceID
        Name = $gpu.Name
        Status = $gpu.Status
        VideoProcessor = $gpu.VideoProcessor
        AdapterRAMGB = Convert-BytesToGB $gpu.AdapterRAM
        DriverVersion = $gpu.DriverVersion
        DriverDate = Convert-CimDate $gpu.DriverDate
        DriverProvider = Get-SafeProperty $matchingDriver 'DriverProviderName'
        InfName = Get-SafeProperty $matchingDriver 'InfName'
        PNPDeviceID = $gpu.PNPDeviceID
        Availability = $gpu.Availability
        CurrentResolution = if ($gpu.CurrentHorizontalResolution -and $gpu.CurrentVerticalResolution) { "{0}x{1}" -f $gpu.CurrentHorizontalResolution, $gpu.CurrentVerticalResolution } else { $null }
        RefreshRate = $gpu.CurrentRefreshRate
    }
}

$memoryInfo = foreach ($memory in $memoryModules) {
    [pscustomobject]@{
        BankLabel = $memory.BankLabel
        DeviceLocator = $memory.DeviceLocator
        Manufacturer = $memory.Manufacturer
        PartNumber = ([string]$memory.PartNumber).Trim()
        SerialNumber = ([string]$memory.SerialNumber).Trim()
        CapacityGB = Convert-BytesToGB $memory.Capacity
        SpeedMHz = $memory.Speed
        ConfiguredClockMHz = $memory.ConfiguredClockSpeed
        DataWidth = $memory.DataWidth
        FormFactor = $memory.FormFactor
    }
}

$diskInfo = foreach ($disk in $diskDrives) {
    [pscustomobject]@{
        Index = $disk.Index
        Model = $disk.Model
        Manufacturer = $disk.Manufacturer
        InterfaceType = $disk.InterfaceType
        MediaType = $disk.MediaType
        FirmwareRevision = $disk.FirmwareRevision
        SerialNumber = ([string]$disk.SerialNumber).Trim()
        SizeGB = Convert-BytesToGB $disk.Size
        Status = $disk.Status
        PNPDeviceID = $disk.PNPDeviceID
    }
}

$physicalDisks = @()
if (Get-Command Get-PhysicalDisk -ErrorAction SilentlyContinue) {
    $physicalDisks = @(Get-PhysicalDisk -ErrorAction SilentlyContinue | Select-Object FriendlyName, SerialNumber, MediaType, BusType, HealthStatus, OperationalStatus, FirmwareVersion, Size)
}

$volumeInfo = @()
if (Get-Command Get-Volume -ErrorAction SilentlyContinue) {
    $volumeInfo = @(Get-Volume -ErrorAction SilentlyContinue | Select-Object DriveLetter, FileSystemLabel, FileSystem, DriveType, HealthStatus, OperationalStatus, Size, SizeRemaining)
}

$deviceErrors = foreach ($device in @($pnpEntities | Where-Object { $_.ConfigManagerErrorCode -ne 0 -or $_.Status -ne 'OK' })) {
    [pscustomobject]@{
        Name = $device.Name
        PNPClass = $device.PNPClass
        Status = $device.Status
        ErrorCode = $device.ConfigManagerErrorCode
        DeviceID = $device.DeviceID
        Manufacturer = $device.Manufacturer
    }
}

$driverInfo = foreach ($driver in @($pnpDrivers | Where-Object { $_.DeviceClass -in 'DISPLAY','SYSTEM','NET','HDC','SCSIADAPTER','MEDIA','USB','BLUETOOTH' })) {
    [pscustomobject]@{
        DeviceClass = $driver.DeviceClass
        DeviceName = $driver.DeviceName
        Manufacturer = $driver.Manufacturer
        DriverProvider = $driver.DriverProviderName
        DriverVersion = $driver.DriverVersion
        DriverDate = Convert-CimDate $driver.DriverDate
        InfName = $driver.InfName
        IsSigned = $driver.IsSigned
        Signer = $driver.Signer
        DeviceID = $driver.DeviceID
    }
}

$secureBoot = 'Unknown/Unsupported'
try {
    if (Get-Command Confirm-SecureBootUEFI -ErrorAction SilentlyContinue) {
        $secureBoot = if (Confirm-SecureBootUEFI -ErrorAction Stop) { 'Enabled' } else { 'Disabled' }
    }
} catch { $secureBoot = 'Unsupported or Legacy BIOS mode' }

$tpmInfo = $null
try {
    if (Get-Command Get-Tpm -ErrorAction SilentlyContinue) {
        $tpm = Get-Tpm -ErrorAction Stop
        $tpmInfo = [pscustomobject]@{
            TpmPresent = $tpm.TpmPresent
            TpmReady = $tpm.TpmReady
            TpmEnabled = $tpm.TpmEnabled
            TpmActivated = $tpm.TpmActivated
            ManagedAuthLevel = $tpm.ManagedAuthLevel
            ManufacturerIdTxt = $tpm.ManufacturerIdTxt
            ManufacturerVersion = $tpm.ManufacturerVersion
        }
    }
} catch { $tpmInfo = $null }

$bitLocker = @()
if (Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue) {
    $bitLocker = @(Get-BitLockerVolume -ErrorAction SilentlyContinue | Select-Object MountPoint, VolumeType, ProtectionStatus, LockStatus, EncryptionMethod, EncryptionPercentage)
}

# Events: broad vendor coverage without hard-coding individual GPU models.
$systemEvents = @(Get-WinEvent -FilterHashtable @{ LogName='System'; StartTime=$startTime; Level=@(1,2,3) } -ErrorAction SilentlyContinue)
$eventRows = foreach ($event in $systemEvents) {
    $provider = [string]$event.ProviderName
    $id = [int]$event.Id
    $category = $null

    if ($provider -eq 'Microsoft-Windows-Kernel-Power' -and $id -eq 41) { $category = 'Unexpected restart' }
    elseif (($provider -eq 'Microsoft-Windows-WER-SystemErrorReporting' -or $provider -eq 'BugCheck') -and $id -eq 1001) { $category = 'BugCheck' }
    elseif ($provider -eq 'EventLog' -and $id -eq 6008) { $category = 'Unexpected shutdown' }
    elseif ($provider -eq 'volmgr' -and $id -in 161,162) { $category = 'Dump creation failure' }
    elseif ($provider -eq 'Microsoft-Windows-WHEA-Logger' -and $id -in 17,18,19,20,46,47) { $category = 'WHEA hardware' }
    elseif ($provider -eq 'Microsoft-Windows-Kernel-Processor-Power' -and $id -in 37,55) { $category = 'CPU/firmware power' }
    elseif ($provider -match 'nvlddmkm') { $category = 'NVIDIA GPU/driver' }
    elseif ($provider -match 'amdkmdag|amdwddmg|atikmdag|atikmpag') { $category = 'AMD GPU/driver' }
    elseif ($provider -match '^igfx|Intel.*Graphics') { $category = 'Intel GPU/driver' }
    elseif ($provider -eq 'Display' -and $id -eq 4101) { $category = 'Display driver recovery' }
    elseif ($provider -in 'disk','storahci','stornvme','Ntfs','iaStorA','iaStorAC','iaStorVD' -and $id -in 7,11,15,51,55,129,153,157) { $category = 'Storage' }
    elseif ($provider -match 'Kernel-Boot|TPM-WMI' -and $id -in 20,27,29,32,35,45,103,104,1795,1796,1801,1803) { $category = 'BIOS/UEFI/Secure Boot' }

    if ($category) {
        [pscustomobject]@{
            TimeCreated = $event.TimeCreated
            Category = $category
            Level = $event.LevelDisplayName
            Provider = $provider
            EventID = $id
            RecordID = $event.RecordId
            Message = ((([string]$event.Message) -replace "`r", ' ' -replace "`n", ' ') -replace '\s{2,}', ' ').Trim()
        }
    }
}
$eventRows = @($eventRows | Sort-Object TimeCreated -Descending)

$criticalFindings = New-Object 'System.Collections.Generic.List[string]'
$warningFindings = New-Object 'System.Collections.Generic.List[string]'
$infoFindings = New-Object 'System.Collections.Generic.List[string]'

$fatalWhea = @($eventRows | Where-Object { $_.Category -eq 'WHEA hardware' -and $_.EventID -in 18,46 })
$correctedWhea = @($eventRows | Where-Object { $_.Category -eq 'WHEA hardware' -and $_.EventID -in 17,19,20,47 })
$gpuEvents = @($eventRows | Where-Object { $_.Category -match 'GPU/driver|Display driver recovery' })
$crashEvents = @($eventRows | Where-Object { $_.Category -in 'BugCheck','Unexpected restart','Unexpected shutdown' })
$storageEvents = @($eventRows | Where-Object Category -eq 'Storage')
$dumpFailures = @($eventRows | Where-Object Category -eq 'Dump creation failure')
$processorPowerEvents = @($eventRows | Where-Object Category -eq 'CPU/firmware power')
$firmwareEvents = @($eventRows | Where-Object Category -eq 'BIOS/UEFI/Secure Boot')

if ($fatalWhea.Count -gt 0) { [void]$criticalFindings.Add("$($fatalWhea.Count) fatal WHEA hardware event(s) were recorded in the last $Days day(s).") }
if (@($deviceErrors | Where-Object { $_.PNPClass -in 'Display','Processor','System','SCSIAdapter','HDC' }).Count -gt 0) { [void]$criticalFindings.Add('One or more critical hardware classes have a Device Manager error code.') }
if (@($physicalDisks | Where-Object { $_.HealthStatus -and $_.HealthStatus -ne 'Healthy' }).Count -gt 0) { [void]$criticalFindings.Add('At least one physical disk reports a non-healthy state.') }

if ($gpuEvents.Count -gt 0) { [void]$warningFindings.Add("$($gpuEvents.Count) graphics driver or display recovery event(s) were recorded.") }
if ($correctedWhea.Count -gt 0) { [void]$warningFindings.Add("$($correctedWhea.Count) corrected or recoverable WHEA hardware event(s) were recorded.") }
if ($crashEvents.Count -gt 0) { [void]$warningFindings.Add("$($crashEvents.Count) crash or unclean-restart event(s) were recorded.") }
if ($storageEvents.Count -gt 0) { [void]$warningFindings.Add("$($storageEvents.Count) storage-related event(s) were recorded.") }
if ($dumpFailures.Count -gt 0) { [void]$warningFindings.Add("$($dumpFailures.Count) crash dump creation failure(s) were recorded.") }
if ($processorPowerEvents.Count -gt 0) { [void]$warningFindings.Add("$($processorPowerEvents.Count) CPU/firmware power-management event(s) were recorded.") }
if ($firmwareEvents.Count -gt 0) { [void]$warningFindings.Add("$($firmwareEvents.Count) BIOS/UEFI/Secure Boot event(s) require review.") }
if ($secureBoot -eq 'Disabled') { [void]$warningFindings.Add('Secure Boot is supported but disabled.') }
if ($tpmInfo -and (-not $tpmInfo.TpmPresent -or -not $tpmInfo.TpmReady)) { [void]$warningFindings.Add('TPM is absent or not ready.') }
if (@($deviceErrors).Count -gt 0) { [void]$warningFindings.Add("$(@($deviceErrors).Count) Plug and Play device(s) report a non-zero error or non-OK status.") }

if ($biosInfo.Count -gt 0 -and $biosInfo[0].ReleaseDate) {
    [void]$infoFindings.Add("Installed BIOS release date: $($biosInfo[0].ReleaseDate.ToString('yyyy-MM-dd')). Compare the version with the exact OEM or motherboard support page; age alone does not prove it is outdated.")
}
[void]$infoFindings.Add('The toolkit detects hardware through Windows CIM/WMI and Plug and Play identifiers, so it does not require a separate hard-coded list for every CPU, GPU, or BIOS model.')
[void]$infoFindings.Add('Temperature, voltage, fan RPM, and PSU health are not standardized in Windows and may require OEM diagnostics or a trusted hardware-monitoring utility.')

$gpuVendors = @($gpuInfo | ForEach-Object { $_.Vendor } | Where-Object { $_ -and $_ -notin 'Other/Unknown','Microsoft Basic Display' } | Sort-Object -Unique)
$boardManufacturer = if ($boardInfo.Count -gt 0) { [string]$boardInfo[0].Manufacturer } else { '' }
$cpuVendors = @($cpuInfo | ForEach-Object { $_.Manufacturer } | Where-Object { $_ } | Sort-Object -Unique)
$supportUrls = Get-SupportUrls -SystemManufacturer ([string]$systemInfo.Manufacturer) -BoardManufacturer $boardManufacturer -GpuVendors $gpuVendors -CpuVendors $cpuVendors

$healthLabel = Get-HealthLabel -CriticalCount $criticalFindings.Count -WarningCount $warningFindings.Count

$summary = New-Object 'System.Collections.Generic.List[string]'
[void]$summary.Add('ULTIMATE WINDOWS HARDWARE AND FIRMWARE SUMMARY')
[void]$summary.Add(('=' * 76))
[void]$summary.Add("Computer: $computer")
[void]$summary.Add("Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
[void]$summary.Add("Assessment: $healthLabel")
[void]$summary.Add("System: $($systemInfo.Manufacturer) $($systemInfo.Model)")
[void]$summary.Add("Windows: $($systemInfo.WindowsCaption) build $($systemInfo.WindowsBuild)")
if ($biosInfo.Count -gt 0) { [void]$summary.Add("BIOS: $($biosInfo[0].Manufacturer) $($biosInfo[0].Version) - $($biosInfo[0].ReleaseDate)") }
if ($boardInfo.Count -gt 0) { [void]$summary.Add("Motherboard: $($boardInfo[0].Manufacturer) $($boardInfo[0].Product) $($boardInfo[0].Version)") }
[void]$summary.Add("Secure Boot: $secureBoot")

[void]$summary.Add('')
[void]$summary.Add('CPU')
[void]$summary.Add(('-' * 76))
foreach ($cpu in $cpuInfo) {
    [void]$summary.Add("$($cpu.Name) | Cores $($cpu.Cores) | Logical $($cpu.LogicalProcessors) | Max $($cpu.MaxClockMHz) MHz | Status $($cpu.Status)")
}

[void]$summary.Add('')
[void]$summary.Add('GPU')
[void]$summary.Add(('-' * 76))
foreach ($gpu in $gpuInfo) {
    [void]$summary.Add("$($gpu.Vendor) | $($gpu.Name) | Driver $($gpu.DriverVersion) | Date $($gpu.DriverDate) | Status $($gpu.Status)")
}

[void]$summary.Add('')
[void]$summary.Add('CRITICAL FINDINGS')
[void]$summary.Add(('-' * 76))
if ($criticalFindings.Count -eq 0) { [void]$summary.Add('None detected by the collected Windows data.') }
else { foreach ($item in $criticalFindings) { [void]$summary.Add("- $item") } }

[void]$summary.Add('')
[void]$summary.Add('WARNINGS')
[void]$summary.Add(('-' * 76))
if ($warningFindings.Count -eq 0) { [void]$summary.Add('None detected by the collected Windows data.') }
else { foreach ($item in $warningFindings) { [void]$summary.Add("- $item") } }

[void]$summary.Add('')
[void]$summary.Add('RECOMMENDED REPAIR ORDER')
[void]$summary.Add(('-' * 76))
[void]$summary.Add('1. Back up important data and preserve recent crash dumps before changing drivers or firmware.')
[void]$summary.Add('2. Return CPU, GPU, RAM, and VRAM tuning to stock. Temporarily disable overclocking, undervolting, XMP/EXPO, and vendor tuning profiles.')
[void]$summary.Add('3. Resolve Device Manager error codes and install chipset, storage, network, and graphics drivers from the PC OEM or motherboard manufacturer first.')
[void]$summary.Add('4. For a graphics-specific crash, perform a vendor-supported clean driver installation and test a known-stable previous driver if the issue began after an update.')
[void]$summary.Add('5. Review WHEA details. Fatal WHEA events require hardware, cooling, power, RAM, CPU, PCIe, or motherboard investigation; SFC will not fix silicon.')
[void]$summary.Add('6. Compare the installed BIOS/UEFI version against the exact OEM model or motherboard revision. Do not flash a BIOS based only on a similar product name.')
[void]$summary.Add('7. Before firmware work, confirm AC power, back up the BitLocker recovery key, and follow the OEM procedure. This toolkit never flashes BIOS automatically.')
[void]$summary.Add('8. If storage events or unhealthy disk status are present, back up immediately, review SMART/OEM diagnostics, and run CHKDSK /scan only after the backup.')
[void]$summary.Add('9. After hardware and driver paths are stable, run DISM RestoreHealth, SFC Scannow, Windows Update, and retest the original workload.')
[void]$summary.Add('10. Use component substitution for stubborn failures: known-good RAM, PSU, GPU, storage, or motherboard. Old-school swap testing still catches what software cannot.')

[void]$summary.Add('')
[void]$summary.Add('OFFICIAL SUPPORT TARGETS')
[void]$summary.Add(('-' * 76))
if ($supportUrls.Count -eq 0) { [void]$summary.Add('No vendor-specific support URL was matched. Search the exact system or motherboard manufacturer manually.') }
else { foreach ($link in $supportUrls) { [void]$summary.Add("$($link.Type) - $($link.Vendor): $($link.Url)") } }

[void]$summary.Add('')
[void]$summary.Add('LIMITATIONS')
[void]$summary.Add(('-' * 76))
foreach ($item in $infoFindings) { [void]$summary.Add("- $item") }

$summaryPath = Join-Path $reportDir 'Hardware_Technician_Summary.txt'
$summary | Set-Content -Path $summaryPath -Encoding UTF8

# Detailed exports.
$systemInfo | Export-Csv (Join-Path $reportDir 'System.csv') -NoTypeInformation -Encoding UTF8
$boardInfo | Export-Csv (Join-Path $reportDir 'Motherboard.csv') -NoTypeInformation -Encoding UTF8
$biosInfo | Export-Csv (Join-Path $reportDir 'BIOS.csv') -NoTypeInformation -Encoding UTF8
$cpuInfo | Export-Csv (Join-Path $reportDir 'CPU.csv') -NoTypeInformation -Encoding UTF8
$gpuInfo | Export-Csv (Join-Path $reportDir 'GPU.csv') -NoTypeInformation -Encoding UTF8
$memoryInfo | Export-Csv (Join-Path $reportDir 'Memory.csv') -NoTypeInformation -Encoding UTF8
$diskInfo | Export-Csv (Join-Path $reportDir 'DiskDrives.csv') -NoTypeInformation -Encoding UTF8
$physicalDisks | Export-Csv (Join-Path $reportDir 'PhysicalDisks.csv') -NoTypeInformation -Encoding UTF8
$volumeInfo | Export-Csv (Join-Path $reportDir 'Volumes.csv') -NoTypeInformation -Encoding UTF8
$deviceErrors | Export-Csv (Join-Path $reportDir 'DeviceErrors.csv') -NoTypeInformation -Encoding UTF8
$driverInfo | Export-Csv (Join-Path $reportDir 'ImportantDrivers.csv') -NoTypeInformation -Encoding UTF8
$eventRows | Export-Csv (Join-Path $reportDir 'HardwareEvents.csv') -NoTypeInformation -Encoding UTF8
$supportUrls | Export-Csv (Join-Path $reportDir 'OfficialSupportLinks.csv') -NoTypeInformation -Encoding UTF8
$bitLocker | Export-Csv (Join-Path $reportDir 'BitLocker.csv') -NoTypeInformation -Encoding UTF8
$pageFiles | Select-Object Name, AllocatedBaseSize, CurrentUsage, PeakUsage | Export-Csv (Join-Path $reportDir 'PageFiles.csv') -NoTypeInformation -Encoding UTF8
if ($tpmInfo) { $tpmInfo | Export-Csv (Join-Path $reportDir 'TPM.csv') -NoTypeInformation -Encoding UTF8 }

# Native inventories are useful when CIM properties are incomplete.
$pnpConnectedPath = Join-Path $reportDir 'PnPUtil_ConnectedDevicesAndDrivers.txt'
$pnpDriversPath = Join-Path $reportDir 'PnPUtil_ThirdPartyDriverStore.txt'
$systemInfoPath = Join-Path $reportDir 'SystemInfo.txt'
$msInfoPath = Join-Path $reportDir 'MSInfo32.txt'
& pnputil.exe /enum-devices /connected /drivers 2>&1 | Out-File -FilePath $pnpConnectedPath -Encoding UTF8 -Width 260
& pnputil.exe /enum-drivers 2>&1 | Out-File -FilePath $pnpDriversPath -Encoding UTF8 -Width 260
& systeminfo.exe 2>&1 | Out-File -FilePath $systemInfoPath -Encoding UTF8 -Width 260
Start-Process -FilePath "$env:SystemRoot\System32\msinfo32.exe" -ArgumentList "/report `"$msInfoPath`"" -Wait -WindowStyle Hidden -ErrorAction SilentlyContinue

# Compact JSON for automation and future GUI use.
$result = [pscustomobject]@{
    ReportDirectory = $reportDir
    SummaryFile = $summaryPath
    Assessment = $healthLabel
    System = $systemInfo
    Motherboard = $boardInfo
    BIOS = $biosInfo
    CPU = $cpuInfo
    GPU = $gpuInfo
    SecureBoot = $secureBoot
    TPM = $tpmInfo
    CriticalFindings = @($criticalFindings)
    WarningFindings = @($warningFindings)
    EventCounts = [pscustomobject]@{
        FatalWhea = $fatalWhea.Count
        CorrectedWhea = $correctedWhea.Count
        Graphics = $gpuEvents.Count
        Crashes = $crashEvents.Count
        Storage = $storageEvents.Count
        DumpFailures = $dumpFailures.Count
        ProcessorPower = $processorPowerEvents.Count
        Firmware = $firmwareEvents.Count
    }
    SupportUrls = $supportUrls
}
$result | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $reportDir 'Hardware_Result.json') -Encoding UTF8

# Technician-friendly HTML dashboard.
$css = @'
<style>
body{font-family:Segoe UI,Arial,sans-serif;margin:24px;background:#f5f7fa;color:#17212b}
h1,h2{color:#163a5f} .card{background:white;border:1px solid #d6dde5;border-radius:8px;padding:16px;margin:12px 0}
.good{border-left:6px solid #2e7d32}.warn{border-left:6px solid #ed6c02}.bad{border-left:6px solid #c62828}
table{border-collapse:collapse;width:100%;font-size:12px}th,td{border:1px solid #d6dde5;padding:6px;text-align:left;vertical-align:top}th{background:#eaf0f6}
pre{white-space:pre-wrap;font-family:Consolas,monospace;font-size:12px}.small{font-size:12px;color:#4d5b68}
</style>
'@
$statusClass = if ($criticalFindings.Count -gt 0) { 'bad' } elseif ($warningFindings.Count -gt 0) { 'warn' } else { 'good' }
$html = New-Object 'System.Collections.Generic.List[string]'
[void]$html.Add('<!DOCTYPE html><html><head><meta charset="utf-8"><title>Ultimate Windows Hardware Report</title>')
[void]$html.Add($css)
[void]$html.Add('</head><body>')
[void]$html.Add("<h1>Ultimate Windows Hardware Report - $computer</h1>")
[void]$html.Add("<div class='card $statusClass'><h2>$healthLabel</h2><p>Generated $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')</p></div>")
[void]$html.Add('<div class="card"><h2>Technician Summary</h2><pre>')
[void]$html.Add([System.Net.WebUtility]::HtmlEncode(($summary -join "`r`n")))
[void]$html.Add('</pre></div>')
foreach ($section in @(
    @{Title='System';Data=@($systemInfo)}, @{Title='Motherboard';Data=$boardInfo}, @{Title='BIOS/UEFI';Data=$biosInfo},
    @{Title='CPU';Data=$cpuInfo}, @{Title='GPU';Data=$gpuInfo}, @{Title='Memory';Data=$memoryInfo},
    @{Title='Physical Disks';Data=$physicalDisks}, @{Title='Disk Drives';Data=$diskInfo}, @{Title='Device Errors';Data=$deviceErrors},
    @{Title='Recent Hardware Events';Data=($eventRows | Select-Object -First 200)}, @{Title='Official Support Links';Data=$supportUrls}
)) {
    [void]$html.Add("<div class='card'><h2>$($section.Title)</h2>")
    if (@($section.Data).Count -gt 0) { [void]$html.Add(($section.Data | ConvertTo-Html -Fragment)) }
    else { [void]$html.Add('<p>No data returned.</p>') }
    [void]$html.Add('</div>')
}
[void]$html.Add('<p class="small">This report is diagnostic evidence, not proof that a firmware update or part replacement is required. Match exact model, board revision, and OEM instructions before changing firmware.</p>')
[void]$html.Add('</body></html>')
$htmlPath = Join-Path $reportDir 'Hardware_Report.html'
$html | Set-Content -Path $htmlPath -Encoding UTF8

# Package the report directory for easy handoff.
$zipPath = "$reportDir.zip"
if (Get-Command Compress-Archive -ErrorAction SilentlyContinue) {
    Compress-Archive -LiteralPath $reportDir -DestinationPath $zipPath -Force -ErrorAction SilentlyContinue
}

Write-Output $summaryPath
