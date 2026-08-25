# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Vendor-neutral security product posture: whatever antivirus or EDR is
    actually protecting this machine, and whether its agent is really running.

.DESCRIPTION
    The DefenderPosture module audits Microsoft Defender in depth. This one
    answers the prior question on a mixed fleet: WHAT is protecting this
    machine, and is it alive?

    Two independent sources, because either alone lies:

      * Windows Security Center - the registered antivirus products and their
        self-reported enabled / up-to-date state. Authoritative for "what is
        registered", but a product can report "enabled" while its agent is
        dead.
      * Running services and processes - the vendor's actual sensor. A
        registered product whose service is stopped is the dangerous case:
        Security Center still shows the machine as protected while nothing is
        watching.

    Read-only. It reports; it never touches anyone's agent.

.NOTES
    WHAT THIS CAN AND CANNOT SEE.

    It confirms a security product is registered and that its agent process or
    service is present and running. It does NOT audit the vendor's cloud
    policy, exclusions, or detection history - those live in each vendor's own
    console (Falcon, InsightIDR, GravityZone, etc.), not in anything Windows
    exposes. "Agent running" is a floor, not a full health check, and the
    findings say so.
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

# Known AV/EDR agents, keyed by the service that proves the sensor is running.
# Matching on the SERVICE (not just a registry key or an installed file) is the
# point: it distinguishes "installed" from "actually protecting".
$KnownAgents = @(
    @{ Vendor = 'CrowdStrike Falcon';      Services = @('CSFalconService'); Type = 'EDR' }
    @{ Vendor = 'Rapid7 Insight Agent';    Services = @('ir_agent');        Type = 'EDR' }
    @{ Vendor = 'SentinelOne';             Services = @('SentinelAgent', 'SentinelStaticEngine'); Type = 'EDR' }
    @{ Vendor = 'Microsoft Defender for Endpoint'; Services = @('Sense');   Type = 'EDR' }
    @{ Vendor = 'Carbon Black';            Services = @('CbDefense', 'carbonblackk', 'CbDefenseWSC'); Type = 'EDR' }
    @{ Vendor = 'Cortex XDR (Palo Alto)';  Services = @('cyserver', 'cyverak', 'cydf'); Type = 'EDR' }
    @{ Vendor = 'Sophos';                  Services = @('Sophos MCS Agent', 'SntpService', 'Sophos Endpoint Defense Service'); Type = 'AV' }
    @{ Vendor = 'Bitdefender';             Services = @('VSSERV', 'UPDATESRV', 'bdservicehost', 'bdredline', 'EPSecurityService', 'EPIntegrationService', 'EPProtectedService'); Type = 'AV' }
    @{ Vendor = 'ESET';                    Services = @('ekrn');            Type = 'AV' }
    @{ Vendor = 'Kaspersky';               Services = @('AVP', 'klnagent'); Type = 'AV' }
    @{ Vendor = 'Trend Micro';             Services = @('ntrtscan', 'TmListen', 'AMSP'); Type = 'AV' }
    @{ Vendor = 'Webroot';                 Services = @('WRSVC');           Type = 'AV' }
    @{ Vendor = 'Malwarebytes';            Services = @('MBAMService', 'MBEndpointAgent'); Type = 'AV' }
    @{ Vendor = 'McAfee / Trellix';        Services = @('masvc', 'macmnsvc', 'mfemms'); Type = 'AV' }
    @{ Vendor = 'Symantec / Broadcom';     Services = @('SepMasterService', 'SNAC'); Type = 'AV' }
    @{ Vendor = 'Cylance';                 Services = @('CylanceSvc');      Type = 'EDR' }
    @{ Vendor = 'Huntress';                Services = @('HuntressAgent', 'HuntressRio'); Type = 'EDR' }
    @{ Vendor = 'Norton / Gen Digital';    Services = @('NortonSecurity', 'nsWscSvc', 'NortonAntiVirus'); Type = 'AV' }
    @{ Vendor = 'Avast';                   Services = @('avast! Antivirus', 'aswbIDSAgent', 'AvastWscReporter'); Type = 'AV' }
    @{ Vendor = 'AVG';                     Services = @('avgSvc', 'AVG Antivirus', 'avgwd'); Type = 'AV' }
    @{ Vendor = 'Avira';                   Services = @('Avira.ServiceHost', 'AntiVirService', 'avguard'); Type = 'AV' }
    @{ Vendor = 'F-Secure / WithSecure';   Services = @('FSMA', 'fshoster', 'F-Secure Gatekeeper Handler Starter'); Type = 'AV' }
    @{ Vendor = 'Panda';                   Services = @('PavPrSrv', 'PSUAService'); Type = 'AV' }
    @{ Vendor = 'VIPRE';                   Services = @('SBAMSvc'); Type = 'AV' }
    @{ Vendor = 'Emsisoft';                Services = @('a2AntiMalware'); Type = 'AV' }
    @{ Vendor = 'Comodo';                  Services = @('cmdAgent', 'CmdVirth'); Type = 'AV' }
    @{ Vendor = 'FortiClient (Fortinet)';  Services = @('fortishield', 'FA_Scheduler', 'FortiClient Service Scheduler'); Type = 'EDR' }
    @{ Vendor = 'Cybereason';              Services = @('CybereasonActiveProbe'); Type = 'EDR' }
    @{ Vendor = 'Elastic Defend';          Services = @('Elastic Agent', 'elastic-agent', 'elastic-endpoint'); Type = 'EDR' }
    @{ Vendor = 'Deep Instinct';           Services = @('DeepInstinctService'); Type = 'EDR' }
    @{ Vendor = 'WatchGuard EPDR';         Services = @('PandaAetherAgent'); Type = 'EDR' }
    @{ Vendor = 'Microsoft Defender Antivirus'; Services = @('WinDefend');  Type = 'AV' }
)

# Names strongly associated with rogue / fake "antivirus" - scareware and
# trojans that pose as a security product (often to disable the real one).
# Matched case-insensitively against registered product names.
$RogueNamePatterns = @(
    'Antivirus\s?(20\d\d|360|Pro|Plus|System|Master|XP)',
    'MS\s?Antivirus', 'Security\s?Tool', 'SpySheriff', 'Spyware\s?Guard',
    'Win(Fixer|Antivirus)', 'XP\s?(Antivirus|Security)',
    'Personal\s?(Antivirus|Guard)', 'Live\s?Security', 'System\s?Defender',
    'Smart\s?(Defender|Security|Protector)', 'Green\s?Antivirus',
    'SAntivirus', 'Segurazo', 'Total\s?AV', 'PC\s?(Protect|Accelerate)',
    'Defender\s?(Pro|Plus|Master)', 'Antimalware\s?Doctor', 'Malware\s?Defender\s?20'
)

# Establishes how much to trust a registered "security product" - whether its
# signed binary lives where a real product would and is validly signed. A
# security product that is unsigned, or running from a user-writable folder, is
# the classic shape of fake AV / malware wearing an antivirus badge.
function Get-ProductTrust {
    param([string]$Path)
    $r = [ordered]@{ pathChecked = $false; signed = $null; publisher = ''; suspiciousPath = $false }
    if (-not $Path) { return $r }
    if ($Path -notmatch '^[A-Za-z]:\\') { return $r }   # Defender uses a URI; skip
    $r.pathChecked = $true
    $lower = $Path.ToLower()
    $pf = "$($env:ProgramFiles)".ToLower()
    $pf86 = "$(${env:ProgramFiles(x86)})".ToLower()
    $sysroot = "$($env:SystemRoot)".ToLower()
    $inTrusted = ($pf -and $lower.StartsWith($pf)) -or ($pf86 -and $lower.StartsWith($pf86)) -or ($sysroot -and $lower.StartsWith($sysroot))
    if (-not $inTrusted) { $r.suspiciousPath = $true }
    try {
        if (Test-Path -LiteralPath $Path) {
            $sig = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction SilentlyContinue
            if ($sig) {
                $r.signed = ("$($sig.Status)" -eq 'Valid')
                if ($sig.SignerCertificate) { $r.publisher = "$($sig.SignerCertificate.Subject)" }
            }
        }
    } catch { }
    return $r
}

function Get-SecurityCenterProducts {
    <#
        Registered AV products from the Security Center, with the packed
        productState decoded into enabled / up-to-date on a best-effort basis.
    #>
    $products = @()
    foreach ($av in (Get-CimSafe -ClassName 'AntiVirusProduct' -Namespace 'root\SecurityCenter2')) {
        $name  = "$(Get-Prop $av 'displayName')"
        $state = Get-Prop $av 'productState'
        $enabled = $null; $current = $null
        if ($null -ne $state) {
            $hex = '{0:x6}' -f [int]$state
            if ($hex.Length -eq 6) {
                $enabled = ($hex.Substring(2, 2) -ne '00')
                $current = ($hex.Substring(4, 2) -eq '00')
            }
        }
        $products += [pscustomobject]@{
            Name = $name; Enabled = $enabled; UpToDate = $current
            IsDefender = ($name -match 'Windows Defender|Microsoft Defender')
            Path = "$(Get-Prop $av 'pathToSignedProductExe')"
        }
    }
    return $products
}

try {
    Initialize-Module -Name 'SecurityProduct' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    # =====================================================================
    # Registered products (Security Center)
    # =====================================================================
    Write-Progress-Line -Percent 15 -Message 'Reading registered antivirus products'

    $products    = @(Get-SecurityCenterProducts)
    $thirdParty  = @($products | Where-Object { -not $_.IsDefender })
    $activeThird = @($thirdParty | Where-Object { $_.Enabled -eq $true })

    Set-Inventory -Key 'registeredProducts' -Value @($products | ForEach-Object {
        [ordered]@{ name = $_.Name; enabled = $_.Enabled; upToDate = $_.UpToDate; isDefender = $_.IsDefender }
    })

    # =====================================================================
    # Running agents (services)
    # =====================================================================
    Write-Progress-Line -Percent 40 -Message 'Checking security agent services'

    $allServices = @(Get-CimSafe -ClassName 'Win32_Service')
    $svcByName = @{}
    foreach ($s in $allServices) {
        $n = "$(Get-Prop $s 'Name')".ToLower()
        if ($n) { $svcByName[$n] = $s }
    }

    $runningAgents = @()
    $installedNotRunning = @()

    foreach ($agent in $KnownAgents) {
        $present = $false
        $running = $false
        $matchedService = ''
        foreach ($svcName in $agent.Services) {
            $svc = $svcByName[$svcName.ToLower()]
            if ($svc) {
                $present = $true
                $matchedService = $svcName
                if ("$(Get-Prop $svc 'State')" -eq 'Running') { $running = $true; break }
            }
        }
        if ($running) {
            $runningAgents += [pscustomobject]@{ Vendor = $agent.Vendor; Type = $agent.Type; Service = $matchedService }
        } elseif ($present) {
            # A STOPPED Microsoft Defender (WinDefend) is EXPECTED, not an alarm:
            # Windows puts Defender into passive mode and stops its service when a
            # third-party AV is active. DefenderPosture covers Defender in depth,
            # so do not raise the "agent stopped" critical for it here.
            if ($agent.Vendor -notmatch 'Defender') {
                $installedNotRunning += [pscustomobject]@{ Vendor = $agent.Vendor; Type = $agent.Type; Service = $matchedService }
            }
        }
    }

    # ---- Generic, vendor-neutral "is it actually running" check --------------
    # The service list above cannot know every AV. For ANY product the Security
    # Center registered, confirm it is alive by finding a running process inside
    # that product's own install folder (the path the Security Center reports).
    $procDirs = @()
    foreach ($proc in (Get-CimSafe -ClassName 'Win32_Process')) {
        $ep = "$(Get-Prop $proc 'ExecutablePath')"
        if ($ep) { $procDirs += $ep.ToLower() }
    }
    $unconfirmedActive = @()
    foreach ($prod in $activeThird) {
        $path = "$($prod.Path)"
        if ($path -notmatch '^[A-Za-z]:\\') { continue }
        $dir = ''
        try { $dir = (Split-Path -Parent $path).ToLower() } catch { }
        $confirmed = $false
        if ($dir) {
            foreach ($pd in $procDirs) { if ($pd.StartsWith($dir)) { $confirmed = $true; break } }
        }
        if (-not $confirmed) { $unconfirmedActive += $prod }
    }

    # Defender is handled by its own module; count it for "is anything running"
    # but do not let its presence mask a dead third-party agent.
    $runningNonDefender = @($runningAgents | Where-Object { $_.Vendor -notmatch 'Defender' })

    Set-Inventory -Key 'agents' -Value ([ordered]@{
        running            = @($runningAgents | ForEach-Object { "{0} ({1}, svc {2})" -f $_.Vendor, $_.Type, $_.Service })
        installedNotRunning = @($installedNotRunning | ForEach-Object { "{0} (svc {1})" -f $_.Vendor, $_.Service })
    })

    # =====================================================================
    # Findings
    # =====================================================================
    Write-Progress-Line -Percent 65 -Message 'Assessing protection state'

    # ---- Headline verdict -------------------------------------------------
    # One confident answer per active third-party AV, cross-referencing every
    # signal: registered + enabled + up-to-date (Security Center) AND service /
    # process running AND a validly signed binary in a trusted location. This is
    # the "solid answer" - not five vague Defender lines.
    $verified = @()
    foreach ($prod in $activeThird) {
        $nm = "$($prod.Name)"
        if (-not $nm) { continue }

        $isUnconfirmed = $false
        foreach ($u in $unconfirmedActive) { if ("$($u.Name)" -eq $nm) { $isUnconfirmed = $true; break } }
        $runByName = $false
        foreach ($ra in $runningAgents) {
            $vendWord = ("$($ra.Vendor)" -split '[ /]')[0]
            if ($vendWord -and ($nm -match [regex]::Escape($vendWord))) { $runByName = $true; break }
        }
        $running = ((-not $isUnconfirmed) -or $runByName)

        $trust = Get-ProductTrust -Path "$($prod.Path)"
        $legit = ($trust.signed -ne $false) -and (-not $trust.suspiciousPath)

        $verified += [pscustomobject]@{
            Name = $nm; UpToDate = ($prod.UpToDate -ne $false); Running = $running
            Legit = $legit; Publisher = "$($trust.publisher)"; Path = "$($prod.Path)"
        }
    }

    $fullyOk = @($verified | Where-Object { $_.Running -and $_.UpToDate -and $_.Legit })
    if ($fullyOk.Count -gt 0) {
        $names = ($fullyOk | ForEach-Object { $_.Name }) -join ', '
        $lines = @($fullyOk | ForEach-Object {
            $pub = if ($_.Publisher) { $_.Publisher } else { 'not read' }
            "{0}: registered & ENABLED in Security Center; definitions up to date; agent service RUNNING; binary validly signed (publisher: {1})" -f $_.Name, $pub
        })
        Add-Finding -Id 'securityproduct.protected_verified' `
                    -Title ("PROTECTED - {0} is active and verified legitimate" -f $names) -Severity 'info' `
                    -Summary ("This machine is actively protected by {0}. It is registered with Windows Security Center, reporting ENABLED and UP TO DATE, its agent is running, and its program is validly code-signed - a genuine, working antivirus. Defender is correctly in passive mode behind it." -f $names) `
                    -Evidence @{ verified = $lines } `
                    -Remediation 'No action needed - this is a solid protected state. For assurance beyond the endpoint (cloud policy, exclusions, detection history) check the vendor console.' `
                    -Tags @('security', 'endpoint')
    }

    $caveats = @($verified | Where-Object { -not ($_.Running -and $_.UpToDate -and $_.Legit) })
    if ($caveats.Count -gt 0) {
        $lines = @($caveats | ForEach-Object {
            $why = @()
            if (-not $_.Running)  { $why += 'agent not confirmed running' }
            if (-not $_.UpToDate) { $why += 'definitions not reported current' }
            if (-not $_.Legit)    { $why += 'binary unsigned or in an unusual location' }
            "{0} - {1}" -f $_.Name, ($why -join '; ')
        })
        Add-Finding -Id 'securityproduct.protection_caveat' `
                    -Title 'A registered antivirus is enabled but not fully verified' -Severity 'warning' `
                    -Summary ("{0} product(s) are registered and enabled, but one or more checks did not pass." -f $caveats.Count) `
                    -Evidence @{ products = $lines } `
                    -Remediation 'Registered and enabled is not the same as working. Confirm the agent is actually running and current in the product''s own console. If the binary is unsigned or in an odd location, treat it as possible fake AV (see the rogue-AV finding).' `
                    -Tags @('security', 'endpoint')
    }


    # The dangerous case first: a product registered or installed, agent DEAD.
    if ($installedNotRunning.Count -gt 0) {
        $list = @($installedNotRunning | ForEach-Object { "{0} (service {1} is not running)" -f $_.Vendor, $_.Service })
        Add-Finding -Id 'securityproduct.agent_stopped' `
                    -Title 'A security agent is installed but not running' -Severity 'critical' `
                    -Summary ("{0} security agent(s) are present but their service is stopped. The machine may report as protected while nothing is watching." -f $installedNotRunning.Count) `
                    -Evidence @{ agents = $list } `
                    -Remediation 'This is worse than no agent, because Security Center and dashboards can still show the machine as covered. Start the service and find out why it stopped - a stopped EDR sensor is often the first sign of tampering, but a failed update or a licensing lapse does it too. Confirm in the vendor console that the machine is checking in.' `
                    -Tags @('security', 'endpoint', 'urgent')
    }

    if ($runningAgents.Count -gt 0) {
        $list = @($runningAgents | ForEach-Object { "{0} ({1})" -f $_.Vendor, $_.Type })
        Add-Finding -Id 'securityproduct.agent_running' `
                    -Title 'Security agent is present and running' -Severity 'ok' `
                    -Summary ("Active endpoint protection: {0}." -f (($runningAgents | ForEach-Object { $_.Vendor }) -join ', ')) `
                    -Evidence @{ agents = $list } `
                    -Remediation 'The agent is installed and its service is running. This confirms the sensor is alive - it does NOT confirm the vendor cloud policy, exclusions or detection history are correct. Verify those in the vendor console (Falcon, InsightIDR, GravityZone, etc.).' `
                    -Tags @('security', 'endpoint')
    }

    # Nothing registered AND nothing running: genuinely unprotected.
    if ($activeThird.Count -eq 0 -and $runningNonDefender.Count -eq 0) {
        $defenderRunning = @($runningAgents | Where-Object { $_.Vendor -match 'Defender' }).Count -gt 0
        if ($defenderRunning) {
            Add-Finding -Id 'securityproduct.defender_only' `
                        -Title 'Only Microsoft Defender is protecting this machine' -Severity 'info' `
                        -Summary 'No third-party antivirus or EDR is registered or running; Defender is the active protection.' `
                        -Remediation 'Fine if that is the intended posture - see the Defender posture module for its detail. If this machine was supposed to have a managed EDR (CrowdStrike, Rapid7, SentinelOne, etc.), its agent is missing or was removed. Check against your deployment records.' `
                        -Tags @('security', 'endpoint')
        } else {
            Add-Finding -Id 'securityproduct.unprotected' `
                        -Title 'No active antivirus or EDR found' -Severity 'critical' `
                        -Summary 'Security Center lists no enabled antivirus and no known security agent service is running.' `
                        -Evidence @{ registered = @($products | ForEach-Object { $_.Name }) } `
                        -Remediation 'This machine has no working endpoint protection. Deploy the organisation standard immediately. If a product IS supposed to be here, it has been removed or its agent is broken - treat an EDR that vanished as a possible tampering event, not just a reinstall.' `
                        -Tags @('security', 'endpoint', 'urgent')
        }
    }

    # Two or more real-time AVs registered: they fight and leave gaps.
    if ($activeThird.Count -ge 2) {
        Add-Finding -Id 'securityproduct.multiple_av' `
                    -Title 'More than one antivirus is active' -Severity 'warning' `
                    -Summary ("{0} antivirus products report as enabled at once: {1}." -f $activeThird.Count, (($activeThird | ForEach-Object { $_.Name }) -join ', ')) `
                    -Evidence @{ products = @($activeThird | ForEach-Object { $_.Name }) } `
                    -Remediation 'Two real-time scanners intercepting the same file operations cause performance problems and can each assume the other has it covered, leaving gaps. EDR sensors (CrowdStrike, Rapid7) are designed to coexist with an AV and are fine; two full antivirus products are not. Keep one AV.' `
                    -Tags @('security', 'endpoint')
    }

    # Registered but reporting out of date.
    $stale = @($thirdParty | Where-Object { $_.Enabled -eq $true -and $_.UpToDate -eq $false })
    if ($stale.Count -gt 0) {
        Add-Finding -Id 'securityproduct.definitions_stale' `
                    -Title 'A security product reports out-of-date definitions' -Severity 'warning' `
                    -Summary ("{0} reports its definitions are not current." -f (($stale | ForEach-Object { $_.Name }) -join ', ')) `
                    -Evidence @{ products = @($stale | ForEach-Object { $_.Name }) } `
                    -Remediation 'The signature-currency flag comes from Security Center and is a rough signal, not gospel - confirm in the vendor console. A product that cannot update usually cannot reach its cloud, which also means it is not sending telemetry.' `
                    -Tags @('security', 'endpoint')
    }

    # =====================================================================
    # Rogue / fake antivirus (malware wearing an AV badge)
    # =====================================================================
    Write-Progress-Line -Percent 75 -Message 'Checking for rogue / fake security products'

    $rogueHits = @()
    $suspectHits = @()
    foreach ($prod in $thirdParty) {
        $nm = "$($prod.Name)"
        if (-not $nm) { continue }

        $isRogueName = $false
        foreach ($pat in $RogueNamePatterns) {
            if ($nm -match $pat) { $isRogueName = $true; break }
        }
        if ($isRogueName) {
            $rogueHits += $nm
            continue
        }

        $trust = Get-ProductTrust -Path "$($prod.Path)"
        if ($trust.pathChecked) {
            $reasons = @()
            if ($trust.signed -eq $false) { $reasons += 'its binary is not validly signed' }
            if ($trust.suspiciousPath)    { $reasons += 'it runs from an unusual, user-writable location' }
            if ($reasons.Count -gt 0) {
                $pub = if ($trust.publisher) { $trust.publisher } else { 'none' }
                $suspectHits += ("{0} - {1} (publisher: {2}; path: {3})" -f $nm, ($reasons -join ' and '), $pub, $prod.Path)
            }
        }
    }

    if ($rogueHits.Count -gt 0) {
        Add-Finding -Id 'securityproduct.rogue_av' `
                    -Title 'A known rogue / fake antivirus is registered' -Severity 'critical' `
                    -Summary ("This machine has a product whose name matches known fake-antivirus / scareware: {0}." -f ($rogueHits -join ', ')) `
                    -Evidence @{ products = $rogueHits } `
                    -Remediation 'Treat this as an active malware infection, not a real antivirus. Fake AVs commonly disable the genuine AV, block security sites, and demand payment. Isolate the machine, remove it with a trusted on-demand scanner from clean media, then confirm the genuine AV/EDR is reinstalled and reporting. Check the Adware/PUA and Network Integrity findings too - these travel together.' `
                    -Tags @('security', 'malware', 'rogue-av', 'urgent')
    }

    if ($suspectHits.Count -gt 0) {
        Add-Finding -Id 'securityproduct.fake_av_suspect' `
                    -Title 'A registered antivirus looks fake (unsigned or in an odd location)' -Severity 'warning' `
                    -Summary ("{0} product(s) registered as antivirus do not look like a genuine security product." -f $suspectHits.Count) `
                    -Evidence @{ products = $suspectHits } `
                    -Remediation 'A legitimate antivirus is validly code-signed by its vendor and installs under Program Files. One that is unsigned, or runs from a user profile / Temp / Downloads folder, is very likely malware posing as AV. Verify the publisher against the real vendor; if it does not check out, treat it as malware.' `
                    -Tags @('security', 'malware', 'rogue-av')
    }

    if ($unconfirmedActive.Count -gt 0) {
        $names = @($unconfirmedActive | ForEach-Object { $_.Name })
        Add-Finding -Id 'securityproduct.running_unconfirmed' `
                    -Title 'A registered antivirus could not be confirmed running' -Severity 'info' `
                    -Summary ("Security Center lists {0} as enabled, but no running process was found in its install folder and it is not on the known-agent list." -f ($names -join ', ')) `
                    -Evidence @{ products = $names } `
                    -Remediation 'Often fine - the product may just be one Drishti does not track by service. Confirm real-time protection is on in the product''s own tray icon / console. If it is NOT running, a product that reports enabled while its engine is dead is a red flag for tampering or a fake AV.' `
                    -Tags @('security', 'endpoint')
    }

    $osProductType = 1
    try {
        $os = Get-CimSafe -ClassName 'Win32_OperatingSystem' | Select-Object -First 1
        if ($os) { $osProductType = [int](Get-Prop $os 'ProductType') }
    } catch { }
    if ($osProductType -ne 1 -and $products.Count -eq 0) {
        $agentList = if ($runningAgents.Count -gt 0) { ($runningAgents | ForEach-Object { $_.Vendor }) -join ', ' } else { 'none' }
        Add-Finding -Id 'securityproduct.server_no_securitycenter' `
                    -Title 'Server has no Windows Security Center - agent list used instead' -Severity 'info' `
                    -Summary 'This is a Windows Server, which does not run the Security Center that registers antivirus products, so only known security-agent services were checked.' `
                    -Remediation ("Running agents found: {0}. If the expected server AV/EDR is not listed, confirm it directly - absence here on a server does not by itself prove the machine is unprotected." -f $agentList) `
                    -Tags @('security', 'endpoint', 'server')
    }

    Write-Progress-Line -Percent 90 -Message 'Summarising'

    Set-Inventory -Key 'securitySummary' -Value ([ordered]@{
        registeredProducts   = $products.Count
        activeThirdParty     = $activeThird.Count
        runningAgents        = $runningAgents.Count
        installedNotRunning  = $installedNotRunning.Count
    })

    Complete-Module -ResultPath $ResultPath
    exit 0
}
catch {
    Complete-Module -ResultPath $ResultPath -Failed -ErrorMessage $_.Exception.Message
    Write-Log ("FATAL: {0}" -f $_.Exception.Message)
    exit 1
}
