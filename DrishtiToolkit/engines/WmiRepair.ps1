# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    WMI repository health check and guarded repair.

.DESCRIPTION
    A corrupt WMI repository is one of the highest-value things to detect early,
    because it breaks other diagnostics silently rather than loudly. Hardware
    inventory returns empty, Defender status reports nothing, software
    inventory looks clean, and every one of those looks like a healthy result
    instead of a broken query. This module runs first for that reason.

    Detection is read-only. Repair requires -Apply plus an explicit -ActionId.

.NOTES
    The three repair actions escalate in risk:

      wmi.restart_service    Restart Winmgmt. Low risk, fixes transient hangs.
      wmi.salvage_repository Merge inconsistent data into a good repository.
                             Microsoft's recommended first repair.
      wmi.reset_repository   Delete and rebuild from the shipped MOF files.
                             LAST RESORT - third-party classes registered by
                             SCCM, antivirus and management agents are lost and
                             those products must re-register them afterwards.

    Every action backs up the repository folder first, so the undo is a real
    file-level restore rather than a hopeful re-run.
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

$RepositoryPath = Join-Path $env:SystemRoot 'System32\wbem\Repository'
$BackupRoot     = Join-Path $env:SystemRoot 'System32\wbem\Repository.drishti-backup'

function Get-RepositorySizeMB {
    try {
        if (-not (Test-Path -LiteralPath $RepositoryPath)) { return $null }
        $bytes = (Get-ChildItem -LiteralPath $RepositoryPath -Recurse -File -ErrorAction Stop |
                  Measure-Object -Property Length -Sum).Sum
        return [math]::Round(($bytes / 1MB), 1)
    } catch { return $null }
}

function Backup-Repository {
    <#
        Copies the repository aside so a failed rebuild is recoverable.
        Winmgmt must be stopped first or the files are locked.
    #>
    param([Parameter(Mandatory = $true)][string]$Destination)

    Write-Status 'Backing up the WMI repository'
    try {
        if (Test-Path -LiteralPath $Destination) {
            Remove-Item -LiteralPath $Destination -Recurse -Force -ErrorAction Stop
        }
        Stop-Service -Name 'Winmgmt' -Force -ErrorAction Stop
        Start-Sleep -Seconds 2
        Copy-Item -LiteralPath $RepositoryPath -Destination $Destination -Recurse -Force -ErrorAction Stop
        Write-Log "Repository backed up to $Destination"
        return $true
    } catch {
        Write-Log ("Repository backup FAILED: {0}" -f $_.Exception.Message)
        return $false
    } finally {
        Start-Service -Name 'Winmgmt' -ErrorAction SilentlyContinue
    }
}

try {
    Initialize-Module -Name 'WmiRepair' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    # =====================================================================
    # Repair actions run first, so the detection below reports post-change
    # state and the technician immediately sees whether the fix worked.
    # =====================================================================

    if ($Apply -and $ActionId) {

        # ---------- Restart the service --------------------------------
        if (Assert-ActionAllowed -ActionId 'wmi.restart_service' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            $before = (Get-Service -Name 'Winmgmt' -ErrorAction SilentlyContinue).Status

            Add-LedgerEntry -ActionId 'wmi.restart_service' `
                            -Summary 'Restarted the Windows Management Instrumentation service' `
                            -UndoCommand 'Restart-Service -Name Winmgmt -Force' `
                            -Before @{ serviceStatus = "$before" }

            # Dependent services stop with it and must come back afterwards.
            $dependents = @(Get-Service -Name 'Winmgmt' -DependentServices -ErrorAction SilentlyContinue |
                            Where-Object { $_.Status -eq 'Running' } | Select-Object -ExpandProperty Name)
            Write-Log ("Dependent services to restore: {0}" -f (($dependents -join ', ') -replace '^$', 'none'))

            Restart-Service -Name 'Winmgmt' -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 3
            foreach ($dependent in $dependents) {
                Start-Service -Name $dependent -ErrorAction SilentlyContinue
            }

            Add-Finding -Id 'wmirepair.action.service_restarted' `
                        -Title 'WMI service restarted' -Severity 'info' `
                        -Summary 'Winmgmt and its dependent services were restarted.' `
                        -Evidence @{ dependentsRestarted = (($dependents -join ', ') -replace '^$', 'none') }
        }

        # ---------- Salvage --------------------------------------------
        if (Assert-ActionAllowed -ActionId 'wmi.salvage_repository' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            New-RestorePoint -Description 'Before WMI repository salvage' | Out-Null

            if (-not (Backup-Repository -Destination $BackupRoot)) {
                Add-Finding -Id 'wmirepair.action.backup_failed' `
                            -Title 'Repair aborted: repository could not be backed up' `
                            -Severity 'critical' `
                            -Summary 'The repository was not modified because no recoverable backup could be taken.' `
                            -Remediation 'Free disk space or resolve the file lock, then retry. Never rebuild a WMI repository you cannot restore.'
            } else {
                Add-LedgerEntry -ActionId 'wmi.salvage_repository' `
                                -Summary 'Salvaged the WMI repository (winmgmt /salvagerepository)' `
                                -UndoCommand ("Stop-Service Winmgmt -Force; Remove-Item '{0}' -Recurse -Force; Rename-Item '{1}' '{0}'; Start-Service Winmgmt" -f $RepositoryPath, $BackupRoot) `
                                -Before @{ repositorySizeMB = (Get-RepositorySizeMB); backupPath = $BackupRoot }

                Write-Status 'Salvaging the repository - this can take several minutes'
                $salvage = Invoke-Native -FilePath 'winmgmt.exe' -Arguments @('/salvagerepository')
                Write-Log $salvage.Output

                Add-Finding -Id 'wmirepair.action.salvaged' `
                            -Title 'WMI repository salvage completed' `
                            -Severity $(if ($salvage.Success) { 'info' } else { 'warning' }) `
                            -Summary $(if ($salvage.Success) {
                                    'The repository was salvaged. Re-run a full scan to confirm queries now succeed.'
                                } else {
                                    'Salvage reported a failure. A repository reset may be required.'
                                }) `
                            -Evidence @{ exitCode = $salvage.ExitCode; output = $salvage.Output; backupPath = $BackupRoot } `
                            -Remediation 'If queries still fail, the next escalation is wmi.reset_repository - read its warning first.'
            }
        }

        # ---------- Reset (destructive) --------------------------------
        if (Assert-ActionAllowed -ActionId 'wmi.reset_repository' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            New-RestorePoint -Description 'Before WMI repository reset' | Out-Null

            if (-not (Backup-Repository -Destination $BackupRoot)) {
                Add-Finding -Id 'wmirepair.action.backup_failed' `
                            -Title 'Repair aborted: repository could not be backed up' `
                            -Severity 'critical' `
                            -Summary 'The repository was not reset because no recoverable backup could be taken.' `
                            -Remediation 'Resolve the backup failure first. A reset without a backup is unrecoverable.'
            } else {
                Add-LedgerEntry -ActionId 'wmi.reset_repository' `
                                -Summary 'Reset the WMI repository, rebuilding it from shipped MOF files' `
                                -UndoCommand ("Stop-Service Winmgmt -Force; Remove-Item '{0}' -Recurse -Force; Rename-Item '{1}' '{0}'; Start-Service Winmgmt" -f $RepositoryPath, $BackupRoot) `
                                -Before @{ repositorySizeMB = (Get-RepositorySizeMB); backupPath = $BackupRoot } `
                                -RequiresRestart

                Write-Status 'Resetting the repository - this can take several minutes'
                $reset = Invoke-Native -FilePath 'winmgmt.exe' -Arguments @('/resetrepository')
                Write-Log $reset.Output

                Add-Finding -Id 'wmirepair.action.reset' `
                            -Title 'WMI repository was reset' `
                            -Severity 'warning' `
                            -Summary 'The repository was rebuilt from the shipped MOF files.' `
                            -Evidence @{ exitCode = $reset.ExitCode; output = $reset.Output; backupPath = $BackupRoot } `
                            -Remediation 'Third-party WMI classes are gone. Repair or reinstall the management agent, antivirus and SCCM client so they re-register. Restart the machine, then re-run this module.' `
                            -RequiresRestart
            }
        }
    }

    # =====================================================================
    # Detection
    # =====================================================================

    # ---------- Service state ------------------------------------------
    Write-Progress-Line -Percent 15 -Message 'Checking the WMI service'

    $service = Get-Service -Name 'Winmgmt' -ErrorAction SilentlyContinue
    if (-not $service) {
        Add-Finding -Id 'wmirepair.service.missing' `
                    -Title 'WMI service is not present' -Severity 'critical' `
                    -Summary 'The Winmgmt service could not be found. This is a severely damaged installation.' `
                    -Remediation 'An in-place repair install of Windows is the realistic fix. Back up user data first.' `
                    -Tags @('wmi', 'urgent')
    } else {
        $startType = (Get-CimSafe 'Win32_Service' -Filter "Name='Winmgmt'" | Select-Object -First 1)
        Set-Inventory -Key 'service' -Value ([ordered]@{
            status    = "$($service.Status)"
            startType = "$(Get-Prop $startType 'StartMode')"
            pid       = Get-Prop $startType 'ProcessId'
        })

        if ($service.Status -ne 'Running') {
            Add-Finding -Id 'wmirepair.service.stopped' `
                        -Title 'WMI service is not running' -Severity 'critical' `
                        -Summary ("Winmgmt reports status '{0}'. Almost every other diagnostic depends on it." -f $service.Status) `
                        -ActionId 'wmi.restart_service' -Mutating `
                        -Remediation 'Start the service. If it stops again immediately, the repository is likely corrupt.' `
                        -DocUrl 'https://learn.microsoft.com/windows/win32/wmisdk/wmi-troubleshooting' `
                        -Tags @('wmi', 'urgent')
        } else {
            Add-Finding -Id 'wmirepair.service.running' `
                        -Title 'WMI service is running' -Severity 'ok' `
                        -Summary 'Winmgmt is running.'
        }
    }

    # ---------- Repository consistency ----------------------------------
    Write-Progress-Line -Percent 35 -Message 'Verifying repository consistency'

    $verify = Invoke-Native -FilePath 'winmgmt.exe' -Arguments @('/verifyrepository')
    $sizeMB = Get-RepositorySizeMB

    Set-Inventory -Key 'repository' -Value ([ordered]@{
        path              = $RepositoryPath
        sizeMB            = $sizeMB
        verifyExitCode    = $verify.ExitCode
        verifyOutput      = $verify.Output
        backupPresent     = (Test-Path -LiteralPath $BackupRoot)
    })

    if (-not $verify.Success) {
        Add-Finding -Id 'wmirepair.repository.inconsistent' `
                    -Title 'WMI repository is inconsistent' -Severity 'critical' `
                    -Summary 'winmgmt /verifyrepository reported the repository as not consistent. Other diagnostics will silently return incomplete data.' `
                    -Evidence @{ exitCode = $verify.ExitCode; output = $verify.Output; sizeMB = $sizeMB } `
                    -ActionId 'wmi.salvage_repository' -Mutating `
                    -Remediation 'Salvage first - it preserves third-party classes. Only reset if salvage fails, because a reset removes classes registered by SCCM, antivirus and management agents.' `
                    -DocUrl 'https://learn.microsoft.com/windows/win32/wmisdk/wmi-troubleshooting' `
                    -Tags @('wmi', 'urgent')
    } else {
        Add-Finding -Id 'wmirepair.repository.consistent' `
                    -Title 'WMI repository is consistent' -Severity 'ok' `
                    -Summary 'The repository passed the consistency check.' `
                    -Evidence @{ sizeMB = $sizeMB }
    }

    # A healthy repository is typically well under 200 MB. Sustained growth
    # past a gigabyte usually means a provider is writing instances that are
    # never cleaned up, and it eventually degrades every query on the box.
    if ($sizeMB -and $sizeMB -gt 1024) {
        Add-Finding -Id 'wmirepair.repository.oversized' `
                    -Title 'WMI repository is unusually large' -Severity 'warning' `
                    -Summary ("The repository is {0} MB. A typical healthy repository is well under 200 MB." -f $sizeMB) `
                    -Evidence @{ sizeMB = $sizeMB; path = $RepositoryPath } `
                    -Remediation 'Usually a provider writing instances that are never removed. Identify it before resetting, or the repository will simply grow again.' `
                    -Tags @('wmi', 'performance')
    }

    # ---------- Live query test -----------------------------------------
    # The authoritative test. verifyrepository can pass on a repository whose
    # namespaces are nonetheless unusable, so actually run the queries the rest
    # of the toolkit depends on.
    Write-Progress-Line -Percent 55 -Message 'Running live namespace queries'

    $namespaceTests = @(
        @{ Name = 'root/cimv2';                        Class = 'Win32_OperatingSystem'; Purpose = 'core OS and hardware inventory' },
        @{ Name = 'root/cimv2';                        Class = 'Win32_Process';         Purpose = 'process enumeration' },
        @{ Name = 'root/Microsoft/Windows/Storage';    Class = 'MSFT_PhysicalDisk';     Purpose = 'disk health reporting' },
        @{ Name = 'root/Microsoft/Windows/Defender';   Class = 'MSFT_MpComputerStatus'; Purpose = 'Defender posture checks' }
    )

    $failed = @()
    $testResults = @()
    foreach ($test in $namespaceTests) {
        $ok = $false
        try {
            $null = Get-CimInstance -Namespace $test.Name -ClassName $test.Class -ErrorAction Stop |
                    Select-Object -First 1
            $ok = $true
        } catch { $ok = $false }

        $testResults += [ordered]@{ namespace = $test.Name; class = $test.Class; ok = $ok }
        if (-not $ok) { $failed += "$($test.Class) ($($test.Purpose))" }
    }
    Set-Inventory -Key 'namespaceTests' -Value $testResults

    if ($failed.Count -gt 0) {
        # root/cimv2 failing is categorically worse than an optional namespace
        # failing: Defender's namespace is legitimately absent when a
        # third-party AV has replaced it.
        $coreFailed = @($testResults | Where-Object { $_.namespace -eq 'root/cimv2' -and -not $_.ok }).Count -gt 0

        Add-Finding -Id 'wmirepair.query.failing' `
                    -Title 'WMI queries are failing' `
                    -Severity $(if ($coreFailed) { 'critical' } else { 'warning' }) `
                    -Summary ("{0} of {1} namespace queries failed." -f $failed.Count, $namespaceTests.Count) `
                    -Evidence @{ failedQueries = ($failed -join '; '); coreNamespaceAffected = $coreFailed } `
                    -ActionId $(if ($coreFailed) { 'wmi.salvage_repository' } else { '' }) `
                    -Mutating:$coreFailed `
                    -Remediation $(if ($coreFailed) {
                            'Core WMI is broken. Salvage the repository, then re-run every other module - their previous results cannot be trusted.'
                        } else {
                            'An optional namespace is unavailable. The Defender namespace is legitimately absent when third-party antivirus has replaced it.'
                        }) `
                    -Tags @('wmi')
    } else {
        Add-Finding -Id 'wmirepair.query.working' `
                    -Title 'WMI queries succeed' -Severity 'ok' `
                    -Summary ("All {0} namespace queries returned data." -f $namespaceTests.Count)
    }

    # ---------- Provider errors in the event log -------------------------
    Write-Progress-Line -Percent 75 -Message ("Checking {0} days of WMI activity events" -f $Days)

    $since = (Get-Date).AddDays(-$Days)
    $activityErrors = @()
    try {
        $activityErrors = @(Get-WinEvent -FilterHashtable @{
            LogName   = 'Microsoft-Windows-WMI-Activity/Operational'
            Level     = 2
            StartTime = $since
        } -ErrorAction Stop)
    } catch {
        # No matching events surfaces as an exception rather than an empty set.
    }

    if ($activityErrors.Count -gt 0) {
        # Group by the provider named in the message. One noisy provider is a
        # very different problem from broad repository damage, and the counts
        # are what distinguish them.
        $providers = @{}
        foreach ($event in $activityErrors) {
            $match = [regex]::Match($event.Message, 'ProviderName\s*=\s*([^\s;]+)')
            $name  = if ($match.Success) { $match.Groups[1].Value } else { 'unattributed' }
            if ($providers.ContainsKey($name)) { $providers[$name]++ } else { $providers[$name] = 1 }
        }
        $top = ($providers.GetEnumerator() | Sort-Object Value -Descending |
                Select-Object -First 5 | ForEach-Object { "$($_.Key): $($_.Value)" }) -join '; '

        Add-Finding -Id 'wmirepair.provider.errors' `
                    -Title 'WMI provider errors logged' `
                    -Severity $(if ($activityErrors.Count -gt 100) { 'warning' } else { 'info' }) `
                    -Summary ("{0} WMI error event(s) in the last {1} days." -f $activityErrors.Count, $Days) `
                    -Evidence @{
                        eventCount    = $activityErrors.Count
                        windowDays    = $Days
                        topProviders  = $top
                        mostRecent    = ($activityErrors | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated
                    } `
                    -Remediation 'A single dominant provider points at one misbehaving product rather than repository damage. Repair or update that product before touching the repository.' `
                    -DocUrl 'https://learn.microsoft.com/windows/win32/wmisdk/wmi-troubleshooting' `
                    -Tags @('wmi')
    } else {
        Add-Finding -Id 'wmirepair.provider.clean' `
                    -Title 'No WMI provider errors' -Severity 'ok' `
                    -Summary ("No WMI error events in the last {0} days." -f $Days)
    }

    # ---------- Leftover backup ------------------------------------------
    Write-Progress-Line -Percent 92 -Message 'Checking for a previous repair backup'

    if (Test-Path -LiteralPath $BackupRoot) {
        $backupAge = (Get-Date) - (Get-Item -LiteralPath $BackupRoot).CreationTime
        Add-Finding -Id 'wmirepair.backup.present' `
                    -Title 'A repository backup from a previous repair is present' `
                    -Severity 'info' `
                    -Summary ("A backup taken {0} day(s) ago is still on disk. It is what makes the last repair reversible." -f [math]::Round($backupAge.TotalDays, 1)) `
                    -Evidence @{ path = $BackupRoot; createdDaysAgo = [math]::Round($backupAge.TotalDays, 1) } `
                    -Remediation 'Keep it until the machine has been confirmed stable, then delete it to reclaim the space.' `
                    -Tags @('wmi')
    }

    Complete-Module -ResultPath $ResultPath
    exit 0
}
catch {
    Complete-Module -ResultPath $ResultPath -Failed -ErrorMessage $_.Exception.Message
    Write-Log ("FATAL: {0}" -f $_.Exception.Message)
    exit 1
}
