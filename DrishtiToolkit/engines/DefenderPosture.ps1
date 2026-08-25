# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Microsoft Defender posture: whether it is actually protecting this machine,
    how current it is, and what has been excluded from it.

.DESCRIPTION
    Checks the four things that decide whether Defender is doing its job:

      * Engagement  - real-time, behaviour, script and network protection, and
                      whether Tamper Protection is holding those settings shut.
      * Currency    - signature age and when a scan last completed. Defender
                      that has not updated in a fortnight is decoration.
      * Exclusions  - the setting most often abused and most often set badly.
      * Detections  - threats found and, more importantly, threats found and
                      NOT remediated.

.NOTES
    A PASSIVE DEFENDER IS NOT A BROKEN DEFENDER.

    When a third-party antivirus registers itself, Windows deliberately puts
    Defender into passive mode and turns real-time protection off. That is
    correct behaviour, not a fault. A module that reported "real-time
    protection disabled - CRITICAL" on every machine running CrowdStrike or
    Sophos would be wrong on most of an enterprise fleet, and would be ignored
    everywhere else as a result.

    So this module reads the registered antivirus products FIRST, and every
    engagement finding below is phrased against that context.

    Exclusions get the most attention here because they are uniquely
    double-edged: a broad exclusion is both the commonest administrative
    mistake and a standard attacker move, and the two look identical from
    inside the machine. This module reports what is excluded and why it is
    risky; it never claims to know which one it is looking at.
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

# Attack surface reduction rules worth naming. The full set is larger; these
# are the ones whose absence a technician should be able to act on.
$AsrRuleNames = @{
    '56a863a9-875e-4185-98a7-b882c64b5ce5' = 'Block abuse of exploited vulnerable signed drivers'
    '7674ba52-37eb-4a4f-a9a1-f0f9a1619a2c' = 'Block Adobe Reader from creating child processes'
    'd4f940ab-401b-4efc-aadc-ad5f3c50688a' = 'Block Office applications creating child processes'
    '9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2' = 'Block credential stealing from LSASS'
    'be9ba2d9-53ea-4cdc-84e5-9b1eeee46550' = 'Block executable content from email and webmail'
    '01443614-cd74-433a-b99e-2ecdc07bfc25' = 'Block executables unless they meet prevalence or age criteria'
    '5beb7efe-fd9a-4556-801d-275e5ffc04cc' = 'Block execution of potentially obfuscated scripts'
    'd3e037e1-3eb8-44c8-a917-57927947596d' = 'Block JavaScript or VBScript launching downloaded content'
    '3b576869-a4ec-4529-8536-b80a7769e899' = 'Block Office applications creating executable content'
    '75668c1f-73b5-4cf0-bb93-3ecf5cb7cc84' = 'Block Office applications injecting into other processes'
    '26190899-1602-49e8-8b27-eb1d0a1ce869' = 'Block Office communication app creating child processes'
    'e6db77e5-3df2-4cf1-b95a-636979351e5b' = 'Block persistence through WMI event subscription'
    'd1e49aac-8f56-4280-b9ba-993a6d77406c' = 'Block process creations from PSExec and WMI commands'
    'b2b3f03d-6a65-4f7b-a9c7-1c7ef74a9ba4' = 'Block untrusted and unsigned processes from USB'
    '92e97fa1-2edf-4476-bdd6-9dd0b4dddc7b' = 'Block Win32 API calls from Office macros'
    'c1db55ab-c21a-4637-bb3f-a12568109d35' = 'Use advanced ransomware protection'
}

$AsrActionNames = @{ 0 = 'Disabled'; 1 = 'Block'; 2 = 'Audit'; 6 = 'Warn' }

# Interpreters and shells. A PROCESS exclusion naming one of these disables
# scanning for everything that process touches, which is close to disabling
# Defender while leaving it looking enabled.
$HighRiskProcesses = @(
    'powershell.exe', 'pwsh.exe', 'cmd.exe', 'wscript.exe', 'cscript.exe',
    'mshta.exe', 'rundll32.exe', 'regsvr32.exe', 'msbuild.exe', 'installutil.exe',
    'python.exe', 'java.exe', 'node.exe', 'wmic.exe', 'certutil.exe'
)

function Get-RegisteredAntivirus {
    <#
        Reads the Security Center's list of registered antivirus products.

        productState is a packed bitfield with no official documentation. The
        widely used decode reads the middle byte for enabled state and the low
        byte for signature currency. It is treated as best-effort here and
        never used to contradict Defender's own reporting.
    #>
    $products = @()
    foreach ($av in (Get-CimSafe -ClassName 'AntiVirusProduct' -Namespace 'root\SecurityCenter2')) {
        $name  = "$(Get-Prop $av 'displayName')"
        $state = Get-Prop $av 'productState'
        $enabled = $null
        $current = $null

        if ($null -ne $state) {
            $hex = '{0:x6}' -f [int]$state
            if ($hex.Length -eq 6) {
                $enabled = ($hex.Substring(2, 2) -ne '00')
                $current = ($hex.Substring(4, 2) -eq '00')
            }
        }

        $products += [pscustomobject]@{
            Name        = $name
            IsDefender  = ($name -match 'Windows Defender|Microsoft Defender')
            Enabled     = $enabled
            UpToDate    = $current
            ProductState = $state
        }
    }
    return $products
}

try {
    Initialize-Module -Name 'DefenderPosture' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    # =====================================================================
    # Actions
    # =====================================================================
    if ($Apply -and $ActionId) {

        if (Assert-ActionAllowed -ActionId 'defender.update_signatures' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            Add-LedgerEntry -ActionId 'defender.update_signatures' `
                            -Summary 'Triggered a Defender signature update' `
                            -UndoCommand 'No undo: signature updates are not reversed.' `
                            -Before @{ note = 'signatures were out of date' }

            Write-Status 'Updating Defender signatures'
            try {
                Update-MpSignature -ErrorAction Stop
                $status = Get-MpComputerStatus -ErrorAction SilentlyContinue
                Add-Finding -Id 'defender.action.signatures_updated' `
                            -Title 'Defender signatures updated' -Severity 'info' `
                            -Summary ("Signature update completed. Antivirus definitions are now {0} day(s) old." -f "$(Get-Prop $status 'AntivirusSignatureAge')") `
                            -Evidence @{ antivirusVersion = "$(Get-Prop $status 'AntivirusSignatureVersion')" }
            } catch {
                Add-Finding -Id 'defender.action.signature_update_failed' `
                            -Title 'Signature update failed' -Severity 'warning' `
                            -Summary $_.Exception.Message `
                            -Remediation 'Defender updates through Windows Update by default. A blocked or broken Windows Update stops signature delivery, so fix that first.'
            }
        }

        if (Assert-ActionAllowed -ActionId 'defender.enable_realtime' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            $before = Get-MpPreference -ErrorAction SilentlyContinue

            Add-LedgerEntry -ActionId 'defender.enable_realtime' `
                            -Summary 'Re-enabled Defender real-time monitoring' `
                            -UndoCommand 'Set-MpPreference -DisableRealtimeMonitoring $true' `
                            -Before @{ disableRealtimeMonitoring = "$(Get-Prop $before 'DisableRealtimeMonitoring')" } `
                            -After  @{ disableRealtimeMonitoring = 'False' }

            try {
                Set-MpPreference -DisableRealtimeMonitoring $false -ErrorAction Stop
                $after = Get-MpComputerStatus -ErrorAction SilentlyContinue
                if (Get-Prop $after 'RealTimeProtectionEnabled') {
                    Add-Finding -Id 'defender.action.realtime_enabled' `
                                -Title 'Real-time protection re-enabled' -Severity 'info' `
                                -Summary 'Defender real-time monitoring is now on.'
                } else {
                    Add-Finding -Id 'defender.action.realtime_still_off' `
                                -Title 'Real-time protection did not turn on' -Severity 'warning' `
                                -Summary 'The command was accepted but real-time protection still reports as disabled.' `
                                -Remediation 'Group Policy or an MDM configuration profile is enforcing this. Look for DisableRealtimeMonitoring under Computer Configuration > Administrative Templates > Windows Components > Microsoft Defender Antivirus, or the equivalent Intune setting.'
                }
            } catch {
                Add-Finding -Id 'defender.action.realtime_blocked' `
                            -Title 'Could not change real-time protection' -Severity 'warning' `
                            -Summary $_.Exception.Message `
                            -Remediation 'Tamper Protection blocks changes to this setting by design, including from an elevated prompt. That is Tamper Protection working correctly. Turn it off in the Windows Security app first if the change is genuinely wanted.'
            }
        }
    }

    # =====================================================================
    # Which product is actually protecting this machine
    # =====================================================================
    Write-Progress-Line -Percent 12 -Message 'Identifying registered antivirus products'

    $products      = @(Get-RegisteredAntivirus)
    $thirdParty    = @($products | Where-Object { -not $_.IsDefender })
    $activeThird   = @($thirdParty | Where-Object { $_.Enabled -eq $true })

    Set-Inventory -Key 'antivirusProducts' -Value @($products | ForEach-Object {
        [ordered]@{ name = $_.Name; isDefender = $_.IsDefender; enabled = $_.Enabled; upToDate = $_.UpToDate }
    })

    $status = $null
    try { $status = Get-MpComputerStatus -ErrorAction Stop } catch { }

    if ($null -eq $status) {
        Add-Finding -Id 'defender.unavailable' `
                    -Title 'Defender status could not be read' -Severity 'warning' `
                    -Summary 'Get-MpComputerStatus returned nothing, so Defender posture could not be assessed.' `
                    -Evidence @{ registeredProducts = @($products | ForEach-Object { $_.Name }) } `
                    -Remediation 'Expected where Defender has been removed or replaced wholesale, and on Server Core installations without the feature. If Defender should be present, the platform is damaged - check that WinDefend and the Microsoft Defender Antivirus Service are installed.' `
                    -Tags @('security', 'defender', 'coverage')

        Complete-Module -ResultPath $ResultPath
        exit 0
    }

    if ($activeThird.Count -gt 0) {
        Add-Finding -Id 'defender.third_party_active' `
                    -Title ("Defender is correctly passive - {0} is the active antivirus" -f (($activeThird | ForEach-Object { $_.Name }) -join ', ')) -Severity 'info' `
                    -Summary ("{0} is registered and active in Windows Security Center, so Windows has put Defender into passive mode: real-time protection off, no scheduled scans, definitions frozen. All of that is expected and does NOT affect protection while the third-party AV is running." -f (($activeThird | ForEach-Object { $_.Name }) -join ', ')) `
                    -Evidence @{ products = @($activeThird | ForEach-Object { $_.Name }) } `
                    -Remediation 'No action needed on Defender. Machine protection is now the third-party product - confirm it is healthy and current in the Security product posture module (and the vendor console). Defender resumes automatically if that product is removed.' `
                    -Tags @('security', 'defender')
    }

    # =====================================================================
    # Engagement
    # =====================================================================
    Write-Progress-Line -Percent 30 -Message 'Checking protection state'

    $rtp        = [bool](Get-Prop $status 'RealTimeProtectionEnabled' $false)
    $behavior   = [bool](Get-Prop $status 'BehaviorMonitorEnabled' $false)
    $onAccess   = [bool](Get-Prop $status 'OnAccessProtectionEnabled' $false)
    $ioav       = [bool](Get-Prop $status 'IoavProtectionEnabled' $false)
    $tamper     = [bool](Get-Prop $status 'IsTamperProtected' $false)
    $amService  = [bool](Get-Prop $status 'AMServiceEnabled' $false)
    # Defender legitimately passive behind an active third-party AV - the single
    # summary above covers it, so the individual 'expected' notes below are suppressed.
    $passive = ((-not $rtp) -and ($activeThird.Count -gt 0))

    Set-Inventory -Key 'protection' -Value ([ordered]@{
        amServiceEnabled          = $amService
        realTimeProtectionEnabled = $rtp
        behaviorMonitorEnabled    = $behavior
        onAccessProtectionEnabled = $onAccess
        ioavProtectionEnabled     = $ioav
        isTamperProtected         = $tamper
        engineVersion             = "$(Get-Prop $status 'AMEngineVersion')"
        productVersion            = "$(Get-Prop $status 'AMProductVersion')"
    })

    if (-not $rtp -and $activeThird.Count -eq 0) {
        Add-Finding -Id 'defender.realtime_disabled' `
                    -Title 'Real-time protection is off and nothing else is protecting this machine' -Severity 'critical' `
                    -Summary 'Defender real-time protection is disabled and no third-party antivirus is registered.' `
                    -Evidence @{ tamperProtected = $tamper; amServiceEnabled = $amService } `
                    -Remediation 'This machine is unprotected. Re-enable real-time protection. If it will not stay on, a policy is enforcing it - check Group Policy and MDM before assuming malware, since plenty of "optimiser" scripts turn this off permanently.' `
                    -ActionId 'defender.enable_realtime' -Mutating `
                    -Tags @('security', 'defender', 'urgent')
    }

    if (-not $tamper -and -not $passive) {
        Add-Finding -Id 'defender.tamper_protection_off' `
                    -Title 'Tamper Protection is off' -Severity 'warning' `
                    -Summary 'Defender settings can be changed by anything running with administrative rights.' `
                    -Evidence @{ tamperSource = "$(Get-Prop $status 'TamperProtectionSource')" } `
                    -Remediation 'Tamper Protection is what stops malware, and careless scripts, from simply turning Defender off. Enable it in the Windows Security app under Virus and threat protection settings. Note it must be turned off deliberately before legitimate configuration changes will stick.' `
                    -Tags @('security', 'defender')
    }

    if ($rtp -and -not $behavior) {
        Add-Finding -Id 'defender.behavior_monitor_off' `
                    -Title 'Behaviour monitoring is off' -Severity 'warning' `
                    -Summary 'Real-time protection is on but behaviour monitoring is disabled.' `
                    -Remediation 'Signature matching catches known files; behaviour monitoring catches what those files do. Disabling it leaves only the half that malware authors test against.' `
                    -Tags @('security', 'defender')
    }

    # =====================================================================
    # Currency
    # =====================================================================
    Write-Progress-Line -Percent 46 -Message 'Checking signature and scan currency'

    $sigAge   = Get-Prop $status 'AntivirusSignatureAge'
    $quickAge = Get-Prop $status 'QuickScanAge'
    $fullAge  = Get-Prop $status 'FullScanAge'

    # Defender reports "never" as a sentinel far in the future rather than null.
    $neverSentinel = 4294967295
    $quickNever = ($null -eq $quickAge -or [int64]$quickAge -ge $neverSentinel)
    $fullNever  = ($null -eq $fullAge  -or [int64]$fullAge  -ge $neverSentinel)

    Set-Inventory -Key 'currency' -Value ([ordered]@{
        antivirusSignatureAgeDays = $sigAge
        antivirusSignatureVersion = "$(Get-Prop $status 'AntivirusSignatureVersion')"
        lastSignatureUpdate       = "$(Get-Prop $status 'AntivirusSignatureLastUpdated')"
        quickScanAgeDays          = $(if ($quickNever) { 'never' } else { $quickAge })
        fullScanAgeDays           = $(if ($fullNever)  { 'never' } else { $fullAge })
    })

    # Whether stale Defender signatures MATTER depends on whether Defender is
    # the active protection. If a third-party antivirus is registered and
    # Defender is passive (real-time off), Defender's definitions are moot - it
    # is not scanning - and nagging to update them is noise on, say, a Webroot
    # or CrowdStrike machine. Some products (Webroot in particular) do not
    # register in Security Center, leaving Defender real-time ON; there its
    # signatures genuinely do matter, and the finding still fires.
    $defenderIsActive = $rtp
    $thirdPartyActive = ($activeThird.Count -gt 0)

    if ($null -ne $sigAge) {
        $ageValue = [int]$sigAge
        if (-not $defenderIsActive -and $thirdPartyActive) {
            # Passive Defender behind a real AV: definitions are moot, and this is
            # already covered by the single passive-mode summary above. Suppress.
        } elseif ($ageValue -ge 14) {
            Add-Finding -Id 'defender.signatures_stale' `
                        -Title 'Defender signatures are badly out of date' -Severity 'critical' `
                        -Summary ("Antivirus definitions are {0} days old." -f $ageValue) `
                        -Evidence @{ ageDays = $ageValue; lastUpdated = "$(Get-Prop $status 'AntivirusSignatureLastUpdated')" } `
                        -Remediation 'Defender delivers signatures through Windows Update, so this normally means Windows Update is broken or blocked rather than Defender itself. Fix the update path; updating signatures by hand only buys a few days.' `
                        -ActionId 'defender.update_signatures' -Mutating `
                        -Tags @('security', 'defender', 'urgent')
        } elseif ($ageValue -ge 3 -and $defenderIsActive) {
            Add-Finding -Id 'defender.signatures_aging' `
                        -Title 'Defender signatures are behind' -Severity 'warning' `
                        -Summary ("Antivirus definitions are {0} days old." -f $ageValue) `
                        -Evidence @{ ageDays = $ageValue } `
                        -Remediation 'Defender normally updates several times a day. Anything past two or three days suggests the machine is rarely online or that Windows Update is struggling.' `
                        -ActionId 'defender.update_signatures' -Mutating `
                        -Tags @('security', 'defender')
        }
    }

    if ($quickNever -and $fullNever -and -not $passive) {
        Add-Finding -Id 'defender.never_scanned' `
                    -Title 'No Defender scan has ever completed' -Severity 'warning' `
                    -Summary 'Neither a quick nor a full scan is recorded as having finished on this machine.' `
                    -Remediation 'Real-time protection catches files as they are touched, so a machine can be well protected with no completed scan. It does mean nothing has ever inspected what was already on disk before Defender was engaged.' `
                    -Tags @('security', 'defender')
    }

    # =====================================================================
    # Exclusions
    # =====================================================================
    Write-Progress-Line -Percent 62 -Message 'Auditing exclusions'

    $prefs = $null
    try { $prefs = Get-MpPreference -ErrorAction Stop } catch { }

    if ($prefs) {
        $exPaths      = @(Get-Prop $prefs 'ExclusionPath')
        $exProcesses  = @(Get-Prop $prefs 'ExclusionProcess')
        $exExtensions = @(Get-Prop $prefs 'ExclusionExtension')

        Set-Inventory -Key 'exclusions' -Value ([ordered]@{
            paths      = @($exPaths      | ForEach-Object { "$_" })
            processes  = @($exProcesses  | ForEach-Object { "$_" })
            extensions = @($exExtensions | ForEach-Object { "$_" })
        })

        # A drive root or a bare wildcard excludes essentially everything.
        $broad = @()
        foreach ($path in $exPaths) {
            $text = "$path".Trim()
            if (-not $text) { continue }
            if ($text -match '^[A-Za-z]:\\?$' -or $text -eq '*' -or $text -match '^[A-Za-z]:\\\*+$') {
                $broad += $text
            }
        }
        if ($broad.Count -gt 0) {
            Add-Finding -Id 'defender.exclusion.entire_drive' `
                        -Title 'An entire drive is excluded from scanning' -Severity 'critical' `
                        -Summary ("Defender is told to ignore: {0}." -f ($broad -join ', ')) `
                        -Evidence @{ exclusions = $broad } `
                        -Remediation 'This leaves Defender running while scanning almost nothing. Replace with the narrowest paths the application actually needs. Note that an exclusion this broad is both a common troubleshooting shortcut left behind and a standard attacker move - the two are indistinguishable from here.' `
                        -Tags @('security', 'defender', 'exclusions', 'urgent')
        }

        # Excluding an interpreter exempts everything it ever runs.
        $riskyProcs = @()
        foreach ($proc in $exProcesses) {
            $leaf = "$proc".Split('\')[-1].ToLower()
            if ($HighRiskProcesses -contains $leaf) { $riskyProcs += "$proc" }
        }
        if ($riskyProcs.Count -gt 0) {
            Add-Finding -Id 'defender.exclusion.interpreter' `
                        -Title 'A script interpreter or shell is excluded' -Severity 'critical' `
                        -Summary ("Process exclusions cover: {0}." -f ($riskyProcs -join ', ')) `
                        -Evidence @{ processes = $riskyProcs } `
                        -Remediation 'A process exclusion exempts everything that process touches. Excluding powershell.exe or wscript.exe therefore exempts any script they run, anywhere - it is close to switching Defender off while leaving it reporting as enabled. Scope by path instead.' `
                        -Tags @('security', 'defender', 'exclusions', 'urgent')
        }

        # Excluded user-writable directories are where dropped files land.
        $writableExclusions = @()
        $writableRoots = @("$env:TEMP", "$env:APPDATA", "$env:LOCALAPPDATA", "$env:ProgramData", "$env:PUBLIC", (Join-Path $env:WINDIR 'Temp'))
        foreach ($path in $exPaths) {
            $text = "$path"
            foreach ($root in $writableRoots) {
                if ($root -and $text -like ("{0}*" -f $root)) { $writableExclusions += $text; break }
            }
        }
        if ($writableExclusions.Count -gt 0) {
            Add-Finding -Id 'defender.exclusion.user_writable' `
                        -Title 'A user-writable directory is excluded' -Severity 'warning' `
                        -Summary ("{0} exclusion(s) cover directories any user can write to." -f $writableExclusions.Count) `
                        -Evidence @{ exclusions = @($writableExclusions | Select-Object -First 20) } `
                        -Remediation 'Temp, AppData and ProgramData are exactly where downloaded and dropped files land. Excluding them removes scanning from the highest-risk locations on the disk. Line-of-business software sometimes needs this - narrow it to the specific subfolder rather than the root.' `
                        -Tags @('security', 'defender', 'exclusions')
        }

        if ($exExtensions.Count -gt 0) {
            $riskyExt = @($exExtensions | Where-Object { "$_" -match '(?i)^\.?(exe|dll|ps1|js|vbs|bat|cmd|scr|hta|jar)$' })
            if ($riskyExt.Count -gt 0) {
                Add-Finding -Id 'defender.exclusion.executable_extension' `
                            -Title 'Executable file types are excluded' -Severity 'critical' `
                            -Summary ("Defender ignores these extensions everywhere: {0}." -f (($riskyExt | ForEach-Object { "$_" }) -join ', ')) `
                            -Evidence @{ extensions = @($riskyExt | ForEach-Object { "$_" }) } `
                            -Remediation 'An extension exclusion applies across the whole filesystem, with no way to scope it. Excluding .exe or .ps1 means nothing of that type is ever scanned anywhere. There is almost no legitimate reason for this.' `
                            -Tags @('security', 'defender', 'exclusions', 'urgent')
            }
        }

        # ---- Cloud and PUA ---------------------------------------------------
        $maps = Get-Prop $prefs 'MAPSReporting'
        $pua  = Get-Prop $prefs 'PUAProtection'

        Set-Inventory -Key 'preferences' -Value ([ordered]@{
            mapsReporting          = "$maps"
            puaProtection          = "$pua"
            submitSamplesConsent   = "$(Get-Prop $prefs 'SubmitSamplesConsent')"
            cloudBlockLevel        = "$(Get-Prop $prefs 'CloudBlockLevel')"
            enableNetworkProtection = "$(Get-Prop $prefs 'EnableNetworkProtection')"
            controlledFolderAccess = "$(Get-Prop $prefs 'EnableControlledFolderAccess')"
        })

        if ($null -ne $maps -and [int]$maps -eq 0) {
            Add-Finding -Id 'defender.cloud_protection_off' `
                        -Title 'Cloud-delivered protection is off' -Severity 'warning' `
                        -Summary 'MAPS reporting is disabled, so Defender cannot use cloud lookups.' `
                        -Remediation 'Cloud protection is where most of Defender detection now happens - it catches new files minutes after they first appear anywhere in the world, long before a signature ships. Local signatures alone are substantially weaker.' `
                        -Tags @('security', 'defender')
        }

        if ($null -ne $pua -and [int]$pua -eq 0) {
            Add-Finding -Id 'defender.pua_protection_off' `
                        -Title 'Potentially unwanted application protection is off' -Severity 'info' `
                        -Summary 'PUA protection is disabled, so bundled adware and unwanted software are not blocked.' `
                        -Remediation 'Worth enabling on managed machines. PUA covers the bundleware and "system optimiser" category that is not malware but causes a large share of support calls.' `
                        -Tags @('security', 'defender')
        }

        # ---- Attack surface reduction ----------------------------------------
        Write-Progress-Line -Percent 78 -Message 'Checking attack surface reduction rules'

        $asrIds     = @(Get-Prop $prefs 'AttackSurfaceReductionRules_Ids')
        $asrActions = @(Get-Prop $prefs 'AttackSurfaceReductionRules_Actions')

        $configured = @()
        $blocking   = 0
        for ($i = 0; $i -lt $asrIds.Count; $i++) {
            $id = "$($asrIds[$i])".ToLower()
            $action = 0
            if ($i -lt $asrActions.Count) { $action = [int]$asrActions[$i] }

            $ruleName = $AsrRuleNames[$id]
            if (-not $ruleName) { $ruleName = $id }
            $actionName = $AsrActionNames[$action]
            if (-not $actionName) { $actionName = "Unknown ($action)" }

            if ($action -eq 1) { $blocking++ }
            $configured += ("{0}: {1}" -f $ruleName, $actionName)
        }

        Set-Inventory -Key 'attackSurfaceReduction' -Value ([ordered]@{
            configuredRules = $configured
            blockingRules   = $blocking
        })

        if ($asrIds.Count -eq 0) {
            Add-Finding -Id 'defender.asr.none_configured' `
                        -Title 'No attack surface reduction rules are configured' -Severity 'warning' `
                        -Summary 'None of the ASR rules are set, in block or audit mode.' `
                        -Remediation 'ASR rules block the specific techniques that carry most commodity intrusions - Office spawning child processes, credential theft from LSASS, WMI persistence, scripts launching downloaded content. Start them in Audit mode to see what would break, then move the safe ones to Block.' `
                        -DocUrl 'https://learn.microsoft.com/defender-endpoint/attack-surface-reduction-rules-reference' `
                        -Tags @('security', 'defender', 'hardening')
        } elseif ($blocking -eq 0) {
            Add-Finding -Id 'defender.asr.audit_only' `
                        -Title 'Attack surface reduction rules are configured but none block' -Severity 'info' `
                        -Summary ("{0} rule(s) are configured, all in audit or disabled state." -f $asrIds.Count) `
                        -Evidence @{ rules = $configured } `
                        -Remediation 'Audit mode logs what would have been blocked without blocking it - a sensible first step, but only a first step. Review the audit events and promote the rules that are not breaking anything to Block.' `
                        -Tags @('security', 'defender', 'hardening')
        }
    }

    # =====================================================================
    # Detections
    # =====================================================================
    Write-Progress-Line -Percent 90 -Message 'Checking recent detections'

    $threats = @()
    try { $threats = @(Get-MpThreatDetection -ErrorAction Stop) } catch { }

    $since = (Get-Date).AddDays(-$Days)
    $recent = @($threats | Where-Object {
        $t = Get-Prop $_ 'InitialDetectionTime'
        $t -and $t -ge $since
    })

    # ThreatStatusID: 2 remediated, 3 quarantined, 4 removed, 5 allowed,
    # 6 blocked. Anything not cleaned is what matters.
    $unresolved = @($recent | Where-Object {
        $id = Get-Prop $_ 'ThreatStatusID'
        $null -ne $id -and @(2, 3, 4, 6) -notcontains [int]$id
    })

    Set-Inventory -Key 'detections' -Value ([ordered]@{
        windowDays = $Days
        total      = $recent.Count
        unresolved = $unresolved.Count
    })

    if ($unresolved.Count -gt 0) {
        $list = @($unresolved | Select-Object -First 15 | ForEach-Object {
            "{0} (status {1}, {2})" -f "$(Get-Prop $_ 'ThreatName')", "$(Get-Prop $_ 'ThreatStatusID')", "$(Get-Prop $_ 'InitialDetectionTime')"
        })
        Add-Finding -Id 'defender.threats_unresolved' `
                    -Title 'Detected threats were not remediated' -Severity 'critical' `
                    -Summary ("{0} of {1} detection(s) in the last {2} days are not in a cleaned state." -f $unresolved.Count, $recent.Count, $Days) `
                    -Evidence @{ unresolved = $unresolved.Count; detections = $list } `
                    -Remediation 'A detection that was not quarantined or removed is still on disk. The usual causes are a file in use, a path that is excluded, or an allow decision someone made in the Windows Security app. Open Protection history and resolve each one.' `
                    -Tags @('security', 'defender', 'urgent')
    } elseif ($recent.Count -gt 0) {
        Add-Finding -Id 'defender.threats_handled' `
                    -Title 'Threats were detected and cleaned' -Severity 'info' `
                    -Summary ("{0} detection(s) in the last {1} days, all remediated." -f $recent.Count, $Days) `
                    -Evidence @{ count = $recent.Count; windowDays = $Days } `
                    -Remediation 'Nothing to do. Worth knowing what they were and where they came from - repeated detections from the same source usually mean a user is being retargeted or a share is infected.' `
                    -Tags @('security', 'defender')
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
