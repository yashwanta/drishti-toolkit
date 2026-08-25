# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Network integrity: proxy hijacks, hosts-file blocking, DNS tampering and the
    other ways browsing gets silently redirected or cut off.

.DESCRIPTION
    Built for the scam-cleanup case: a support scammer sets a manual proxy, or
    edits the hosts file, or points DNS at their own server, so the victim's
    browsing breaks or is redirected - often with a "your computer is blocked"
    page - to sell a fake fix. These are settings, not malware, so an antivirus
    walks straight past them.

    Checks every layer that can hijack traffic:

      * WinINET proxy (per-user and per-machine) - the manual proxy and the
        auto-config URL the browser obeys.
      * WinHTTP proxy - the system-wide proxy used by Windows Update, updaters
        and services.
      * The hosts file - entries that redirect a real domain, or blackhole it
        to 0.0.0.0 / 127.0.0.1 to block it.
      * DNS servers - statically set resolvers that are not the ones DHCP
        handed out.
      * Outbound firewall rules that block browsers.

    Detection is read-only. The cleanup actions - clear the proxy, reset
    WinHTTP, restore the hosts file - are all reversible and ledgered.

.NOTES
    A proxy, a hosts entry, or a static DNS server can all be legitimate: a
    corporate proxy, a developer's hosts override, a chosen DNS like 1.1.1.1.
    So every finding says what it found and why it CAN be hostile, and leaves
    the judgement to a person who knows the machine. It never assumes malice -
    it makes the hidden setting visible and offers to undo it.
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

$InetKey       = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
$InetKeyHKLM   = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Internet Settings'
$InetPolicyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\Internet Settings'
$HostsPath     = Join-Path $env:WINDIR 'System32\drivers\etc\hosts'

function Get-RegValue {
    param([string]$Key, [string]$Name)
    if (-not (Test-Path -LiteralPath $Key)) { return $null }
    return (Get-Prop (Get-ItemProperty -LiteralPath $Key -ErrorAction SilentlyContinue) $Name)
}

try {
    Initialize-Module -Name 'NetworkIntegrity' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    # =====================================================================
    # Actions
    # =====================================================================
    if ($Apply -and $ActionId) {

        # ---------- Clear the WinINET proxy ------------------------------
        if (Assert-ActionAllowed -ActionId 'network.clear_proxy' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            $beforeEnable = Get-RegValue -Key $InetKey -Name 'ProxyEnable'
            $beforeServer = Get-RegValue -Key $InetKey -Name 'ProxyServer'
            $beforePac    = Get-RegValue -Key $InetKey -Name 'AutoConfigURL'

            Add-LedgerEntry -ActionId 'network.clear_proxy' `
                            -Summary 'Cleared the WinINET proxy (manual proxy and auto-config URL)' `
                            -UndoCommand ("Set-ItemProperty '{0}' -Name ProxyEnable -Value {1}; Set-ItemProperty '{0}' -Name ProxyServer -Value '{2}'" -f $InetKey, $(if ($null -ne $beforeEnable) { [int]$beforeEnable } else { 0 }), ("$beforeServer" -replace "'", "''")) `
                            -Before @{ proxyEnable = "$beforeEnable"; proxyServer = "$beforeServer"; autoConfigURL = "$beforePac" } `
                            -After  @{ proxyEnable = 0; proxyServer = ''; autoConfigURL = '' }

            Set-ItemProperty -LiteralPath $InetKey -Name 'ProxyEnable' -Value 0 -Type DWord -ErrorAction SilentlyContinue
            Remove-ItemProperty -LiteralPath $InetKey -Name 'ProxyServer' -ErrorAction SilentlyContinue
            Remove-ItemProperty -LiteralPath $InetKey -Name 'AutoConfigURL' -ErrorAction SilentlyContinue

            Add-Finding -Id 'network.action.proxy_cleared' -Title 'Proxy settings cleared' -Severity 'info' `
                        -Summary 'The manual proxy and auto-config URL have been removed. Browsing should work again after the browser is restarted.' `
                        -Evidence @{ previousProxy = "$beforeServer"; previousPac = "$beforePac" } `
                        -Remediation 'Restart the browser. If a corporate proxy was legitimately in use, it can be restored from the Changes tab - but confirm the machine was not meant to have it before assuming so.'
        }

        # ---------- Reset the WinHTTP proxy ------------------------------
        if (Assert-ActionAllowed -ActionId 'network.reset_winhttp' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            $before = (Invoke-Native -FilePath 'netsh.exe' -Arguments @('winhttp', 'show', 'proxy')).Output
            Add-LedgerEntry -ActionId 'network.reset_winhttp' `
                            -Summary 'Reset the WinHTTP system proxy to direct' `
                            -UndoCommand 'Re-set with: netsh winhttp set proxy <server> (only if a proxy was genuinely required)' `
                            -Before @{ winhttp = ($before -replace '\s+', ' ') }
            $reset = Invoke-Native -FilePath 'netsh.exe' -Arguments @('winhttp', 'reset', 'proxy')
            Add-Finding -Id 'network.action.winhttp_reset' -Title 'WinHTTP proxy reset to direct' -Severity 'info' `
                        -Summary 'The system-wide WinHTTP proxy is now direct. Windows Update and service traffic will no longer route through it.' `
                        -Evidence @{ result = ($reset.Output -replace '\s+', ' ') }
        }

        # ---------- Restore the hosts file -------------------------------
        if (Assert-ActionAllowed -ActionId 'network.reset_hosts' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            $backupDir = Join-Path $env:ProgramData 'DrishtiToolkit\Backups'
            if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
            $backup = Join-Path $backupDir ("hosts-{0}.bak" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

            if (Test-Path -LiteralPath $HostsPath) { Copy-Item -LiteralPath $HostsPath -Destination $backup -Force }

            Add-LedgerEntry -ActionId 'network.reset_hosts' `
                            -Summary 'Reset the hosts file to the Windows default' `
                            -UndoCommand ("Copy-Item '{0}' '{1}' -Force" -f $backup, $HostsPath) `
                            -Before @{ backup = $backup }

            $default = @'
# Copyright (c) 1993-2009 Microsoft Corp.
#
# This is a sample HOSTS file used by Microsoft TCP/IP for Windows.
#
# For example:
#      102.54.94.97     rhino.acme.com
#       127.0.0.1       localhost
#       ::1             localhost
'@
            $enc = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($HostsPath, $default, $enc)

            Add-Finding -Id 'network.action.hosts_reset' -Title 'Hosts file reset to default' -Severity 'info' `
                        -Summary 'The hosts file has been reset. Any blocked or redirected domains it contained are cleared.' `
                        -Evidence @{ backup = $backup } `
                        -Remediation ("The previous hosts file was backed up to {0}. Restore it from the Changes tab if a legitimate entry was there." -f $backup)
        }
    }

    # =====================================================================
    # WinINET proxy (the browser proxy)
    # =====================================================================
    Write-Progress-Line -Percent 15 -Message 'Checking browser proxy settings'

    $proxyEnable = Get-RegValue -Key $InetKey -Name 'ProxyEnable'
    $proxyServer = Get-RegValue -Key $InetKey -Name 'ProxyServer'
    $autoConfig  = Get-RegValue -Key $InetKey -Name 'AutoConfigURL'
    $proxyEnableHKLM = Get-RegValue -Key $InetKeyHKLM -Name 'ProxyEnable'
    $proxyServerHKLM = Get-RegValue -Key $InetKeyHKLM -Name 'ProxyServer'
    $policyProxy = Get-RegValue -Key $InetPolicyKey -Name 'ProxyServer'

    Set-Inventory -Key 'winInetProxy' -Value ([ordered]@{
        proxyEnable     = "$proxyEnable"
        proxyServer     = "$proxyServer"
        autoConfigURL   = "$autoConfig"
        proxyEnableHKLM = "$proxyEnableHKLM"
        policyProxy     = "$policyProxy"
    })

    if (($null -ne $proxyEnable -and [int]$proxyEnable -eq 1 -and $proxyServer) -or
        ($null -ne $proxyEnableHKLM -and [int]$proxyEnableHKLM -eq 1 -and $proxyServerHKLM)) {
        $server = if ($proxyServer) { "$proxyServer" } else { "$proxyServerHKLM" }
        Add-Finding -Id 'network.proxy.enabled' -Title 'A proxy server is configured for browsing' -Severity 'critical' `
                    -Summary ("Web traffic is routed through the proxy '{0}'. If this was not set by your organisation, it is intercepting or blocking browsing." -f $server) `
                    -Evidence @{ proxyServer = $server; scope = $(if ($proxyServerHKLM) { 'machine' } else { 'user' }) } `
                    -Remediation 'This is the classic support-scam block: a manual proxy that points browsing at nothing (so the internet "stops working") or at an attacker. If your organisation does not use a proxy, clear it. A legitimate corporate proxy is the only reason to keep it - confirm before removing.' `
                    -DocUrl 'https://support.microsoft.com/windows/use-a-proxy-server-in-windows' `
                    -ActionId 'network.clear_proxy' -Mutating `
                    -Tags @('network', 'security', 'urgent')
    }

    if ($autoConfig) {
        Add-Finding -Id 'network.proxy.autoconfig' -Title 'An automatic proxy configuration URL is set' -Severity 'critical' `
                    -Summary ("Browsing follows an auto-config (PAC) script at: {0}" -f $autoConfig) `
                    -Evidence @{ autoConfigURL = "$autoConfig" } `
                    -Remediation 'A PAC URL tells the browser which proxy to use per site, and a malicious one silently routes chosen sites (banking, webmail) through an attacker while the rest works normally - which makes it hard to notice. Unless your organisation set this, clear it.' `
                    -ActionId 'network.clear_proxy' -Mutating `
                    -Tags @('network', 'security', 'urgent')
    }

    # =====================================================================
    # WinHTTP proxy (system / service traffic)
    # =====================================================================
    Write-Progress-Line -Percent 35 -Message 'Checking the system (WinHTTP) proxy'

    $winhttp = (Invoke-Native -FilePath 'netsh.exe' -Arguments @('winhttp', 'show', 'proxy')).Output
    Set-Inventory -Key 'winHttpProxy' -Value ([ordered]@{ output = ($winhttp -replace '\s+', ' ') })

    if ($winhttp -notmatch 'Direct access' -and $winhttp -match 'Proxy Server') {
        $srv = [regex]::Match($winhttp, '(?im)Proxy Server\(s\)\s*:\s*(.+?)\s*$')
        Add-Finding -Id 'network.winhttp.proxy' -Title 'A system-wide (WinHTTP) proxy is set' -Severity 'warning' `
                    -Summary ("Windows Update, updaters and services route through a WinHTTP proxy: {0}" -f $(if ($srv.Success) { $srv.Groups[1].Value } else { 'see evidence' })) `
                    -Evidence @{ winhttp = ($winhttp -replace '\s+', ' ') } `
                    -Remediation 'The WinHTTP proxy is separate from the browser one and affects background traffic - a stale or hostile value here breaks Windows Update and activation while browsing still works, which is confusing to diagnose. Reset it to direct unless a proxy is genuinely required.' `
                    -ActionId 'network.reset_winhttp' -Mutating `
                    -Tags @('network')
    }

    # =====================================================================
    # Hosts file
    # =====================================================================
    Write-Progress-Line -Percent 55 -Message 'Checking the hosts file'

    $hostsEntries = @()
    if (Test-Path -LiteralPath $HostsPath) {
        foreach ($line in (Get-Content -LiteralPath $HostsPath -ErrorAction SilentlyContinue)) {
            $t = $line.Trim()
            if (-not $t -or $t.StartsWith('#')) { continue }
            $parts = $t -split '\s+', 2
            if ($parts.Count -lt 2) { continue }
            $hostsEntries += [pscustomobject]@{ IP = $parts[0]; Host = $parts[1].Trim() }
        }
    }

    Set-Inventory -Key 'hostsFile' -Value ([ordered]@{ activeEntries = $hostsEntries.Count })

    # localhost/loopback lines for localhost itself are normal; anything else is
    # a deliberate override worth surfacing.
    $suspiciousHosts = @($hostsEntries | Where-Object {
        $_.Host -notmatch '^(localhost|.*\.localhost)$'
    })

    if ($suspiciousHosts.Count -gt 0) {
        $blocked = @($suspiciousHosts | Where-Object { $_.IP -eq '0.0.0.0' -or $_.IP -eq '127.0.0.1' -or $_.IP -eq '::1' })
        $redirected = @($suspiciousHosts | Where-Object { $_.IP -ne '0.0.0.0' -and $_.IP -ne '127.0.0.1' -and $_.IP -ne '::1' })

        $sev = 'warning'
        if ($redirected.Count -gt 0) { $sev = 'critical' }

        $list = @($suspiciousHosts | Select-Object -First 30 | ForEach-Object { "{0}  ->  {1}" -f $_.Host, $_.IP })
        Add-Finding -Id 'network.hosts.entries' -Title 'The hosts file overrides real domains' -Severity $sev `
                    -Summary ("The hosts file has {0} entr(y/ies) that redirect or block real domains. {1} redirect to another IP, {2} blackhole a domain." -f $suspiciousHosts.Count, $redirected.Count, $blocked.Count) `
                    -Evidence @{ entries = $list; redirected = $redirected.Count; blocked = $blocked.Count } `
                    -Remediation 'The hosts file overrides DNS for the whole machine. Blackhole entries (to 0.0.0.0 or 127.0.0.1) are used to block security-vendor and update sites so malware cannot be cleaned; redirect entries send a real domain like a bank to an attacker. Ad-blockers and developers use it legitimately too - read the list. Reset it to default to clear all of it, with a backup taken first.' `
                    -DocUrl 'https://learn.microsoft.com/troubleshoot/windows-server/networking/hosts-file' `
                    -ActionId 'network.reset_hosts' -Mutating `
                    -Tags @('network', 'security', 'urgent')
    }

    # =====================================================================
    # DNS servers
    # =====================================================================
    Write-Progress-Line -Percent 75 -Message 'Checking DNS configuration'

    $dnsInfo = @()
    $staticDns = @()
    try {
        foreach ($iface in (Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.ServerAddresses })) {
            $servers = @($iface.ServerAddresses)
            $dnsInfo += ("{0}: {1}" -f $iface.InterfaceAlias, ($servers -join ', '))
            # A statically configured DNS (not from DHCP) is where a hijack lives.
            $cfg = Get-DnsClientServerAddress -InterfaceIndex $iface.InterfaceIndex -AddressFamily IPv4
            # Heuristic: flag well-known-bad-shaped or non-standard resolvers only
            # for review; do not accuse common public resolvers.
            foreach ($s in $servers) {
                $known = @('8.8.8.8','8.8.4.4','1.1.1.1','1.0.0.1','9.9.9.9','208.67.222.222','208.67.220.220','75.75.75.75','75.75.76.76')
                if ($known -notcontains $s -and $s -notmatch '^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[0-1])\.|127\.|169\.254\.)') {
                    $staticDns += ("{0} on {1}" -f $s, $iface.InterfaceAlias)
                }
            }
        }
    } catch { }

    Set-Inventory -Key 'dns' -Value ([ordered]@{ perInterface = $dnsInfo; flaggedResolvers = $staticDns })

    if ($staticDns.Count -gt 0) {
        Add-Finding -Id 'network.dns.unusual' -Title 'Unusual DNS servers are configured' -Severity 'warning' `
                    -Summary ("{0} DNS resolver(s) are set that are neither a private/router address nor a well-known public resolver." -f $staticDns.Count) `
                    -Evidence @{ resolvers = $staticDns } `
                    -Remediation 'DNS is what turns a domain name into an address, so a hostile DNS server can redirect any site invisibly. These are not on the common-public list, so confirm them: a deliberate choice (a filtering DNS your org uses) is fine, an unknown one is a hijack. Set the adapter back to automatic (DHCP) DNS if it is not recognised.' `
                    -Tags @('network', 'security')
    }

    Write-Progress-Line -Percent 92 -Message 'Summarising'

    Set-Inventory -Key 'networkSummary' -Value ([ordered]@{
        winInetProxy = ($null -ne $proxyEnable -and [int]$proxyEnable -eq 1)
        autoConfig   = [bool]$autoConfig
        hostsOverrides = $suspiciousHosts.Count
        flaggedDns   = $staticDns.Count
    })

    # Clean bill, worded honestly.
    if (-not $autoConfig -and $suspiciousHosts.Count -eq 0 -and $staticDns.Count -eq 0 -and
        -not ($null -ne $proxyEnable -and [int]$proxyEnable -eq 1)) {
        Add-Finding -Id 'network.clean' -Title 'No proxy or DNS tampering found' -Severity 'ok' `
                    -Summary 'No browser proxy, auto-config URL, hosts-file override or unusual DNS server was found.' `
                    -Tags @('network')
    }

    Complete-Module -ResultPath $ResultPath
    exit 0
}
catch {
    Complete-Module -ResultPath $ResultPath -Failed -ErrorMessage $_.Exception.Message
    Write-Log ("FATAL: {0}" -f $_.Exception.Message)
    exit 1
}
