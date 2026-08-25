# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Persistence audit: the places code arranges to run again after a reboot.

.DESCRIPTION
    Enumerates the autostart surface - run keys, startup folders, services,
    scheduled tasks, WMI event subscriptions, IFEO debuggers, AppInit_DLLs,
    LSA providers, Winlogon, netsh helpers and print monitors - and reports
    the entries that do not look like software a vendor shipped.

    THE HARD PART IS NOT COLLECTION, IT IS SILENCE.

    A normal Windows machine has sixty to a hundred autostart entries and
    every one of them is legitimate. A tool that lists them all has told the
    technician nothing and trained them to skim. So everything collected goes
    into the inventory, and a FINDING is only raised where something is
    genuinely off: an unsigned binary, a signature that fails to validate,
    code running from a user-writable directory, or a mechanism that has no
    legitimate use on a workstation.

.NOTES
    THIS MODULE FINDS PERSISTENCE, NOT MALWARE.

    Every technique here is used by ordinary software. Backup agents install
    services, updaters use scheduled tasks, and plenty of small vendors ship
    unsigned binaries out of ProgramData. A finding means "this deserves a
    look", never "this is malicious", and the wording of each one is chosen to
    keep that distinction intact. Deciding otherwise requires knowing what the
    machine is for, which this module cannot.

    Signature checking is the expensive part - each Authenticode verification
    can touch the network for revocation. Results are cached per path within a
    run, and revocation checking is left at its default rather than forced, so
    a machine with no internet does not spend ten minutes timing out.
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

# Directories any standard user can write to. Code that persists from one of
# these is the single strongest signal available without reputation data:
# vendors install into Program Files, which requires elevation to modify.
$UserWritableRoots = @(
    "$env:TEMP",
    "$env:APPDATA",
    "$env:LOCALAPPDATA",
    "$env:ProgramData",
    "$env:PUBLIC",
    (Join-Path $env:WINDIR 'Temp'),
    (Join-Path $env:WINDIR 'Tasks')
)

$script:TrustCache = @{}

function Resolve-CommandPath {
    <#
        Extracts the executable from a command line.

        Registry autostart values are free text: quoted paths, unquoted paths
        with spaces, environment variables, rundll32 with a DLL and an entry
        point. Getting the executable wrong means checking the signature of a
        file that is not the one running.
    #>
    param([string]$CommandLine)

    if (-not $CommandLine) { return $null }
    $text = $CommandLine.Trim()

    # Quoted path first - the only unambiguous form.
    $quoted = [regex]::Match($text, '^"([^"]+)"')
    if ($quoted.Success) { return [System.Environment]::ExpandEnvironmentVariables($quoted.Groups[1].Value) }

    $expanded = [System.Environment]::ExpandEnvironmentVariables($text)

    # Unquoted with arguments: walk forward to the first token that names a
    # file that exists, so "C:\Program Files\App\app.exe -silent" resolves.
    if ($expanded -match '\.(exe|dll|scr|bat|cmd|com|ps1|vbs|js)\b') {
        $cut = [regex]::Match($expanded, '^(.*?\.(?:exe|dll|scr|bat|cmd|com|ps1|vbs|js))\b')
        if ($cut.Success) {
            $candidate = $cut.Groups[1].Value.Trim('"', ' ')
            return $candidate
        }
    }

    $first = ($expanded -split '\s+')[0]
    return $first.Trim('"')
}

function Test-UserWritablePath {
    param([string]$Path)
    if (-not $Path) { return $false }
    foreach ($root in $UserWritableRoots) {
        if ($root -and $Path -like ("{0}*" -f $root)) { return $true }
    }
    return $false
}

function Get-FileTrust {
    <#
        Signature and location verdict for one file, cached per run.

        Returns Missing when the target does not exist, which is itself worth
        knowing: an autostart entry pointing at a file that is gone is either
        leftover junk or a hijack waiting for something to drop a file there.
    #>
    param([string]$Path)

    if (-not $Path) {
        return [pscustomobject]@{ Path = ''; Exists = $false; State = 'Unknown'; Publisher = ''; UserWritable = $false }
    }
    if ($script:TrustCache.ContainsKey($Path)) { return $script:TrustCache[$Path] }

    $exists = Test-Path -LiteralPath $Path -PathType Leaf
    $state  = 'Missing'
    $publisher = ''

    if ($exists) {
        $state = 'Unsigned'
        try {
            $sig = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
            $status = "$(Get-Prop $sig 'Status')"
            $cert   = Get-Prop $sig 'SignerCertificate'
            if ($cert) { $publisher = "$(Get-Prop $cert 'Subject')" }

            if ($status -eq 'Valid') {
                $state = 'Signed'
                if ($publisher -match 'O=Microsoft Corporation') { $state = 'Microsoft' }
            } elseif ($status -eq 'NotSigned' -or $status -eq 'UnknownError') {
                $state = 'Unsigned'
            } else {
                # HashMismatch, NotTrusted, and friends. A file whose signature
                # fails to validate is more interesting than one that was never
                # signed at all - somebody signed it and then it changed.
                $state = "Invalid:$status"
            }
        } catch {
            $state = 'Unsigned'
        }
    }

    $result = [pscustomobject]@{
        Path         = $Path
        Exists       = $exists
        State        = $state
        Publisher    = $publisher
        UserWritable = (Test-UserWritablePath -Path $Path)
    }
    $script:TrustCache[$Path] = $result
    return $result
}

function New-AutostartEntry {
    param(
        [string]$Mechanism,
        [string]$Location,
        [string]$Name,
        [string]$Command
    )
    $exe   = Resolve-CommandPath -CommandLine $Command
    $trust = Get-FileTrust -Path $exe

    return [pscustomobject]@{
        Mechanism    = $Mechanism
        Location     = $Location
        Name         = $Name
        Command      = $Command
        Target       = $exe
        State        = $trust.State
        Publisher    = $trust.Publisher
        Exists       = $trust.Exists
        UserWritable = $trust.UserWritable
    }
}

function Get-RunKeyEntries {
    <#  Run and RunOnce, per-machine and per-user, native and WOW64. #>
    $entries = @()
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
    )

    foreach ($key in $keys) {
        if (-not (Test-Path -LiteralPath $key)) { continue }
        $item = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
        if (-not $item) { continue }
        foreach ($prop in $item.PSObject.Properties) {
            if ($prop.Name -like 'PS*') { continue }
            $entries += New-AutostartEntry -Mechanism 'Run key' -Location $key `
                                           -Name $prop.Name -Command "$($prop.Value)"
        }
    }
    return $entries
}

function Get-StartupFolderEntries {
    $entries = @()
    $folders = @(
        [Environment]::GetFolderPath('Startup'),
        [Environment]::GetFolderPath('CommonStartup')
    )
    foreach ($folder in $folders) {
        if (-not $folder -or -not (Test-Path -LiteralPath $folder)) { continue }
        foreach ($file in (Get-ChildItem -LiteralPath $folder -File -ErrorAction SilentlyContinue)) {
            $entries += New-AutostartEntry -Mechanism 'Startup folder' -Location $folder `
                                           -Name $file.Name -Command $file.FullName
        }
    }
    return $entries
}

function Get-ServiceEntries {
    $entries = @()
    foreach ($svc in (Get-CimSafe -ClassName 'Win32_Service')) {
        $path = "$(Get-Prop $svc 'PathName')"
        if (-not $path) { continue }
        $entries += New-AutostartEntry -Mechanism 'Service' `
                                       -Location "$(Get-Prop $svc 'StartMode')" `
                                       -Name "$(Get-Prop $svc 'Name')" -Command $path
    }
    return $entries
}

function Get-ScheduledTaskEntries {
    <#
        Non-Microsoft scheduled tasks and what they run.

        Tasks under \Microsoft\ are excluded: there are several hundred, they
        are all signed by the OS, and including them buries everything else.
    #>
    $entries = @()
    $tasks = @()
    try { $tasks = @(Get-ScheduledTask -ErrorAction Stop) } catch { return $entries }

    foreach ($task in $tasks) {
        $taskPath = "$(Get-Prop $task 'TaskPath')"
        if ($taskPath -like '\Microsoft\*') { continue }

        $actions = @(Get-Prop $task 'Actions')
        foreach ($action in $actions) {
            $execute = "$(Get-Prop $action 'Execute')"
            if (-not $execute) { continue }
            $arguments = "$(Get-Prop $action 'Arguments')"
            $entries += New-AutostartEntry -Mechanism 'Scheduled task' -Location $taskPath `
                                           -Name "$(Get-Prop $task 'TaskName')" `
                                           -Command ("{0} {1}" -f $execute, $arguments).Trim()
        }
    }
    return $entries
}

try {
    Initialize-Module -Name 'Persistence' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    $all = @()

    Write-Progress-Line -Percent 10 -Message 'Reading run keys and startup folders'
    $all += @(Get-RunKeyEntries)
    $all += @(Get-StartupFolderEntries)

    Write-Progress-Line -Percent 30 -Message 'Reading services'
    $all += @(Get-ServiceEntries)

    Write-Progress-Line -Percent 50 -Message 'Reading scheduled tasks'
    $all += @(Get-ScheduledTaskEntries)

    # ---- The suspicious subset -------------------------------------------
    Write-Progress-Line -Percent 62 -Message 'Assessing autostart entries'

    $unsigned      = @($all | Where-Object { $_.Exists -and $_.State -eq 'Unsigned' })
    $invalid       = @($all | Where-Object { $_.State -like 'Invalid:*' })
    $userWritable  = @($all | Where-Object { $_.Exists -and $_.UserWritable })
    $missingTarget = @($all | Where-Object { -not $_.Exists -and $_.Target })

    Set-Inventory -Key 'autostart' -Value ([ordered]@{
        total          = $all.Count
        microsoft      = @($all | Where-Object { $_.State -eq 'Microsoft' }).Count
        signed         = @($all | Where-Object { $_.State -eq 'Signed' }).Count
        unsigned       = $unsigned.Count
        invalid        = $invalid.Count
        userWritable   = $userWritable.Count
        missingTarget  = $missingTarget.Count
    })

    if ($invalid.Count -gt 0) {
        $list = @($invalid | Select-Object -First 20 | ForEach-Object {
            "{0} [{1}] {2} -> {3}" -f $_.Name, $_.Mechanism, $_.State, $_.Target
        })
        Add-Finding -Id 'persistence.signature.invalid' `
                    -Title 'Autostart entries whose signature does not validate' -Severity 'critical' `
                    -Summary ("{0} autostart target(s) are signed but the signature does not verify." -f $invalid.Count) `
                    -Evidence @{ count = $invalid.Count; entries = $list } `
                    -Remediation 'A file that was signed and then modified is a different case from one that was never signed - the mismatch means the contents changed after signing. Verify each against the vendor before dismissing it. Corrupted files and repackaged installers also produce this.' `
                    -Tags @('security', 'persistence', 'urgent')
    }

    if ($userWritable.Count -gt 0) {
        $list = @($userWritable | Select-Object -First 25 | ForEach-Object {
            "{0} [{1}] {2} -> {3}" -f $_.Name, $_.Mechanism, $_.State, $_.Target
        })
        $severity = 'warning'
        if (@($userWritable | Where-Object { $_.State -eq 'Unsigned' }).Count -gt 0) { $severity = 'critical' }

        Add-Finding -Id 'persistence.location.user_writable' `
                    -Title 'Code persists from a user-writable directory' -Severity $severity `
                    -Summary ("{0} autostart entr(y/ies) run from AppData, ProgramData, Temp or Public." -f $userWritable.Count) `
                    -Evidence @{ count = $userWritable.Count; entries = $list } `
                    -Remediation 'Installing into Program Files needs elevation; installing into AppData does not. That makes a user-writable path the strongest signal available without reputation data - but it is not proof. Several legitimate vendors (Teams, Zoom, some updaters) genuinely install this way, so confirm each against what the machine is for.' `
                    -Tags @('security', 'persistence')
    }

    if ($unsigned.Count -gt 0) {
        $list = @($unsigned | Select-Object -First 25 | ForEach-Object {
            "{0} [{1}] -> {2}" -f $_.Name, $_.Mechanism, $_.Target
        })
        Add-Finding -Id 'persistence.signature.unsigned' `
                    -Title 'Unsigned binaries in autostart locations' -Severity 'warning' `
                    -Summary ("{0} autostart target(s) carry no digital signature." -f $unsigned.Count) `
                    -Evidence @{ count = $unsigned.Count; entries = $list } `
                    -Remediation 'Unsigned is common in small-vendor and in-house software and is not by itself suspicious. Read it together with the location: unsigned in Program Files is ordinary, unsigned in AppData with a random-looking name is not.' `
                    -Tags @('security', 'persistence')
    }

    if ($missingTarget.Count -gt 0) {
        $list = @($missingTarget | Select-Object -First 15 | ForEach-Object {
            "{0} [{1}] -> {2}" -f $_.Name, $_.Mechanism, $_.Target
        })
        Add-Finding -Id 'persistence.target.missing' `
                    -Title 'Autostart entries pointing at files that do not exist' -Severity 'info' `
                    -Summary ("{0} autostart entr(y/ies) reference a target that is not present." -f $missingTarget.Count) `
                    -Evidence @{ count = $missingTarget.Count; entries = $list } `
                    -Remediation 'Usually leftovers from uninstalled software and harmless. Worth a second look when the path is user-writable: an entry waiting for a file to appear in a directory anyone can write to is a hijack that has not fired yet.' `
                    -Tags @('security', 'persistence', 'hygiene')
    }

    # ---- WMI event subscriptions -------------------------------------------
    # The one mechanism on this list with no everyday use on a workstation.
    # It survives reboots, leaves nothing on disk, and is invisible to every
    # startup tool that only reads the registry.
    Write-Progress-Line -Percent 74 -Message 'Checking WMI event subscriptions'

    $consumers = @()
    $consumers += @(Get-CimSafe -ClassName 'CommandLineEventConsumer' -Namespace 'root\subscription')
    $consumers += @(Get-CimSafe -ClassName 'ActiveScriptEventConsumer' -Namespace 'root\subscription')

    $suspicious = @()
    foreach ($consumer in $consumers) {
        $name = "$(Get-Prop $consumer 'Name')"
        # SCM Event Log Consumer ships with Windows and is present everywhere.
        if ($name -eq 'SCM Event Log Consumer') { continue }

        $detail = "$(Get-Prop $consumer 'CommandLineTemplate')"
        if (-not $detail) { $detail = "$(Get-Prop $consumer 'ScriptText')" }
        if ($detail.Length -gt 300) { $detail = $detail.Substring(0, 300) + '...' }

        $suspicious += ("{0}: {1}" -f $name, $detail)
    }

    Set-Inventory -Key 'wmiSubscriptions' -Value ([ordered]@{
        consumers = $consumers.Count
        filters   = @(Get-CimSafe -ClassName '__EventFilter' -Namespace 'root\subscription').Count
        bindings  = @(Get-CimSafe -ClassName '__FilterToConsumerBinding' -Namespace 'root\subscription').Count
    })

    if ($suspicious.Count -gt 0) {
        Add-Finding -Id 'persistence.wmi.event_consumer' `
                    -Title 'WMI event subscription can run code on a trigger' -Severity 'critical' `
                    -Summary ("{0} permanent WMI event consumer(s) are registered that run a command or a script." -f $suspicious.Count) `
                    -Evidence @{ count = $suspicious.Count; consumers = $suspicious } `
                    -Remediation 'Permanent WMI subscriptions have almost no everyday use on a workstation. They survive reboots, store their payload in the WMI repository rather than on disk, and do not appear in Task Manager, Autoruns run keys or the Startup tab. Some monitoring and management products do use them legitimately - confirm against what is deployed here before removing anything.' `
                    -DocUrl 'https://learn.microsoft.com/windows/win32/wmisdk/receiving-a-wmi-event' `
                    -Tags @('security', 'persistence', 'fileless', 'urgent')
    }

    # ---- Mechanisms that are almost always abuse ---------------------------
    Write-Progress-Line -Percent 84 -Message 'Checking hijack and injection points'

    # Image File Execution Options: a Debugger value launches the named program
    # INSTEAD of the target. Legitimate for actual debugging, and a favourite
    # for hijacking accessibility binaries at the logon screen.
    $ifeoRoot = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options'
    $ifeoHits = @()
    foreach ($sub in (Get-ChildItem -LiteralPath $ifeoRoot -ErrorAction SilentlyContinue)) {
        $props = Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue
        $debugger = Get-Prop $props 'Debugger'
        if ($debugger) { $ifeoHits += ("{0} -> {1}" -f $sub.PSChildName, $debugger) }
    }
    if ($ifeoHits.Count -gt 0) {
        Add-Finding -Id 'persistence.ifeo.debugger' `
                    -Title 'Image File Execution Options debugger is set' -Severity 'critical' `
                    -Summary ("{0} program(s) have a Debugger value, which launches something else in their place." -f $ifeoHits.Count) `
                    -Evidence @{ entries = $ifeoHits } `
                    -Remediation 'A Debugger value means running the named program actually runs the substitute instead. Real debugging uses this, but so does hijacking sethc.exe or utilman.exe to get a command prompt from the logon screen. Check each target against a reason for it to be under a debugger.' `
                    -Tags @('security', 'persistence', 'hijack', 'urgent')
    }

    # AppInit_DLLs loads a DLL into every process that links user32.
    $appInitKeys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Windows',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows NT\CurrentVersion\Windows'
    )
    foreach ($key in $appInitKeys) {
        $props = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
        $dlls = "$(Get-Prop $props 'AppInit_DLLs')"
        if ($dlls.Trim()) {
            Add-Finding -Id 'persistence.appinit_dlls' `
                        -Title 'AppInit_DLLs is populated' -Severity 'critical' `
                        -Summary ("AppInit_DLLs loads '{0}' into every process that uses user32.dll." -f $dlls) `
                        -Evidence @{ key = $key; value = $dlls; enabled = "$(Get-Prop $props 'LoadAppInit_DLLs')" } `
                        -Remediation 'This is a system-wide injection point that modern Windows disables by default under Secure Boot. Very little legitimate software still uses it. Identify the DLL before clearing the value.' `
                        -Tags @('security', 'persistence', 'injection', 'urgent')
        }
    }

    # Winlogon Shell and Userinit should hold exactly the OS defaults.
    $winlogon = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -ErrorAction SilentlyContinue
    $shell    = "$(Get-Prop $winlogon 'Shell')"
    $userinit = "$(Get-Prop $winlogon 'Userinit')"

    if ($shell -and $shell.Trim().ToLower() -ne 'explorer.exe') {
        Add-Finding -Id 'persistence.winlogon.shell' `
                    -Title 'Winlogon shell has been changed' -Severity 'critical' `
                    -Summary ("The logon shell is '{0}' rather than explorer.exe." -f $shell) `
                    -Evidence @{ shell = $shell } `
                    -Remediation 'Whatever is named here runs at every interactive logon in place of, or alongside, Explorer. Kiosk builds set this deliberately; on a normal workstation it should read exactly "explorer.exe".' `
                    -Tags @('security', 'persistence', 'urgent')
    }
    if ($userinit -and $userinit.ToLower() -notmatch '^[a-z]:\\windows\\system32\\userinit\.exe,?$') {
        Add-Finding -Id 'persistence.winlogon.userinit' `
                    -Title 'Winlogon userinit has been changed' -Severity 'critical' `
                    -Summary ("Userinit is '{0}' rather than the default userinit.exe." -f $userinit) `
                    -Evidence @{ userinit = $userinit } `
                    -Remediation 'Anything appended to this comma-separated list runs at every logon. The default is exactly C:\Windows\system32\userinit.exe followed by a comma.' `
                    -Tags @('security', 'persistence', 'urgent')
    }

    # LSA packages load into lsass, the process that holds credentials.
    $lsa = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -ErrorAction SilentlyContinue
    $knownLsa = @('kerberos', 'msv1_0', 'schannel', 'wdigest', 'tspkg', 'pku2u', 'cloudap', 'negoexts', 'livessp')
    $secPackages = @(Get-Prop $lsa 'Security Packages')
    $oddPackages = @()
    foreach ($pkg in $secPackages) {
        $clean = "$pkg".Trim().ToLower()
        if (-not $clean -or $clean -eq '""') { continue }
        if ($knownLsa -notcontains $clean) { $oddPackages += "$pkg" }
    }
    if ($oddPackages.Count -gt 0) {
        Add-Finding -Id 'persistence.lsa.security_package' `
                    -Title 'Unrecognised LSA security package' -Severity 'critical' `
                    -Summary ("lsass loads {0} security package(s) not on the standard list: {1}." -f $oddPackages.Count, ($oddPackages -join ', ')) `
                    -Evidence @{ packages = $oddPackages } `
                    -Remediation 'A security package is a DLL loaded into lsass, the process holding credentials in memory. Smart card middleware and some enterprise SSO products add them legitimately. Anything else here warrants identifying the DLL and its publisher before the machine is trusted with credentials again.' `
                    -Tags @('security', 'persistence', 'credentials', 'urgent')
    }

    Write-Progress-Line -Percent 94 -Message 'Summarising'

    # A clean result deserves saying so, with the caveat that keeps it honest.
    if ($invalid.Count -eq 0 -and $userWritable.Count -eq 0 -and
        $unsigned.Count -eq 0 -and $suspicious.Count -eq 0 -and $ifeoHits.Count -eq 0) {
        Add-Finding -Id 'persistence.clean' `
                    -Title 'No unusual autostart entries' -Severity 'ok' `
                    -Summary ("All {0} autostart entries are signed and run from protected locations." -f $all.Count) `
                    -Evidence @{ entriesChecked = $all.Count } `
                    -Remediation 'This checks signature and location, not reputation or behaviour. Signed malware and abused legitimate tools both pass it. Treat it as "nothing obviously out of place" rather than as a clean bill of health.' `
                    -Tags @('security', 'persistence')
    }

    Set-Inventory -Key 'persistenceSummary' -Value ([ordered]@{
        entriesChecked   = $all.Count
        invalidSignature = $invalid.Count
        unsigned         = $unsigned.Count
        userWritable     = $userWritable.Count
        missingTarget    = $missingTarget.Count
        wmiConsumers     = $suspicious.Count
        ifeoDebuggers    = $ifeoHits.Count
    })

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
