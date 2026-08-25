# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Driver inventory and safe update: what is installed, what is broken, and
    what Windows Update or the OEM offers - never a third-party driver database.

.DESCRIPTION
    Reports the driver picture and offers the ONLY two update sources worth
    trusting:

      * Windows Update driver-class updates - vendor-signed, WHQL, and the
        thing an "Install driver updates" action can safely apply.
      * The OEM update tool - Dell Command Update, Lenovo, HP, plus the GPU
        vendor tools - which is where firmware and the newest GPU drivers
        actually come from.

    Detection is read-only. It inventories every signed driver, flags devices
    with a problem code and unsigned drivers, searches Windows Update for
    applicable driver updates, and identifies the machine's OEM so the right
    tool can be named.

.NOTES
    THIS DELIBERATELY DOES NOT USE A THIRD-PARTY DRIVER DATABASE.

    Tools that scan a machine against an internet driver catalogue - Driver
    Booster, DriverPack and their kind - are the single biggest cause of the
    "I updated my drivers and now it won't boot" call, and this toolkit's own
    AdwareCleanup module flags them as unwanted. So this module updates ONLY
    from Windows Update (vendor-signed) and points at the OEM tool for the
    rest. It will find fewer "updates" than those tools claim, because most of
    what they claim is noise or wrong.

    The Windows Update search needs the machine online and can take a minute.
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

# OEM -> the update tool that is the correct source for its drivers/firmware.
$OemUrls = @{
    'Dell'      = 'https://www.dell.com/support/kbdoc/en-us/000177325/dell-command-update'
    'Lenovo'    = 'https://support.lenovo.com/solutions/ht505081'
    'HP'        = 'https://support.hp.com/us-en/help/hp-support-assistant'
    'Microsoft' = 'https://support.microsoft.com/surface'
    'ASUS'      = 'https://www.asus.com/support/myasus/'
    'Acer'      = 'https://www.acer.com/support'
}
$OemTools = @{
    'Dell'      = @{ Tool = 'Dell Command | Update';   Hint = 'dcu-cli.exe /scan then /applyUpdates, or the Dell Command Update GUI' }
    'Lenovo'    = @{ Tool = 'Lenovo System Update / Commercial Vantage'; Hint = 'Vantage app, or the Lenovo System Update tool on ThinkPads' }
    'HP'        = @{ Tool = 'HP Support Assistant';     Hint = 'HP Support Assistant, or HP Image Assistant (HPIA) for fleets' }
    'Microsoft' = @{ Tool = 'Windows Update';           Hint = 'Surface firmware comes through Windows Update only' }
    'ASUS'      = @{ Tool = 'MyASUS / Armoury Crate';   Hint = 'MyASUS for driver and firmware updates' }
    'Acer'      = @{ Tool = 'Acer Care Center';         Hint = 'Acer Care Center' }
}


function Open-InUserSession {
    <#
        Opens a URL or launches a program so it appears on the technician's
        INTERACTIVE desktop, even though this engine runs elevated and hidden.

        A hidden, elevated, -NonInteractive PowerShell cannot pop a browser or
        a GUI where the user can see it - the process has no visible station and
        UIPI blocks an elevated process from handing UI to a normal one.
        explorer.exe already runs as the logged-on user, so brokering the launch
        through it lands the window on the real desktop at the right integrity
        level. This is the standard trick for "run something the user can see"
        from a service-like context.
    #>
    param([Parameter(Mandatory = $true)][string]$Target, [string]$Arguments = '')
    try {
        if ($Arguments) {
            Start-Process 'explorer.exe' -ArgumentList ('"{0}" {1}' -f $Target, $Arguments)
        } else {
            Start-Process 'explorer.exe' -ArgumentList $Target
        }
        return $true
    } catch {
        try { Start-Process $Target; return $true } catch { return $false }
    }
}

function Search-WindowsUpdateDrivers {
    <#
        Searches Windows Update for applicable driver-class updates via the
        built-in Update Agent COM API. No module to install, no network call
        we control - it uses the machine's configured update service.
    #>
    $found = @()
    try {
        $session  = New-Object -ComObject Microsoft.Update.Session
        $searcher = $session.CreateUpdateSearcher()
        # IsInstalled=0 and the driver type. Hidden updates are excluded.
        $result = $searcher.Search("IsInstalled=0 AND Type='Driver' AND IsHidden=0")
        foreach ($u in $result.Updates) {
            $found += [pscustomobject]@{
                Title       = "$($u.Title)"
                DriverClass = "$($u.DriverClass)"
                Provider    = "$($u.DriverProvider)"
                Version     = "$($u.DriverVerVersion)"
                Date        = "$($u.DriverVerDate)"
            }
        }
    } catch {
        return $null   # distinguishes "search failed" from "nothing found"
    }
    return $found
}

try {
    Initialize-Module -Name 'DriverHealth' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    # =====================================================================
    # Action: install driver updates from Windows Update
    # =====================================================================
    if ($Apply -and $ActionId) {

        # ---------- Open the OEM update tool (or its download page) --------
        if (Assert-ActionAllowed -ActionId 'driverhealth.open_oem_tool' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            # Prefer launching the Dell Command Update GUI, where the technician
            # clicks Update. Fall back to the download page if it is not present.
            $dcuGui = @(
                "$env:ProgramFiles\Dell\CommandUpdate\DellCommandUpdate.exe",
                "${env:ProgramFiles(x86)}\Dell\CommandUpdate\DellCommandUpdate.exe"
            ) | Where-Object { Test-Path $_ } | Select-Object -First 1

            if ($dcuGui) {
                Write-Log ("Launching Dell Command Update: {0}" -f $dcuGui)
                $ok = Open-InUserSession -Target $dcuGui
                Add-Finding -Id 'driverhealth.action.dcu_launched' -Title 'Dell Command Update opened' -Severity 'info' `
                            -Summary $(if ($ok) { 'Dell Command Update is opening. Click Check / Update in it to scan and install Dell drivers and firmware.' } else { 'Could not launch Dell Command Update automatically. Open it from the Start menu.' }) `
                            -Remediation 'In Dell Command Update, choose Check, then Install. BIOS/firmware updates need mains power and a restart.'
            } else {
                $cs2 = @(Get-CimSafe -ClassName 'Win32_ComputerSystem')
                $mfr = ''
                if ($cs2.Count -gt 0) { $mfr = "$(Get-Prop $cs2[0] 'Manufacturer')" }
                $url = 'https://www.dell.com/support/kbdoc/en-us/000177325/dell-command-update'
                foreach ($k in $OemUrls.Keys) { if ($mfr -like "*$k*") { $url = $OemUrls[$k]; break } }
                Write-Log ("Opening OEM tool download page: {0}" -f $url)
                $ok = Open-InUserSession -Target $url
                Add-Finding -Id 'driverhealth.action.oem_page_opened' -Title 'OEM update tool download page opened' -Severity 'info' `
                            -Summary $(if ($ok) { ("The OEM update tool is not installed. Opened its download page in your browser: {0}" -f $url) } else { ("The OEM update tool is not installed. Install it from: {0}" -f $url) }) `
                            -Evidence @{ url = $url } `
                            -Remediation 'Install the OEM tool, then re-run this module and use this action again to launch it.'
            }
        }

        # ---------- Open the Intel graphics tool -------------------------
        if (Assert-ActionAllowed -ActionId 'driverhealth.open_intel_tool' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            $dsa = @(
                "$env:ProgramFiles\Intel\Driver and Support Assistant\DSAService.exe",
                "${env:ProgramFiles(x86)}\Intel\Driver and Support Assistant\DSAService.exe"
            ) | Where-Object { Test-Path $_ } | Select-Object -First 1
            if ($dsa) {
                Write-Log 'Opening Intel DSA scan page'
                $ok = Open-InUserSession -Target 'https://dsadata.intel.com/app'
                Add-Finding -Id 'driverhealth.action.intel_opened' -Title 'Intel Driver & Support Assistant opened' -Severity 'info' `
                            -Summary $(if ($ok) { 'Intel DSA is installed; opened its scan page in your browser. It lists and installs the current graphics driver.' } else { 'Intel DSA is installed. Open it from the Start menu to scan.' })
            } else {
                Write-Log 'Opening Intel DSA download page'
                $ok = Open-InUserSession -Target 'https://www.intel.com/content/www/us/en/support/detect.html'
                Add-Finding -Id 'driverhealth.action.intel_page' -Title 'Intel DSA download page opened' -Severity 'info' `
                            -Summary $(if ($ok) { 'Opened the Intel Driver & Support Assistant download page in your browser.' } else { 'Install Intel DSA from intel.com/content/www/us/en/support/detect.html' })
            }
        }

        # ---------- Open the NVIDIA tool ---------------------------------
        if (Assert-ActionAllowed -ActionId 'driverhealth.open_nvidia_tool' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            $nvapp = @(
                "$env:ProgramFiles\NVIDIA Corporation\NVIDIA app\CEF\NVIDIA app.exe",
                "$env:ProgramFiles\NVIDIA Corporation\NVIDIA GeForce Experience\NVIDIA GeForce Experience.exe"
            ) | Where-Object { Test-Path $_ } | Select-Object -First 1
            if ($nvapp) {
                Write-Log ("Launching NVIDIA app: {0}" -f $nvapp)
                $ok = Open-InUserSession -Target $nvapp
                Add-Finding -Id 'driverhealth.action.nvidia_launched' -Title 'NVIDIA app opened' -Severity 'info' `
                            -Summary $(if ($ok) { 'Opened the NVIDIA app. Use its Drivers tab to install the current Game Ready or Studio driver.' } else { 'Open the NVIDIA app from the Start menu to update the driver.' })
            } else {
                Write-Log 'Opening NVIDIA app download page'
                $ok = Open-InUserSession -Target 'https://www.nvidia.com/en-us/software/nvidia-app/'
                Add-Finding -Id 'driverhealth.action.nvidia_page' -Title 'NVIDIA app download page opened' -Severity 'info' `
                            -Summary $(if ($ok) { 'Opened the NVIDIA app download page in your browser.' } else { 'Install the NVIDIA app from nvidia.com/en-us/software/nvidia-app/' })
            }
        }

        if (Assert-ActionAllowed -ActionId 'driverhealth.install_wu_drivers' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {

            Add-LedgerEntry -ActionId 'driverhealth.install_wu_drivers' `
                            -Summary 'Installed driver updates from Windows Update' `
                            -UndoCommand 'Roll back individual drivers in Device Manager (Driver tab > Roll Back Driver) if a specific update causes a problem.' `
                            -Before @{ note = 'driver updates were available from Windows Update' } `
                            -RequiresRestart

            Write-Status 'Installing driver updates from Windows Update (this can take several minutes)'
            try {
                $session  = New-Object -ComObject Microsoft.Update.Session
                $searcher = $session.CreateUpdateSearcher()
                $result   = $searcher.Search("IsInstalled=0 AND Type='Driver' AND IsHidden=0")

                if ($result.Updates.Count -eq 0) {
                    Add-Finding -Id 'driverhealth.action.none' -Title 'No driver updates to install' -Severity 'ok' `
                                -Summary 'Windows Update offered no applicable driver updates.'
                } else {
                    $toInstall = New-Object -ComObject Microsoft.Update.UpdateColl
                    foreach ($u in $result.Updates) { [void]$toInstall.Add($u) }

                    $downloader = $session.CreateUpdateDownloader()
                    $downloader.Updates = $toInstall
                    $null = $downloader.Download()

                    $installer = $session.CreateUpdateInstaller()
                    $installer.Updates = $toInstall
                    $installResult = $installer.Install()

                    $restart = [bool]$installResult.RebootRequired
                    Add-Finding -Id 'driverhealth.action.installed' `
                                -Title 'Driver updates installed from Windows Update' -Severity 'info' `
                                -Summary ("Installed {0} vendor-signed driver update(s). Result code {1}." -f $toInstall.Count, $installResult.ResultCode) `
                                -Evidence @{ count = $toInstall.Count; rebootRequired = $restart } `
                                -Remediation 'If a specific device misbehaves after this, roll that one driver back in Device Manager - do not roll back all of them. A restart may be needed to finish.' `
                                -RequiresRestart:$restart
                }
            } catch {
                Add-Finding -Id 'driverhealth.action.failed' -Title 'Driver update install failed' -Severity 'warning' `
                            -Summary $_.Exception.Message `
                            -Remediation 'Windows Update must be reachable and its service running. On a metered or WSUS-managed machine, driver updates may be blocked by policy - use the OEM tool instead.'
            }
        }
    }

    # =====================================================================
    # Driver inventory
    # =====================================================================
    Write-Progress-Line -Percent 15 -Message 'Inventorying drivers'

    $drivers = @(Get-CimSafe -ClassName 'Win32_PnPSignedDriver')
    $driverList = @()
    $unsigned = @()

    foreach ($d in $drivers) {
        $name    = "$(Get-Prop $d 'DeviceName')"
        if (-not $name) { continue }
        $ver     = "$(Get-Prop $d 'DriverVersion')"
        $date    = Get-Prop $d 'DriverDate'
        $signed  = Get-Prop $d 'IsSigned'
        $provider = "$(Get-Prop $d 'DriverProviderName')"

        $dateStr = ''
        $dt = ConvertFrom-CimDate $date
        if ($dt) { $dateStr = $dt.ToString('yyyy-MM-dd') }

        $driverList += [ordered]@{
            device   = $name
            version  = $ver
            date     = $dateStr
            provider = $provider
            signed   = [bool]$signed
        }
        if ($signed -eq $false) {
            $unsigned += ("{0} ({1}, v{2})" -f $name, $provider, $ver)
        }
    }

    Set-Inventory -Key 'drivers' -Value $driverList
    Set-Inventory -Key 'driverCount' -Value ([ordered]@{ total = $driverList.Count; unsigned = $unsigned.Count })

    if ($unsigned.Count -gt 0) {
        Add-Finding -Id 'driverhealth.unsigned' -Title 'Unsigned drivers are loaded' -Severity 'warning' `
                    -Summary ("{0} loaded driver(s) are not digitally signed." -f $unsigned.Count) `
                    -Evidence @{ count = $unsigned.Count; drivers = @($unsigned | Select-Object -First 20) } `
                    -Remediation 'Unsigned kernel drivers are a real risk and are increasingly blocked by memory integrity (HVCI). Identify each: legitimate but old hardware, or something that should not be there. Replace with a signed version from the vendor.' `
                    -Tags @('drivers', 'security')
    }

    # =====================================================================
    # Devices with a problem
    # =====================================================================
    Write-Progress-Line -Percent 40 -Message 'Checking for device problems'

    $problemDevices = @(Get-CimSafe -ClassName 'Win32_PnPEntity' -Filter 'ConfigManagerErrorCode <> 0')
    $problems = @()
    foreach ($p in $problemDevices) {
        $code = Get-Prop $p 'ConfigManagerErrorCode'
        $problems += ("{0} (code {1})" -f "$(Get-Prop $p 'Name')", $code)
    }

    if ($problems.Count -gt 0) {
        Add-Finding -Id 'driverhealth.problem_devices' -Title 'Devices are reporting driver problems' -Severity 'critical' `
                    -Summary ("{0} device(s) have a Device Manager problem code." -f $problems.Count) `
                    -Evidence @{ devices = @($problems | Select-Object -First 25) } `
                    -Remediation 'Code 28 means no driver is installed; code 43 means Windows stopped the device after it reported a fault; code 10 means it cannot start. Install the correct driver from the OEM or the device vendor. A code 43 on a GPU or USB device is often hardware, not just the driver.' `
                    -DocUrl 'https://learn.microsoft.com/windows-hardware/drivers/install/device-manager-error-messages' `
                    -ActionId 'driverhealth.open_oem_tool' -Mutating `
                    -Tags @('drivers', 'urgent')
    }

    # =====================================================================
    # Windows Update driver updates
    # =====================================================================
    Write-Progress-Line -Percent 60 -Message 'Searching Windows Update for driver updates'

    $wuDrivers = Search-WindowsUpdateDrivers

    if ($null -eq $wuDrivers) {
        Add-Finding -Id 'driverhealth.wu_unavailable' -Title 'Could not query Windows Update for drivers' -Severity 'info' `
                    -Summary 'The Windows Update search did not complete - the machine may be offline, metered, or WSUS-managed.' `
                    -Remediation 'Driver updates through Windows Update need the machine online and the update service running. On a managed fleet, drivers often come through the OEM tool instead - see below.' `
                    -Tags @('drivers')
    } elseif ($wuDrivers.Count -gt 0) {
        $list = @($wuDrivers | Select-Object -First 25 | ForEach-Object { "{0}  (v{1}, {2})" -f $_.Title, $_.Version, $_.Date })
        Add-Finding -Id 'driverhealth.wu_updates_available' -Title 'Vendor-signed driver updates are available' -Severity 'warning' `
                    -Summary ("Windows Update has {0} applicable driver update(s) for this machine." -f $wuDrivers.Count) `
                    -Evidence @{ count = $wuDrivers.Count; updates = $list } `
                    -Remediation 'These are WHQL, vendor-signed updates hosted by Microsoft - the safe ones to apply. Install them with the action on this finding, or from Settings > Windows Update > Advanced > Optional updates > Driver updates. Roll back any single one in Device Manager if it causes trouble.' `
                    -ActionId 'driverhealth.install_wu_drivers' -Mutating -RequiresRestart `
                    -Tags @('drivers')
    } else {
        Add-Finding -Id 'driverhealth.wu_current' -Title 'No driver updates from Windows Update' -Severity 'ok' `
                    -Summary 'Windows Update has no applicable driver updates for this machine.' `
                    -Remediation 'This does not mean every driver is the newest in existence - it means Microsoft is not hosting a newer signed one. The OEM and GPU vendor tools below often have newer drivers than Windows Update carries.' `
                    -Tags @('drivers')
    }

    # =====================================================================
    # OEM and GPU vendor tools - the correct source for the rest
    # =====================================================================
    Write-Progress-Line -Percent 85 -Message 'Identifying the OEM update tool'

    $cs = @(Get-CimSafe -ClassName 'Win32_ComputerSystem')
    $manufacturer = ''
    $model = ''
    if ($cs.Count -gt 0) {
        $manufacturer = "$(Get-Prop $cs[0] 'Manufacturer')"
        $model = "$(Get-Prop $cs[0] 'Model')"
    }

    $oemKey = ''
    foreach ($k in $OemTools.Keys) {
        if ($manufacturer -like ("*{0}*" -f $k)) { $oemKey = $k; break }
    }

    Set-Inventory -Key 'system' -Value ([ordered]@{ manufacturer = $manufacturer; model = $model; oemTool = $(if ($oemKey) { $OemTools[$oemKey].Tool } else { '' }) })

    if ($oemKey) {
        Add-Finding -Id 'driverhealth.oem_tool' -Title ("Use {0} for firmware and OEM drivers" -f $OemTools[$oemKey].Tool) -Severity 'info' `
                    -Summary ("This is a {0} machine ({1}). Its firmware and platform drivers come from the OEM, not Windows Update." -f $manufacturer, $model) `
                    -Evidence @{ manufacturer = $manufacturer; model = $model; tool = $OemTools[$oemKey].Tool; how = $OemTools[$oemKey].Hint } `
                    -Remediation ("BIOS/UEFI and chipset, dock, and platform drivers should come from {0}. {1}. Windows Update carries some of these but rarely the newest, and never the firmware." -f $OemTools[$oemKey].Tool, $OemTools[$oemKey].Hint) `
                    -DocUrl $OemUrls[$oemKey] `
                    -ActionId 'driverhealth.open_oem_tool' -Mutating `
                    -Tags @('drivers', 'firmware')
    }

    # GPU vendor note.
    $gpus = @(Get-CimSafe -ClassName 'Win32_VideoController')
    foreach ($g in $gpus) {
        $gname = "$(Get-Prop $g 'Name')"
        if ($gname -match 'NVIDIA') {
            Add-Finding -Id 'driverhealth.gpu_nvidia' -Title 'Update the NVIDIA driver from NVIDIA, not Windows Update' -Severity 'info' `
                        -Summary ("{0} is present. GPU drivers change often and Windows Update lags well behind." -f $gname) `
                        -Remediation 'Use the NVIDIA App (or GeForce Experience) for the current Game Ready or Studio driver. Clean-install if you have had display crashes. Windows Update GPU drivers are usually months old.' `
                        -DocUrl 'https://www.nvidia.com/en-us/software/nvidia-app/' `
                        -ActionId 'driverhealth.open_nvidia_tool' -Mutating `
                        -Tags @('drivers', 'gpu')
            break
        } elseif ($gname -match 'Intel.*(Graphics|Arc)') {
            Add-Finding -Id 'driverhealth.gpu_intel' -Title 'Update the Intel graphics driver from Intel' -Severity 'info' `
                        -Summary ("{0} is present." -f $gname) `
                        -Remediation 'Use the Intel Driver & Support Assistant (DSA) for the current graphics driver. On an OEM laptop, the OEM tool is the safer source if Intel DSA warns about a customised driver.' `
                        -DocUrl 'https://www.intel.com/content/www/us/en/support/detect.html' `
                        -ActionId 'driverhealth.open_intel_tool' -Mutating `
                        -Tags @('drivers', 'gpu')
            break
        }
    }

    Set-Inventory -Key 'driverSummary' -Value ([ordered]@{
        totalDrivers   = $driverList.Count
        unsigned       = $unsigned.Count
        problemDevices = $problems.Count
        wuUpdates      = $(if ($null -eq $wuDrivers) { 'unavailable' } else { $wuDrivers.Count })
        oem            = $manufacturer
    })

    Complete-Module -ResultPath $ResultPath
    exit 0
}
catch {
    Complete-Module -ResultPath $ResultPath -Failed -ErrorMessage $_.Exception.Message
    Write-Log ("FATAL: {0}" -f $_.Exception.Message)
    exit 1
}
