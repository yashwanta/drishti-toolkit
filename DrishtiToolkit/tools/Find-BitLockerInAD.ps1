# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Searches Active Directory for escrowed BitLocker recovery passwords.

.DESCRIPTION
    On a domain that had the standard BitLocker GPO, every encrypted machine's
    recovery password was written to its computer object as an
    msFVE-RecoveryInformation child object. That data does not expire, so a
    machine encrypted a decade ago still has its key in AD today - provided
    the object, or a restorable backup of the domain, still exists.

    Run it against the CURRENT domain first. If the old forest was upgraded in
    place rather than replaced, the old computer objects may still be present.
    If the old domain was retired, restore a domain controller system-state
    backup into an isolated VM and run this against that.

    Read-only. It queries the directory; it changes nothing.

.PARAMETER ComputerName
    The name of the machine the drive belonged to, if you know it. Accepts a
    partial name with wildcards. Omit to dump every escrowed key in the domain.

.PARAMETER KeyId
    A specific recovery-key ID (from BitLocker-KeyHunt.ps1). The surest match:
    it finds the exact key for this volume regardless of the machine name.

.EXAMPLE
    .\Find-BitLockerInAD.ps1 -KeyId 3f2504e0-4f89-11d3-9a0c-0305e82c3301

.EXAMPLE
    .\Find-BitLockerInAD.ps1 -ComputerName "CAD-*"

.NOTES
    Needs the AD PowerShell module (RSAT), and an account with permission to
    read msFVE-RecoveryInformation. Domain Admins can by default; delegated
    read is common. If you can see the objects but not the passwords, you have
    the first permission but not the second - ask whoever owns AD to grant
    "read msFVE-RecoveryInformation" or run it as a suitably privileged account.
#>
[CmdletBinding()]
param(
    [string]$ComputerName = '*',
    [string]$KeyId
)

$ErrorActionPreference = 'Stop'

function Head { param($T) Write-Host ''; Write-Host "=== $T ===" -ForegroundColor Cyan }

try {
    Import-Module ActiveDirectory -ErrorAction Stop
} catch {
    Write-Host 'The Active Directory module is not available.' -ForegroundColor Red
    Write-Host 'Install RSAT: Settings > Optional features > "RSAT: Active Directory Domain Services".' -ForegroundColor Yellow
    exit 1
}

Head 'Domain being searched'
try {
    $domain = Get-ADDomain
    Write-Host ("  {0}  ({1})" -f $domain.DNSRoot, $domain.DistinguishedName)
} catch {
    Write-Host "Could not reach a domain: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Run this on a machine joined to (or a DC of) the domain that held the old objects.' -ForegroundColor Yellow
    exit 1
}

# --- Direct key-ID search: the exact-match path ----------------------------
if ($KeyId) {
    $clean = $KeyId.Trim('{', '}', ' ')
    Head ("Searching for recovery key ID {0}" -f $clean)

    $found = Get-ADObject -LDAPFilter ("(&(objectClass=msFVE-RecoveryInformation)(name=*{{{0}}}))" -f $clean) `
                          -Properties 'msFVE-RecoveryPassword', 'whenCreated', 'distinguishedName' `
                          -ErrorAction SilentlyContinue

    if (-not $found) {
        # The GUID is embedded in the object name after the timestamp; try a
        # looser contains match in case the brace format differs.
        $found = Get-ADObject -LDAPFilter ("(&(objectClass=msFVE-RecoveryInformation)(name=*{0}*))" -f $clean) `
                              -Properties 'msFVE-RecoveryPassword', 'whenCreated', 'distinguishedName' `
                              -ErrorAction SilentlyContinue
    }

    if ($found) {
        foreach ($obj in $found) {
            Write-Host ''
            Write-Host ("  Computer object : {0}" -f ($obj.DistinguishedName -replace '^.*?,(CN=.*)$','$1')) -ForegroundColor Green
            Write-Host ("  Escrowed        : {0}" -f $obj.whenCreated)
            Write-Host ("  RECOVERY KEY    : {0}" -f $obj.'msFVE-RecoveryPassword') -ForegroundColor White
        }
        Write-Host ''
        Write-Host 'Use that 48-digit password with Unlock-BitLocker.ps1.' -ForegroundColor Green
    } else {
        Write-Host '  No object with that key ID in this domain.' -ForegroundColor Yellow
        Write-Host '  If the old domain was separate, this is expected - restore its DC backup and re-run.'
    }
    return
}

# --- By computer name, or everything --------------------------------------
Head ("Computers matching '{0}' that have escrowed keys" -f $ComputerName)

$computers = Get-ADComputer -Filter ("Name -like '{0}'" -f $ComputerName) -Properties 'whenCreated' -ErrorAction SilentlyContinue
if (-not $computers) {
    Write-Host '  No matching computer objects.' -ForegroundColor Yellow
    Write-Host '  Try a wildcard, or search by -KeyId instead (it does not depend on the name).'
    return
}

$total = 0
foreach ($comp in $computers) {
    $keys = Get-ADObject -Filter "objectClass -eq 'msFVE-RecoveryInformation'" `
                         -SearchBase $comp.DistinguishedName `
                         -Properties 'msFVE-RecoveryPassword', 'whenCreated' -ErrorAction SilentlyContinue
    if (-not $keys) { continue }

    Write-Host ''
    Write-Host ("  {0}   (object created {1:yyyy-MM-dd})" -f $comp.Name, $comp.whenCreated) -ForegroundColor Green
    foreach ($k in @($keys)) {
        $total++
        $id = [regex]::Match($k.Name, '\{([0-9A-Fa-f\-]+)\}')
        Write-Host ("    key ID  : {0}" -f $(if ($id.Success) { $id.Groups[1].Value } else { $k.Name }))
        Write-Host ("    escrowed: {0}" -f $k.whenCreated)
        Write-Host ("    PASSWORD: {0}" -f $k.'msFVE-RecoveryPassword') -ForegroundColor White
    }
}

Head 'Summary'
if ($total -eq 0) {
    Write-Host '  No escrowed BitLocker keys found on the matching objects.' -ForegroundColor Yellow
    Write-Host '  Either these objects predate the escrow GPO, the objects belong to the retired'
    Write-Host '  domain rather than this one, or your account cannot read msFVE-RecoveryPassword.'
} else {
    Write-Host ("  Found {0} escrowed key(s). Match the key ID to your locked drive and unlock it." -f $total) -ForegroundColor Green
}
