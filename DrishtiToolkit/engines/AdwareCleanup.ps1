# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Potentially-unwanted software and browser hijack detection, with reversible
    cleanup actions.

.DESCRIPTION
    Targets the category that is NOT malware but generates most of the support
    calls: bundleware, toolbars, "PC optimisers", and browsers whose search or
    home page has been redirected. Detection is read-only; every cleanup action
    is scoped, logged to the rollback ledger, and undoable.

      * Defender PUA protection - the built-in setting that blocks this whole
        category, off by default on many machines.
      * Browser hijacks - policy-enforced home page and search provider on
        Chrome and Edge, the usual "my search changed and I cannot change it
        back" symptom.
      * Known bundleware - scheduled tasks and startup entries from the common
        "optimiser" and adware families, matched by name against a curated list.

.NOTES
    THIS IS NOT A MALWARE REMOVER, AND DOES NOT PRETEND TO BE.

    It handles unwanted-but-legal software with high confidence and full
    reversibility. It matches known bundleware by name from a maintained list -
    it does not judge unknown software, and it defers real malware to the
    endpoint protection the SecurityProduct and DefenderPosture modules audit.
    Every removal names what it removed and can be undone from the ledger.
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

# Curated bundleware / PUA family markers. Matched against display names,
# scheduled task names and publishers. Deliberately conservative: every entry
# here is a widely-documented PUA family, not a guess. Extend from field
# experience rather than from suspicion.
$PuaMarkers = @(
    'Driver Booster', 'DriverPack', 'Driver Updater', 'DriverToolkit', 'SlimDrivers',
    'Advanced SystemCare', 'IObit', 'Wondershare', 'PC Accelerate', 'PC Optimizer',
    'Reimage', 'RegClean', 'Registry Reviver', 'CCleaner Browser', 'Advanced Mac',
    'MyPC', 'PC Cleaner', 'One Safe PC', 'WinZip Driver', 'Segurazo', 'WinThruster',
    'MacKeeper', 'Total Adblock', 'PC HelpSoft', 'Restoro', 'Outbyte', 'Auslogics',
    'MyWebSearch', 'Ask Toolbar', 'Babylon', 'Conduit', 'SearchProtect', 'Mindspark',
    'Wajam', 'DealPly', 'Yontoo', 'OpenCandy', 'InstallCore', 'Amonetize',
    'WebDiscover', 'Trovi', 'Delta Search', 'Sweet Page', 'CouponPrinter'
)

$ChromePolicyKey = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
$EdgePolicyKey   = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
$MpPrefPuaValueName = 'PUAProtection'

function Test-PuaName {
    param([string]$Name)
    if (-not $Name) { return $null }
    foreach ($m in $PuaMarkers) {
        if ($Name -like ("*{0}*" -f $m)) { return $m }
    }
    return $null
}

try {
    Initialize-Module -Name 'AdwareCleanup' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    # =====================================================================
    # Actions
    # =====================================================================
    if ($Apply -and $ActionId) {

        # ---------- Turn on Defender PUA protection ----------------------
        if (Assert-ActionAllowed -ActionId 'adware.enable_pua_protection' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            $before = Get-Prop (Get-MpPreference -ErrorAction SilentlyContinue) 'PUAProtection'

            Add-LedgerEntry -ActionId 'adware.enable_pua_protection' `
                            -Summary 'Enabled Defender PUA protection (block mode)' `
                            -UndoCommand ("Set-MpPreference -PUAProtection {0}" -f $(if ($null -ne $before) { [int]$before } else { 0 })) `
                            -Before @{ puaProtection = "$before" } `
                            -After  @{ puaProtection = 1 }
            try {
                Set-MpPreference -PUAProtection 1 -ErrorAction Stop
                Add-Finding -Id 'adware.action.pua_enabled' -Title 'PUA protection enabled' -Severity 'info' `
                            -Summary 'Defender will now block potentially unwanted applications in block mode.' `
                            -Remediation 'This catches new bundleware at download time going forward. It does not remove what is already installed - use the cleanup actions for that.'
            } catch {
                Add-Finding -Id 'adware.action.pua_failed' -Title 'Could not enable PUA protection' -Severity 'warning' `
                            -Summary $_.Exception.Message `
                            -Remediation 'On a machine running third-party antivirus, Defender is passive and this setting may not apply. Enable the equivalent in that product instead.'
            }
        }

        # ---------- Clear a Chrome/Edge policy hijack --------------------
        if (Assert-ActionAllowed -ActionId 'adware.reset_browser_policy' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            $cleared = @()
            foreach ($key in @($ChromePolicyKey, $EdgePolicyKey)) {
                if (-not (Test-Path -LiteralPath $key)) { continue }
                $props = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
                foreach ($name in @('HomepageLocation', 'DefaultSearchProviderSearchURL',
                                    'DefaultSearchProviderName', 'DefaultSearchProviderEnabled',
                                    'NewTabPageLocation', 'RestoreOnStartupURLs')) {
                    $val = Get-Prop $props $name
                    if ($null -ne $val) {
                        # Record the old value so undo can restore it exactly.
                        Add-LedgerEntry -ActionId 'adware.reset_browser_policy' `
                                        -Summary ("Cleared browser policy {0}\{1}" -f $key, $name) `
                                        -UndoCommand ("New-ItemProperty -Path '{0}' -Name '{1}' -Value '{2}' -Force" -f $key, $name, ("$val" -replace "'", "''")) `
                                        -Before @{ key = $key; name = $name; value = "$val" }
                        Remove-ItemProperty -LiteralPath $key -Name $name -Force -ErrorAction SilentlyContinue
                        $cleared += ("{0}\{1}" -f $key, $name)
                    }
                }
            }
            if ($cleared.Count -gt 0) {
                Add-Finding -Id 'adware.action.browser_reset' -Title 'Browser policy hijack cleared' -Severity 'info' `
                            -Summary ("Removed {0} enforced browser policy value(s)." -f $cleared.Count) `
                            -Evidence @{ cleared = $cleared } `
                            -Remediation 'Restart the browser. The user can now change their own home page and search engine again. Each cleared value is recorded and can be restored from the Changes tab.'
            } else {
                Add-Finding -Id 'adware.action.browser_nothing' -Title 'No browser policy hijack to clear' -Severity 'ok' `
                            -Summary 'No enforced home-page or search policy was present.'
            }
        }
    }

    # =====================================================================
    # Detection: Defender PUA setting
    # =====================================================================
    Write-Progress-Line -Percent 15 -Message 'Checking PUA protection setting'

    # Get-MpPreference throws under StrictMode when Defender is passive (a
    # third-party AV is active) and the object lacks PUAProtection, so read it
    # defensively and treat 'unavailable' as 'not Defender's job here'.
    $mp = Get-MpPreference -ErrorAction SilentlyContinue
    $pua = Get-Prop $mp 'PUAProtection'
    $defenderActive = ($null -ne $mp -and $null -ne $pua)
    Set-Inventory -Key 'puaProtection' -Value ([ordered]@{ value = "$pua"; defenderActive = $defenderActive })

    if ($defenderActive -and [int]$pua -eq 0) {
        Add-Finding -Id 'adware.pua_protection_off' -Title 'PUA protection is off' -Severity 'warning' `
                    -Summary 'Defender is not blocking potentially unwanted applications.' `
                    -Remediation 'PUA protection blocks bundleware, fake optimisers and adware installers at download time - the category behind most "my PC is full of junk" calls. Turn it on. On a machine using third-party antivirus, enable the equivalent there instead.' `
                    -ActionId 'adware.enable_pua_protection' -Mutating `
                    -Tags @('security', 'pua')
    }

    # =====================================================================
    # Detection: browser policy hijacks
    # =====================================================================
    Write-Progress-Line -Percent 35 -Message 'Checking for browser hijacks'

    $hijacks = @()
    foreach ($pair in @(@{K=$ChromePolicyKey;N='Chrome'}, @{K=$EdgePolicyKey;N='Edge'})) {
        if (-not (Test-Path -LiteralPath $pair.K)) { continue }
        $props = Get-ItemProperty -LiteralPath $pair.K -ErrorAction SilentlyContinue
        $home   = Get-Prop $props 'HomepageLocation'
        $search = Get-Prop $props 'DefaultSearchProviderSearchURL'
        if ($home)   { $hijacks += ("{0} home page forced to: {1}" -f $pair.N, $home) }
        if ($search) { $hijacks += ("{0} search forced to: {1}" -f $pair.N, $search) }
    }

    if ($hijacks.Count -gt 0) {
        Add-Finding -Id 'adware.browser_hijack' -Title 'Browser home page or search is policy-enforced' -Severity 'warning' `
                    -Summary ("{0} enforced browser setting(s) found - the user cannot change these back themselves." -f $hijacks.Count) `
                    -Evidence @{ settings = $hijacks } `
                    -Remediation 'A forced home page or search provider set through policy is the classic search hijack, and because it is policy-enforced the user cannot undo it in browser settings. Confirm it was not set intentionally by your own management, then clear it. Reversible.' `
                    -ActionId 'adware.reset_browser_policy' -Mutating `
                    -Tags @('security', 'adware', 'browser')
    }

    # =====================================================================
    # Detection: known bundleware in installed apps, tasks and startup
    # =====================================================================
    Write-Progress-Line -Percent 55 -Message 'Scanning for known bundleware'

    $found = @()

    # Installed programs (both registry uninstall hives).
    $uninstallKeys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($k in $uninstallKeys) {
        foreach ($app in (Get-ItemProperty -Path $k -ErrorAction SilentlyContinue)) {
            $name = "$(Get-Prop $app 'DisplayName')"
            $marker = Test-PuaName -Name $name
            if ($marker) {
                $found += [pscustomobject]@{ Kind = 'Installed program'; Name = $name; Marker = $marker; Detail = "$(Get-Prop $app 'UninstallString')" }
            }
        }
    }

    # Scheduled tasks (non-Microsoft).
    try {
        foreach ($task in (Get-ScheduledTask -ErrorAction Stop)) {
            if ("$(Get-Prop $task 'TaskPath')" -like '\Microsoft\*') { continue }
            $tn = "$(Get-Prop $task 'TaskName')"
            $marker = Test-PuaName -Name $tn
            if ($marker) {
                $found += [pscustomobject]@{ Kind = 'Scheduled task'; Name = $tn; Marker = $marker; Detail = "$(Get-Prop $task 'TaskPath')" }
            }
        }
    } catch { }

    # Run-key startup entries.
    foreach ($rk in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
                      'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run')) {
        $item = Get-ItemProperty -LiteralPath $rk -ErrorAction SilentlyContinue
        if (-not $item) { continue }
        foreach ($prop in $item.PSObject.Properties) {
            if ($prop.Name -like 'PS*') { continue }
            $marker = Test-PuaName -Name $prop.Name
            if (-not $marker) { $marker = Test-PuaName -Name "$($prop.Value)" }
            if ($marker) {
                $found += [pscustomobject]@{ Kind = 'Startup entry'; Name = $prop.Name; Marker = $marker; Detail = "$($prop.Value)" }
            }
        }
    }

    Set-Inventory -Key 'bundleware' -Value @($found | ForEach-Object {
        [ordered]@{ kind = $_.Kind; name = $_.Name; family = $_.Marker }
    })

    if ($found.Count -gt 0) {
        $list = @($found | Select-Object -First 30 | ForEach-Object { "[{0}] {1}  (matches: {2})" -f $_.Kind, $_.Name, $_.Marker })
        Add-Finding -Id 'adware.bundleware_found' -Title 'Known potentially-unwanted software present' -Severity 'warning' `
                    -Summary ("{0} item(s) match known bundleware / PUA families." -f $found.Count) `
                    -Evidence @{ count = $found.Count; items = $list } `
                    -Remediation 'These match a curated list of documented PUA families - fake driver updaters, "optimisers", adware toolbars. They are unwanted, not malware, so removal is safe: uninstall the programs from Apps and Features, delete the scheduled tasks, and clear the startup entries. This module deliberately does not auto-delete installed programs, because an uninstall is not reliably reversible - do those by hand and confirm each. The Persistence module will show anything they left behind.' `
                    -DocUrl 'https://learn.microsoft.com/defender-endpoint/criteria' `
                    -Tags @('security', 'adware', 'pua')
    } else {
        Add-Finding -Id 'adware.clean' -Title 'No known bundleware found' -Severity 'ok' `
                    -Summary 'Nothing matched the known PUA / bundleware list.' `
                    -Remediation 'This checks a curated list of known families by name, so it will not catch something brand new or renamed. It is a targeted sweep, not a full anti-malware scan - the endpoint protection audited by the SecurityProduct module is what covers the rest.' `
                    -Tags @('security', 'pua')
    }

    Write-Progress-Line -Percent 92 -Message 'Summarising'

    Set-Inventory -Key 'adwareSummary' -Value ([ordered]@{
        puaProtection   = "$pua"
        browserHijacks  = $hijacks.Count
        bundlewareItems = $found.Count
    })

    Complete-Module -ResultPath $ResultPath
    exit 0
}
catch {
    Complete-Module -ResultPath $ResultPath -Failed -ErrorMessage $_.Exception.Message
    Write-Log ("FATAL: {0}" -f $_.Exception.Message)
    exit 1
}
