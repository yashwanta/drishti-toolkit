# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

# DisplayCheck.ps1 - why is a monitor missing?
#
# Reads the four places the answer usually is: what the GPU says is attached,
# what Windows has an active desktop on, whether the driver has been resetting,
# and whether the adapter itself is in a fault state.

$ErrorActionPreference = 'SilentlyContinue'
$since = (Get-Date).AddDays(-7)

function Head { param([string]$T) Write-Host ''; Write-Host "=== $T ===" -ForegroundColor Cyan }

Head 'Graphics adapters'
Get-CimInstance Win32_VideoController |
    Select-Object Name,
                  @{n='Status';e={$_.Status}},
                  @{n='Availability';e={$_.Availability}},
                  @{n='DriverVersion';e={$_.DriverVersion}},
                  @{n='DriverDate';e={
                      if ($_.DriverDate) { ([Management.ManagementDateTimeConverter]::ToDateTime($_.DriverDate)).ToString('yyyy-MM-dd') }
                  }},
                  @{n='CurrentMode';e={
                      if ($_.CurrentHorizontalResolution) { "$($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution)" } else { 'inactive' }
                  }},
                  @{n='VRAM_MB';e={ if ($_.AdapterRAM) { [math]::Round($_.AdapterRAM/1MB) } }} |
    Format-List

Head 'Display devices in Device Manager (problem codes)'
$displayPnp = Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Display' OR PNPClass='Monitor'"
if ($displayPnp) {
    $displayPnp | Select-Object Name, Status, ConfigManagerErrorCode, PNPClass, DeviceID |
        Format-Table -AutoSize -Wrap
    foreach ($d in $displayPnp) {
        if ($d.ConfigManagerErrorCode -and $d.ConfigManagerErrorCode -ne 0) {
            Write-Host ("  PROBLEM: {0} -> Code {1}" -f $d.Name, $d.ConfigManagerErrorCode) -ForegroundColor Red
        }
    }
} else { Write-Host '  none found' }

Head 'Monitors the GPU reports as connected (WMI EDID)'
$ids = Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID
if ($ids) {
    foreach ($m in $ids) {
        $name = -join ($m.UserFriendlyName  | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ })
        $mfg  = -join ($m.ManufacturerName  | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ })
        $ser  = -join ($m.SerialNumberID    | Where-Object { $_ -gt 0 } | ForEach-Object { [char]$_ })
        Write-Host ("  {0,-24} mfg={1,-6} serial={2,-16} year={3} active={4}" -f $name, $mfg, $ser, $m.YearOfManufacture, $m.Active)
    }
    Write-Host ("  total reported: {0}" -f @($ids).Count)
} else { Write-Host '  WMI returned no monitors' }

Head 'Connection type per monitor'
$conn = Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorConnectionParams
if ($conn) {
    $tech = @{
        0='Uninitialized'; 1='VGA'; 2='S-Video'; 3='Composite'; 4='Component'; 5='DVI'
        6='HDMI'; 7='LVDS'; 8='D-Jpn'; 9='SDI'; 10='DisplayPort (external)'
        11='DisplayPort (embedded)'; 12='UDI (external)'; 13='UDI (embedded)'
        14='SDTV dongle'; 15='Miracast'; 16='Indirect wired'
    }
    foreach ($c in $conn) {
        $t = $tech[[int]$c.VideoOutputTechnology]
        if (-not $t) { $t = "Unknown ($($c.VideoOutputTechnology))" }
        Write-Host ("  {0}  active={1}" -f $t, $c.Active)
    }
} else { Write-Host '  none' }

Head 'Desktops Windows currently has an active display on'
Add-Type -AssemblyName System.Windows.Forms
$screens = [System.Windows.Forms.Screen]::AllScreens
Write-Host ("  Windows sees {0} active screen(s):" -f $screens.Count)
foreach ($s in $screens) {
    Write-Host ("    {0,-18} {1}x{2} at ({3},{4}) primary={5}" -f $s.DeviceName,
        $s.Bounds.Width, $s.Bounds.Height, $s.Bounds.X, $s.Bounds.Y, $s.Primary)
}

Head 'Display driver resets (TDR) in the last 7 days'
$tdr = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Display'; StartTime=$since} -ErrorAction SilentlyContinue)
if ($tdr.Count -gt 0) {
    Write-Host ("  {0} event(s)" -f $tdr.Count) -ForegroundColor Yellow
    $tdr | Select-Object -First 10 TimeCreated, Id, @{n='Message';e={($_.Message -replace '\s+',' ').Substring(0,[Math]::Min(120,$_.Message.Length))}} |
        Format-Table -AutoSize -Wrap
} else { Write-Host '  none' }

Head 'Graphics driver errors in the last 7 days'
$gfx = @(Get-WinEvent -FilterHashtable @{LogName='System'; StartTime=$since; Level=1,2,3} -ErrorAction SilentlyContinue |
         Where-Object { $_.ProviderName -match 'nvlddmkm|amdkmdag|igfx|igdkmd|Display|DXGKrnl|VIDEO' })
if ($gfx.Count -gt 0) {
    Write-Host ("  {0} event(s)" -f $gfx.Count) -ForegroundColor Yellow
    $gfx | Group-Object ProviderName, Id |
        Select-Object @{n='Source/Id';e={$_.Name}}, Count,
                      @{n='Most recent';e={($_.Group | Sort-Object TimeCreated -Desc | Select-Object -First 1).TimeCreated}} |
        Format-Table -AutoSize
} else { Write-Host '  none' }

Head 'Live kernel reports (GPU hangs captured without a bugcheck)'
$lkr = Join-Path $env:WINDIR 'LiveKernelReports'
if (Test-Path $lkr) {
    $recent = @(Get-ChildItem $lkr -Filter '*.dmp' -Recurse -File -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -ge $since })
    if ($recent.Count -gt 0) {
        $recent | Select-Object @{n='Category';e={$_.Directory.Name}}, Name, LastWriteTime |
            Sort-Object LastWriteTime -Desc | Format-Table -AutoSize
    } else { Write-Host '  none in the last 7 days' }
} else { Write-Host '  folder not present' }

Head 'External display / docking suspects'
Get-PnpDevice -Class 'USB','System' -Status OK -ErrorAction SilentlyContinue |
    Where-Object { $_.FriendlyName -match 'Dock|DisplayLink|Thunderbolt|USB4|Graphics' } |
    Select-Object FriendlyName, Status, InstanceId | Format-Table -AutoSize -Wrap

Write-Host ''
Write-Host 'Done.' -ForegroundColor Green
