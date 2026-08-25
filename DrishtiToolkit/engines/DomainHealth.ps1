# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Domain and Entra health: whether this machine's identity still works.

.DESCRIPTION
    Covers the ways a joined machine loses its relationship with the directory
    while continuing to look fine at the sign-in screen:

      * Secure channel   - the machine account password relationship with the
                           domain. When this breaks, the user sees "the trust
                           relationship between this workstation and the
                           primary domain failed" and nothing else works.
      * Clock            - Kerberos rejects tickets outside a five minute skew,
                           so a drifting clock presents as authentication
                           failures with no mention of time anywhere.
      * Join state       - domain, Entra, hybrid, or registered, and whether a
                           hybrid join actually completed both halves.
      * Group Policy     - whether policy is still being applied, and what has
                           been failing to apply.
      * MDM enrolment    - whether management is attached and reporting.

.NOTES
    HYBRID JOIN IS WHERE THE INTERESTING FAILURES LIVE.

    A machine can be domain joined and working, with the Entra half of a
    hybrid join silently broken for months. Everything on-premises keeps
    functioning, so nobody notices until conditional access starts refusing
    cloud resources - at which point the symptom (Office asking for a password
    repeatedly) looks nothing like the cause.

    dsregcmd reports both halves, so this module reads them together and says
    plainly when one is missing.

    Read-only. Repairing a secure channel resets a machine account password,
    which is a directory operation with consequences beyond this machine, so
    it is deliberately not offered here.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ResultPath,
    [ValidateRange(1, 90)][int]$Days = 14,
    [string]$ConfigPath,
    [string]$LedgerPath,
    [string]$Session
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'SilentlyContinue'

. (Join-Path $PSScriptRoot '_Common.ps1')

function Get-DsRegStatus {
    <#
        Parses dsregcmd /status into a flat name/value map.

        The output is sectioned and aligned with " : " separators. Keys repeat
        across sections in some builds, so later values win - acceptable here
        because the keys this module reads are unique.
    #>
    $map = @{}
    $result = Invoke-Native -FilePath (Join-Path $env:WINDIR 'System32\dsregcmd.exe') -Arguments @('/status')
    if (-not $result.Success -and -not $result.Output) { return $map }

    foreach ($line in ($result.Output -split "`r?`n")) {
        $match = [regex]::Match($line, '^\s*([A-Za-z][A-Za-z0-9 _\-\(\)]*?)\s*:\s*(.+?)\s*$')
        if ($match.Success) {
            $map[$match.Groups[1].Value.Trim()] = $match.Groups[2].Value.Trim()
        }
    }
    return $map
}

function Get-DsRegFlag {
    param([hashtable]$Map, [string]$Name)
    if (-not $Map.ContainsKey($Name)) { return $null }
    return ("$($Map[$Name])".Trim().ToUpper() -eq 'YES')
}

try {
    Initialize-Module -Name 'DomainHealth' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    $since = (Get-Date).AddDays(-$Days)

    # =====================================================================
    # Join state
    # =====================================================================
    Write-Progress-Line -Percent 12 -Message 'Reading device join state'

    $cs = @(Get-CimSafe -ClassName 'Win32_ComputerSystem')
    $partOfDomain = $false
    $domainName   = ''
    if ($cs.Count -gt 0) {
        $partOfDomain = [bool](Get-Prop $cs[0] 'PartOfDomain' $false)
        $domainName   = "$(Get-Prop $cs[0] 'Domain')"
    }

    $dsreg = Get-DsRegStatus
    $azureJoined   = Get-DsRegFlag -Map $dsreg -Name 'AzureAdJoined'
    $domainJoined  = Get-DsRegFlag -Map $dsreg -Name 'DomainJoined'
    $workplaceJoin = Get-DsRegFlag -Map $dsreg -Name 'WorkplaceJoined'
    $prtPresent    = Get-DsRegFlag -Map $dsreg -Name 'AzureAdPrt'

    $tenantName = ''
    if ($dsreg.ContainsKey('TenantName')) { $tenantName = "$($dsreg['TenantName'])" }
    $mdmUrl = ''
    if ($dsreg.ContainsKey('MdmUrl')) { $mdmUrl = "$($dsreg['MdmUrl'])" }

    Set-Inventory -Key 'joinState' -Value ([ordered]@{
        partOfDomain   = $partOfDomain
        domain         = $domainName
        domainJoined   = "$domainJoined"
        azureAdJoined  = "$azureJoined"
        workplaceJoined = "$workplaceJoin"
        tenantName     = $tenantName
        mdmUrl         = $mdmUrl
        prtPresent     = "$prtPresent"
    })

    if (-not $partOfDomain -and $azureJoined -ne $true -and $workplaceJoin -ne $true) {
        Add-Finding -Id 'domainhealth.standalone' `
                    -Title 'This machine is not joined to any directory' -Severity 'info' `
                    -Summary 'Not domain joined, not Entra joined and not workplace joined.' `
                    -Remediation 'Nothing to check. The rest of this module applies only to managed devices.' `
                    -Tags @('enterprise')

        Complete-Module -ResultPath $ResultPath
        exit 0
    }

    # The quiet failure: on-premises works, the cloud half never completed.
    if ($domainJoined -eq $true -and $tenantName -and $azureJoined -ne $true) {
        Add-Finding -Id 'domainhealth.hybrid_join_incomplete' `
                    -Title 'Hybrid join has not completed' -Severity 'warning' `
                    -Summary ("The device is domain joined and a tenant is configured ({0}), but it is not registered with Entra ID." -f $tenantName) `
                    -Evidence @{
                        domainJoined  = "$domainJoined"
                        azureAdJoined = "$azureJoined"
                        tenantName    = $tenantName
                    } `
                    -Remediation 'Everything on-premises keeps working, which is why this goes unnoticed. Conditional access and cloud SSO will not, and the symptom users report is Office asking for a password over and over. Run "dsregcmd /debug /join" to see which step fails - usually the service connection point, the device object not syncing, or a proxy blocking the Entra endpoints.' `
                    -DocUrl 'https://learn.microsoft.com/entra/identity/devices/troubleshoot-hybrid-join-windows-current' `
                    -Tags @('enterprise', 'identity')
    }

    if (($azureJoined -eq $true -or $workplaceJoin -eq $true) -and $prtPresent -eq $false) {
        Add-Finding -Id 'domainhealth.no_prt' `
                    -Title 'No Primary Refresh Token' -Severity 'warning' `
                    -Summary 'The device is registered with Entra ID but the signed-in session has no PRT.' `
                    -Evidence @{ azureAdJoined = "$azureJoined"; workplaceJoined = "$workplaceJoin"; prt = "$prtPresent" } `
                    -Remediation 'The PRT is what provides single sign-on to cloud resources. Without it every application prompts separately and conditional access rules keyed to device state will not match. Signing out and back in usually reissues it; if it does not, the device certificate or the clock is the next thing to check.' `
                    -Tags @('enterprise', 'identity')
    }

    # =====================================================================
    # Secure channel
    # =====================================================================
    Write-Progress-Line -Percent 34 -Message 'Testing the domain secure channel'

    if ($partOfDomain) {
        # nltest rather than Test-ComputerSecureChannel: it fails fast when no
        # domain controller is reachable, where the cmdlet can sit for a long
        # time on a machine that is off the corporate network.
        $sc = Invoke-Native -FilePath (Join-Path $env:WINDIR 'System32\nltest.exe') `
                            -Arguments @(("/sc_query:{0}" -f $domainName))

        $channelOk = ($sc.Output -match 'Success')
        $noDc      = ($sc.Output -match 'ERROR_NO_LOGON_SERVERS|NO_SUCH_DOMAIN|could not find')

        Set-Inventory -Key 'secureChannel' -Value ([ordered]@{
            domain    = $domainName
            queryOk   = $channelOk
            output    = ($sc.Output -replace '\s+', ' ')
        })

        if ($noDc) {
            Add-Finding -Id 'domainhealth.no_domain_controller' `
                        -Title 'No domain controller could be reached' -Severity 'info' `
                        -Summary ("No logon server is available for {0}." -f $domainName) `
                        -Evidence @{ domain = $domainName; output = ($sc.Output -replace '\s+', ' ') } `
                        -Remediation 'Expected when the machine is off the corporate network or the VPN is down - it is not itself a fault. The secure channel below could not be verified either way, so re-run this on the network before concluding anything about the trust relationship.' `
                        -Tags @('enterprise')
        } elseif (-not $channelOk) {
            Add-Finding -Id 'domainhealth.secure_channel_broken' `
                        -Title 'The domain secure channel is broken' -Severity 'critical' `
                        -Summary ("The machine account relationship with {0} does not verify." -f $domainName) `
                        -Evidence @{ domain = $domainName; output = ($sc.Output -replace '\s+', ' ') } `
                        -Remediation 'This is what produces "the trust relationship between this workstation and the primary domain failed". Repair it with Reset-ComputerMachinePassword or Test-ComputerSecureChannel -Repair, using domain credentials - NOT by removing and rejoining the domain, which destroys the existing computer object along with its group memberships, BitLocker escrow and certificates. This module does not perform the repair, because resetting a machine account password has effects in the directory beyond this device.' `
                        -DocUrl 'https://learn.microsoft.com/troubleshoot/windows-server/active-directory/test-domain-trust-relationship' `
                        -Tags @('enterprise', 'identity', 'urgent')
        }

        # ---- Clock ---------------------------------------------------------
        # Kerberos allows five minutes of skew by default. Beyond that, every
        # authentication fails and nothing in the error text mentions time.
        Write-Progress-Line -Percent 52 -Message 'Checking time synchronisation'

        $w32 = Invoke-Native -FilePath (Join-Path $env:WINDIR 'System32\w32tm.exe') -Arguments @('/query', '/status')
        $offsetMatch = [regex]::Match($w32.Output, '(?im)Phase Offset\s*:\s*([-\d\.]+)s')
        $sourceMatch = [regex]::Match($w32.Output, '(?im)^\s*Source\s*:\s*(.+?)\s*$')

        $offsetSeconds = $null
        if ($offsetMatch.Success) { $offsetSeconds = [double]$offsetMatch.Groups[1].Value }

        Set-Inventory -Key 'timeSync' -Value ([ordered]@{
            source        = $(if ($sourceMatch.Success) { $sourceMatch.Groups[1].Value } else { '' })
            phaseOffsetSeconds = $offsetSeconds
        })

        if ($null -ne $offsetSeconds -and [math]::Abs($offsetSeconds) -gt 120) {
            $severity = 'warning'
            if ([math]::Abs($offsetSeconds) -gt 300) { $severity = 'critical' }
            Add-Finding -Id 'domainhealth.clock_skew' `
                        -Title 'The system clock has drifted' -Severity $severity `
                        -Summary ("The time offset from the sync source is {0:N1} seconds." -f $offsetSeconds) `
                        -Evidence @{
                            offsetSeconds = $offsetSeconds
                            source        = $(if ($sourceMatch.Success) { $sourceMatch.Groups[1].Value } else { '' })
                        } `
                        -Remediation 'Kerberos refuses tickets outside five minutes of skew, and the resulting failures never mention time - they present as bad passwords, access denied, or Office prompting repeatedly. Force a resync with "w32tm /resync /force". A clock that drifts back after resync usually means a dead CMOS battery or a machine syncing to the wrong source.' `
                        -Tags @('enterprise', 'identity')
        }

        if ($sourceMatch.Success -and $sourceMatch.Groups[1].Value -match 'Local CMOS Clock') {
            Add-Finding -Id 'domainhealth.time_source_local' `
                        -Title 'The clock is not synchronised with the domain' -Severity 'warning' `
                        -Summary 'The time source is the local CMOS clock rather than a domain controller.' `
                        -Evidence @{ source = $sourceMatch.Groups[1].Value } `
                        -Remediation 'A domain member should take its time from the domain hierarchy. Falling back to the local clock means drift accumulates unchecked until Kerberos starts failing. Re-point it with "w32tm /config /syncfromflags:domhier /update" and restart the Windows Time service.' `
                        -Tags @('enterprise')
        }
    }

    # =====================================================================
    # Group Policy
    # =====================================================================
    Write-Progress-Line -Percent 70 -Message 'Checking Group Policy application'

    $gpErrors = @()
    try {
        $gpErrors = @(Get-WinEvent -FilterHashtable @{
            LogName      = 'System'
            ProviderName = 'Microsoft-Windows-GroupPolicy'
            Level        = 1, 2
            StartTime    = $since
        } -ErrorAction Stop)
    } catch { }

    $gpSuccess = @()
    try {
        $gpSuccess = @(Get-WinEvent -FilterHashtable @{
            LogName      = 'Microsoft-Windows-GroupPolicy/Operational'
            Id           = 8004, 8005, 8006, 8007
            StartTime    = $since
        } -MaxEvents 50 -ErrorAction Stop)
    } catch { }

    Set-Inventory -Key 'groupPolicy' -Value ([ordered]@{
        errorEvents      = $gpErrors.Count
        successEvents    = $gpSuccess.Count
        lastSuccessful   = $(if ($gpSuccess.Count -gt 0) { "$($gpSuccess[0].TimeCreated)" } else { '' })
        windowDays       = $Days
    })

    if ($gpErrors.Count -gt 0) {
        $grouped = @($gpErrors | Group-Object Id | Sort-Object Count -Descending)
        $breakdown = @()
        foreach ($group in $grouped) {
            $newest = ($group.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1)
            $breakdown += ("Event {0} (x{1}, last {2:yyyy-MM-dd HH:mm})" -f $group.Name, $group.Count, $newest.TimeCreated)
        }

        Add-Finding -Id 'domainhealth.gpo_errors' `
                    -Title 'Group Policy is failing to apply' -Severity 'warning' `
                    -Summary ("{0} Group Policy error(s) in the last {1} days." -f $gpErrors.Count, $Days) `
                    -Evidence @{ total = $gpErrors.Count; breakdown = $breakdown } `
                    -Remediation 'Event 1058 means a policy file could not be read from SYSVOL - usually DFS, permissions, or name resolution. Event 1030 is the generic companion. Policy that fails to apply leaves the machine on whatever settings it had last, which is how a device quietly falls out of compliance while reporting as managed.' `
                    -Tags @('enterprise', 'policy')
    }

    if ($partOfDomain -and $gpSuccess.Count -eq 0 -and $gpErrors.Count -eq 0) {
        Add-Finding -Id 'domainhealth.gpo_silent' `
                    -Title 'No Group Policy processing recorded' -Severity 'info' `
                    -Summary ("No Group Policy success or failure events in the last {0} days." -f $Days) `
                    -Evidence @{ windowDays = $Days } `
                    -Remediation 'Either the operational log is disabled, or this machine has not contacted a domain controller in that window. On a laptop that lives off the network, the second is expected - and it does mean policy changes made since have never reached it.' `
                    -Tags @('enterprise', 'policy')
    }

    # =====================================================================
    # MDM enrolment
    # =====================================================================
    Write-Progress-Line -Percent 88 -Message 'Checking MDM enrolment'

    $enrollments = @()
    foreach ($key in (Get-ChildItem -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Enrollments' -ErrorAction SilentlyContinue)) {
        $props = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction SilentlyContinue
        $upn = Get-Prop $props 'UPN'
        $provider = Get-Prop $props 'ProviderID'
        if ($upn -or $provider) {
            $enrollments += ("{0} (provider {1})" -f "$upn", "$provider")
        }
    }

    Set-Inventory -Key 'mdm' -Value ([ordered]@{
        enrollments = $enrollments
        mdmUrl      = $mdmUrl
    })

    if ($mdmUrl -and $enrollments.Count -eq 0) {
        Add-Finding -Id 'domainhealth.mdm_url_without_enrollment' `
                    -Title 'An MDM URL is configured but no enrolment exists' -Severity 'warning' `
                    -Summary 'The device knows where its management service is but is not enrolled with it.' `
                    -Evidence @{ mdmUrl = $mdmUrl } `
                    -Remediation 'Auto-enrolment was configured and did not complete. The device will not receive configuration profiles or report compliance, while still appearing to be targeted for them. Check the enrolment task under Task Scheduler and the DeviceManagement-Enterprise-Diagnostics-Provider log.' `
                    -Tags @('enterprise', 'management')
    }

    Complete-Module -ResultPath $ResultPath
    exit 0
}
catch {
    # Any unhandled error still produces a valid result file, so the core can
    # report a clean module failure rather than "engine wrote no result".
    Complete-Module -ResultPath $ResultPath -Failed -ErrorMessage $_.Exception.Message
    Write-Log ("FATAL: {0}" -f $_.Exception.Message)
    exit 1
}
