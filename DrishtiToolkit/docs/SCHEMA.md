# Drishti Toolkit — engine contract (schema v1)

Every diagnostic or repair capability is a **module**. A module is a PowerShell script in
`engines/` that the Go core invokes. The contract below is the only coupling between Go and
PowerShell. Get it right and modules become independently testable, independently shippable,
and usable from the GUI, the CLI, and the WinPE console without modification.

## Invocation

The Go core calls:

```
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass \
  -File engines\<Module>.ps1 \
  -ResultPath <tempfile.json> \
  [-Days 14] [-Apply] [-ActionId <id>] [-ConfigPath <policy.json>]
```

| Parameter | Meaning |
|---|---|
| `-ResultPath` | **Required.** Absolute path the module must write its JSON result to. |
| `-Apply` | Absent = read-only. Present = the module may perform its mutating action. |
| `-ActionId` | Which remediation to apply. Only meaningful with `-Apply`. |
| `-ConfigPath` | Org policy file. Modules must honour `deniedActions` in it. |
| `-Days` | Lookback window for event-log-backed modules. |

**Read-only is the default and must stay the default.** A module invoked without `-Apply`
that changes system state is a bug, not a feature.

## The three channels

A module communicates on three separate channels. Keeping them separate is what makes live
progress in the GUI possible without fragile stdout parsing.

### 1. stdout — human-readable progress

Free-form text, streamed line by line to the GUI log pane and the CLI console. Two optional
structured prefixes:

```
@PROGRESS <0-100> <message>      advances the progress bar
@STATUS <message>                 sets the current-step label
```

Anything else is echoed verbatim. Never write JSON here.

### 2. `-ResultPath` — the machine-readable result

A single UTF-8 JSON object, written once, at the end. This is the authoritative output.

### 3. Exit code

`0` = module ran to completion (findings may still be critical).
Non-zero = the module itself failed to run. The Go core records this as a `failed` module
rather than trusting a partial result file.

## Result object

```jsonc
{
  "schema": 1,
  "module": "hardware",
  "moduleVersion": "1.0.0",
  "status": "completed",          // completed | partial | failed
  "error": "",                    // populated when status != completed
  "startedAt": "2026-07-25T09:14:02Z",
  "completedAt": "2026-07-25T09:14:19Z",
  "findings": [ /* Finding objects, see below */ ],
  "inventory": { /* free-form structured facts, no severity attached */ }
}
```

`findings` are things a technician should **act on or be told about**.
`inventory` is raw structured fact collection — CPU list, disk list, BIOS version. It feeds
the report and the UI's detail panes but carries no judgement. Keep the two separate; mixing
them is how diagnostic tools end up with 400-row "findings" lists nobody reads.

## Finding object

```jsonc
{
  "id": "hardware.disk.smart_wear",     // stable, dotted, never renamed
  "title": "SSD wear level above threshold",
  "severity": "warning",                 // ok | info | warning | critical
  "summary": "Samsung SSD 980 1TB reports 87% wear.",
  "evidence": {                          // flat-ish map, rendered as a table
    "model": "Samsung SSD 980 1TB",
    "wearPercent": 87,
    "powerOnHours": 21044
  },
  "remediation": "Plan replacement. Back up before the drive enters read-only mode.",
  "docUrl": "https://learn.microsoft.com/...",
  "actionId": "",                        // set if the core can fix this; "" = manual only
  "mutating": false,                     // true if applying actionId changes system state
  "requiresRestart": false,
  "tags": ["storage", "lifecycle"]
}
```

### Rules for finding IDs

- Format: `<module>.<subsystem>.<check>`, lowercase, underscores within a segment.
- **Stable forever.** Reports get archived into tickets; a renamed ID breaks history and
  breaks any RMM alerting keyed on it. Deprecate, never rename.
- One ID per distinct condition, not per affected object. Three failing disks produce three
  findings sharing `hardware.disk.smart_wear`, distinguished by their `evidence`.

### Severity meanings

| Severity | Use when |
|---|---|
| `ok` | Check ran, condition is healthy. Emit these — "we verified X and it's fine" is real information, and their absence is how you spot a module that silently skipped. |
| `info` | Notable context, no action implied. |
| `warning` | Degraded, at risk, or misconfigured. Should be reviewed this visit. |
| `critical` | Failing, unsafe, or actively exploited. Should be acted on now. |

## Remediation and the rollback ledger

A module that exposes an `actionId` must, when run with `-Apply -ActionId <id>`:

1. Check `-ConfigPath` policy and refuse if the action is in `deniedActions`.
2. Write a rollback record to the ledger **before** making the change, describing how to undo it.
3. Make the change.
4. Re-run its own detection and emit the post-change finding.

If a change cannot be described as an undo step, it does not get an `actionId` — it stays a
manual `remediation` string. This is the line that keeps the toolkit safe to hand to a
junior tech.

## Exit codes from the CLI

The `scan` subcommand aggregates across modules, for RMM and Intune consumption:

| Code | Meaning |
|---|---|
| 0 | No findings above `info`. |
| 1 | One or more `warning` findings. |
| 2 | One or more `critical` findings. |
| 3 | One or more modules failed to run. |
| 4 | Usage error, missing engine, or not elevated when elevation was required. |

Codes are checked worst-first: a run with both a critical finding and a failed module
returns 3, because an incomplete picture is more actionable than a known bad one.
