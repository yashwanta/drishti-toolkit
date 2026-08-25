# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Gathers everything a locked BitLocker volume can tell you WITHOUT the key,
    to help locate the key that was almost certainly saved somewhere.

.DESCRIPTION
    This does not, and cannot, unlock anything. It reads the metadata that is
    visible on a locked volume - the recovery-key IDs, the protector types,
    and the identifiers you match against a directory record - so you know
    exactly what you are looking for and where it would have been stored.

    The single most useful thing it produces is the RECOVERY KEY ID of each
    protector. That GUID is what a recovery password is filed under in Active
    Directory and Entra ID, so it turns "somewhere there might be a key" into
    "find the object with this exact ID".

.NOTES
    Run it against the drive in a dock on a working machine, or in WinPE.
    Nothing here changes the volume.
#>
[CmdletBinding()]
param([string]$Drive)

$ErrorActionPreference = 'Continue'
$manageBde = Join-Path $env:SystemRoot 'System32\manage-bde.exe'
if (-not (Test-Path $manageBde)) { $manageBde = 'manage-bde.exe' }

function Head { param($T) Write-Host ''; Write-Host "=== $T ===" -ForegroundColor Cyan }

Head 'All BitLocker volumes on this system'
& $manageBde -status 2>&1 | Out-String | Write-Host

if (-not $Drive) {
    $Drive = Read-Host 'Which drive letter to inspect (e.g. D:)'
}
if ($Drive -notmatch ':$') { $Drive = $Drive.TrimEnd(':') + ':' }

Head ("Protectors on {0} - THIS is what you search for" -f $Drive)
$prot = & $manageBde -protectors -get $Drive 2>&1 | Out-String
Write-Host $prot

Head 'What each protector means for recovery'
if ($prot -match 'Numerical Password') {
    Write-Host '  [GOOD] A Numerical Password protector exists.' -ForegroundColor Green
    Write-Host '         The 48-digit recovery password was created. If it was ever escrowed,'
    Write-Host '         it is filed under the ID shown above. Search AD / Entra for that ID.'
}
if ($prot -match 'TPM') {
    Write-Host '  [INFO] A TPM protector exists.' -ForegroundColor Yellow
    Write-Host '         This volume auto-unlocked on its original machine. If that machine still'
    Write-Host '         exists and boots, the volume may auto-unlock there with no password needed.'
}
if ($prot -match 'External Key') {
    Write-Host '  [INFO] An External Key (.BEK) protector exists.' -ForegroundColor Yellow
    Write-Host '         Look for a .BEK file - on a USB stick, in the IT share, or in'
    Write-Host '         %SystemRoot%\System32\Recovery on the machine this drive belonged to.'
}
if ($prot -match 'Password') {
    Write-Host '  [INFO] A Passphrase protector exists.' -ForegroundColor Yellow
    Write-Host '         Someone chose a passphrase. Ask around, and check the IT password vault.'
}
if ($prot -match 'Auto Unlock|Automatic') {
    Write-Host '  [GOOD] Auto-unlock is configured.' -ForegroundColor Green
    Write-Host '         The unlock key is stored on the ORIGINAL HOST machine at'
    Write-Host '         %SystemRoot%\System32\Recovery. If that machine survives, the key is there.'
}

Head 'Recovery key IDs to match against a directory record'
foreach ($m in [regex]::Matches($prot, 'ID:\s*\{([0-9A-Fa-f\-]+)\}')) {
    Write-Host ("  {0}" -f $m.Groups[1].Value) -ForegroundColor White
}

Head 'If this system is domain or Entra joined, check here too'
try {
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    Write-Host ("  Domain / workgroup : {0}" -f $cs.Domain)
    Write-Host ("  Domain joined      : {0}" -f $cs.PartOfDomain)
} catch { }
& (Join-Path $env:SystemRoot 'System32\dsregcmd.exe') /status 2>&1 |
    Select-String 'AzureAdJoined|DomainJoined|TenantName' | ForEach-Object { Write-Host ("  {0}" -f $_.Line.Trim()) }

Head 'Next steps'
Write-Host '  1. Copy the recovery key ID(s) above.'
Write-Host '  2. In Active Directory: find the original computer object, BitLocker Recovery tab,'
Write-Host '     and match the ID. (Needs the BitLocker AD password-viewer RSAT feature.)'
Write-Host '  3. In Entra ID: entra.microsoft.com > Devices > the device > BitLocker keys.'
Write-Host '  4. In Intune: Devices > the device > Recovery keys.'
Write-Host '  5. On the ORIGINAL host machine, if it exists: manage-bde -protectors -get <vol>'
Write-Host '     prints the password directly, and auto-unlock keys live in System32\Recovery.'
Write-Host ''
Write-Host '  Note the ID is per-volume: a key from a different drive will NOT be this one.' -ForegroundColor Yellow
