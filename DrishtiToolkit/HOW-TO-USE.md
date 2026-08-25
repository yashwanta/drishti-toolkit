# Drishti NOC — How to Use

**Drishti Windows Repair Toolkit**
By **Lexington PC Clinic** — <https://www.lexingtonpcclinic.com>
Product home — <https://www.drishtinoc.com>

© Lexington PC Clinic. All rights reserved. This is proprietary software; see `LICENSE`.

---

## 1. What it is

Drishti is a portable Windows diagnostics, repair and security-posture toolkit.
One `DrishtiToolkit.exe` has two faces:

- **Double-click it** → a graphical app for a technician at the machine.
- **Run it with a subcommand** → headless output for RMM, Intune and scripts.

It runs sixteen diagnostic/repair and security **modules** plus one-click
**fixes**, **tweaks**, **driver updates**, **app installs**, a **deep uninstaller**,
**targeted disk repair** and **local password reset**. It can also run the classic Windows repair chain
(SFC + DISM + optional CHKDSK) in a live console you can watch. Every change it
makes is written to a rollback **ledger** so it can be undone.

---

## 2. Before you start

- **Run as administrator.** Most modules read protected data and are hidden or
  fail without elevation. The app asks for elevation automatically; if you
  launched it without, close it and choose **Run as administrator**.
- **Keep `engines\` next to the exe.** The app reads its PowerShell engines
  from an `engines` folder beside `DrishtiToolkit.exe` at runtime. If you copy
  the exe somewhere, copy that folder too. The same goes for `tools\`.

Folder layout of a shipped build:

```
DrishtiToolkit.exe      <- the application
engines\                <- the .ps1 diagnostic/repair engines (required)
tools\                  <- standalone helper scripts (BitLocker recovery, etc.)
```

---

## 3. The graphical app, tab by tab

### Findings / Modules — run a scan

1. Open the **Modules** list on the left and tick what you want (a sensible
   default set is pre-selected).
2. Set the **Lookback** window in days (how far back event-log checks look).
3. Click **Run scan**.
4. Results appear as **findings**, graded **critical / warning / info / ok**.
   A finding with a **Fix** button can be actioned right there.

Save the result with **Save HTML** (a readable report) or **Save JSON** (for
records or an RMM).

The **header** also carries three always-available buttons: **Repair Chain**
(section 3a), **Restart** (lights up gold when a fix needs a reboot — section
3b), and the two Save buttons.

### Apps — install or update software

Tick apps, choose **WinGet** or **Chocolatey**, and use:

- **Install / Upgrade** — installs what's missing, upgrades what's present.
- **Upgrade Selected** — upgrades only what's already installed.
- **Uninstall** / **Upgrade all Applications**.

### Tweaks — settings, one-shot fixes, and repairs

Grouped into sections. Two kinds:

- **Toggles** show an on/off state you can flip and undo.
- **One-shot fixes** run once (Disk Cleanup, Restore Point, and the repair
  **Fixes** described below). One-shots have no undo — running again is the
  only "redo".

Select tweaks and **Run Tweaks**, or **Undo Selected Tweaks** for the
reversible ones.

### 3a. Repair Chain — SFC + DISM + CHKDSK, in a live console

Click **Repair Chain** in the header to run the standard Windows integrity
repair sequence, in order, in a **visible console window** so you can watch each
step's real progress (unlike in-app fixes, nothing is hidden):

1. `sfc /scannow` — scan and repair protected system files.
2. `dism /online /cleanup-image /checkhealth` — quick corruption flag check.
3. `DISM /Online /Cleanup-Image /ScanHealth` — deeper component-store scan.
4. `DISM /Online /Cleanup-Image /RestoreHealth` — repair from Windows Update.

Tick **+CHKDSK** first to add a fifth step: the console offers to schedule
`chkdsk /r` on the system drive at the next restart (Windows can't lock the
live system drive, so a full surface scan always runs at boot). The whole chain
often takes **10–20 minutes** — that is normal; leave the window open. It runs
elevated and refuses to start if it isn't Administrator.

### 3b. Restart — when a repair needs a reboot

Some repairs only finish after a restart. When one does, the **Restart** button
in the header **lights up gold and pulses**. Click it to reboot (it counts down
a few seconds so you can cancel), or press it any time a pending reboot is
detected on launch. Save your work first.

### 3c. Uninstall — remove software and its leftovers

The **Uninstall** tab is a deep uninstaller (like Revo/IObit):

1. It lists installed programs — search to narrow the list.
2. **Tick** everything you want gone (or **Select all shown**).
3. Use the bar at the bottom: **Preview leftovers** (runs each uninstaller, then
   shows what residue *would* be cleaned — removes nothing), or **Uninstall +
   Clean** (uninstalls, then clears leftover files and registry keys).

Cleanup is **reversible**: leftovers are **quarantined** (moved aside and
exported), not deleted, and a restore point is taken first. Undo from
`ProgramData\DrishtiToolkit\Quarantine`.

### 3d. Long repairs — how to tell it's working

When a fix that runs for minutes (DISM, SFC) is applying, the confirmation
window shows a **spinner and a live elapsed timer** instead of looking frozen.
For the biggest jobs, prefer **Repair Chain** (3a) — its console shows the real
native progress bars.

### 3e. Disk Repair — repair a specific drive (incl. external)

The **Disk Repair** tab runs a targeted repair on **any lettered volume** — an
external/USB drive, a secondary internal drive, or the system drive:

1. Pick the volume (each shows label, filesystem, free/total, and a **dirty**
   flag when Windows already wants a chkdsk).
2. Choose a depth: **Fix errors** (`chkdsk /f /x`), **Full + bad sectors**
   (`chkdsk /r /x`, slow), or **Repair-Volume** (the PowerShell cmdlet).
3. Click **Repair drive in live console** — a visible elevated console opens so
   you watch the repair run.

A **non-system** drive is dismounted and repaired **immediately**; the **system
drive** can't be locked while Windows runs, so the check is **scheduled at the
next restart**. Repairs can discard data they can't reconcile — **back up
anything irreplaceable first**.

### Notable Fixes

- **System Corruption Scan** — checks the component store, repairs it only if
  actually damaged, then runs SFC. Reports what each step found. 5–30 min.
- **Disk Cleanup** — clears Recycle Bin and temp folders and reports how much
  each freed.
- **Network Reset**, **Windows Update Reset**, **WinGet Reinstall**.
- **BitLocker – Recovery Assistant** — see section 5.

---

## 4. The modules

| Module | What it answers |
|---|---|
| **Hardware and firmware** | Inventory and health of CPU, GPU, memory, disks, TPM, Secure Boot. |
| **WMI repository** | Whether a corrupt WMI repository is silently breaking other checks. |
| **Boot configuration** | BCD, EFI System Partition, WinRE — with BitLocker-safe repair. |
| **Storage reliability** | Drive wear, temperature, errors, SMART, filesystem, and power settings that drop drives. |
| **Crash and stability** | Bugchecks (from dumps and the event log), unexpected shutdowns, TDRs. |
| **System file and component store** | DISM state, WinSxS size, and CBS.log analysis naming unrepairable files. |
| **Persistence audit** | The autostart surface, flagging only what doesn't look vendor-shipped. |
| **Defender posture** | Whether Defender is engaged, current, and what's excluded from it. |
| **Credential hygiene** | What an attacker could harvest — in memory, on disk, on the wire. |
| **Account and BitLocker recovery** | Whether the machine can be recovered: key escrow, TPM, admin access, restore points. |
| **Domain and Entra health** | Secure channel, clock skew, hybrid-join completeness, Group Policy, MDM. |
| **Security products (AV/EDR)** | Which antivirus/EDR is present and *actually running* — vendor-neutral: any AV that registers with Windows Security Center, plus ~30 known agent services, plus a generic "is its process running" check for anything else. Flags "installed but not running," multiple AVs fighting, out-of-date defs, and **rogue/fake antivirus** (malware posing as AV — matched by name and by unsigned / odd-location binaries). Server-aware. |
| **Adware and PUA** | Potentially-unwanted programs, bundleware and browser hijacks — changed search/homepage, rogue extensions, and Defender's own PUA verdicts. |
| **Driver health** | Outdated or problem drivers, with update links and any OEM updater (e.g. Dell Command Update) launched from here to apply them. |
| **Network integrity** | Proxy, hosts-file and DNS tampering — the manual proxies, hosts entries and "your internet is blocked" pages scammers leave behind. |
| **Orphaned software entries** | Ghost entries in Add/Remove Programs where the install directory is gone — left behind by broken or incomplete uninstalls. Flags them and can remove each registry key (backed up and undoable) so the program list stays accurate. |

Each finding explains **what it means, what it's likely to break if you act on
it, and what to do** — hardening always has a cost, and the toolkit says so.

---

## 5. BitLocker recovery workflow

Used to recover data from an encrypted drive **when you are authorised to** and
have — or can find — the recovery material. It does not, and cannot, break
BitLocker: without a valid key nothing here can unlock a volume.

**Step 1 — get the drive's recovery key ID.**
On the machine with the drive attached, run the app as administrator →
**Tweaks → Fixes → "BitLocker – Recovery Assistant" → Run**. It lists each
volume, its protectors, and the **recovery key ID**, and tells you what to do
next for each protector type. (Or run `tools\BitLocker-KeyHunt.ps1 -Drive D:`.)

**Step 2 — find the escrowed password.**
On a **writable** domain controller or an admin workstation with RSAT:

```powershell
tools\Find-BitLockerInAD.ps1 -KeyId <the-GUID-from-step-1>
# or dump every escrowed key and match:
tools\Export-AllBitLockerKeys.ps1 -MatchKeyId <the-GUID> -CsvPath C:\keys.csv
```

> A **read-only** domain controller (RODC) does **not** store BitLocker
> recovery passwords — they show blank there. Always query a writable DC, or
> restore a writable DC's system-state backup into an isolated VM.

**Step 3 — unlock in place.**
Back on the machine with the drive:

```powershell
tools\Unlock-BitLocker.ps1 -Drive D: -RecoveryPassword <48-digit-password>
```

The volume mounts and decrypts on the fly, so a large drive is readable
immediately with nothing copied. The unlock lasts until reboot and removes no
protection.

**If no key exists anywhere** — not in any surviving domain, backup, original
host, or record — the data is not recoverable. BitLocker is AES; there is no
tool, service, or "recovery" product that gets around that, and any that claims
to is either exploiting a narrow, situation-specific weakness or is fraudulent.

---

## 5b. Local account password reset

For a forgotten **local** Windows account password (domain accounts are reset on
the domain controller, never here). Two paths:

**Online — you can still log in as an admin.** Open the **Password Reset** tab:

1. Pick the local account (badges show admin / disabled / locked / no-password).
2. Choose an action: **Set a new password**, **Set + force change at next logon**,
   **Blank the password**, **Unlock account**, or **Enable account**.
3. Tick **"I am authorized"** and click **Apply**.

**Offline — locked out of the machine entirely.** Boot the Drishti **WinPE**
media and run the tool:

```powershell
tools\Reset-LocalPassword.ps1 -List                       # show installs + accounts
tools\Reset-LocalPassword.ps1 -Target D: -Enable -IAmAuthorized
# reboot, click Ease of Access at the login screen for a SYSTEM prompt:
#   net user "Name" NewPass123!     (or "" to blank, /active:yes to enable)
tools\Reset-LocalPassword.ps1 -Target D: -Revert          # ALWAYS revert after
```

> **Limits (same as the BitLocker tools — recover, never bypass):**
> - **Local accounts only.**
> - **No encryption bypass.** If the drive is **BitLocker-locked**, the offline
>   tool refuses — unlock it with the recovery key first.
> - **Data cost:** *blanking* a password permanently loses that account's
>   EFS-encrypted files, saved credentials and DPAPI secrets. Setting a *known*
>   password avoids this.
> - **Authorized machines only** — you must confirm authorization before it runs.

---

## 6. WinPE rescue media

For a machine that won't boot, or to work on a secondary drive offline, build a
bootable WinPE stick that carries the toolkit and the BitLocker tools:

1. Install the **Windows ADK** and the **WinPE add-on** (both free from
   Microsoft).
2. From the ADK's **Deployment and Imaging Tools Environment** prompt:
   ```powershell
   winpe\Build-WinPE.ps1 -MakeIso
   ```
3. Write it to USB: `MakeWinPEMedia /UFD C:\WinPE_Drishti E:`

Boot the target from it and you land in `X:\Drishti`. See `winpe\README.md`.

---

## 7. Command line (headless)

```powershell
DrishtiToolkit.exe scan -format text      # run the default modules, text out
DrishtiToolkit.exe scan -format json       # JSON for an RMM / Intune
```

Exit codes follow the contract in `docs\SCHEMA.md` (0 clean, non-zero by worst
severity), so an RMM can act on the result.

---

## 8. Support

Lexington PC Clinic — <https://www.lexingtonpcclinic.com>
Drishti NOC — <https://www.drishtinoc.com>
