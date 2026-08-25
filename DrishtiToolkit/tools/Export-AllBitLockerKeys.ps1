# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Exports every escrowed BitLocker recovery key in the directory, with the
    key ID, the computer it belongs to, and when it was escrowed.

.DESCRIPTION
    You do not need to know the device name. This walks the WHOLE domain for
    msFVE-RecoveryInformation objects and lists all of them, so you can match
    the recovery key ID read off a locked drive against the full set - or just
    keep the export as the key record that clearly never existed.

    Migrated objects can end up in unexpected places, so this deliberately
    searches from the domain root and includes the usual landing zones: old
    OUs, the Computers container, disabled-object OUs, and LostAndFound, where
    objects orphaned during a migration frequently come to rest.

    Read-only.

.PARAMETER MatchKeyId
    Optional. Highlight the row whose key ID matches this value (the GUID from
    BitLocker-KeyHunt.ps1). Everything is still exported; this just flags the hit.

.PARAMETER CsvPath
    Optional. Write the full result to a CSV as well as the screen.

.NOTES
    RODC WARNING. A read-only domain controller does NOT hold BitLocker
    recovery passwords - msFVE-RecoveryPassword is a secret attribute and is in
    the RODC filtered attribute set, so it is stripped from RODC replicas. If
    the only DC you can reach is the RODC, the objects may appear with an EMPTY
    password. You must query a WRITABLE domain controller, or restore a
    writable DC's system-state backup into an isolated VM and query that.

    Needs RSAT (the AD module) and rights to read msFVE-RecoveryPassword.
#>
[CmdletBinding()]
param(
    [string]$MatchKeyId,
    [string]$CsvPath
)

$ErrorActionPreference = 'Stop'
function Head { param($T) Write-Host ''; Write-Host "=== $T ===" -ForegroundColor Cyan }

try { Import-Module ActiveDirectory -ErrorAction Stop }
catch { Write-Host 'AD module missing. Install RSAT: Active Directory Domain Services.' -ForegroundColor Red; exit 1 }

$domain = Get-ADDomain
Head 'Directory'
Write-Host ("  Domain : {0}" -f $domain.DNSRoot)

# Warn if we are talking to an RODC - it will not have the passwords.
try {
    $dc = Get-ADDomainController -Discover -ErrorAction Stop
    if ($dc.IsReadOnly) {
        Write-Host ''
        Write-Host '  WARNING: the reachable domain controller is READ-ONLY (RODC).' -ForegroundColor Red
        Write-Host '  RODCs do not store BitLocker recovery passwords. Passwords below may be blank.' -ForegroundColor Red
        Write-Host '  Point this at a writable DC:  -Server <writableDC>  (edit the script) or run there.' -ForegroundColor Yellow
    } else {
        Write-Host ("  DC     : {0} (writable)" -f $dc.HostName)
    }
} catch { }

Head 'Searching the whole domain for escrowed BitLocker keys'
Write-Host '  (this includes old OUs, Computers, disabled-object OUs and LostAndFound)'

$objects = Get-ADObject -LDAPFilter '(objectClass=msFVE-RecoveryInformation)' `
                        -SearchBase $domain.DistinguishedName `
                        -SearchScope Subtree `
                        -Properties 'msFVE-RecoveryPassword', 'whenCreated', 'distinguishedName' `
                        -ErrorAction SilentlyContinue

if (-not $objects) {
    Write-Host ''
    Write-Host '  No msFVE-RecoveryInformation objects found in this domain.' -ForegroundColor Yellow
    Write-Host '  Meanings, in order of likelihood:' -ForegroundColor Yellow
    Write-Host '    - You are querying an RODC (see the warning above). Use a writable DC.'
    Write-Host '    - Your account cannot read the secret attribute. Try as Domain Admin.'
    Write-Host '    - The objects are only in the RETIRED domain. Restore its DC backup to a VM.'
    Write-Host '    - Escrow to AD was never configured on that old domain.'
    exit 0
}

$rows = @()
foreach ($obj in $objects) {
    # Object name is "<timestamp>{<GUID>}". Pull the GUID and the parent
    # computer (the object hangs directly off its computer object).
    $id = [regex]::Match($obj.Name, '\{([0-9A-Fa-f\-]+)\}')
    $keyId = if ($id.Success) { $id.Groups[1].Value } else { $obj.Name }

    $parent = ($obj.DistinguishedName -split ',', 2)[1]
    $computer = [regex]::Match($parent, '^CN=([^,]+)')
    $computerName = if ($computer.Success) { $computer.Groups[1].Value } else { $parent }

    $rows += [pscustomobject]@{
        Computer  = $computerName
        KeyId     = $keyId
        Escrowed  = $obj.whenCreated
        Password  = $obj.'msFVE-RecoveryPassword'
    }
}

$rows = $rows | Sort-Object Escrowed

Head ("Found {0} escrowed key(s)" -f $rows.Count)
foreach ($r in $rows) {
    $isMatch = $MatchKeyId -and ($r.KeyId -eq $MatchKeyId.Trim('{','}',' '))
    $colour = if ($isMatch) { 'Green' } elseif (-not $r.Password) { 'DarkGray' } else { 'White' }
    $flag = if ($isMatch) { '  <<< MATCHES YOUR DRIVE' } else { '' }
    Write-Host ("  {0,-20} {1,-38} {2:yyyy-MM-dd}{3}" -f $r.Computer, $r.KeyId, $r.Escrowed, $flag) -ForegroundColor $colour
    if ($isMatch) {
        Write-Host ("      RECOVERY PASSWORD: {0}" -f $r.Password) -ForegroundColor Green
    }
}

$blank = @($rows | Where-Object { -not $_.Password }).Count
if ($blank -gt 0) {
    Write-Host ''
    Write-Host ("  {0} object(s) came back with a BLANK password - almost certainly the RODC filter." -f $blank) -ForegroundColor Yellow
    Write-Host '  Re-run against a writable DC to get those passwords.' -ForegroundColor Yellow
}

if ($CsvPath) {
    $rows | Export-Csv -LiteralPath $CsvPath -NoTypeInformation -Encoding UTF8
    Write-Host ''
    Write-Host ("  Full export written to {0}" -f $CsvPath) -ForegroundColor Green
    Write-Host '  Treat that file as secret - it contains recovery passwords.' -ForegroundColor Yellow
}

if (-not $MatchKeyId) {
    Write-Host ''
    Write-Host '  Next: run BitLocker-KeyHunt.ps1 on the drive to get its key ID, then re-run this' -ForegroundColor Cyan
    Write-Host '  with  -MatchKeyId <that GUID>  to highlight the exact row.' -ForegroundColor Cyan
}
