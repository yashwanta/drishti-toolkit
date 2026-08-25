# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    System file and component store health: DISM state, the component store's
    size and cleanliness, and what CBS.log already recorded about SFC.

.DESCRIPTION
    Detection here is deliberately CHEAP AND HONEST rather than thorough.

    The thorough checks - DISM /ScanHealth and SFC /scannow - take five to
    fifteen minutes each and are repairs as much as they are diagnostics. A
    module that ran them during a routine sweep would turn a three-minute scan
    into a half-hour one and change system state without being asked. So
    detection reads what Windows has ALREADY recorded:

      * DISM /CheckHealth        - the stored corruption flag, seconds to read.
      * AnalyzeComponentStore    - WinSxS size and whether cleanup is due.
      * CBS.log                  - the outcome of the last SFC run, including
                                   the names of files it could not repair.
      * Pending servicing state  - a pending reboot makes both tools refuse to
                                   run, and explains a "could not perform the
                                   requested operation" that otherwise looks
                                   like corruption.

    The expensive work is available as explicit actions.

.NOTES
    CheckHealth IS NOT A SCAN. It reports only what a previous scan wrote into
    the corruption flag, so a store that has never been scanned reports clean.
    Every finding below distinguishes "verified healthy" from "no evidence of
    damage", because treating the second as the first is how a technician
    concludes a machine is fine ten minutes before it fails to install an
    update.

    CBS.log routinely reaches hundreds of megabytes. It is streamed line by
    line with a time budget rather than read into memory - Get-Content -Raw on
    a 400 MB log on a sick machine is its own outage.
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

$CbsLogPath  = Join-Path $env:WINDIR 'Logs\CBS\CBS.log'
$DismLogPath = Join-Path $env:WINDIR 'Logs\DISM\dism.log'

function Invoke-Dism {
    <#  Runs a DISM operation and returns output plus exit code.
        Pass -TimeoutSeconds to kill the process if it hangs. #>
    param(
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [int]$TimeoutSeconds = 0
    )
    return Invoke-Native -FilePath (Join-Path $env:WINDIR 'System32\Dism.exe') `
                         -Arguments $Arguments -TimeoutSeconds $TimeoutSeconds
}

function Get-DismField {
    <#  Pulls a labelled value out of DISM's aligned text output. #>
    param([string]$Text, [string]$Label)
    if (-not $Text) { return $null }
    $match = [regex]::Match($Text, ('(?im)^\s*{0}\s*:\s*(.+?)\s*$' -f [regex]::Escape($Label)))
    if ($match.Success) { return $match.Groups[1].Value.Trim() }
    return $null
}

function Test-PendingReboot {
    <#
        Reports whether servicing is mid-flight.

        This matters more than it looks: with a reboot pending, both SFC and
        DISM refuse to start and say "could not perform the requested
        operation", which reads exactly like corruption and sends technicians
        down a repair path when the answer was to restart.
    #>
    $reasons = @()

    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
        $reasons += 'Component Based Servicing has a reboot pending'
    }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
        $reasons += 'Windows Update requires a reboot'
    }
    $sessionKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\PackagesPending'
    if (Test-Path $sessionKey) { $reasons += 'packages are pending installation' }

    $pfro = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name 'PendingFileRenameOperations' -ErrorAction SilentlyContinue
    if ($pfro -and (Get-Prop $pfro 'PendingFileRenameOperations')) {
        $reasons += 'files are queued to be renamed on next boot'
    }

    return $reasons
}

function Read-CbsLog {
    <#
        Streams CBS.log and extracts what a technician actually needs from it.

        Three things: the timestamp of the last SFC verification, the files SFC
        could not repair, and the CSI corruption markers that name a broken
        payload or manifest.

        Streamed with a time budget because this file is routinely hundreds of
        megabytes on a machine that has been in service a while, and reading it
        whole is its own performance incident.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [int]$MaxItems = 300,
        [int]$TimeoutSeconds = 60
    )

    $result = [pscustomobject]@{
        Read              = $false
        LinesScanned      = 0
        TimedOut          = $false
        LastVerifyComplete = $null
        UnrepairableFiles = @()
        RepairedFiles     = 0
        CorruptMarkers    = @()
    }

    if (-not (Test-Path -LiteralPath $Path)) { return $result }

    $stream = $null
    $reader = $null
    $started = Get-Date
    $unrepairable = @{}
    $markers = @{}

    try {
        $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open,
                                                [System.IO.FileAccess]::Read,
                                                [System.IO.FileShare]::ReadWrite)
        $reader = New-Object System.IO.StreamReader($stream)
        $result.Read = $true

        while ($null -ne ($line = $reader.ReadLine())) {
            $result.LinesScanned++

            # Check the clock regularly. 20 000 lines is too coarse on machines
            # with large CBS.log files — a single chunk can take far longer than
            # the budget.  1 000 lines is still cheap and keeps the check timely.
            if (($result.LinesScanned % 1000) -eq 0) {
                if (((Get-Date) - $started).TotalSeconds -gt $TimeoutSeconds) {
                    $result.TimedOut = $true
                    break
                }
            }

            if ($line -notmatch '\[SR\]|CSI\s+.*Corrupt|Payload File Missing') { continue }

            if ($line -match '\[SR\].*Verify complete') {
                $stamp = [regex]::Match($line, '^(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2})')
                if ($stamp.Success) { $result.LastVerifyComplete = $stamp.Groups[1].Value }
                continue
            }

            if ($line -match '\[SR\].*Cannot repair member file') {
                $name = [regex]::Match($line, '\[SR\].*?Cannot repair member file\s*(?:\[[^\]]*\])?"([^"]+)"')
                if ($name.Success -and $unrepairable.Count -lt $MaxItems) {
                    $unrepairable[$name.Groups[1].Value] = $true
                }
                continue
            }

            if ($line -match '\[SR\].*Repair(ed|ing) (corrupted )?file') { $result.RepairedFiles++; continue }

            if ($line -match '(CSI Payload Corrupt|CSI Manifest Corrupt|CSI Payload File Missing|CSI Catalog Corrupt)') {
                $marker = $Matches[1]
                if ($markers.ContainsKey($marker)) { $markers[$marker] = $markers[$marker] + 1 }
                else { $markers[$marker] = 1 }
            }
        }
    } catch {
        Set-Degraded ("CBS.log could not be read: {0}" -f $_.Exception.Message)
    } finally {
        if ($reader) { $reader.Dispose() }
        if ($stream) { $stream.Dispose() }
    }

    $result.UnrepairableFiles = @($unrepairable.Keys | Sort-Object)
    $markerList = @()
    foreach ($key in ($markers.Keys | Sort-Object)) {
        $markerList += ("{0} (x{1})" -f $key, $markers[$key])
    }
    $result.CorruptMarkers = $markerList

    return $result
}

try {
    Initialize-Module -Name 'SystemHealth' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    # =====================================================================
    # Repair actions
    # =====================================================================

    if ($Apply -and $ActionId) {

        # ---------- Actually scan the store --------------------------------
        # Separate from CheckHealth because this one really inspects every
        # component rather than reading a flag, and takes minutes to do it.
        if (Assert-ActionAllowed -ActionId 'systemhealth.scan_health' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            Write-Status 'Scanning the component store (5-10 minutes)'
            $scan = Invoke-Dism -Arguments @('/Online', '/Cleanup-Image', '/ScanHealth')
            Write-Log $scan.Output

            if ($scan.Output -match 'No component store corruption detected') {
                Add-Finding -Id 'systemhealth.action.scan_clean' `
                            -Title 'Component store verified healthy' -Severity 'ok' `
                            -Summary 'A full scan inspected the component store and found no corruption.' `
                            -Remediation 'This is a real result rather than a flag read, so servicing damage can now be ruled out as a cause.'
            } elseif ($scan.Output -match 'repairable') {
                Add-Finding -Id 'systemhealth.action.scan_repairable' `
                            -Title 'Scan found repairable corruption' -Severity 'critical' `
                            -Summary 'The full scan found damage in the component store that DISM can repair.' `
                            -Remediation 'Run the repair action next, then SFC.' `
                            -ActionId 'systemhealth.restore_health' -Mutating
            } else {
                Add-Finding -Id 'systemhealth.action.scan_unclear' `
                            -Title 'Component store scan returned an unclear result' -Severity 'warning' `
                            -Summary ("DISM exited with 0x{0:X8}." -f $scan.ExitCode) `
                            -Evidence @{ output = ($scan.Output -replace '\s+', ' ') }
            }
        }

        # ---------- Repair the component store ---------------------------
        if (Assert-ActionAllowed -ActionId 'systemhealth.restore_health' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            Add-LedgerEntry -ActionId 'systemhealth.restore_health' `
                            -Summary 'Repaired the component store with DISM /RestoreHealth' `
                            -UndoCommand 'No undo: servicing repairs replace damaged files with known-good copies and cannot be reversed.' `
                            -Before @{ note = 'component store reported as repairable' }

            Write-Status 'Repairing the component store (10-20 minutes)'
            $restore = Invoke-Dism -Arguments @('/Online', '/Cleanup-Image', '/RestoreHealth')
            Write-Log $restore.Output

            if ($restore.Success -or $restore.ExitCode -eq 3010) {
                Add-Finding -Id 'systemhealth.action.restore_ok' `
                            -Title 'Component store repaired' -Severity 'info' `
                            -Summary 'DISM completed the repair operation.' `
                            -Remediation 'Run SFC next. It repairs system files FROM the component store, so it only produces a reliable result once the store itself is sound.' `
                            -RequiresRestart
            } elseif ($restore.Output -match '0x800f081f') {
                Add-Finding -Id 'systemhealth.action.restore_no_source' `
                            -Title 'Repair failed: replacement files not found' -Severity 'critical' `
                            -Summary 'DISM could not obtain the payload it needed (0x800F081F).' `
                            -Evidence @{ exitCode = ('0x{0:X8}' -f $restore.ExitCode) } `
                            -Remediation 'Windows Update is unreachable or blocked by policy. Mount a Windows ISO matching this build and repeat with /Source:WIM:<drive>:\sources\install.wim:1 /LimitAccess.'
            } else {
                Add-Finding -Id 'systemhealth.action.restore_failed' `
                            -Title 'Component store repair failed' -Severity 'critical' `
                            -Summary ("DISM exited with 0x{0:X8}." -f $restore.ExitCode) `
                            -Evidence @{ exitCode = ('0x{0:X8}' -f $restore.ExitCode) } `
                            -Remediation ("Read {0} for the failing step." -f $DismLogPath)
            }
        }

        # ---------- Repair system files ------------------------------------
        if (Assert-ActionAllowed -ActionId 'systemhealth.sfc_scannow' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            Add-LedgerEntry -ActionId 'systemhealth.sfc_scannow' `
                            -Summary 'Repaired protected system files with SFC /scannow' `
                            -UndoCommand 'No undo: SFC replaces damaged files with known-good copies from the component store.' `
                            -Before @{ note = 'see CBS.log for the pre-repair state' }

            Write-Status 'Verifying and repairing system files (5-15 minutes)'

            # SFC emits UTF-16. Captured without announcing that, it arrives as
            # nulls between every character and no pattern below matches.
            $previousEncoding = [Console]::OutputEncoding
            try { [Console]::OutputEncoding = [System.Text.Encoding]::Unicode } catch { }
            try {
                $sfc = Invoke-Native -FilePath (Join-Path $env:WINDIR 'System32\sfc.exe') -Arguments @('/scannow')
            } finally {
                try { [Console]::OutputEncoding = $previousEncoding } catch { }
            }
            Write-Log $sfc.Output

            if ($sfc.Output -match 'did not find any integrity violations') {
                Add-Finding -Id 'systemhealth.action.sfc_clean' `
                            -Title 'SFC found no damaged system files' -Severity 'ok' `
                            -Summary 'Verification completed with no integrity violations.'
            } elseif ($sfc.Output -match 'successfully repaired them') {
                Add-Finding -Id 'systemhealth.action.sfc_repaired' `
                            -Title 'SFC repaired damaged system files' -Severity 'info' `
                            -Summary 'Damaged files were found and replaced from the component store.' `
                            -Remediation 'Restart, then run this module again to confirm the repair held.' `
                            -RequiresRestart
            } elseif ($sfc.Output -match 'unable to fix some of them') {
                Add-Finding -Id 'systemhealth.action.sfc_incomplete' `
                            -Title 'SFC could not repair every damaged file' -Severity 'critical' `
                            -Summary 'Some damaged files remain. The names are recorded in CBS.log.' `
                            -Remediation 'Repair the component store first if that has not been done, then run SFC again - SFC repairs from the store, so a damaged store leaves it nothing to copy. Re-run this module to have the unrepairable file names extracted.'
            } else {
                Add-Finding -Id 'systemhealth.action.sfc_unclear' `
                            -Title 'SFC returned an unrecognised result' -Severity 'warning' `
                            -Summary 'The scan finished but its output did not match any known outcome.' `
                            -Evidence @{ output = ($sfc.Output -replace '\s+', ' ') }
            }
        }

        # ---------- Reclaim space -------------------------------------------
        if (Assert-ActionAllowed -ActionId 'systemhealth.component_cleanup' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            Add-LedgerEntry -ActionId 'systemhealth.component_cleanup' `
                            -Summary 'Removed superseded components from the component store' `
                            -UndoCommand 'No undo: superseded component versions are deleted permanently.' `
                            -Before @{ note = 'superseded components present' }

            Write-Status 'Removing superseded components (5-15 minutes)'
            $cleanup = Invoke-Dism -Arguments @('/Online', '/Cleanup-Image', '/StartComponentCleanup')
            Write-Log $cleanup.Output

            if ($cleanup.Success) {
                Add-Finding -Id 'systemhealth.action.cleanup_ok' `
                            -Title 'Component store cleaned' -Severity 'info' `
                            -Summary 'Superseded component versions were removed.' `
                            -Remediation 'Updates already installed can still be uninstalled - this action deliberately did NOT use /ResetBase, which would have removed that ability.'
            } else {
                Add-Finding -Id 'systemhealth.action.cleanup_failed' `
                            -Title 'Component store cleanup failed' -Severity 'warning' `
                            -Summary ("DISM exited with 0x{0:X8}." -f $cleanup.ExitCode) `
                            -Remediation ("Read {0}. A pending reboot is the most common cause." -f $DismLogPath)
            }
        }
    }

    # =====================================================================
    # Detection
    # =====================================================================

    # ---------- Pending servicing ------------------------------------------
    Write-Progress-Line -Percent 10 -Message 'Checking for pending servicing operations'

    $pending = @(Test-PendingReboot)
    Set-Inventory -Key 'servicing' -Value ([ordered]@{
        rebootPending = ($pending.Count -gt 0)
        reasons       = $pending
    })

    if ($pending.Count -gt 0) {
        Add-Finding -Id 'systemhealth.pending_reboot' `
                    -Title 'A restart is pending, which blocks servicing repairs' -Severity 'warning' `
                    -Summary ("Servicing is mid-flight: {0}." -f ($pending -join '; ')) `
                    -Evidence @{ reasons = $pending } `
                    -Remediation 'Restart before running any repair. With a reboot pending both SFC and DISM refuse to start and report "could not perform the requested operation", which looks like corruption and is not.' `
                    -RequiresRestart `
                    -Tags @('servicing')
    }

    # ---------- The stored corruption flag ---------------------------------
    Write-Progress-Line -Percent 25 -Message 'Reading the component store corruption flag'

    $check = Invoke-Dism -Arguments @('/Online', '/Cleanup-Image', '/CheckHealth') -TimeoutSeconds 30
    $checkText = $check.Output

    $storeRepairable = ($checkText -match 'repairable')
    $storeClean      = ($checkText -match 'No component store corruption detected')

    if ($storeRepairable) {
        Add-Finding -Id 'systemhealth.store.repairable' `
                    -Title 'The component store is damaged but repairable' -Severity 'critical' `
                    -Summary 'DISM reports recorded corruption in the component store.' `
                    -Evidence @{ dismOutput = ($checkText -replace '\s+', ' ') } `
                    -Remediation 'Repair the store before anything else. A damaged store makes SFC useless, because SFC restores files by copying them out of it.' `
                    -DocUrl 'https://learn.microsoft.com/windows-hardware/manufacture/desktop/repair-a-windows-image' `
                    -ActionId 'systemhealth.restore_health' -Mutating -RequiresRestart `
                    -Tags @('servicing', 'urgent')
    } elseif ($checkText -match 'not repairable') {
        Add-Finding -Id 'systemhealth.store.unrepairable' `
                    -Title 'The component store is damaged beyond DISM repair' -Severity 'critical' `
                    -Summary 'DISM reports the store as non-repairable.' `
                    -Evidence @{ dismOutput = ($checkText -replace '\s+', ' ') } `
                    -Remediation 'An in-place upgrade using installation media of the same build is the normal recovery. Back up first.' `
                    -Tags @('servicing', 'urgent')
    } elseif ($storeClean) {
        # Carefully worded. CheckHealth reads a flag; it does not scan.
        Add-Finding -Id 'systemhealth.store.no_recorded_corruption' `
                    -Title 'No recorded component store corruption' -Severity 'ok' `
                    -Summary 'The corruption flag is clear. Note that this reports what a previous scan recorded - it is not itself a scan.' `
                    -Evidence @{ note = 'CheckHealth reads the stored flag only' } `
                    -Remediation 'If this machine is misbehaving in ways that suggest servicing damage - updates failing, features refusing to install - run the full scan action, which actually inspects the store.' `
                    -ActionId 'systemhealth.scan_health' -Mutating `
                    -Tags @('servicing')
    }

    # ---------- Component store size ----------------------------------------
    Write-Progress-Line -Percent 45 -Message 'Analysing the component store (this takes a minute)'

    # AnalyzeComponentStore inspects the entire WinSxS directory and can take
    # several minutes — or hang indefinitely — on machines with a large component
    # store or slow I/O.  120 s is generous for a healthy machine and caps the
    # worst case so the rest of the scan is not held hostage.
    $analyze = Invoke-Dism -Arguments @('/Online', '/Cleanup-Image', '/AnalyzeComponentStore') `
                           -TimeoutSeconds 120
    if ($analyze.TimedOut) {
        Set-Degraded 'DISM AnalyzeComponentStore exceeded the 120s time limit and was killed; component-store size data unavailable.'
        Write-Log 'WARNING: AnalyzeComponentStore timed out. The machine may have a very large WinSxS directory or slow I/O. Run DISM /AnalyzeComponentStore manually to see the full output.'
    }
    $analyzeText = $analyze.Output

    $actualSize   = Get-DismField -Text $analyzeText -Label 'Actual Size of Component Store'
    $sharedSize   = Get-DismField -Text $analyzeText -Label 'Shared with Windows'
    $backupsSize  = Get-DismField -Text $analyzeText -Label 'Backups and Disabled Features'
    $cacheSize    = Get-DismField -Text $analyzeText -Label 'Cache and Temporary Data'
    $lastCleanup  = Get-DismField -Text $analyzeText -Label 'Date of Last Cleanup'
    $reclaimable  = Get-DismField -Text $analyzeText -Label 'Number of Reclaimable Packages'
    $cleanupRec   = Get-DismField -Text $analyzeText -Label 'Component Store Cleanup Recommended'

    Set-Inventory -Key 'componentStore' -Value ([ordered]@{
        actualSize          = "$actualSize"
        sharedWithWindows   = "$sharedSize"
        backupsAndDisabled  = "$backupsSize"
        cacheAndTemporary   = "$cacheSize"
        lastCleanup         = "$lastCleanup"
        reclaimablePackages = "$reclaimable"
        cleanupRecommended  = "$cleanupRec"
    })

    if ($cleanupRec -and $cleanupRec -match 'Yes') {
        Add-Finding -Id 'systemhealth.store.cleanup_recommended' `
                    -Title 'The component store has reclaimable space' -Severity 'info' `
                    -Summary ("Windows recommends cleanup. {0} reclaimable package(s); store is currently {1}." -f "$reclaimable", "$actualSize") `
                    -Evidence @{
                        actualSize          = "$actualSize"
                        reclaimablePackages = "$reclaimable"
                        backupsAndDisabled  = "$backupsSize"
                        lastCleanup         = "$lastCleanup"
                    } `
                    -Remediation 'Superseded component versions can be removed to reclaim space. Note that WinSxS is mostly hard links to files that exist elsewhere, so the space freed is always far less than the folder size in Explorer suggests.' `
                    -ActionId 'systemhealth.component_cleanup' -Mutating `
                    -Tags @('servicing', 'diskspace')
    }

    # ---------- What CBS.log already knows ----------------------------------
    Write-Progress-Line -Percent 70 -Message 'Reading CBS.log for the last SFC result'

    $cbs = Read-CbsLog -Path $CbsLogPath

    Set-Inventory -Key 'cbsLog' -Value ([ordered]@{
        path               = $CbsLogPath
        read               = $cbs.Read
        linesScanned       = $cbs.LinesScanned
        timedOut           = $cbs.TimedOut
        lastVerifyComplete = "$($cbs.LastVerifyComplete)"
        unrepairableCount  = $cbs.UnrepairableFiles.Count
        repairedEntries    = $cbs.RepairedFiles
    })

    if (-not $cbs.Read) {
        Add-Finding -Id 'systemhealth.cbs.unreadable' `
                    -Title 'CBS.log could not be read' -Severity 'info' `
                    -Summary 'The servicing log was not present or not readable, so previous SFC results could not be recovered.' `
                    -Evidence @{ path = $CbsLogPath } `
                    -Remediation 'Normal on a freshly imaged machine. Otherwise check that the file exists and that this process is elevated.' `
                    -Tags @('servicing', 'coverage')
    } else {
        if ($cbs.UnrepairableFiles.Count -gt 0) {
            # The names are the entire point. "SFC found problems" is not
            # actionable; a list of unrepairable files tells a technician which
            # component to reinstall or whether the damage is cosmetic.
            $sample = @($cbs.UnrepairableFiles | Select-Object -First 25)
            Add-Finding -Id 'systemhealth.cbs.unrepairable_files' `
                        -Title 'SFC recorded files it could not repair' -Severity 'critical' `
                        -Summary ("CBS.log names {0} file(s) that a previous SFC run could not repair." -f $cbs.UnrepairableFiles.Count) `
                        -Evidence @{
                            unrepairableCount = $cbs.UnrepairableFiles.Count
                            files             = $sample
                            lastVerify        = "$($cbs.LastVerifyComplete)"
                            logScannedLines   = $cbs.LinesScanned
                        } `
                        -Remediation 'Repair the component store first, then run SFC again - most unrepairable files become repairable once the store is sound. If specific files still fail afterwards, identify the owning component and reinstall it, or perform an in-place upgrade. Note these entries may be historical: confirm with a fresh SFC run before acting.' `
                        -ActionId 'systemhealth.restore_health' -Mutating `
                        -Tags @('servicing', 'urgent')
        }

        if ($cbs.CorruptMarkers.Count -gt 0) {
            Add-Finding -Id 'systemhealth.cbs.corruption_markers' `
                        -Title 'Servicing corruption markers in CBS.log' -Severity 'warning' `
                        -Summary ("The servicing stack logged payload or manifest corruption: {0}." -f ($cbs.CorruptMarkers -join ', ')) `
                        -Evidence @{ markers = $cbs.CorruptMarkers } `
                        -Remediation 'A corrupt payload or manifest is what makes an update fail to install with a generic error. Repairing the component store replaces them.' `
                        -ActionId 'systemhealth.restore_health' -Mutating `
                        -Tags @('servicing')
        }

        if ($cbs.LastVerifyComplete) {
            Add-Finding -Id 'systemhealth.cbs.last_verify' `
                        -Title 'Last recorded SFC verification' -Severity 'info' `
                        -Summary ("The most recent SFC verification in CBS.log completed at {0}." -f $cbs.LastVerifyComplete) `
                        -Evidence @{ lastVerifyComplete = "$($cbs.LastVerifyComplete)"; repairEntries = $cbs.RepairedFiles } `
                        -Tags @('servicing')
        } else {
            Add-Finding -Id 'systemhealth.cbs.never_verified' `
                        -Title 'No SFC verification found in the log' -Severity 'info' `
                        -Summary 'CBS.log contains no completed SFC verification, so no system file check has been recorded for this machine.' `
                        -Remediation 'Nothing is wrong. It only means "no recorded corruption" above rests on no evidence rather than on a clean scan. Run the SFC action if a real answer is needed.' `
                        -ActionId 'systemhealth.sfc_scannow' -Mutating `
                        -Tags @('servicing', 'coverage')
        }

        if ($cbs.TimedOut) {
            Set-Degraded ("CBS.log scan hit its time budget after {0} lines; results are partial." -f $cbs.LinesScanned)
        }
    }

    Write-Progress-Line -Percent 92 -Message 'Summarising'

    Set-Inventory -Key 'systemHealthSummary' -Value ([ordered]@{
        storeRepairable    = $storeRepairable
        rebootPending      = ($pending.Count -gt 0)
        cleanupRecommended = "$cleanupRec"
        unrepairableFiles  = $cbs.UnrepairableFiles.Count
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
