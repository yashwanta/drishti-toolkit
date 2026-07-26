# Running it portable

The shipped artifact is a folder. No installer, no registry keys, no dependencies
to stage on the machine you're repairing.

```
E:\DrishtiToolkit\
  DrishtiToolkit.exe      the app — GUI and CLI in one binary
  engines\                the PowerShell modules
  Data\                   reports, audit log, rollback ledger  (created on first run)
  docs\
  README.txt
```

## Build it once

On your own machine, not the customer's:

```powershell
cd "C:\DRISHTI\Drishti- Windows-repairtool-kit\DrishtiToolkit"
.\build\build.ps1 -Version 3.0.0 -Zip
```

That produces `dist\DrishtiToolkit\`. Copy that folder to the USB stick, or use
the staging script:

```powershell
.\build\New-PortableDrive.ps1 -Drive E:
```

Rebuild and re-copy whenever you change an engine. The `.ps1` files are read from
disk at runtime, so you *can* hand-edit an engine on the stick and it takes effect
immediately — useful for a one-off, but the checksums stop matching, so put real
changes through a rebuild.

## Using it on a customer machine

Double-click `DrishtiToolkit.exe`, accept the UAC prompt. That's the whole
procedure.

Headless, for a machine you're driving through an RMM or a scripted sweep:

```powershell
E:\DrishtiToolkit\DrishtiToolkit.exe scan -format html -out E:\DrishtiToolkit\Data\reports\
E:\DrishtiToolkit\DrishtiToolkit.exe fix -module WmiRepair -action wmi.salvage_repository
E:\DrishtiToolkit\DrishtiToolkit.exe ledger -pending
```

## What the target machine needs

| | |
|---|---|
| **Windows 10 1809+ or Windows 11** | Yes |
| **PowerShell** | 5.1, built into every supported Windows. Nothing to install. |
| **.NET** | Not needed. The Go binary is self-contained. |
| **WebView2 runtime** | Needed for the **GUI only**. Preinstalled on Windows 11 and nearly all Windows 10. Absent in WinPE. |
| **Administrator rights** | For most modules. The app requests elevation on launch. |
| **Network** | No. Everything works offline. |

If WebView2 is missing, the app tells you and points at the CLI rather than
opening a blank window. The CLI needs nothing beyond PowerShell.

## Where data goes

The toolkit writes to `Data\` **beside the executable** — on the stick, not on the
customer's disk. A repair session leaves the machine with nothing added except
the changes you deliberately applied.

Two exceptions worth knowing:

- **The stick must be writable.** On read-only or write-protected media the
  toolkit falls back to `C:\ProgramData\DrishtiToolkit`, which does leave files
  behind. Check `Data\` exists and is writable before you rely on this.
- **Backups stay local by design.** WMI repository backups go to
  `%SystemRoot%\System32\wbem\`, BCD exports to `C:\ProgramData\DrishtiToolkit\
  BcdBackups`. They have to — an undo that depends on the technician still having
  the USB stick plugged in is not an undo.

### This means your stick accumulates customer data

Reports carry hostnames, serial numbers, usernames, domain names, installed
hardware and BitLocker protector types. After a week of desk visits the stick is
a small inventory of your estate. Given your remit, treat it accordingly:
BitLocker the stick, or clear `Data\reports\` into the ticket system at the end
of each day. `Data\audit\` is worth keeping longer — it is the record of what you
changed on whose machine.

## The three things that will actually trip you up

**1. SmartScreen blocks the unsigned binary.** First run on a new machine shows
"Windows protected your PC". A technician can click *More info → Run anyway*, but
doing that on a customer's machine in front of them is a bad look, and it trains
people to dismiss the warning.

Fix it properly — sign the binary:

```powershell
.\build\build.ps1 -Version 3.0.0 -Sign -CertSubject "Your Org" -Zip
```

A standard code-signing certificate stops the prompt after reputation builds; an
EV certificate stops it immediately. If you have an internal CA, sign with that
and push the root to your fleet — it covers the machines you own, which is most
of the problem.

**2. Your EDR will flag it, and it is right to.** The toolkit restarts WMI, runs
`bcdedit`, reads BitLocker state and rebuilds the WMI repository. That is a
close match for the behavioural profile of an attacker doing pre-ransomware prep.
Expect detections on `winmgmt /resetrepository` especially.

Do this before deployment, not after the first alert: sign the binary, then
allowlist it by certificate rather than by hash — hash-based rules break on every
rebuild. Tell your SOC the tool exists and what it does. A signed, known,
allowlisted tool is fine; the same tool appearing unannounced on a domain
controller at 2am is an incident.

**3. Mark of the Web on files from a downloaded ZIP.** Windows tags files
extracted from a ZIP that came off the internet. The Go runner invokes PowerShell
with `-ExecutionPolicy Bypass`, so the engines still run — but if you ever call an
engine directly, unblock first:

```powershell
Get-ChildItem E:\DrishtiToolkit -Recurse | Unblock-File
```

Copying files directly to the stick rather than extracting a downloaded ZIP
avoids this entirely.

## WinPE and recovery media — read this before you plan on it

The GUI cannot run in WinPE. WebView2 is not there and cannot be added.

The CLI is the intended path, **but stock WinPE has no PowerShell.** You must
build a boot image with the optional components added, in this order:

```
WinPE-WMI  →  WinPE-NetFX  →  WinPE-Scripting  →  WinPE-PowerShell
```

Each depends on the ones before it. Without them, every engine fails immediately
because there is no interpreter to run it.

Even with PowerShell present, only modules marked `WinPESafe` are meaningful —
currently `Hardware` and `BootRepair`. Anything reading a live service, the
running Defender instance or event logs from the installed OS has nothing to read
in a WinPE session.

If you don't want to rebuild your boot image, keep the v2.1 BAT toolkit on the
recovery media. That was the point of retaining it: `cmd.exe` is always present,
so the console toolkit works on unmodified WinPE where this one cannot.

## Sanity check before you trust it in the field

Run this on a spare machine, not a customer's:

```powershell
E:\DrishtiToolkit\DrishtiToolkit.exe version
E:\DrishtiToolkit\DrishtiToolkit.exe list
E:\DrishtiToolkit\DrishtiToolkit.exe scan -modules Hardware -format text
```

Then confirm `E:\DrishtiToolkit\Data\` has been created and contains a report and
an audit log. If `Data\` is empty or missing, the stick is not writable and every
session will silently write to the customer's `C:\ProgramData` instead.
