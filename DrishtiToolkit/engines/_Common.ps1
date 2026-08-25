# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
    _Common.ps1 - shared helpers every engine dot-sources.

    This file implements the PowerShell half of the contract in docs/SCHEMA.md.
    Engines should never hand-build the result JSON; they call New-Finding,
    Add-Finding, Set-Inventory and Complete-Module and let this file guarantee
    the shape.

    Dot-source it from an engine like so:
        . (Join-Path $PSScriptRoot '_Common.ps1')
#>

Set-StrictMode -Version 2.0

$script:SchemaVersion = 1
$script:Findings      = New-Object 'System.Collections.Generic.List[object]'
$script:Inventory     = [ordered]@{}
$script:ModuleName    = 'unknown'
$script:ModuleVersion = '0.0.0'
$script:StartedAt     = (Get-Date).ToUniversalTime()
$script:Policy        = $null
$script:Degraded      = $false
$script:LedgerPath    = $null
$script:Session       = 'unknown'
$script:RestorePoint  = ''

# ---------------------------------------------------------------------------
# Channel 1: stdout. Progress and human-readable log lines only, never JSON.
# ---------------------------------------------------------------------------

function Write-Progress-Line {
    <#  Advances the GUI progress bar. Percent is 0-100. #>
    param(
        [Parameter(Mandatory = $true)][ValidateRange(0, 100)][int]$Percent,
        [Parameter(Mandatory = $true)][string]$Message
    )
    Write-Output ("@PROGRESS {0} {1}" -f $Percent, $Message)
}

function Write-Status {
    <#  Sets the current-step label without moving the progress bar. #>
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Output ("@STATUS {0}" -f $Message)
}

function Write-Log {
    <#  Ordinary log line, echoed verbatim into the GUI log pane. #>
    param([Parameter(Mandatory = $true)][string]$Message)
    Write-Output $Message
}

# ---------------------------------------------------------------------------
# Module lifecycle
# ---------------------------------------------------------------------------

function Initialize-Module {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Version,
        [string]$ConfigPath,
        [string]$LedgerPath,
        [string]$Session
    )
    $script:ModuleName    = $Name
    $script:ModuleVersion = $Version
    $script:StartedAt     = (Get-Date).ToUniversalTime()
    $script:Findings      = New-Object 'System.Collections.Generic.List[object]'
    $script:Inventory     = [ordered]@{}
    $script:Degraded      = $false
    $script:LedgerPath    = $LedgerPath
    $script:RestorePoint  = ''
    if ($Session) { $script:Session = $Session }

    if ($ConfigPath -and (Test-Path -LiteralPath $ConfigPath)) {
        try {
            $script:Policy = Get-Content -LiteralPath $ConfigPath -Raw -ErrorAction Stop |
                             ConvertFrom-Json -ErrorAction Stop
        } catch {
            # A malformed policy file must not silently become "no policy".
            # Fail closed: mark degraded so the core reports partial status.
            Write-Log "WARNING: policy file could not be parsed; treating all mutating actions as denied."
            $script:Policy   = [pscustomobject]@{ deniedActions = @('*') }
            $script:Degraded = $true
        }
    }
    Write-Status ("Starting {0} v{1}" -f $Name, $Version)
}

function Set-Degraded {
    <#  Marks the run as 'partial' - some data could not be collected. #>
    param([string]$Reason)
    $script:Degraded = $true
    if ($Reason) { Write-Log ("PARTIAL: {0}" -f $Reason) }
}

# ---------------------------------------------------------------------------
# Findings
# ---------------------------------------------------------------------------

function New-Finding {
    <#
        Builds a finding object. Prefer Add-Finding, which builds and records
        in one step; use New-Finding only when you need to post-process.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter(Mandatory = $true)][ValidateSet('ok', 'info', 'warning', 'critical')][string]$Severity,
        [Parameter(Mandatory = $true)][string]$Summary,
        [hashtable]$Evidence,
        [string]$Remediation,
        [string]$DocUrl,
        [string]$ActionId,
        [switch]$Mutating,
        [switch]$RequiresRestart,
        [string[]]$Tags
    )

    $evidenceMap = [ordered]@{}
    if ($Evidence) {
        foreach ($key in $Evidence.Keys) {
            $value = $Evidence[$key]
            # Normalise so the JSON stays flat and legible. CIM objects and
            # arrays of objects serialise into unreadable nested noise.
            if ($null -eq $value) { continue }
            if ($value -is [datetime]) { $value = $value.ToUniversalTime().ToString('o') }
            elseif ($value -is [System.Array]) { $value = ($value | ForEach-Object { "$_" }) -join ', ' }
            elseif ($value -isnot [string] -and $value -isnot [int] -and $value -isnot [long] -and
                    $value -isnot [double] -and $value -isnot [bool] -and $value -isnot [decimal]) {
                $value = "$value"
            }
            $evidenceMap[$key] = $value
        }
    }

    return [pscustomobject]@{
        id              = $Id
        title           = $Title
        severity        = $Severity
        summary         = $Summary
        evidence        = $evidenceMap
        remediation     = $Remediation
        docUrl          = $DocUrl
        actionId        = $ActionId
        mutating        = [bool]$Mutating
        requiresRestart = [bool]$RequiresRestart
        tags            = @($Tags)
    }
}

function Add-Finding {
    <#  Builds a finding and records it for the final result. #>
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter(Mandatory = $true)][ValidateSet('ok', 'info', 'warning', 'critical')][string]$Severity,
        [Parameter(Mandatory = $true)][string]$Summary,
        [hashtable]$Evidence,
        [string]$Remediation,
        [string]$DocUrl,
        [string]$ActionId,
        [switch]$Mutating,
        [switch]$RequiresRestart,
        [string[]]$Tags
    )
    $finding = New-Finding @PSBoundParameters
    [void]$script:Findings.Add($finding)
    # Do NOT return $finding here. Returning a value from Add-Finding sends a
    # PSCustomObject into the engine's stdout pipeline, which the Go runner
    # logs as a multi-line formatted object block rather than a @PROGRESS/@STATUS
    # line. The finding is already stored in $script:Findings; callers that need
    # the object should use New-Finding directly.
}

function Set-Inventory {
    <#  Records a block of raw structured facts. Carries no severity. #>
    param(
        [Parameter(Mandatory = $true)][string]$Key,
        [Parameter(Mandatory = $true)]$Value
    )
    $script:Inventory[$Key] = $Value
}

# ---------------------------------------------------------------------------
# Policy gate for mutating actions
# ---------------------------------------------------------------------------

function Test-ActionAllowed {
    <#
        Returns $true only when org policy permits the action. Fails closed:
        an unreadable or absent policy entry for a wildcard deny blocks it.
    #>
    param([Parameter(Mandatory = $true)][string]$ActionId)

    if ($null -eq $script:Policy) { return $true }

    $denied = @()
    if ($script:Policy.PSObject.Properties['deniedActions']) {
        $denied = @($script:Policy.deniedActions)
    }
    foreach ($rule in $denied) {
        if ($rule -eq '*' -or $ActionId -like $rule) {
            Write-Log ("DENIED BY POLICY: {0} (rule '{1}')" -f $ActionId, $rule)
            return $false
        }
    }
    return $true
}

# ---------------------------------------------------------------------------
# Mutation safety: restore points and the rollback ledger
# ---------------------------------------------------------------------------

function New-RestorePoint {
    <#
        Creates a system restore point and returns its description, or an empty
        string if one could not be made.

        Failure is deliberately NOT fatal. System Protection is disabled by
        default on many OEM images and Windows rate-limits restore points to
        one per 24 hours, so insisting on a restore point would block repairs
        on exactly the machines that need them. The caller records whatever
        came back in the ledger, so the technician can see whether a restore
        point actually exists.
    #>
    param([string]$Description = 'Drishti Toolkit repair')

    if (-not (Test-Elevated)) {
        Write-Log 'Restore point skipped: not elevated.'
        return ''
    }

    $label = "{0} - {1}" -f $Description, (Get-Date -Format 'yyyy-MM-dd HH:mm')
    try {
        Write-Status 'Creating a system restore point'
        Checkpoint-Computer -Description $label -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        Write-Log "Restore point created: $label"
        $script:RestorePoint = $label
        return $label
    } catch {
        # The common causes are System Protection being off and the 24-hour
        # rate limit. Both are worth telling the technician about plainly.
        Write-Log ("Restore point NOT created: {0}" -f $_.Exception.Message)
        Write-Log 'Continuing without one. Enable System Protection to get rollback coverage.'
        return ''
    }
}

function Add-LedgerEntry {
    <#
        Appends a change to the rollback ledger.

        Call this BEFORE making the change. A crash between the ledger write
        and the change itself leaves a harmless spurious entry; a crash between
        the change and a ledger write that never happened leaves an
        undocumented modification to someone else's computer.

        The field names here must match the JSON tags on audit.Change in
        internal/audit/audit.go.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][string]$Summary,
        [Parameter(Mandatory = $true)][string]$UndoCommand,
        [hashtable]$Before,
        [hashtable]$After,
        [switch]$RequiresRestart
    )

    if (-not $script:LedgerPath) {
        Write-Log 'WARNING: no ledger path was supplied; this change will not be recorded.'
        return $null
    }

    $entry = [ordered]@{
        id              = ("chg-{0}-{1}" -f (Get-Date -Format 'yyyyMMddHHmmss'), (Get-Random -Maximum 9999))
        at              = (Get-Date).ToUniversalTime().ToString('o')
        session         = $script:Session
        actor           = $env:USERNAME
        module          = $script:ModuleName
        actionId        = $ActionId
        summary         = $Summary
        before          = $(if ($Before) { $Before } else { @{} })
        after           = $(if ($After)  { $After }  else { @{} })
        undoCommand     = $UndoCommand
        restorePoint    = $script:RestorePoint
        requiresRestart = [bool]$RequiresRestart
        reverted        = $false
        revertedAt      = ''
    }

    # Read-modify-write. Actions are serialised by the Go core, so a simple
    # retry loop is enough contention handling here.
    $existing = @()
    for ($attempt = 1; $attempt -le 5; $attempt++) {
        try {
            if (Test-Path -LiteralPath $script:LedgerPath) {
                $raw = Get-Content -LiteralPath $script:LedgerPath -Raw -ErrorAction Stop
                if ($raw.Trim()) { $existing = @(ConvertFrom-Json $raw -ErrorAction Stop) }
            }
            break
        } catch {
            if ($attempt -eq 5) {
                Write-Log ("WARNING: could not read the ledger: {0}" -f $_.Exception.Message)
                return $null
            }
            Start-Sleep -Milliseconds 200
        }
    }

    $all = @($existing) + @([pscustomobject]$entry)

    $directory = Split-Path -Parent $script:LedgerPath
    if ($directory -and -not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }

    # Write to a temporary file and move it into place. A truncated ledger is
    # worse than no ledger: it silently claims changes were never made.
    $temporary = "$($script:LedgerPath).tmp"
    $encoding  = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($temporary, (ConvertTo-Json @($all) -Depth 8), $encoding)
    Move-Item -LiteralPath $temporary -Destination $script:LedgerPath -Force

    Write-Log ("Ledger: recorded {0} (undo: {1})" -f $ActionId, $UndoCommand)
    return $entry.id
}

function Assert-ActionAllowed {
    <#
        The single gate every mutating action passes through. Returns $true
        only when the action may proceed.

        Four conditions, in order of how badly getting them wrong would end:
        the caller must have asked for this specific action, -Apply must be
        present, the process must be elevated, and org policy must permit it.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$ActionId,
        [Parameter(Mandatory = $true)][string]$RequestedActionId,
        [Parameter(Mandatory = $true)][bool]$Apply
    )

    if ($RequestedActionId -ne $ActionId) { return $false }

    if (-not $Apply) {
        # Reaching here means an engine checked an action ID without checking
        # -Apply first. Refuse loudly rather than quietly doing the thing.
        Write-Log ("REFUSED: {0} was requested without -Apply." -f $ActionId)
        return $false
    }

    if (-not (Test-Elevated)) {
        Write-Log ("REFUSED: {0} requires administrative rights." -f $ActionId)
        Add-Finding -Id 'common.action.not_elevated' `
                    -Title 'Repair action refused: not elevated' `
                    -Severity 'warning' `
                    -Summary ("The action '{0}' needs administrative rights." -f $ActionId) `
                    -Remediation 'Restart the toolkit as administrator and try again.'
        return $false
    }

    if (-not (Test-ActionAllowed -ActionId $ActionId)) {
        Add-Finding -Id 'common.action.denied_by_policy' `
                    -Title 'Repair action refused by organisation policy' `
                    -Severity 'info' `
                    -Summary ("The action '{0}' is blocked by the configured policy file." -f $ActionId) `
                    -Remediation 'Contact whoever owns the toolkit policy if this action is genuinely needed.'
        return $false
    }

    Write-Log ("APPLYING: {0}" -f $ActionId)
    return $true
}

function Invoke-Native {
    <#
        Runs a console command and captures output and exit code together.
        Native tools here (bcdedit, winmgmt, reagentc, dism.exe) report failure
        through the exit code and write useful detail to stdout, so both are needed.

        TimeoutSeconds  If > 0, the process is killed after that many seconds and a
                        synthetic timed-out result is returned, so the caller can
                        degrade gracefully rather than blocking forever.  Default 0
                        means no limit — the original behaviour — with no overhead.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$Arguments  = @(),
        [int]$TimeoutSeconds  = 0
    )

    # ── Fast path: no timeout requested (original behaviour, zero overhead) ──
    if ($TimeoutSeconds -le 0) {
        try {
            $output = & $FilePath @Arguments 2>&1
            return [pscustomobject]@{
                ExitCode = $LASTEXITCODE
                Output   = ($output | Out-String).Trim()
                Success  = ($LASTEXITCODE -eq 0)
                TimedOut = $false
            }
        } catch {
            return [pscustomobject]@{
                ExitCode = -1
                Output   = $_.Exception.Message
                Success  = $false
                TimedOut = $false
            }
        }
    }

    # ── Timeout path ──────────────────────────────────────────────────────────
    # Both streams are read asynchronously via DataReceived event handlers to
    # avoid the classic stdout-buffer deadlock (child fills its buffer while the
    # parent is blocked on WaitForExit).  WaitForExit(ms) lets us kill the exact
    # process (dism.exe, sfc.exe, etc.) when it exceeds the time budget.
    try {
        $psi                        = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName               = $FilePath
        $psi.UseShellExecute        = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError  = $true
        $psi.CreateNoWindow         = $true
        if ($Arguments.Count -gt 0) {
            $psi.Arguments = ($Arguments | ForEach-Object {
                if ($_ -match '[\s"]') { '"{0}"' -f ($_ -replace '"', '""') } else { $_ }
            }) -join ' '
        }

        # Separate StringBuilders keep stdout/stderr ordered relative to
        # themselves; merged at the end.  A shared lock makes the appends safe
        # across the two .NET thread-pool event threads.
        $stdoutSb   = New-Object System.Text.StringBuilder
        $stderrSb   = New-Object System.Text.StringBuilder
        $outputLock = New-Object System.Object

        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        $proc.add_OutputDataReceived({
            param($s, $e)
            if ($null -ne $e.Data) {
                [System.Threading.Monitor]::Enter($outputLock)
                try   { [void]$stdoutSb.AppendLine($e.Data) }
                finally { [System.Threading.Monitor]::Exit($outputLock) }
            }
        })
        $proc.add_ErrorDataReceived({
            param($s, $e)
            if ($null -ne $e.Data) {
                [System.Threading.Monitor]::Enter($outputLock)
                try   { [void]$stderrSb.AppendLine($e.Data) }
                finally { [System.Threading.Monitor]::Exit($outputLock) }
            }
        })

        [void]$proc.Start()
        $proc.BeginOutputReadLine()
        $proc.BeginErrorReadLine()

        $timedOut = $false
        if ($proc.WaitForExit($TimeoutSeconds * 1000)) {
            # Exited in time. The no-arg WaitForExit() flushes the async read
            # buffers — without this call, lines written near process exit can
            # be dropped on Windows PowerShell 5.1.
            $proc.WaitForExit()
        } else {
            $timedOut = $true
            try { $proc.Kill() } catch {}
            # Brief wait so async readers can drain what was already buffered.
            $proc.WaitForExit(3000) | Out-Null
        }

        $exitCode = if ($timedOut) { -1 } else { $proc.ExitCode }
        $combined = ($stdoutSb.ToString() + $stderrSb.ToString()).Trim()
        try { $proc.Dispose() } catch {}

        return [pscustomobject]@{
            ExitCode = $exitCode
            Output   = if ($timedOut -and -not $combined) {
                           "Process killed: exceeded ${TimeoutSeconds}s time limit."
                       } else { $combined }
            Success  = ($exitCode -eq 0)
            TimedOut = $timedOut
        }
    } catch {
        return [pscustomobject]@{
            ExitCode = -1
            Output   = $_.Exception.Message
            Success  = $false
            TimedOut = $false
        }
    }
}

# ---------------------------------------------------------------------------
# Safe collection helpers - every engine needs these
# ---------------------------------------------------------------------------

function Get-CimSafe {
    <#  Get-CimInstance that returns an empty array instead of throwing. #>
    param(
        [Parameter(Mandatory = $true)][string]$ClassName,
        [string]$Namespace = 'root/cimv2',
        [string]$Filter
    )
    try {
        if ($Filter) {
            @(Get-CimInstance -Namespace $Namespace -ClassName $ClassName -Filter $Filter -ErrorAction Stop)
        } else {
            @(Get-CimInstance -Namespace $Namespace -ClassName $ClassName -ErrorAction Stop)
        }
    } catch {
        Set-Degraded ("CIM class {0} unavailable: {1}" -f $ClassName, $_.Exception.Message)
        @()
    }
}

function Get-Prop {
    <#  Property access that tolerates a missing property under StrictMode. #>
    param($Object, [Parameter(Mandatory = $true)][string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) { return $Default }
    return $property.Value
}

function ConvertTo-GB {
    param($Bytes)
    if ($null -eq $Bytes) { return $null }
    try { [math]::Round(([double]$Bytes / 1GB), 2) } catch { $null }
}

function ConvertFrom-CimDate {
    param($Value)
    if ($null -eq $Value) { return $null }
    try {
        if ($Value -is [datetime]) { return $Value }
        return [System.Management.ManagementDateTimeConverter]::ToDateTime([string]$Value)
    } catch { return $null }
}

function Test-Elevated {
    try {
        $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

# ---------------------------------------------------------------------------
# Channel 2: the result file. Written exactly once, at the end.
# ---------------------------------------------------------------------------

function Complete-Module {
    param(
        [Parameter(Mandatory = $true)][string]$ResultPath,
        [string]$ErrorMessage,
        [switch]$Failed
    )

    # Override any inherited $ErrorActionPreference from the calling engine.
    # Engines legitimately use SilentlyContinue so that individual collection
    # steps can fail without aborting the whole script, but Complete-Module
    # MUST write the result file — a silent failure here means the Go core
    # never sees a result and reports "engine wrote no result file", which
    # tells the technician nothing about what actually went wrong. Stop makes
    # any exception in this function land in the catch below, where it is
    # reported on stdout and re-thrown for the engine's own catch block.
    $ErrorActionPreference = 'Stop'

    try {
        $status = 'completed'
        if ($Failed)              { $status = 'failed' }
        elseif ($script:Degraded) { $status = 'partial' }

        # Every value is computed before the hashtable literal. Windows
        # PowerShell 5.1 does not accept statements (if/else and similar) as
        # inline hashtable values; plain variable references always work.
        $errStr = ''
        if ($ErrorMessage) { $errStr = $ErrorMessage }

        $startStr = $script:StartedAt.ToString('o')
        $endStr   = (Get-Date).ToUniversalTime().ToString('o')

        # Do NOT write @($script:Findings) here. On some Windows PowerShell 5.1
        # builds (seen on 5.1.28000.x) the array subexpression operator applied
        # to a System.Collections.Generic.List[object] throws
        # System.ArgumentException, "Argument types do not match", whether the
        # list is empty or populated. That single expression was the cause of
        # every module reporting "engine exited cleanly but wrote no result
        # file": it threw before the file was written, and the engine's own
        # catch block then called Complete-Module -Failed, which threw again on
        # the same line. List.ToArray() is unaffected.
        $findArr = New-Object 'System.Object[]' 0
        if ($null -ne $script:Findings -and $script:Findings.Count -gt 0) {
            $findArr = $script:Findings.ToArray()
        }

        $result = @{
            schema        = $script:SchemaVersion
            module        = $script:ModuleName
            moduleVersion = $script:ModuleVersion
            status        = $status
            error         = $errStr
            startedAt     = $startStr
            completedAt   = $endStr
            findings      = $findArr
            inventory     = $script:Inventory
        }

        # Depth 12 covers nested inventory blocks; the default of 2 silently
        # truncates them into the string "System.Object[]".
        $json = $result | ConvertTo-Json -Depth 12 -Compress

        $directory = Split-Path -Parent $ResultPath
        if ($directory -and -not (Test-Path -LiteralPath $directory)) {
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
        }

        # UTF8 without BOM. The Go core tolerates a BOM but there is no reason
        # to emit one, and other consumers are less forgiving.
        $encoding = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($ResultPath, $json, $encoding)

    } catch {
        # Emit to stdout so the failure appears in the module transcript rather
        # than vanishing, then re-throw so the engine's catch block can exit
        # non-zero.
        Write-Output ("COMPLETE-MODULE ERROR: {0}" -f $_.Exception.Message)
        throw
    }

    Write-Progress-Line -Percent 100 -Message 'Complete'
}
