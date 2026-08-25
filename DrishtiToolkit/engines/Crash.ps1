# Drishti Windows Repair Toolkit
# Copyright (c) Lexington PC Clinic. All rights reserved.
# Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
# Product: Drishti NOC - https://www.drishtinoc.com
# Proprietary and confidential. Unauthorised copying, distribution or
# rebranding is prohibited. This notice is part of the Software; do not remove.

<#
.SYNOPSIS
    Crash and stability analysis: bugchecks, unexpected shutdowns, display
    driver resets and hardware error correlation.

.DESCRIPTION
    Answers the question a technician actually has in front of a machine that
    keeps blue-screening: what stopped it, how often, and is this software or
    hardware.

    Four independent sources are correlated, because any one of them alone
    misleads:

      * Kernel-Power 41       - carries the bugcheck code for EVERY crash,
                                whether or not a dump survived. This is the
                                complete crash history and the primary source.
      * Dump headers          - authoritative code and parameters plus a file
                                a debugger can open, but only for the crashes
                                whose dumps still exist.
      * Bugcheck events (1001)- confirms a dump was actually written, so the
                                gap against Kernel-Power 41 measures how much
                                crash history has been lost.
      * Display 4101 (TDR)    - GPU timeouts that recovered, which precede a
                                0x116/0x117 bugcheck often enough to matter.

    Reading only the dump folder is the trap this module is built to avoid.
    A machine set to kernel dump keeps one MEMORY.DMP that each crash
    overwrites, so six crashes leave one file, and a module that counts files
    reports one crash and misses the pattern entirely.

    Detection is read-only. The two repair actions only change crash-dump
    settings so the NEXT crash is diagnosable - they never pretend to fix the
    crash itself.

.NOTES
    THIS MODULE DOES NOT NAME THE FAULTING DRIVER.

    Determining which driver caused a bugcheck requires a stack walk against
    symbols, which means the Debugging Tools for Windows and a symbol server.
    Anything short of that is guesswork, and a confidently-wrong driver name
    sends a technician to replace hardware that was never at fault.

    What this module does instead is classify the bugcheck by what its code
    means, report the raw parameters, and list drivers modified near the crash
    time as CIRCUMSTANTIAL evidence, clearly labelled as such. Where a real
    answer needs a debugger, the finding says so and gives the command.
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

$CrashControlKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl'

# ---------------------------------------------------------------------------
# Bugcheck code reference
#
# Name, plus a plain-language cause and the class of fault. Class drives the
# remediation text: telling someone to reseat their RAM because a third-party
# filter driver dereferenced a null pointer wastes an afternoon.
#   software  - a driver or kernel component misbehaved
#   hardware  - the hardware itself reported or demonstrated a fault
#   storage   - filesystem or disk subsystem
#   mixed     - genuinely can be either; the parameters decide
# ---------------------------------------------------------------------------
$BugCheckTable = @{
    0x0000000A = @{ Name = 'IRQL_NOT_LESS_OR_EQUAL';                  Class = 'software'; Cause = 'A driver touched pageable memory at an interrupt level where paging is not allowed.' }
    0x00000012 = @{ Name = 'TRAP_CAUSE_UNKNOWN';                      Class = 'mixed';    Cause = 'An unidentified trap. Often hardware, but a corrupt driver can produce it.' }
    0x00000018 = @{ Name = 'REFERENCE_BY_POINTER';                    Class = 'software'; Cause = 'An object reference count went wrong, usually in a driver.' }
    0x00000019 = @{ Name = 'BAD_POOL_HEADER';                         Class = 'software'; Cause = 'A driver corrupted the kernel memory pool, typically a buffer overrun.' }
    0x0000001A = @{ Name = 'MEMORY_MANAGEMENT';                       Class = 'mixed';    Cause = 'Memory management found an inconsistency. Frequently faulty RAM, sometimes a driver.' }
    0x0000001E = @{ Name = 'KMODE_EXCEPTION_NOT_HANDLED';             Class = 'software'; Cause = 'A kernel component raised an exception nothing handled.' }
    0x00000024 = @{ Name = 'NTFS_FILE_SYSTEM';                        Class = 'storage';  Cause = 'The NTFS driver hit a problem, commonly disk corruption or a failing drive.' }
    0x0000003B = @{ Name = 'SYSTEM_SERVICE_EXCEPTION';                Class = 'software'; Cause = 'An exception while transitioning from user mode to kernel mode. Usually a driver, often graphics.' }
    0x0000003D = @{ Name = 'INTERRUPT_EXCEPTION_NOT_HANDLED';         Class = 'software'; Cause = 'An interrupt handler raised an unhandled exception.' }
    0x0000004E = @{ Name = 'PFN_LIST_CORRUPT';                        Class = 'mixed';    Cause = 'The page frame number list is corrupt. Faulty RAM or a driver writing out of bounds.' }
    0x00000050 = @{ Name = 'PAGE_FAULT_IN_NONPAGED_AREA';             Class = 'mixed';    Cause = 'Invalid memory was referenced. Faulty RAM, or a driver using freed memory.' }
    0x0000007A = @{ Name = 'KERNEL_DATA_INPAGE_ERROR';                Class = 'storage';  Cause = 'A page could not be read from disk. Usually a failing drive or cable.' }
    0x0000007B = @{ Name = 'INACCESSIBLE_BOOT_DEVICE';                Class = 'storage';  Cause = 'Windows could not reach the boot volume. Storage driver or controller mode change.' }
    0x0000007E = @{ Name = 'SYSTEM_THREAD_EXCEPTION_NOT_HANDLED';     Class = 'software'; Cause = 'A system thread raised an exception nothing handled.' }
    0x0000007F = @{ Name = 'UNEXPECTED_KERNEL_MODE_TRAP';             Class = 'mixed';    Cause = 'A trap the kernel does not allow, classically a double fault. Hardware or overclocking.' }
    0x0000008E = @{ Name = 'KERNEL_MODE_EXCEPTION_NOT_HANDLED';       Class = 'software'; Cause = 'An unhandled kernel exception, the 32-bit counterpart of 0x7E.' }
    0x0000009C = @{ Name = 'MACHINE_CHECK_EXCEPTION';                 Class = 'hardware'; Cause = 'The CPU raised a machine check. The processor itself reported a fault.' }
    0x0000009F = @{ Name = 'DRIVER_POWER_STATE_FAILURE';              Class = 'software'; Cause = 'A driver did not complete a power transition. Common on sleep and resume.' }
    0x000000BE = @{ Name = 'ATTEMPTED_WRITE_TO_READONLY_MEMORY';      Class = 'software'; Cause = 'A driver wrote to memory marked read-only.' }
    0x000000C2 = @{ Name = 'BAD_POOL_CALLER';                         Class = 'software'; Cause = 'A driver made an illegal pool allocation or free.' }
    0x000000C4 = @{ Name = 'DRIVER_VERIFIER_DETECTED_VIOLATION';      Class = 'software'; Cause = 'Driver Verifier caught a driver breaking the rules. The driver is named in the dump.' }
    0x000000C5 = @{ Name = 'DRIVER_CORRUPTED_EXPOOL';                 Class = 'software'; Cause = 'A driver corrupted the pool then the system touched it.' }
    0x000000C7 = @{ Name = 'TIMER_OR_DPC_INVALID';                    Class = 'software'; Cause = 'A driver left a timer or DPC in memory it had already freed.' }
    0x000000D1 = @{ Name = 'DRIVER_IRQL_NOT_LESS_OR_EQUAL';           Class = 'software'; Cause = 'A driver accessed pageable memory at too high an IRQL. Very often a network or storage driver.' }
    0x000000D5 = @{ Name = 'DRIVER_PAGE_FAULT_IN_FREED_SPECIAL_POOL'; Class = 'software'; Cause = 'A driver used memory after freeing it. Usually surfaced by Driver Verifier.' }
    0x000000E2 = @{ Name = 'MANUALLY_INITIATED_CRASH';                Class = 'software'; Cause = 'Someone deliberately crashed the machine, by keyboard or debugger. Not a fault.' }
    0x000000EF = @{ Name = 'CRITICAL_PROCESS_DIED';                   Class = 'software'; Cause = 'A process Windows cannot run without exited. Often follows file corruption.' }
    0x000000F4 = @{ Name = 'CRITICAL_OBJECT_TERMINATION';             Class = 'software'; Cause = 'A critical object terminated unexpectedly. Frequently storage-related.' }
    0x000000F7 = @{ Name = 'DRIVER_OVERRAN_STACK_BUFFER';             Class = 'software'; Cause = 'A driver overran its stack buffer and tripped the stack cookie check.' }
    0x000000FC = @{ Name = 'ATTEMPTED_EXECUTE_OF_NOEXECUTE_MEMORY';   Class = 'software'; Cause = 'Code tried to execute from non-executable memory.' }
    0x00000101 = @{ Name = 'CLOCK_WATCHDOG_TIMEOUT';                  Class = 'hardware'; Cause = 'A processor core stopped responding to clock interrupts. CPU, power delivery or overclocking.' }
    0x00000109 = @{ Name = 'CRITICAL_STRUCTURE_CORRUPTION';           Class = 'mixed';    Cause = 'Kernel structures were modified unexpectedly. Faulty RAM, or software patching the kernel.' }
    0x0000010D = @{ Name = 'WDF_VIOLATION';                           Class = 'software'; Cause = 'A kernel-mode driver framework driver broke the framework rules.' }
    0x0000010E = @{ Name = 'VIDEO_MEMORY_MANAGEMENT_INTERNAL';        Class = 'mixed';    Cause = 'The video memory manager hit a condition it could not recover from. Graphics driver, GPU memory, or system memory feeding it.' }
    0x00000113 = @{ Name = 'VIDEO_DXGKRNL_FATAL_ERROR';               Class = 'mixed';    Cause = 'The DirectX graphics kernel hit a fatal error.' }
    0x00000116 = @{ Name = 'VIDEO_TDR_ERROR';                         Class = 'mixed';    Cause = 'The display driver failed to reset after a timeout. GPU driver, GPU, or overheating.' }
    0x00000117 = @{ Name = 'VIDEO_TDR_TIMEOUT_DETECTED';              Class = 'mixed';    Cause = 'The display driver stopped responding. GPU driver, GPU, or overheating.' }
    0x00000119 = @{ Name = 'VIDEO_SCHEDULER_INTERNAL_ERROR';          Class = 'mixed';    Cause = 'The video scheduler found an unrecoverable inconsistency.' }
    0x00000124 = @{ Name = 'WHEA_UNCORRECTABLE_ERROR';                Class = 'hardware'; Cause = 'The hardware reported an uncorrectable error through WHEA. CPU, memory, PCIe or thermal.' }
    0x0000012B = @{ Name = 'FAULTY_HARDWARE_CORRUPTED_PAGE';          Class = 'hardware'; Cause = 'A single-bit error was found in a memory page. Almost always failing RAM.' }
    0x00000133 = @{ Name = 'DPC_WATCHDOG_VIOLATION';                  Class = 'software'; Cause = 'A DPC ran too long or the system stayed at high IRQL. Often an out-of-date storage driver.' }
    0x00000139 = @{ Name = 'KERNEL_SECURITY_CHECK_FAILURE';           Class = 'mixed';    Cause = 'A kernel structure failed its integrity check. Driver bug or memory corruption.' }
    0x0000013A = @{ Name = 'KERNEL_MODE_HEAP_CORRUPTION';             Class = 'software'; Cause = 'The kernel heap was corrupted, normally by a driver.' }
    0x00000144 = @{ Name = 'BUGCODE_USB3_DRIVER';                     Class = 'software'; Cause = 'The USB 3 driver stack hit an error, sometimes triggered by a specific device.' }
    0x00000154 = @{ Name = 'UNEXPECTED_STORE_EXCEPTION';              Class = 'storage';  Cause = 'The memory compression store hit an exception it did not expect. Usually the drive underneath it failed a read, sometimes faulty RAM.' }
    0x000000CA = @{ Name = 'PNP_DETECTED_FATAL_ERROR';                Class = 'software'; Cause = 'Plug and Play found a driver breaking the rules during device setup.' }
    0x000000EA = @{ Name = 'THREAD_STUCK_IN_DEVICE_DRIVER';           Class = 'mixed';    Cause = 'A device driver spun forever, almost always the graphics driver waiting on the GPU.' }
    0x0000015B = @{ Name = 'HYPERVISOR_ERROR';                        Class = 'mixed';    Cause = 'The hypervisor hit an internal error. Virtualisation, firmware or hardware.' }
    0x000001A5 = @{ Name = 'ACPI_BIOS_ERROR';                         Class = 'hardware'; Cause = 'The firmware ACPI tables are wrong or incompatible. A BIOS update is the usual fix.' }
    0xDEADDEAD = @{ Name = 'MANUALLY_INITIATED_CRASH1';               Class = 'software'; Cause = 'A deliberate crash triggered by a debugger. Not a fault.' }
}

function Resolve-BugCheck {
    <#  Returns name/class/cause for a bugcheck code, with a safe fallback. #>
    param([uint32]$Code)

    # The table's keys are hex literals, which Windows PowerShell stores as
    # Int32 - so 0xDEADDEAD is held as a negative number. A plain [int] cast of
    # a uint32 above 0x7FFFFFFF throws rather than wrapping, which would take
    # the whole module down on exactly the codes that need explaining.
    # Reinterpreting the bits produces the same Int32 the literal became.
    $key = [System.BitConverter]::ToInt32([System.BitConverter]::GetBytes([uint32]$Code), 0)
    if ($BugCheckTable.ContainsKey($key)) {
        return $BugCheckTable[$key]
    }
    return @{
        Name  = ('UNKNOWN_BUGCHECK_0x{0:X8}' -f $Code)
        Class = 'mixed'
        Cause = 'This stop code is not in the toolkit reference. Look it up in the Microsoft bug check reference.'
    }
}

function Read-DumpHeader {
    <#
        Pulls the bugcheck code and its four parameters out of a kernel dump.

        Kernel dumps begin with a DUMP_HEADER (not the MDMP format user-mode
        dumps use). The layout is stable across Windows versions:

            0x00  Signature      'PAGE'
            0x04  ValidDump      'DUMP' (x86) or 'DU64' (x64)
            0x38  BugCheckCode   ULONG
            x64:  0x40/0x48/0x50/0x58  BugCheckParameter1-4 as ULONG64
            x86:  0x3C/0x40/0x44/0x48  BugCheckParameter1-4 as ULONG

        Reading 0x60 bytes is enough and avoids pulling a 2 GB MEMORY.DMP into
        memory to read sixteen of them.
    #>
    param([Parameter(Mandatory = $true)][string]$Path)

    $stream = $null
    try {
        # ReadWrite sharing: Windows may still hold the file open.
        $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open,
                                                [System.IO.FileAccess]::Read,
                                                [System.IO.FileShare]::ReadWrite)
        $buffer = New-Object byte[] 0x60
        $read   = $stream.Read($buffer, 0, 0x60)
        if ($read -lt 0x60) { return $null }

        $signature = [System.Text.Encoding]::ASCII.GetString($buffer, 0, 4)
        $validDump = [System.Text.Encoding]::ASCII.GetString($buffer, 4, 4)
        if ($signature -ne 'PAGE') { return $null }

        $code = [System.BitConverter]::ToUInt32($buffer, 0x38)

        if ($validDump -eq 'DU64') {
            $p1 = [System.BitConverter]::ToUInt64($buffer, 0x40)
            $p2 = [System.BitConverter]::ToUInt64($buffer, 0x48)
            $p3 = [System.BitConverter]::ToUInt64($buffer, 0x50)
            $p4 = [System.BitConverter]::ToUInt64($buffer, 0x58)
            $bits = 64
        } else {
            $p1 = [System.BitConverter]::ToUInt32($buffer, 0x3C)
            $p2 = [System.BitConverter]::ToUInt32($buffer, 0x40)
            $p3 = [System.BitConverter]::ToUInt32($buffer, 0x44)
            $p4 = [System.BitConverter]::ToUInt32($buffer, 0x48)
            $bits = 32
        }

        return [pscustomobject]@{
            BugCheckCode = $code
            Parameter1   = $p1
            Parameter2   = $p2
            Parameter3   = $p3
            Parameter4   = $p4
            Bitness      = $bits
        }
    } catch {
        return $null
    } finally {
        if ($stream) { $stream.Dispose() }
    }
}

function Resolve-BugCheckDetail {
    <#
        Turns the first bugcheck parameter into plain language where the stop
        code defines what it means.

        This is where a stop code stops being a category and starts being a
        lead. KMODE_EXCEPTION_NOT_HANDLED says only "something threw"; the same
        crash with parameter 1 of 0xC0000006 says the machine could not read a
        page from disk, which is a completely different afternoon.
    #>
    param([uint32]$Code, $Parameter1)

    $p1 = ConvertTo-UInt64Bits $Parameter1

    # NTSTATUS-carrying bugchecks: parameter 1 is the exception code.
    #
    # Every mask and comparison below carries an L suffix, and that is load
    # bearing. Windows PowerShell parses a bare 0xFFFFFFFF as Int32 -1, so
    # "-band 0xFFFFFFFF" sign-extends to all ones and returns the value
    # completely unmasked; likewise a bare 0xC0000005 is a NEGATIVE Int32 and
    # would never equal the positive status it is meant to match. Both bugs
    # fail silently as "no detail available" rather than as an error.
    if ($Code -eq 0x1E -or $Code -eq 0x7E -or $Code -eq 0x8E) {
        $status = [int64]($p1 -band 0xFFFFFFFFL)
        switch ($status) {
            0xC0000005L { return 'The exception was an access violation - code read or wrote memory it did not own.' }
            0xC0000006L { return 'The exception was STATUS_IN_PAGE_ERROR - Windows could not read a page back from disk. This points at the storage device or its cable, not at the driver that happened to touch the page.' }
            0xC000001DL { return 'The exception was an illegal instruction, which usually means execution ran into data rather than code.' }
            0xC0000094L { return 'The exception was an integer divide by zero inside kernel code.' }
            0xC00000FDL { return 'The exception was a stack overflow in kernel mode.' }
            0x80000003L { return 'A hard-coded breakpoint was hit, normally only present in a checked build or with a debugger attached.' }
            default     { return $null }
        }
    }

    # DRIVER_POWER_STATE_FAILURE: parameter 1 is the failure subtype.
    if ($Code -eq 0x9F) {
        switch ([int]$p1) {
            1       { return 'A device object was left in an inconsistent power state.' }
            2       { return 'A device did not complete its power IRP in time.' }
            3       { return 'A device object blocked a power IRP for too long - a driver stalled the sleep or resume. The dump names the blocking device.' }
            4       { return 'A power state transition timed out.' }
            500     { return 'A device did not complete a power transition within the allowed window.' }
            default { return $null }
        }
    }

    return $null
}

function Get-EventDataMap {
    <#
        Turns an event's EventData into a name-keyed hashtable.

        Reading these fields by position is a trap: the property order in
        Kernel-Power 41 has changed across Windows releases, so a hard-coded
        index that means PowerButtonTimestamp on one build means
        SystemSleepTransitionsToOn on another, and the module would confidently
        report the wrong cause. The XML carries the field names, so use them.
    #>
    param([Parameter(Mandatory = $true)]$Event)

    $map = @{}
    try {
        $xml = [xml]$Event.ToXml()
        $nodes = $xml.Event.EventData.Data
        if ($null -eq $nodes) { return $map }
        foreach ($node in $nodes) {
            $name = $node.Name
            if ($name) { $map[[string]$name] = [string]$node.'#text' }
        }
    } catch { }
    return $map
}

function Get-EventFlag {
    <#  Reads a field that may arrive as 'true'/'false', '0'/'1', or absent. #>
    param([hashtable]$Map, [string]$Name)
    if (-not $Map.ContainsKey($Name)) { return $false }
    $raw = "$($Map[$Name])".Trim()
    if ($raw -eq '') { return $false }
    if ($raw -match '^(?i:true)$')  { return $true }
    if ($raw -match '^(?i:false)$') { return $false }
    try { return ([int64]$raw -ne 0) } catch { return $false }
}

function Get-EventNumber {
    <#  Reads a numeric field, tolerating hex, decimal, and absence. #>
    param([hashtable]$Map, [string]$Name)
    if (-not $Map.ContainsKey($Name)) { return [int64]0 }
    $raw = "$($Map[$Name])".Trim()
    if ($raw -eq '') { return [int64]0 }
    try {
        if ($raw -match '^0x') { return [int64][convert]::ToInt64($raw.Substring(2), 16) }
        return [int64]$raw
    } catch { return [int64]0 }
}

function ConvertTo-UInt64Bits {
    <#
        Reinterprets a value's bits as UInt64 rather than converting its
        magnitude.

        Bugcheck parameters are 64-bit addresses and status codes, so a value
        like 0xFFFFE28280F03010 is perfectly normal. Read out of the event XML
        it arrives as an Int64 and comes back NEGATIVE, and a plain [uint64]
        cast on that throws "Value was either too large or too small for a
        UInt64". The bits are already correct; only the signedness is wrong, so
        round-trip through the raw bytes instead of asking for a numeric
        conversion that has to reject half the address space.
    #>
    param($Value)
    if ($null -eq $Value) { return [uint64]0 }
    if ($Value -is [uint64]) { return $Value }
    try {
        $signed = [int64]$Value
        return [System.BitConverter]::ToUInt64([System.BitConverter]::GetBytes($signed), 0)
    } catch {
        try { return [uint64]$Value } catch { return [uint64]0 }
    }
}

function Format-Hex64 {
    param($Value)
    if ($null -eq $Value) { return '0x0' }
    return ('0x{0:X16}' -f (ConvertTo-UInt64Bits $Value))
}

function Get-DumpModeName {
    param($Value)
    switch ([int]$Value) {
        0       { 'None' }
        1       { 'Complete memory dump' }
        2       { 'Kernel memory dump' }
        3       { 'Small memory dump (minidump)' }
        7       { 'Automatic memory dump' }
        default { "Unknown ($Value)" }
    }
}

try {
    Initialize-Module -Name 'Crash' -Version '1.0.0' `
                      -ConfigPath $ConfigPath -LedgerPath $LedgerPath -Session $Session

    $since = (Get-Date).AddDays(-$Days)

    # =====================================================================
    # Repair actions
    #
    # Neither of these fixes a crash. They make the NEXT crash diagnosable,
    # which on a machine that has been blue-screening with dumps disabled is
    # the only useful thing the toolkit can do.
    # =====================================================================

    if ($Apply -and $ActionId) {

        # ---------- Enable crash dumps -----------------------------------
        if (Assert-ActionAllowed -ActionId 'crash.enable_dumps' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            $beforeMode = Get-Prop (Get-ItemProperty -LiteralPath $CrashControlKey) 'CrashDumpEnabled' 0

            Add-LedgerEntry -ActionId 'crash.enable_dumps' `
                            -Summary 'Enabled automatic memory dumps so the next bugcheck is diagnosable' `
                            -UndoCommand ("reg add `"HKLM\SYSTEM\CurrentControlSet\Control\CrashControl`" /v CrashDumpEnabled /t REG_DWORD /d {0} /f" -f [int]$beforeMode) `
                            -Before @{ crashDumpEnabled = [int]$beforeMode } `
                            -After  @{ crashDumpEnabled = 7 } `
                            -RequiresRestart

            Set-ItemProperty -LiteralPath $CrashControlKey -Name 'CrashDumpEnabled' -Value 7 -Type DWord -ErrorAction Stop

            Add-Finding -Id 'crash.action.dumps_enabled' `
                        -Title 'Crash dumps enabled' -Severity 'info' `
                        -Summary 'Automatic memory dump is now selected. The next bugcheck will write a dump that can be analysed.' `
                        -Evidence @{ previousSetting = (Get-DumpModeName $beforeMode); newSetting = 'Automatic memory dump' } `
                        -Remediation 'A restart is needed before the setting takes effect. The dump also needs a page file on the system drive.' `
                        -RequiresRestart
        }

        # ---------- Stop the instant reboot ------------------------------
        if (Assert-ActionAllowed -ActionId 'crash.disable_autoreboot' -RequestedActionId $ActionId -Apply $Apply.IsPresent) {
            $beforeReboot = Get-Prop (Get-ItemProperty -LiteralPath $CrashControlKey) 'AutoReboot' 1

            Add-LedgerEntry -ActionId 'crash.disable_autoreboot' `
                            -Summary 'Disabled automatic restart on bugcheck so the stop code stays on screen' `
                            -UndoCommand ("reg add `"HKLM\SYSTEM\CurrentControlSet\Control\CrashControl`" /v AutoReboot /t REG_DWORD /d {0} /f" -f [int]$beforeReboot) `
                            -Before @{ autoReboot = [int]$beforeReboot } `
                            -After  @{ autoReboot = 0 }

            Set-ItemProperty -LiteralPath $CrashControlKey -Name 'AutoReboot' -Value 0 -Type DWord -ErrorAction Stop

            Add-Finding -Id 'crash.action.autoreboot_disabled' `
                        -Title 'Automatic restart on crash disabled' -Severity 'info' `
                        -Summary 'The blue screen will now stay visible instead of rebooting immediately.' `
                        -Remediation 'Remember to switch this back on once the machine is diagnosed, or an unattended server will sit on a blue screen instead of recovering.'
        }
    }

    # =====================================================================
    # Detection
    # =====================================================================

    # ---------- Crash dump configuration ---------------------------------
    Write-Progress-Line -Percent 8 -Message 'Checking crash dump configuration'

    $crashControl = Get-ItemProperty -LiteralPath $CrashControlKey -ErrorAction SilentlyContinue
    $dumpMode     = Get-Prop $crashControl 'CrashDumpEnabled' 0
    $autoReboot   = Get-Prop $crashControl 'AutoReboot' 1
    $dumpFile     = Get-Prop $crashControl 'DumpFile' ''
    $minidumpDir  = Get-Prop $crashControl 'MinidumpDir' "$env:SystemRoot\Minidump"

    Set-Inventory -Key 'crashDump' -Value ([ordered]@{
        mode        = (Get-DumpModeName $dumpMode)
        modeValue   = [int]$dumpMode
        autoReboot  = [bool]$autoReboot
        dumpFile    = "$dumpFile"
        minidumpDir = "$minidumpDir"
    })

    if ([int]$dumpMode -eq 0) {
        Add-Finding -Id 'crash.config.dumps_disabled' `
                    -Title 'Crash dumps are disabled' -Severity 'warning' `
                    -Summary 'Windows is not configured to write a dump when it bugchecks, so no crash on this machine can be analysed.' `
                    -Evidence @{ crashDumpEnabled = [int]$dumpMode } `
                    -Remediation 'Enable automatic memory dumps, then wait for the next crash. Without a dump the only evidence is the event log, which does not identify the faulting code.' `
                    -DocUrl 'https://learn.microsoft.com/windows-hardware/drivers/debugger/enabling-a-kernel-mode-dump-file' `
                    -ActionId 'crash.enable_dumps' -Mutating -RequiresRestart `
                    -Tags @('stability', 'diagnosability')
    } else {
        Add-Finding -Id 'crash.config.dumps_enabled' `
                    -Title 'Crash dumps are configured' -Severity 'ok' `
                    -Summary ("Dump mode is set to: {0}." -f (Get-DumpModeName $dumpMode)) `
                    -Evidence @{ mode = (Get-DumpModeName $dumpMode); autoReboot = [bool]$autoReboot }
    }

    # ---------- Crash events: the complete history ------------------------
    #
    # Read FIRST, and treated as the primary source. Kernel-Power 41 carries
    # the bugcheck code for every crash the machine has had, including the ones
    # whose dumps were overwritten, deleted by a cleanup tool, or never written
    # at all. Dumps are richer but incomplete; events are complete but thinner.
    # Starting from the events means the crash count is right even when the
    # dump folder holds a single file.
    Write-Progress-Line -Percent 18 -Message 'Reading crash history from the event log'

    $powerEvents = @()
    try {
        $powerEvents = @(Get-WinEvent -FilterHashtable @{
            LogName      = 'System'
            ProviderName = 'Microsoft-Windows-Kernel-Power'
            Id           = 41
            StartTime    = $since
        } -ErrorAction Stop)
    } catch { }

    $bugcheckEvents = @()
    try {
        $bugcheckEvents = @(Get-WinEvent -FilterHashtable @{
            LogName      = 'System'
            ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'
            Id           = 1001
            StartTime    = $since
        } -ErrorAction Stop)
    } catch { }

    # Each Kernel-Power 41 is classified from its own fields rather than
    # inferred by subtracting counts. Three outcomes, and confusing them sends
    # a technician after the wrong hardware:
    #
    #   BugcheckCode non-zero         - Windows crashed and recorded why.
    #   PowerButtonTimestamp non-zero - somebody held the button. Benign.
    #   neither                       - the machine ceased without warning, so
    #                                   Windows never ran its crash handler and
    #                                   no driver can have been responsible.
    $eventCrashes  = @()
    $withButton    = 0
    $unexplainedAt = @()
    $standbyCount  = 0

    foreach ($event in $powerEvents) {
        $data = Get-EventDataMap -Event $event

        $eventBugcheck = Get-EventNumber -Map $data -Name 'BugcheckCode'
        $buttonStamp   = Get-EventNumber -Map $data -Name 'PowerButtonTimestamp'
        $longPress     = Get-EventFlag   -Map $data -Name 'LongPowerButtonPressDetected'
        $inStandby     = Get-EventFlag   -Map $data -Name 'ConnectedStandbyInProgress'
        $fromEfi       = Get-EventFlag   -Map $data -Name 'BugcheckInfoFromEFI'

        if ($eventBugcheck -ne 0) {
            if ($inStandby) { $standbyCount++ }
            $eventCrashes += [pscustomobject]@{
                When       = $event.TimeCreated
                Code       = [uint32]$eventBugcheck
                Parameter1 = (Get-EventNumber -Map $data -Name 'BugcheckParameter1')
                Parameter2 = (Get-EventNumber -Map $data -Name 'BugcheckParameter2')
                Parameter3 = (Get-EventNumber -Map $data -Name 'BugcheckParameter3')
                Parameter4 = (Get-EventNumber -Map $data -Name 'BugcheckParameter4')
                InStandby  = $inStandby
                FromEfi    = $fromEfi
            }
        } elseif ($buttonStamp -ne 0 -or $longPress) {
            $withButton++
        } else {
            $unexplainedAt += $event.TimeCreated
        }
    }

    $unexplained = $unexplainedAt.Count

    # ---------- Dump files -------------------------------------------------
    Write-Progress-Line -Percent 32 -Message 'Reading crash dump headers'

    $minidumpPath = [System.Environment]::ExpandEnvironmentVariables("$minidumpDir")
    $dumpRecords  = @()
    $dumpFiles    = @()

    if (Test-Path -LiteralPath $minidumpPath) {
        $dumpFiles = @(Get-ChildItem -LiteralPath $minidumpPath -Filter '*.dmp' -File -ErrorAction SilentlyContinue)
    }

    # Kernel, complete and automatic dump modes write MEMORY.DMP in addition to
    # (or on some configurations instead of) a minidump. Looking only in the
    # Minidump folder reports "no crash dumps" on a machine that has a perfectly
    # good full dump sitting in %SystemRoot% - the most useful artefact there is.
    # It shares the DUMP_HEADER layout, so the same reader works, and only the
    # first 0x60 bytes are touched however large the file is.
    $fullDumpPath = ''
    if ($dumpFile) {
        $fullDumpPath = [System.Environment]::ExpandEnvironmentVariables("$dumpFile")
    }
    $fullDumpItem = $null
    if ($fullDumpPath -and (Test-Path -LiteralPath $fullDumpPath)) {
        $fullDumpItem = Get-Item -LiteralPath $fullDumpPath -ErrorAction SilentlyContinue
        if ($fullDumpItem) {
            $dumpFiles = @($dumpFiles) + @($fullDumpItem)
        }
    }

    $dumpFiles = @($dumpFiles | Sort-Object LastWriteTime -Descending)

    foreach ($file in $dumpFiles) {
        $header = Read-DumpHeader -Path $file.FullName
        if ($null -eq $header) {
            Set-Degraded ("Could not read the dump header in {0}." -f $file.Name)
            continue
        }
        $dumpRecords += [pscustomobject]@{
            FileName   = $file.Name
            FullName   = $file.FullName
            When       = $file.LastWriteTime
            SizeMB     = [math]::Round($file.Length / 1MB, 1)
            Code       = $header.BugCheckCode
            Parameter1 = $header.Parameter1
            Parameter2 = $header.Parameter2
            Parameter3 = $header.Parameter3
            Parameter4 = $header.Parameter4
        }
    }

    $recentDumps = @($dumpRecords | Where-Object { $_.When -ge $since })

    $fullDumpPresent = ($null -ne $fullDumpItem)
    $fullDumpWhen    = ''
    $fullDumpMB      = 0
    if ($fullDumpPresent) {
        $fullDumpWhen = $fullDumpItem.LastWriteTime.ToString('o')
        $fullDumpMB   = [math]::Round($fullDumpItem.Length / 1MB, 1)
    }
    $minidumpCount = @($dumpFiles | Where-Object { $_.DirectoryName -eq $minidumpPath }).Count

    Set-Inventory -Key 'dumps' -Value ([ordered]@{
        minidumpDirectory = $minidumpPath
        minidumpCount     = $minidumpCount
        fullDumpPath      = "$fullDumpPath"
        fullDumpPresent   = $fullDumpPresent
        fullDumpWritten   = $fullDumpWhen
        fullDumpSizeMB    = $fullDumpMB
        totalOnDisk       = $dumpFiles.Count
        parsed            = $dumpRecords.Count
        inWindow          = $recentDumps.Count
        windowDays        = $Days
    })

    # ---------- Merge the two sources --------------------------------------
    #
    # A dump and an event describing the same crash must not be counted twice.
    # They are the same crash when the codes match and the timestamps are close
    # - the dump file's mtime and the event's time differ by the seconds it
    # took to write the file and reboot, so a few minutes of tolerance is right.
    Write-Progress-Line -Percent 45 -Message 'Classifying bugchecks'

    $crashes = @()

    foreach ($record in $eventCrashes) {
        $matchedDump = $null
        foreach ($dump in $recentDumps) {
            if ($dump.Code -ne $record.Code) { continue }
            $gap = [math]::Abs(($dump.When - $record.When).TotalMinutes)
            if ($gap -le 10) { $matchedDump = $dump; break }
        }

        $info = Resolve-BugCheck -Code $record.Code
        $crashes += [pscustomobject]@{
            When       = $record.When
            Code       = $record.Code
            CodeHex    = ('0x{0:X8}' -f $record.Code)
            Name       = $info.Name
            Class      = $info.Class
            Cause      = $info.Cause
            Parameter1 = $record.Parameter1
            Parameter2 = $record.Parameter2
            Parameter3 = $record.Parameter3
            Parameter4 = $record.Parameter4
            InStandby  = $record.InStandby
            DumpPath   = $(if ($matchedDump) { $matchedDump.FullName } else { '' })
            HasDump    = ($null -ne $matchedDump)
        }
    }

    # A dump with no matching event is still a real crash - the event log may
    # have rolled over while the file survived.
    foreach ($dump in $recentDumps) {
        $alreadyCounted = $false
        foreach ($crash in $crashes) {
            if ($crash.DumpPath -eq $dump.FullName) { $alreadyCounted = $true; break }
        }
        if ($alreadyCounted) { continue }

        $info = Resolve-BugCheck -Code $dump.Code
        $crashes += [pscustomobject]@{
            When       = $dump.When
            Code       = $dump.Code
            CodeHex    = ('0x{0:X8}' -f $dump.Code)
            Name       = $info.Name
            Class      = $info.Class
            Cause      = $info.Cause
            Parameter1 = $dump.Parameter1
            Parameter2 = $dump.Parameter2
            Parameter3 = $dump.Parameter3
            Parameter4 = $dump.Parameter4
            InStandby  = $false
            DumpPath   = $dump.FullName
            HasDump    = $true
        }
    }

    $crashes = @($crashes | Sort-Object When -Descending)

    # ---------- Bugcheck findings ------------------------------------------

    if ($crashes.Count -eq 0) {
        Add-Finding -Id 'crash.dumps.clean' `
                    -Title 'No crashes found' -Severity 'ok' `
                    -Summary ("No bugchecks in the last {0} days, from either the event log or the dump folder." -f $Days) `
                    -Evidence @{
                        minidumpDirectory = $minidumpPath
                        fullDumpPath      = "$fullDumpPath"
                        windowDays        = $Days
                    }
    }
    else {
        # Group by stop code: several crashes sharing one code is a single
        # fault to chase, while several different codes points at something
        # underneath the drivers rather than one bad driver.
        $byCode = $crashes | Group-Object -Property CodeHex | Sort-Object Count -Descending

        foreach ($group in $byCode) {
            $sample   = $group.Group[0]
            $severity = 'critical'
            if ($sample.Name -like 'MANUALLY_INITIATED*') { $severity = 'info' }

            $detail = Resolve-BugCheckDetail -Code $sample.Code -Parameter1 $sample.Parameter1
            $summary = ("{0} crash(es) with this stop code in the last {1} days. {2}" -f $group.Count, $Days, $sample.Cause)
            if ($detail) { $summary = $summary + ' ' + $detail }

            $remediation = switch ($sample.Class) {
                'hardware' {
                    'The hardware reported this fault, so a driver update will not clear it. Run an extended memory test, check temperatures under load, and apply the latest firmware before replacing components.'
                }
                'storage' {
                    'Check the drive first: read its SMART or NVMe health data, run chkdsk on the volume, and confirm the storage controller driver matches the controller mode in firmware.'
                }
                'software' {
                    'This is a driver fault. Analyse the dump to name the driver, then update or roll back that specific driver. Driver Verifier can force the culprit to identify itself if crashes are reproducible.'
                }
                default {
                    'This code can be either hardware or software. Analyse the dump for the faulting module first, and run a memory test in parallel since that rules out the most common hardware cause cheaply.'
                }
            }

            $times = @($group.Group | Select-Object -ExpandProperty When |
                       Sort-Object -Descending | Select-Object -First 6 |
                       ForEach-Object { $_.ToString('yyyy-MM-dd HH:mm') })

            $withDump = @($group.Group | Where-Object { $_.HasDump }).Count

            Add-Finding -Id ('crash.bugcheck.{0}' -f $sample.Name.ToLower()) `
                        -Title ("Bugcheck {0} {1}" -f $sample.CodeHex, $sample.Name) `
                        -Severity $severity `
                        -Summary $summary `
                        -Evidence @{
                            stopCode      = $sample.CodeHex
                            stopCodeName  = $sample.Name
                            faultClass    = $sample.Class
                            occurrences   = $group.Count
                            times         = $times
                            dumpsRetained = $withDump
                            parameter1    = (Format-Hex64 $sample.Parameter1)
                            parameter2    = (Format-Hex64 $sample.Parameter2)
                            parameter3    = (Format-Hex64 $sample.Parameter3)
                            parameter4    = (Format-Hex64 $sample.Parameter4)
                            dumpFile      = $sample.DumpPath
                        } `
                        -Remediation $remediation `
                        -DocUrl 'https://learn.microsoft.com/windows-hardware/drivers/debugger/bug-check-code-reference2' `
                        -Tags @('stability', 'crash', 'urgent')
        }

        # The exact command that gets the real answer. The module deliberately
        # stops short of naming a driver; this is how the technician gets one.
        $withDumpFile = @($crashes | Where-Object { $_.HasDump })
        if ($withDumpFile.Count -gt 0) {
            $newest = $withDumpFile[0]
            Add-Finding -Id 'crash.analysis.next_step' `
                        -Title 'Analyse the dump to name the faulting driver' -Severity 'info' `
                        -Summary 'The stop code says what kind of fault occurred, not which driver caused it. Only a stack walk against symbols can do that.' `
                        -Evidence @{
                            dump      = $newest.DumpPath
                            stopCode  = $newest.CodeHex
                            command   = ('kd.exe -z "{0}" -y srv*C:\Symbols*https://msdl.microsoft.com/download/symbols -c "!analyze -v; q"' -f $newest.DumpPath)
                        } `
                        -Remediation 'Install the Debugging Tools for Windows (part of the Windows SDK), then run the command in the evidence. Read the MODULE_NAME and IMAGE_NAME lines in the output - that is the faulting driver.' `
                        -DocUrl 'https://learn.microsoft.com/windows-hardware/drivers/debugger/analyze' `
                        -Tags @('crash', 'next-step')
        }
    }

    # ---------- How much crash history was lost ----------------------------
    Write-Progress-Line -Percent 60 -Message 'Checking dump retention'

    $crashesWithoutDump = @($crashes | Where-Object { -not $_.HasDump }).Count

    if ($crashesWithoutDump -gt 0) {
        $retentionSeverity = 'warning'
        if ($crashesWithoutDump -ge 3) { $retentionSeverity = 'critical' }

        $reason = 'Dumps fail to write when the page file is too small or absent on the system drive, when free disk space is short, or when the crash damaged the storage path.'
        if ($minidumpCount -eq 0 -and $fullDumpPresent) {
            $reason = 'This machine writes only MEMORY.DMP, which each crash overwrites, so only the most recent crash survives.'
        }

        Add-Finding -Id 'crash.dumps.history_lost' `
                    -Title 'Most crashes left no dump behind' -Severity $retentionSeverity `
                    -Summary ("{0} of {1} crash(es) in the last {2} days have no dump file. {3}" -f $crashesWithoutDump, $crashes.Count, $Days, $reason) `
                    -Evidence @{
                        crashesTotal     = $crashes.Count
                        crashesWithDump  = ($crashes.Count - $crashesWithoutDump)
                        crashesNoDump    = $crashesWithoutDump
                        minidumpCount    = $minidumpCount
                        dumpMode         = (Get-DumpModeName $dumpMode)
                        werEvents        = $bugcheckEvents.Count
                    } `
                    -Remediation 'Automatic memory dump keeps a small minidump per crash alongside MEMORY.DMP, so the pattern across crashes stays visible. Recurring bugchecks are diagnosed by what the crashes have in common, which a single dump cannot show. Also check that cleanup tools are not deleting dumps as temporary files.' `
                    -ActionId 'crash.enable_dumps' -Mutating -RequiresRestart `
                    -Tags @('stability', 'diagnosability')
    }

    # ---------- Crashes during modern standby ------------------------------
    #
    # A machine that crashes while asleep is a different problem from one that
    # crashes in use, and the distinction is invisible unless you look for it.
    # Devices are being powered down and back up, so the usual suspects are the
    # storage controller failing to resume and drivers mishandling power IRPs.
    Write-Progress-Line -Percent 68 -Message 'Checking sleep and standby correlation'

    if ($standbyCount -gt 0) {
        $standbySeverity = 'warning'
        if ($standbyCount -ge 3) { $standbySeverity = 'critical' }

        $standbyCodes = @($crashes | Where-Object { $_.InStandby } |
                          Select-Object -ExpandProperty CodeHex | Sort-Object -Unique)

        Add-Finding -Id 'crash.pattern.standby_crashes' `
                    -Title 'Crashes are happening during modern standby' -Severity $standbySeverity `
                    -Summary ("{0} of {1} crash(es) occurred while the machine was in connected standby rather than in use." -f $standbyCount, $crashes.Count) `
                    -Evidence @{
                        standbyCrashes = $standbyCount
                        totalCrashes   = $crashes.Count
                        stopCodes      = $standbyCodes
                        windowDays     = $Days
                    } `
                    -Remediation 'Crashing asleep points at power transitions, not at whatever was running. The usual cause is the NVMe or SSD failing to come back from a low-power state: update the drive firmware and the storage driver, then set the NVMe idle timeouts or link power management to a less aggressive setting to test the theory. Chipset and Wi-Fi drivers are the next candidates. As a diagnostic, disabling modern standby entirely will confirm the area even though it is not the fix.' `
                    -DocUrl 'https://learn.microsoft.com/windows-hardware/design/device-experiences/modern-standby' `
                    -Tags @('stability', 'power', 'pattern', 'urgent')
    }

    # ---------- Stops with no bugcheck at all ------------------------------
    Set-Inventory -Key 'unexpectedShutdowns' -Value ([ordered]@{
        total        = $powerEvents.Count
        withBugcheck = $eventCrashes.Count
        powerButton  = $withButton
        unexplained  = $unexplained
        inStandby    = $standbyCount
        windowDays   = $Days
    })

    if ($unexplained -gt 0) {
        $when = @($unexplainedAt | Sort-Object -Descending | Select-Object -First 8 |
                  ForEach-Object { $_.ToString('yyyy-MM-dd HH:mm') })

        Add-Finding -Id 'crash.power.unexpected_shutdown' `
                    -Title 'Machine stopped without a bugcheck' -Severity 'critical' `
                    -Summary ("{0} unexpected shutdown(s) in the last {1} days had neither a bugcheck nor a power-button press behind them. The machine stopped dead rather than crashing." -f $unexplained, $Days) `
                    -Evidence @{
                        kernelPower41   = $powerEvents.Count
                        withBugcheck    = $eventCrashes.Count
                        powerButtonHeld = $withButton
                        unexplained     = $unexplained
                        times           = $when
                        windowDays      = $Days
                    } `
                    -Remediation 'This is not a driver problem - Windows never got the chance to run its crash handler, so no driver could have been responsible. Check power delivery and cooling: on a laptop, battery health and the charger; on a desktop, the PSU and its connectors. Then look for overheating and dust, and reseat memory.' `
                    -DocUrl 'https://learn.microsoft.com/troubleshoot/windows-client/performance/event-id-41-restart-without-shutting-down' `
                    -Tags @('stability', 'hardware', 'urgent')
    }

    if ($withButton -gt 0) {
        Add-Finding -Id 'crash.power.button_held' `
                    -Title 'Some shutdowns were a held power button' -Severity 'info' `
                    -Summary ("{0} of the unexpected shutdown(s) were caused by the power button being held down." -f $withButton) `
                    -Evidence @{ powerButtonHeld = $withButton; windowDays = $Days } `
                    -Remediation 'These are deliberate, not faults. They do still say something: a user force-shuts a machine because it hung, so treat a rising count as evidence of hangs worth investigating separately.' `
                    -Tags @('stability')
    }

    if ($powerEvents.Count -eq 0 -and $crashes.Count -eq 0) {
        Add-Finding -Id 'crash.power.clean' `
                    -Title 'No unexpected shutdowns' -Severity 'ok' `
                    -Summary ("No Kernel-Power 41 events in the last {0} days." -f $Days)
    }

    # ---------- Firmware throttling: the thermal / power smoking gun --------
    # Kernel-Processor-Power 37 means the firmware clamped the CPU because it
    # could not sustain it. On a machine that also stops dead without a
    # bugcheck, this is the corroboration that turns "probably power or heat"
    # into something worth acting on.
    $throttleEvents = @()
    try {
        $throttleEvents = @(Get-WinEvent -FilterHashtable @{
            LogName      = 'System'
            ProviderName = 'Microsoft-Windows-Kernel-Processor-Power'
            Id           = 37
            StartTime    = $since
        } -ErrorAction Stop)
    } catch { }

    if ($throttleEvents.Count -gt 0) {
        $throttleSeverity = 'warning'
        if ($unexplained -gt 0) { $throttleSeverity = 'critical' }

        Add-Finding -Id 'crash.power.firmware_throttling' `
                    -Title 'Firmware limited the processor speed' -Severity $throttleSeverity `
                    -Summary ("{0} event(s) where system firmware clamped CPU speed because it could not sustain full performance." -f $throttleEvents.Count) `
                    -Evidence @{
                        throttleEvents = $throttleEvents.Count
                        mostRecent     = $throttleEvents[0].TimeCreated
                        windowDays     = $Days
                    } `
                    -Remediation 'Firmware throttles for heat or for power delivery it cannot meet. Clear dust from the fans and heatsink, check the thermal paste on an older machine, and confirm the power adapter is the rated one for this hardware - an underpowered USB-C charger produces exactly this.' `
                    -Tags @('stability', 'thermal', 'hardware')
    }

    # ---------- Dirty shutdowns --------------------------------------------
    $dirtyEvents = @()
    try {
        $dirtyEvents = @(Get-WinEvent -FilterHashtable @{
            LogName      = 'System'
            ProviderName = 'EventLog'
            Id           = 6008
            StartTime    = $since
        } -ErrorAction Stop)
    } catch { }

    if ($dirtyEvents.Count -gt 0) {
        Set-Inventory -Key 'dirtyShutdowns' -Value ([ordered]@{
            count      = $dirtyEvents.Count
            mostRecent = $dirtyEvents[0].TimeCreated.ToString('o')
            windowDays = $Days
        })
    }

    # ---------- Display driver resets (TDR) -------------------------------
    Write-Progress-Line -Percent 80 -Message 'Checking display driver resets'

    $tdrEvents = @()
    try {
        $tdrEvents = @(Get-WinEvent -FilterHashtable @{
            LogName      = 'System'
            ProviderName = 'Display'
            Id           = 4101
            StartTime    = $since
        } -ErrorAction Stop)
    } catch { }

    if ($tdrEvents.Count -gt 0) {
        # The driver name is in the message text: "Display driver nvlddmkm
        # stopped responding and has successfully recovered."
        $driverNames = @()
        foreach ($tdr in $tdrEvents) {
            $match = [regex]::Match("$($tdr.Message)", 'Display driver\s+(\S+?)\s+stopped responding')
            if ($match.Success) { $driverNames += $match.Groups[1].Value }
        }
        $distinct = @($driverNames | Sort-Object -Unique)

        $tdrSeverity = 'warning'
        if ($tdrEvents.Count -ge 10) { $tdrSeverity = 'critical' }

        Add-Finding -Id 'crash.display.tdr_resets' `
                    -Title 'Display driver stopped responding and recovered' -Severity $tdrSeverity `
                    -Summary ("{0} display driver timeout(s) in the last {1} days. These recovered, but they are the same fault that becomes a 0x116 or 0x117 bugcheck when recovery fails." -f $tdrEvents.Count, $Days) `
                    -Evidence @{
                        resetCount = $tdrEvents.Count
                        drivers    = $distinct
                        mostRecent = $tdrEvents[0].TimeCreated
                        windowDays = $Days
                    } `
                    -Remediation 'Update the graphics driver from the GPU vendor rather than Windows Update, and clean-install it. If resets continue, check GPU temperature under load and reseat the card. Undervolting or factory overclocks on the card are a common cause.' `
                    -DocUrl 'https://learn.microsoft.com/windows-hardware/drivers/display/timeout-detection-and-recovery' `
                    -Tags @('stability', 'graphics')
    }

    # ---------- Live kernel reports ---------------------------------------
    Write-Progress-Line -Percent 88 -Message 'Checking live kernel reports'

    $liveReportPath = Join-Path $env:SystemRoot 'LiveKernelReports'
    if (Test-Path -LiteralPath $liveReportPath) {
        $liveReports = @(Get-ChildItem -LiteralPath $liveReportPath -Filter '*.dmp' -File -Recurse -ErrorAction SilentlyContinue |
                         Where-Object { $_.LastWriteTime -ge $since })
        if ($liveReports.Count -gt 0) {
            $categories = @($liveReports | ForEach-Object { $_.Directory.Name } | Sort-Object -Unique)
            Add-Finding -Id 'crash.live_kernel_reports' `
                        -Title 'Live kernel reports were captured' -Severity 'warning' `
                        -Summary ("{0} live kernel report(s) in the last {1} days. A component hung badly enough to be captured without taking the machine down." -f $liveReports.Count, $Days) `
                        -Evidence @{
                            reportCount = $liveReports.Count
                            categories  = $categories
                            location    = $liveReportPath
                        } `
                        -Remediation 'These are near-misses worth reading. The folder name gives the subsystem - WATCHDOG entries point at a stalled device, USBHUB3 at the USB stack. Treat them as the same fault class as a bugcheck in that area.' `
                        -Tags @('stability')
        }
    }

    # ---------- Correlation ------------------------------------------------
    Write-Progress-Line -Percent 95 -Message 'Correlating crash evidence'

    # Correlate across the MERGED crash list, not just the dumps. A machine
    # keeping one overwritten MEMORY.DMP would otherwise never show a pattern,
    # which is exactly the machine where the pattern matters most.
    $hardwareClass = @($crashes | Where-Object { $_.Class -eq 'hardware' })
    $storageClass  = @($crashes | Where-Object { $_.Class -eq 'storage' })
    $distinctCodes = @($crashes | Select-Object -ExpandProperty CodeHex | Sort-Object -Unique)

    if ($crashes.Count -ge 3 -and $distinctCodes.Count -ge 3) {
        # Many different stop codes is the classic signature of bad memory or a
        # failing system drive: the fault lands wherever the machine happened
        # to be, so the codes look random.
        Add-Finding -Id 'crash.pattern.varied_stop_codes' `
                    -Title 'Crashes show many different stop codes' -Severity 'critical' `
                    -Summary ("{0} crashes produced {1} different stop codes. Scattered codes point at something underneath the drivers rather than one bad driver." -f $crashes.Count, $distinctCodes.Count) `
                    -Evidence @{ crashCount = $crashes.Count; distinctCodes = $distinctCodes } `
                    -Remediation 'Test memory first with an extended multi-pass run - a single pass regularly misses errors. Then check the system drive health and its cable. Chasing individual drivers here usually wastes days.' `
                    -Tags @('stability', 'hardware', 'pattern')
    }

    # Storage-class bugchecks plus in-page errors is the signature of a drive
    # dropping reads. Called out separately because the individual stop codes
    # look like unrelated software faults until they are counted together - an
    # UNEXPECTED_STORE_EXCEPTION and a 0xC0000006 exception are the same
    # underlying failure wearing two different hats.
    $inPageCrashes = @($crashes | Where-Object {
        ($_.Code -eq 0x1E -or $_.Code -eq 0x7E -or $_.Code -eq 0x8E) -and
        (((ConvertTo-UInt64Bits $_.Parameter1) -band 0xFFFFFFFFL) -eq 0xC0000006L)
    })
    $storageSignals = $storageClass.Count + $inPageCrashes.Count

    if ($storageSignals -ge 2) {
        $storageCodes = @(@($storageClass) + @($inPageCrashes) |
                          Select-Object -ExpandProperty CodeHex | Sort-Object -Unique)
        Add-Finding -Id 'crash.pattern.storage_signature' `
                    -Title 'Several crashes point at the storage device' -Severity 'critical' `
                    -Summary ("{0} crash(es) are the kind produced when a read from disk fails: store exceptions and in-page errors. Individually these look like software faults; together they point underneath." -f $storageSignals) `
                    -Evidence @{
                        storageClassCrashes = $storageClass.Count
                        inPageErrorCrashes  = $inPageCrashes.Count
                        stopCodes           = $storageCodes
                    } `
                    -Remediation 'Read the drive health first - SMART attributes on SATA, or the NVMe health log for available spare, media errors and unsafe shutdowns. Update the drive firmware and the storage driver. On a machine that also crashes asleep, suspect the drive failing to resume from a low-power state rather than the drive being worn out.' `
                    -Tags @('stability', 'storage', 'pattern', 'urgent')
    }

    if ($hardwareClass.Count -gt 0) {
        $hardwareCodes = @($hardwareClass | Select-Object -ExpandProperty CodeHex | Sort-Object -Unique)
        Add-Finding -Id 'crash.pattern.hardware_reported' `
                    -Title 'The hardware itself reported a fault' -Severity 'critical' `
                    -Summary ("{0} crash(es) carry a stop code that only the hardware raises. This is not a software problem." -f $hardwareClass.Count) `
                    -Evidence @{ count = $hardwareClass.Count; stopCodes = $hardwareCodes } `
                    -Remediation 'Do not reinstall Windows or chase drivers for these. Update firmware, remove any overclock or undervolt including XMP or EXPO memory profiles, test memory, and check power delivery and cooling.' `
                    -Tags @('stability', 'hardware', 'urgent')
    }

    # Circumstantial only, and labelled as such. A driver written near the
    # crash is suggestive, never proof - Windows Update touches driver files
    # on machines that never crash.
    if ($crashes.Count -gt 0) {
        $driverDir     = Join-Path $env:SystemRoot 'System32\drivers'
        $crashWindow   = ($crashes | Select-Object -ExpandProperty When | Measure-Object -Minimum).Minimum
        $recentDrivers = @()
        if ($crashWindow) {
            $recentDrivers = @(Get-ChildItem -LiteralPath $driverDir -Filter '*.sys' -File -ErrorAction SilentlyContinue |
                               Where-Object { $_.LastWriteTime -ge $crashWindow.AddDays(-7) } |
                               Sort-Object LastWriteTime -Descending |
                               Select-Object -First 15)
        }
        if ($recentDrivers.Count -gt 0) {
            $driverList = @($recentDrivers | ForEach-Object { "{0} ({1:yyyy-MM-dd})" -f $_.Name, $_.LastWriteTime })
            Add-Finding -Id 'crash.context.recent_drivers' `
                        -Title 'Drivers changed shortly before the crashes' -Severity 'info' `
                        -Summary ("{0} driver file(s) were modified in the week before the earliest crash in this window." -f $recentDrivers.Count) `
                        -Evidence @{ drivers = $driverList; searchedFrom = $crashWindow.AddDays(-7) } `
                        -Remediation 'CIRCUMSTANTIAL EVIDENCE ONLY. Windows Update rewrites driver files on healthy machines too, so a name here is not an accusation. Use it to narrow which driver to roll back first if the dump analysis points to the same area.' `
                        -Tags @('crash', 'context')
        }
    }

    Set-Inventory -Key 'crashSummary' -Value ([ordered]@{
        windowDays          = $Days
        crashesTotal        = $crashes.Count
        crashesWithDump     = @($crashes | Where-Object { $_.HasDump }).Count
        crashesInStandby    = $standbyCount
        dumpsOnDisk         = $recentDumps.Count
        werDumpEvents       = $bugcheckEvents.Count
        unexpectedShutdowns = $powerEvents.Count
        unexplainedStops    = [math]::Max(0, $unexplained)
        powerButtonHolds    = $withButton
        displayResets       = $tdrEvents.Count
        distinctStopCodes   = $distinctCodes.Count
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
