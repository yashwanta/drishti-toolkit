# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Unlock a BitLocker volume in place using a recovery password or key file.

.DESCRIPTION
    For recovering data off an encrypted drive when you HAVE the recovery
    material - retrieved from Active Directory, Entra ID, an MDM, a saved key
    file, or the escrow the Drishti Recovery module checks for. It does not
    break, guess, or bypass anything: without a valid key this script cannot
    unlock a volume, by design and by cryptography.

    Built for WinPE and the recovery console, where the graphical toolkit
    cannot run. It leans on manage-bde.exe rather than the BitLocker
    PowerShell module, because manage-bde is present in WinPE and the cmdlets
    frequently are not.

    Unlock is the point: it mounts the volume and decrypts on the fly as files
    are read, so a 10 TB drive is readable immediately with nothing copied.

.PARAMETER Drive
    The drive letter to unlock, e.g. D: - if omitted, the script lists every
    locked BitLocker volume it can see and asks.

.PARAMETER RecoveryPassword
    The 48-digit recovery password, groups separated by hyphens.

.PARAMETER RecoveryKeyFile
    Path to a .BEK recovery key file, as an alternative to the password.

.PARAMETER Password
    A user passphrase protector, if the volume was protected with one.

.EXAMPLE
    .\Unlock-BitLocker.ps1 -Drive D: -RecoveryPassword 111111-222222-...-888888

.EXAMPLE
    .\Unlock-BitLocker.ps1 -Drive E: -RecoveryKeyFile X:\keys\E.BEK

.NOTES
    This unlocks for the current session only. It does not remove BitLocker,
    change protectors, or alter escrow. When the machine reboots the volume is
    locked again - which is correct: recovering data should not silently strip
    protection off someone's disk.
#>
[CmdletBinding(DefaultParameterSetName = 'Password')]
param(
    [string]$Drive,

    [Parameter(ParameterSetName = 'Password')]
    [string]$RecoveryPassword,

    [Parameter(ParameterSetName = 'KeyFile')]
    [string]$RecoveryKeyFile,

    [Parameter(ParameterSetName = 'Passphrase')]
    [string]$Password,

    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'

function Write-Head { param([string]$T) if (-not $Quiet) { Write-Host ''; Write-Host "=== $T ===" -ForegroundColor Cyan } }
function Write-Ok   { param([string]$T) Write-Host $T -ForegroundColor Green }
function Write-Warn { param([string]$T) Write-Host $T -ForegroundColor Yellow }
function Write-Err  { param([string]$T) Write-Host $T -ForegroundColor Red }

$manageBde = Join-Path $env:SystemRoot 'System32\manage-bde.exe'
if (-not (Test-Path $manageBde)) {
    # WinPE sometimes exposes it only on PATH.
    $manageBde = 'manage-bde.exe'
}

function Invoke-ManageBde {
    param([string[]]$Arguments)
    $out = & $manageBde @Arguments 2>&1 | Out-String
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $out.Trim() }
}

function Get-BitLockerVolumes {
    <#
        Parses "manage-bde -status" into one object per volume.

        manage-bde output is the only enumeration that works everywhere WinPE
        included, so it is scraped rather than using Get-BitLockerVolume.
    #>
    $res = Invoke-ManageBde -Arguments @('-status')
    $volumes = @()
    $current = $null

    foreach ($line in ($res.Output -split "`r?`n")) {
        $volMatch = [regex]::Match($line, '^\s*Volume\s+([A-Za-z]):')
        if ($volMatch.Success) {
            if ($current) { $volumes += $current }
            $current = [ordered]@{ Drive = ($volMatch.Groups[1].Value + ':'); Conversion = ''; Protection = ''; LockStatus = '' }
            continue
        }
        if (-not $current) { continue }

        $kv = [regex]::Match($line, '^\s*(Conversion Status|Protection Status|Lock Status):\s*(.+?)\s*$')
        if ($kv.Success) {
            switch ($kv.Groups[1].Value) {
                'Conversion Status' { $current.Conversion = $kv.Groups[2].Value }
                'Protection Status' { $current.Protection = $kv.Groups[2].Value }
                'Lock Status'       { $current.LockStatus = $kv.Groups[2].Value }
            }
        }
    }
    if ($current) { $volumes += $current }
    return $volumes
}

Write-Head 'BitLocker unlock helper'
if (-not $Quiet) {
    Write-Host 'Unlocks a volume you have the recovery material for. It cannot recover a key you do not have.'
}

# --- Enumerate, and let the user pick if no drive was named ----------------
$volumes = @()
try { $volumes = @(Get-BitLockerVolumes) } catch {
    Write-Err "Could not query BitLocker status: $($_.Exception.Message)"
    Write-Warn 'In WinPE this usually means the BitLocker optional component is missing from the boot image.'
    Write-Warn 'Rebuild the WinPE media with WinPE-SecureStartup added (it pulls in manage-bde and the BitLocker driver).'
    exit 1
}

if ($volumes.Count -gt 0 -and -not $Quiet) {
    Write-Head 'BitLocker volumes seen'
    $volumes | ForEach-Object {
        $tag = if ($_.LockStatus -match 'Locked') { '[LOCKED]' } else { '[unlocked]' }
        $colour = if ($_.LockStatus -match 'Locked') { 'Yellow' } else { 'Green' }
        Write-Host ("  {0,-4} {1,-11} {2}  {3}" -f $_.Drive, $tag, $_.Protection, $_.Conversion) -ForegroundColor $colour
    }
}

if (-not $Drive) {
    $locked = @($volumes | Where-Object { $_.LockStatus -match 'Locked' })
    if ($locked.Count -eq 0) {
        Write-Ok 'No locked BitLocker volumes to unlock.'
        exit 0
    }
    if ($locked.Count -eq 1) {
        $Drive = $locked[0].Drive
        Write-Host ("Selecting the only locked volume: {0}" -f $Drive)
    } else {
        $Drive = Read-Host 'Which drive letter should I unlock (e.g. D:)'
    }
}

if ($Drive -notmatch ':$') { $Drive = $Drive.TrimEnd(':') + ':' }

# --- Prompt for material if none was supplied ------------------------------
if (-not $RecoveryPassword -and -not $RecoveryKeyFile -and -not $Password) {
    Write-Head 'How is this volume protected?'
    Write-Host '  1. 48-digit recovery password (from AD, Entra, Intune, MS account, or a printout)'
    Write-Host '  2. Recovery key file (.BEK)'
    Write-Host '  3. A passphrase you know'
    $choice = Read-Host 'Choose 1, 2 or 3'
    switch ($choice) {
        '1' { $RecoveryPassword = Read-Host 'Recovery password (48 digits, groups separated by hyphens)' }
        '2' { $RecoveryKeyFile  = Read-Host 'Full path to the .BEK file' }
        '3' { $Password         = Read-Host 'Passphrase' }
        default { Write-Err 'No protector chosen.'; exit 1 }
    }
}

# --- Unlock ----------------------------------------------------------------
Write-Head ("Unlocking {0}" -f $Drive)

$args = @('-unlock', $Drive)
if ($RecoveryPassword) {
    $clean = ($RecoveryPassword -replace '[^0-9\-]', '').Trim()
    # Accept the password with or without hyphens; manage-bde wants hyphens.
    if ($clean -notmatch '-' -and $clean.Length -eq 48) {
        $clean = ($clean -split '(.{6})' | Where-Object { $_ }) -join '-'
    }
    $args += @('-RecoveryPassword', $clean)
} elseif ($RecoveryKeyFile) {
    if (-not (Test-Path -LiteralPath $RecoveryKeyFile)) { Write-Err "Key file not found: $RecoveryKeyFile"; exit 1 }
    $args += @('-RecoveryKey', $RecoveryKeyFile)
} elseif ($Password) {
    $args += @('-Password', $Password)
}

$result = Invoke-ManageBde -Arguments $args

if ($result.Output -match 'successfully unlocked' -or $result.ExitCode -eq 0) {
    Write-Ok ("{0} is unlocked." -f $Drive)
    Write-Host ''
    Write-Host 'The volume is mounted and readable now. BitLocker decrypts on the fly as you read,'
    Write-Host 'so there is no need to copy or move the data first - browse it in place.'
    Write-Host ''
    Write-Host 'To read it from a mapped path, or to copy selectively:'
    Write-Host ("  dir {0}\" -f $Drive)
    Write-Host ("  robocopy {0}\ <destination> /E /COPY:DAT /R:1 /W:1   # only if you must move it" -f $Drive)
    Write-Host ''
    Write-Warn 'This unlock lasts until reboot. It has NOT removed BitLocker or changed any protector.'
    exit 0
}

Write-Err ("Unlock failed (exit {0})." -f $result.ExitCode)
Write-Host $result.Output
Write-Host ''

if ($result.Output -match 'password is not valid|could not be validated|invalid') {
    Write-Warn 'That recovery material did not match this volume. The 48-digit password is tied to ONE'
    Write-Warn 'specific volume - a key from a different machine or a different drive will not work.'
    Write-Warn 'Confirm you pulled the key for THIS volume by its recovery-key ID:'
    Write-Host  ("  {0} -protectors -get {1}" -f 'manage-bde', $Drive)
    Write-Host  'Match the "ID:" shown there against the identifier recorded with the key in AD/Entra.'
}
exit 1
