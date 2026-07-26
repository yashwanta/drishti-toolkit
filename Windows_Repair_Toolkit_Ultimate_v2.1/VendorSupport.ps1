[CmdletBinding()]
param(
    [ValidateSet('OEM','Silicon','All')]
    [string]$Mode = 'All'
)

$ErrorActionPreference = 'SilentlyContinue'
$system = Get-CimInstance Win32_ComputerSystem | Select-Object -First 1
$board = Get-CimInstance Win32_BaseBoard | Select-Object -First 1
$gpus = @(Get-CimInstance Win32_VideoController)
$cpus = @(Get-CimInstance Win32_Processor)
$maker = (([string]$system.Manufacturer + ' ' + [string]$board.Manufacturer).ToLowerInvariant())
$targets = New-Object 'System.Collections.Generic.List[object]'

if ($Mode -in 'OEM','All') {
    if ($maker -match 'dell|alienware') { [void]$targets.Add([pscustomobject]@{Vendor='Dell/Alienware';Url='https://www.dell.com/support/home/en-us?app=drivers'}) }
    elseif ($maker -match 'hewlett|\bhp\b') { [void]$targets.Add([pscustomobject]@{Vendor='HP';Url='https://support.hp.com/us-en/drivers'}) }
    elseif ($maker -match 'lenovo') { [void]$targets.Add([pscustomobject]@{Vendor='Lenovo';Url='https://pcsupport.lenovo.com/'}) }
    elseif ($maker -match 'asus|asustek') { [void]$targets.Add([pscustomobject]@{Vendor='ASUS';Url='https://www.asus.com/support/download-center/'}) }
    elseif ($maker -match 'acer|gateway') { [void]$targets.Add([pscustomobject]@{Vendor='Acer/Gateway';Url='https://www.acer.com/us-en/support/drivers-and-manuals'}) }
    elseif ($maker -match 'micro-star|\bmsi\b') { [void]$targets.Add([pscustomobject]@{Vendor='MSI';Url='https://www.msi.com/support/download'}) }
    elseif ($maker -match 'gigabyte|aorus') { [void]$targets.Add([pscustomobject]@{Vendor='GIGABYTE/AORUS';Url='https://www.gigabyte.com/Support'}) }
    elseif ($maker -match 'asrock') { [void]$targets.Add([pscustomobject]@{Vendor='ASRock';Url='https://www.asrock.com/support/index.asp'}) }
    elseif ($maker -match 'microsoft') { [void]$targets.Add([pscustomobject]@{Vendor='Microsoft Surface';Url='https://support.microsoft.com/surface'}) }
    elseif ($maker -match 'samsung') { [void]$targets.Add([pscustomobject]@{Vendor='Samsung';Url='https://www.samsung.com/us/support/downloads/'}) }
    elseif ($maker -match 'dynabook|toshiba') { [void]$targets.Add([pscustomobject]@{Vendor='Dynabook/Toshiba';Url='https://support.dynabook.com/'}) }
    elseif ($maker -match 'fujitsu') { [void]$targets.Add([pscustomobject]@{Vendor='Fujitsu';Url='https://support.ts.fujitsu.com/'}) }
    elseif ($maker -match 'intel') { [void]$targets.Add([pscustomobject]@{Vendor='Intel';Url='https://www.intel.com/content/www/us/en/download-center/home.html'}) }
}

if ($Mode -in 'Silicon','All') {
    $cpuText = ($cpus.Name + ' ' + $cpus.Manufacturer) -join ' '
    if ($cpuText -match 'Intel|GenuineIntel') { [void]$targets.Add([pscustomobject]@{Vendor='Intel CPU/Chipset';Url='https://www.intel.com/content/www/us/en/download-center/home.html'}) }
    if ($cpuText -match 'AMD|AuthenticAMD|Ryzen') { [void]$targets.Add([pscustomobject]@{Vendor='AMD CPU/Chipset';Url='https://www.amd.com/en/support/download/drivers.html'}) }

    $gpuText = ($gpus.Name + ' ' + $gpus.PNPDeviceID) -join ' '
    if ($gpuText -match 'NVIDIA|VEN_10DE') { [void]$targets.Add([pscustomobject]@{Vendor='NVIDIA';Url='https://www.nvidia.com/Download/index.aspx/'}) }
    if ($gpuText -match 'AMD|RADEON|ATI|VEN_1002') { [void]$targets.Add([pscustomobject]@{Vendor='AMD';Url='https://www.amd.com/en/support/download/drivers.html'}) }
    if ($gpuText -match 'INTEL|VEN_8086') { [void]$targets.Add([pscustomobject]@{Vendor='Intel';Url='https://www.intel.com/content/www/us/en/download-center/home.html'}) }
}

$targets = @($targets | Sort-Object Url -Unique)
if ($targets.Count -eq 0) {
    Write-Warning "No known vendor page was matched for system manufacturer '$($system.Manufacturer)' and board manufacturer '$($board.Manufacturer)'."
    exit 2
}

foreach ($target in $targets) {
    Write-Host ("Opening {0}: {1}" -f $target.Vendor, $target.Url)
    Start-Process $target.Url
}
