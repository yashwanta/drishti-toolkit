[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$ComputerName
)

$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'Authorized Windows LAPS Retrieval'
Clear-Host
Write-Host 'AUTHORIZED WINDOWS LAPS RETRIEVAL'
Write-Host ('=' * 64)
Write-Host 'This screen may display a privileged local-administrator password.'
Write-Host 'Use only for an authorized device. Nothing is written to toolkit logs.'
Write-Host ''

try {
    $module = Get-Module -ListAvailable -Name LAPS | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $module) {
        throw 'The Windows LAPS PowerShell module is unavailable on this computer.'
    }

    Import-Module LAPS -ErrorAction Stop
    $result = Get-LapsADPassword -Identity $ComputerName -AsPlainText -ErrorAction Stop
    if (-not $result) {
        throw 'Active Directory returned no Windows LAPS record for the requested computer.'
    }

    $result | Select-Object ComputerName, Account, Password, ExpirationTimestamp, DecryptionStatus, AuthorizedDecryptor | Format-List
    Write-Host ''
    Write-Host 'Record the credential only in the approved password-management or ticketing system.'
    Write-Host 'Close this window as soon as the authorized task is complete.'
    Read-Host 'Press Enter to clear the screen and close' | Out-Null
    Clear-Host
    exit 0
}
catch {
    Write-Host ''
    Write-Error $_.Exception.Message
    Read-Host 'Press Enter to close' | Out-Null
    Clear-Host
    exit 1
}
