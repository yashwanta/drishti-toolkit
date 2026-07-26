[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ReportRoot
)

$ErrorActionPreference = 'Continue'
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$computer = $env:COMPUTERNAME
$reportDir = Join-Path $ReportRoot ("{0}_{1}_AccountRecovery" -f $computer, $stamp)
New-Item -ItemType Directory -Path $reportDir -Force | Out-Null
$summaryPath = Join-Path $reportDir 'Account_BitLocker_Recovery_Summary.txt'

function Add-Section {
    param([string]$Title)
    Add-Content -LiteralPath $summaryPath -Value ''
    Add-Content -LiteralPath $summaryPath -Value ('=' * 72)
    Add-Content -LiteralPath $summaryPath -Value $Title
    Add-Content -LiteralPath $summaryPath -Value ('=' * 72)
}

function Add-CommandOutput {
    param(
        [string]$Title,
        [scriptblock]$Script
    )
    Add-Section $Title
    try {
        $value = & $Script | Out-String -Width 240
        if ([string]::IsNullOrWhiteSpace($value)) {
            Add-Content -LiteralPath $summaryPath -Value 'No information was returned.'
        }
        else {
            Add-Content -LiteralPath $summaryPath -Value $value.TrimEnd()
        }
    }
    catch {
        Add-Content -LiteralPath $summaryPath -Value ('ERROR: ' + $_.Exception.Message)
    }
}

@(
    'WINDOWS ACCOUNT, PASSWORD, AND BITLOCKER RECOVERY REPORT',
    ('Created: ' + (Get-Date)),
    ('Computer: ' + $computer),
    ('Run by: ' + [System.Security.Principal.WindowsIdentity]::GetCurrent().Name),
    '',
    'Safety boundaries:',
    '- This report does not dump passwords, password hashes, browser data, or BitLocker recovery passwords.',
    '- It records BitLocker protector identifiers and recovery locations so an authorized technician can match the correct key.',
    '- It does not bypass Windows authentication or BitLocker encryption.',
    '- Verify device ownership and authorization before changing any account or retrieving a LAPS credential.'
) | Set-Content -LiteralPath $summaryPath -Encoding UTF8

Add-CommandOutput 'CURRENT WINDOWS AND JOIN STATUS' {
    $cs = Get-CimInstance Win32_ComputerSystem
    [pscustomobject]@{
        CurrentIdentity = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
        ComputerName    = $env:COMPUTERNAME
        DomainOrWorkgroup = $cs.Domain
        PartOfDomain    = $cs.PartOfDomain
        Manufacturer    = $cs.Manufacturer
        Model           = $cs.Model
    } | Format-List
}

Add-CommandOutput 'MICROSOFT ENTRA / WORKPLACE JOIN STATUS' {
    if (Get-Command dsregcmd.exe -ErrorAction SilentlyContinue) {
        & dsregcmd.exe /status
    }
    else {
        'dsregcmd.exe is unavailable.'
    }
}

Add-CommandOutput 'LOCAL WINDOWS ACCOUNTS' {
    Get-CimInstance Win32_UserAccount -Filter "LocalAccount=True" |
        Select-Object Name, FullName, Disabled, Lockout, PasswordRequired, PasswordExpires, SID |
        Format-Table -AutoSize
}

Add-CommandOutput 'LOCAL ADMINISTRATORS GROUP MEMBERSHIP' {
    if (Get-Command Get-LocalGroupMember -ErrorAction SilentlyContinue) {
        Get-LocalGroupMember -Group 'Administrators' |
            Select-Object Name, ObjectClass, PrincipalSource, SID |
            Format-Table -AutoSize
    }
    else {
        & net.exe localgroup Administrators
    }
}

Add-CommandOutput 'BITLOCKER VOLUME STATUS' {
    if (Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue) {
        Get-BitLockerVolume |
            Select-Object MountPoint, VolumeType, VolumeStatus, ProtectionStatus, EncryptionPercentage, EncryptionMethod, LockStatus |
            Format-Table -AutoSize
    }
    else {
        & manage-bde.exe -status
    }
}

Add-CommandOutput 'BITLOCKER KEY PROTECTOR IDENTIFIERS (NO RECOVERY PASSWORDS)' {
    if (Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue) {
        $protectorRows = foreach ($volume in Get-BitLockerVolume) {
            foreach ($protector in @($volume.KeyProtector)) {
                [pscustomobject]@{
                    MountPoint       = $volume.MountPoint
                    KeyProtectorType = $protector.KeyProtectorType
                    KeyProtectorId   = $protector.KeyProtectorId
                }
            }
        }
        $protectorRows | Format-Table -AutoSize
    }
    else {
        & manage-bde.exe -protectors -get $env:SystemDrive
    }
}

Add-CommandOutput 'TPM AND SECURE BOOT STATUS' {
    $result = [ordered]@{}
    if (Get-Command Get-Tpm -ErrorAction SilentlyContinue) {
        $tpm = Get-Tpm
        $result.TpmPresent = $tpm.TpmPresent
        $result.TpmReady = $tpm.TpmReady
        $result.TpmEnabled = $tpm.TpmEnabled
        $result.TpmActivated = $tpm.TpmActivated
        $result.TpmOwned = $tpm.TpmOwned
    }
    else {
        $result.TpmStatus = 'Get-Tpm is unavailable.'
    }
    try {
        $result.SecureBootEnabled = Confirm-SecureBootUEFI -ErrorAction Stop
    }
    catch {
        $result.SecureBootStatus = $_.Exception.Message
    }
    [pscustomobject]$result | Format-List
}

Add-CommandOutput 'WINDOWS RECOVERY ENVIRONMENT STATUS' {
    & reagentc.exe /info
}

Add-CommandOutput 'WINDOWS LAPS READINESS (NO PASSWORD RETRIEVAL)' {
    $module = Get-Module -ListAvailable -Name LAPS | Sort-Object Version -Descending | Select-Object -First 1
    $policyPath = 'HKLM:\SOFTWARE\Microsoft\Policies\LAPS'
    [pscustomobject]@{
        LapsModuleAvailable = [bool]$module
        LapsModuleVersion   = if ($module) { $module.Version.ToString() } else { $null }
        PolicyRegistryPath  = $policyPath
        PolicyPathExists    = Test-Path $policyPath
    } | Format-List
    if (Test-Path $policyPath) {
        Get-ItemProperty -Path $policyPath | Format-List
    }
}

Add-CommandOutput 'RECENT WINDOWS LAPS EVENTS' {
    $logName = 'Microsoft-Windows-LAPS/Operational'
    try {
        Get-WinEvent -LogName $logName -MaxEvents 25 -ErrorAction Stop |
            Select-Object TimeCreated, Id, LevelDisplayName, Message |
            Format-List
    }
    catch {
        'The Windows LAPS operational log is unavailable or contains no readable events.'
    }
}

Add-CommandOutput 'POSSIBLE SAVED BITLOCKER RECOVERY-KEY FILE LOCATIONS' {
    $userPaths = New-Object System.Collections.Generic.List[string]
    foreach ($candidate in @(
        [Environment]::GetFolderPath('Desktop'),
        [Environment]::GetFolderPath('MyDocuments'),
        $env:OneDrive,
        $env:OneDriveCommercial
    )) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            [void]$userPaths.Add($candidate)
        }
    }

    $removablePaths = New-Object System.Collections.Generic.List[string]
    try {
        Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=2' |
            Where-Object { $_.DeviceID } |
            ForEach-Object { [void]$removablePaths.Add(($_.DeviceID + '\')) }
    }
    catch {}

    $found = foreach ($path in ($userPaths | Select-Object -Unique)) {
        Get-ChildItem -LiteralPath $path -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match 'BitLocker.*Recovery.*Key|Recovery.*Key.*BitLocker' } |
            Select-Object FullName, Length, LastWriteTime
    }
    $removableFound = foreach ($path in ($removablePaths | Select-Object -Unique)) {
        Get-ChildItem -LiteralPath $path -File -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match 'BitLocker.*Recovery.*Key|Recovery.*Key.*BitLocker' } |
            Select-Object FullName, Length, LastWriteTime
    }
    $found += $removableFound
    if ($found) {
        $found | Sort-Object FullName -Unique | Format-Table -AutoSize
    }
    else {
        'No likely BitLocker recovery-key text files were found in the current user folders or connected removable drives.'
    }
}

Add-Section 'SUPPORTED RECOVERY LOCATIONS AND NEXT STEPS'
@(
    'Microsoft account recovery keys: https://aka.ms/myrecoverykey',
    'Work or school recovery keys:    https://aka.ms/aadrecoverykey',
    'Microsoft account password reset: https://account.live.com/password/reset',
    'Work or school password reset:    https://passwordreset.microsoftonline.com/',
    '',
    'Recommended order:',
    '1. Record the first eight characters of the BitLocker recovery-key ID shown on the recovery screen.',
    '2. Match that ID against the authorized Microsoft, Entra ID, Active Directory, printed, file, or USB backup.',
    '3. For a local Windows account, use configured security questions or a previously created password-reset disk.',
    '4. For a managed device, use the organization''s approved LAPS or service-desk workflow.',
    '5. Use Reset this PC only after backups and recovery-key availability are confirmed.'
) | Add-Content -LiteralPath $summaryPath

# Save a separate hotfix and build inventory useful for defensive BitLocker/WinRE review.
try {
    Get-ComputerInfo -Property WindowsProductName, WindowsVersion, OsBuildNumber, OsArchitecture, BiosFirmwareType |
        Format-List | Out-File -LiteralPath (Join-Path $reportDir 'Windows_Build.txt') -Encoding UTF8 -Width 240
}
catch {
    & cmd.exe /c ver | Out-File -LiteralPath (Join-Path $reportDir 'Windows_Build.txt') -Encoding UTF8
}
try {
    Get-HotFix | Sort-Object InstalledOn -Descending |
        Select-Object HotFixID, Description, InstalledBy, InstalledOn |
        Export-Csv -LiteralPath (Join-Path $reportDir 'Installed_Hotfixes.csv') -NoTypeInformation -Encoding UTF8
}
catch {}

Write-Output $summaryPath
