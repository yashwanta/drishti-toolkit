# Drishti Windows Repair Toolkit v3

A portable Windows diagnostics, repair and security-posture toolkit. One signed
executable, a folder of readable PowerShell engines, no installer.

Successor to the v2.1 BAT toolkit. The v2.1 package is retained as the
WinPE/WinRE fallback — see [Architecture](#architecture).

## What it is

```
DrishtiToolkit.exe          GUI and CLI in one binary
engines\*.ps1               diagnostic modules, plain text, auditable
Data\                       reports, audit transcript, rollback ledger
docs\SCHEMA.md              the engine contract
```

Double-click it and you get a desktop app. Give it a subcommand and it runs
headless for RMM, Intune, or a scheduled task:

```powershell
DrishtiToolkit.exe scan -format html -out C:\Reports\
DrishtiToolkit.exe scan -modules security -format json -out \\server\health\
DrishtiToolkit.exe list
```

Exit codes: `0` clean, `1` warning, `2` critical, `3` a module failed, `4` usage
error. A failed module outranks a critical finding, because an incomplete scan
is more urgent than a known-bad one.

## Architecture

```
React + TypeScript UI          →  what the technician sees
        ↓
Go core (one .exe)             →  orchestration, concurrency, reports, CLI
        ↓                          also: BAT console for WinPE ─┐
Shared PowerShell engines      ←──────────────────────────────────┘
        ↓
Windows CIM/WMI, ETW, registry, PnP
```

The GUI renders through WebView2, which is present on Windows 11 and nearly all
Windows 10 machines but **not** in WinPE or Windows Recovery. That is why the
v2.1 console toolkit stays in the picture: same engines, different front door.

**Why the split.** PowerShell is the only thing on a stock Windows box that can
ask these questions, so the engines stay PowerShell. Go gives a single portable
binary, real concurrency, and a headless mode for free. React makes a UI worth
looking at. Each language does the one thing it is best at, and the only
coupling between them is a JSON contract.

## The engine contract

Everything hinges on `docs/SCHEMA.md`. A module is a `.ps1` that:

1. Writes progress to **stdout** (`@PROGRESS 40 Checking disks`)
2. Writes one JSON object to the path given in **`-ResultPath`**
3. **Exits 0** if it ran, non-zero if it could not

Read-only is the default. A module only changes system state when passed
`-Apply`, and any change it makes must first be written to the rollback ledger
with an undo command. An action that cannot describe its own undo does not get
to be an action — it stays as guidance text for the technician.

Adding a module means one `.ps1` file plus one entry in
`internal/engine/registry.go`. Nothing else changes.

## Status

| | |
|---|---|
| **Working** | Go core, engine runner, module registry, headless CLI (`scan` / `list` / `fix` / `ledger`), JSON/HTML/text/CSV reports, audit transcript, rollback ledger, React UI with confirmation gating, and three engines: `Hardware`, `WmiRepair`, `BootRepair`. Also an **Optimize** surface (`internal/optimize`): a curated WinGet/Chocolatey app installer, Essential/Advanced/Preference/Performance tweaks, Windows optional feature installs, one-shot fixes, and legacy Control Panel launchers — laptop/desktop aware, so battery-affecting tweaks (Ultimate Performance, hibernation, S0/S3 sleep) warn rather than silently apply on a machine `DetectDevice` identifies as a laptop. Also a **Browser Memory Diagnostic** (`internal/browsermem`): installed/used/available RAM plus per-process memory for Chrome, Edge, Firefox, Brave and Opera, with a Normal/Elevated/Critical verdict, quick links into each browser's own performance/extensions pages, and a copy/export report — read-only, no admin required, never terminates a process or touches browser policy. |
| **Registered, not yet written** | `Storage`, `Crash`, `SystemHealth`, `Persistence`, `DefenderPosture`, `CredentialHygiene`, `Recovery`, `DomainHealth` |

Planned modules appear greyed out in the UI rather than hidden, so the shape of
the finished toolkit is visible from the first run.

## Repair actions

`WmiRepair` and `BootRepair` are the first modules that can change a machine.
Seven actions, each declared in `internal/engine/registry.go` and implemented in
its engine:

| Action | Risk | Undo |
|---|---|---|
| `wmi.restart_service` | low | Restart the service again |
| `wmi.salvage_repository` | medium | Restore the backed-up repository folder |
| `wmi.reset_repository` | **high** | Restore the backed-up repository folder |
| `boot.clear_safeboot` | medium | `bcdedit /import` the exported store |
| `boot.disable_testsigning` | medium | `bcdedit /set {current} testsigning on` |
| `boot.enable_winre` | low | `reagentc /disable` |
| `boot.reset_timeout` | low | `bcdedit /timeout <previous>` |

Applying one, from the CLI:

```powershell
DrishtiToolkit.exe fix -module WmiRepair -action wmi.salvage_repository
DrishtiToolkit.exe ledger -pending     # what changed, and how to undo it
```

In the GUI, actionable findings grow a **Fix…** button that opens a
confirmation dialog carrying the risk level and the warning text from the
registry. High-risk actions require the technician to type the action id rather
than click — deliberate friction, because a stray click should not be able to
rebuild a WMI repository on a production server.

### What happens before anything changes

1. The action must be declared in the registry. An arbitrary string from the UI
   or command line never reaches the engine.
2. `-Apply` must be present, the process must be elevated, and org policy must
   permit the action. The engine re-checks all three itself.
3. Boot changes additionally check BitLocker and **refuse** while protection is
   active, because altering boot configuration triggers a recovery key prompt.
4. A system restore point is attempted, and the affected state is backed up —
   the repository folder for WMI, an exported BCD store for boot.
5. An undo entry is written to the rollback ledger **before** the change, so a
   crash mid-repair still leaves a recoverable trail.

Scans never apply anything. `RunAll` clears the apply flag unconditionally, so
no invocation of `scan` can modify a machine as a side effect of inspecting it.

### Why `wmi.reset_repository` has no Fix button

No finding offers it as a one-click action. It is reachable only by typing the
CLI command or selecting it deliberately, because a reset destroys WMI classes
registered by SCCM, antivirus and management agents, and those products need
repair or reinstall afterwards. Salvage is what the findings point at.

## Getting started

See [docs/SETUP.md](docs/SETUP.md) for the toolchain install. Short version:

```powershell
powershell -ExecutionPolicy Bypass -File .\build\setup-dev.ps1
# open a NEW terminal so PATH changes apply
.\build\build.ps1 -Version 3.0.0 -Zip
```

Output lands in `dist\DrishtiToolkit\`. Copy that folder to a USB stick.

Develop with `wails dev` from an **elevated** terminal.

## Writing a module

Copy `engines/Hardware.ps1` as a starting point. The skeleton:

```powershell
param([Parameter(Mandatory=$true)][string]$ResultPath, [int]$Days = 14, [string]$ConfigPath)
. (Join-Path $PSScriptRoot '_Common.ps1')

try {
    Initialize-Module -Name 'YourModule' -Version '1.0.0' -ConfigPath $ConfigPath

    Write-Progress-Line -Percent 20 -Message 'Checking something'

    Add-Finding -Id 'yourmodule.subsystem.check' `
                -Title 'Human-readable title' `
                -Severity 'warning' `
                -Summary 'One sentence a technician can act on.' `
                -Evidence @{ detail = 'value' } `
                -Remediation 'What to do about it.'

    Set-Inventory -Key 'facts' -Value @{ collected = 'data' }

    Complete-Module -ResultPath $ResultPath
    exit 0
} catch {
    Complete-Module -ResultPath $ResultPath -Failed -ErrorMessage $_.Exception.Message
    exit 1
}
```

Two rules worth internalising:

- **Finding IDs are permanent.** Reports get archived into tickets and RMM
  alerts key on them. Deprecate an ID, never rename one.
- **Emit `ok` findings.** "We checked X and it's fine" is real information, and
  their absence is how you notice a check silently stopped running.

## Safety posture

Carried forward from v2.1 and enforced structurally rather than by convention:

- No offline SAM edits, authentication bypasses, password cracking, or
  BitLocker bypasses. Recovery uses supported Microsoft paths only.
- No automatic BIOS flashing, no silent driver deletion, no auto-enabling
  Driver Verifier.
- Mutating actions require explicit `-Apply`, an org-policy check, and a
  rollback ledger entry written *before* the change.
- Engines ship as readable `.ps1`. In a regulated environment, a technician
  being able to read exactly what will run is a feature.

Findings are evidence for a technician, not a diagnosis. Event Viewer data and
WMI health flags are starting points; a definitive bugcheck finding still needs
a dump analysed in WinDbg, and hardware replacement still needs physical
substitution testing.
