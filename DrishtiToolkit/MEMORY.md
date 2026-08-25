# Drishti Toolkit — Project Memory

> Working notes: what this project is, how it's built, and everything we've
> changed, so any session (human or AI) can pick up without re-discovering it.
> Owner: **Lexington PC Clinic** — https://www.drishtinoc.com · Maintainer: Yash (IT Manager).

---

## 1. What it is

**DRISHTI Windows Repair Toolkit** — a Wails v2 desktop app (Go backend +
React/TS frontend + PowerShell engines) for Windows diagnostics, repair, and
security posture. Tagline: *"See what's wrong. Fix what matters."*

- **Location:** `C:\DRISHTI\Drishti- Windows-repairtool-kit\DrishtiToolkit\`
- **One exe, two faces:** double-click = GUI; `DrishtiToolkit.exe scan -format json` = headless for RMM.
- Every change is written to a rollback **ledger**; reversible actions take a restore point first.

---

## 2. How to build (THE command)

```powershell
cd "C:\DRISHTI\Drishti- Windows-repairtool-kit\DrishtiToolkit"
.\build\Build-All.ps1
```

`Build-All.ps1` is the single build command — it builds the **dev copy**
(`build\bin\`, runnable in place with `engines\` + `tools\` beside it) AND the
**Distribute** folders (`build\Distribute\DrishtiToolkit-<ver>\` and
`-protected\` if `garble` is installed) from the *same* compile, so dev == ship.
Flags: `-Zip`, `-SkipProtected`, `-Version 3.0.1`. It refuses to run if the app
is open (a running instance locks the exe).

- Plain `wails build` also works but only produces `build\bin` (dev only).
- **Engine (.ps1) changes are rebuild-free:** copy the edited engine into
  `build\bin\engines\` and just re-run the scan — engines are interpreted fresh
  each scan. Go/frontend changes DO need a rebuild.

---

## 3. How it works (architecture)

- **Wails v2**: Go structs in `*.go` (package `main`, receiver `(a *App)`) are
  auto-bound to JS as `window.go.main.App.*`. `bridge.ts` wraps them; there is a
  **hand-written `WailsGo` interface in bridge.ts** that must ALSO list any new
  method or `tsc` fails ("Property X does not exist"). The generated
  `frontend/wailsjs/go/main/App.d.ts` updates on build, but bridge.ts's own
  interface is manual.
- **PowerShell engines** (`engines/*.ps1`): each dot-sources `_Common.ps1`
  (Complete-Module, Add-Finding, Set-Inventory, Add-LedgerEntry, Get-Prop,
  Get-CimSafe, Invoke-Native). Contract: emit `@PROGRESS`/`@STATUS` to stdout,
  write a result JSON, exit code by worst severity. `Set-StrictMode -Version 2.0`
  everywhere — strict null/property rules bite often.
- **Registry** (`internal/engine/registry.go`): every module + action registered
  with Implemented/Mutating/RequiresRestart/Risk/Confirm/ActionId.
- **Console launcher** (`repair_chain.go` → `launchConsoleBatch`): opens a
  VISIBLE elevated cmd window via `Start-Process -Verb RunAs` (launcher PS hidden
  with procattr.Hide). Shared by Repair Chain and Disk Repair.
- **Device bridge dev flow (this environment):** engines/tools/frontend edited
  live at `$HOME/mnt/Drishti- Windows-repairtool-kit/DrishtiToolkit/` via
  `device_bash`. AI can NOT run Windows `wails build` — the user runs it. App run
  output lands in `build\bin\Data\` (work logs, `audit\session-*.jsonl`).

### Known gotchas (learned the hard way)
- **PowerShell 5.1**: `@($genericList)` throws → use `.ToArray()`. `[ordered]@{}`
  with a null value throws → precompute. Case-insensitive var names collide
  (`$inventory` vs `$script:Inventory`). Hex >0x7FFFFFFF parses negative → use L
  suffix or BitConverter. SFC output is UTF-16 (read with `[Text.Encoding]::Unicode`).
- **Go raw strings use backticks** — a PowerShell script embedded in a Go raw
  string must contain **NO backticks** (use `$($x)` not `` `x ``); a stray one
  ends the Go string. `.ps1` files themselves allow backticks freely.
- **Editing via perl with `\x{...}` wide chars re-encodes the whole file** to
  mojibake (double UTF-8). Prefer Python (`open(...,encoding='utf-8')`) for edits
  to files with non-ASCII (©, —, ⟳, emoji). Verify with `grep -nP '[^\x00-\x7F]'`.

---

## 4. Modules (15) — `internal/engine/registry.go`

Hardware, WMI repository, Boot config, Storage reliability, Crash/stability,
System file & component store, Persistence audit, Defender posture, Credential
hygiene, Account & BitLocker recovery, Domain & Entra health, **Security products
(AV/EDR)**, **Adware/PUA**, **Driver health**, **Network integrity**.

---

## 5. What we built / changed (this work stream)

- **Fixed "engine wrote no result file"** — root cause `@($script:Findings)` on a
  generic List in `_Common.ps1 Complete-Module`; use `.ToArray()`.
- **New modules**: Crash/BSoD, Storage, SecurityProduct, AdwareCleanup,
  DriverHealth, NetworkIntegrity (proxy/hosts/DNS hijack — built after a real
  scammer manual-proxy case), plus Recovery, DomainHealth, Persistence,
  DefenderPosture, CredentialHygiene.
- **Branding/ownership** (`branding.go`): OwnerName/Site/Copyright/Tagline
  constants; About(); embedded in EXE metadata, footer, LICENSE, per-file headers.
  Dark theme (#111214, gold `--gold:#c8ab77`).
- **Deep uninstaller** (`uninstall_app.go` + `UninstallTab.tsx`): checkbox list +
  bottom action bar; quarantines leftovers (reversible), restore point first.
- **BitLocker recovery tools** (`tools\`): KeyHunt, Unlock, Find-BitLockerInAD,
  Export-AllBitLockerKeys — recovery only, NEVER bypass. RODC does NOT hold
  recovery passwords (filtered attribute set) → query a WRITABLE DC.
- **Repair Chain** (`repair_chain.go` + header button): visible elevated console
  running SFC → DISM CheckHealth/ScanHealth/RestoreHealth → optional CHKDSK
  (`+CHKDSK` checkbox). Native live progress.
- **Restart button**: header button lights gold + pulses when a fix returns
  RequiresRestart or a reboot is pending (`restart_app.go`).
- **ConfirmFix elapsed-timer spinner** for long in-app fixes (DISM can't stream %).
- **Smart Repair (renamed from "System Corruption Scan")** in Tweaks→Fixes: added
  `Invoke-WatchedNative` heartbeat (Start-Process + poll, prints "still
  working mm:ss" every 10s) so the in-app log doesn't look frozen. This and Repair
  Chain are the two SFC/DISM paths (quiet-in-app vs live-console) — kept both,
  relabeled. Removed **Revo Uninstaller** from the app catalog (we have our own).
- **Targeted Disk Repair** (`disk_repair.go` + `DiskRepairTab.tsx`): pick ANY
  volume (external/secondary/system), run chkdsk `/f /x`, `/r /x`, or
  `Repair-Volume`, in a live console. Non-system drive repairs now; system drive
  schedules at reboot. BitLocker-aware.
- **SecurityProduct hardening** (the big AV work):
  - Vendor-neutral via Windows Security Center (`root\SecurityCenter2`) — catches
    ANY registered AV by name — PLUS ~31 known agent services (added consumer
    **Bitdefender `VSSERV`**, Norton, Avast, AVG, Avira, F-Secure, etc.) PLUS a
    generic "process running from the product's install folder" check.
  - **Fixed false "Defender not running"**: a stopped WinDefend is EXPECTED when a
    3rd-party AV is active → excluded from the "agent stopped" critical.
  - **Rogue/fake AV detection**: name blocklist (`$RogueNamePatterns`) → critical
    `securityproduct.rogue_av`; unsigned binary OR odd location (Get-ProductTrust
    via Get-AuthenticodeSignature) → warning `fake_av_suspect`.
  - **Confident verdict** `securityproduct.protected_verified` (severity **info**
    so it's visible, not hidden in Passed): "PROTECTED — <AV> is active and
    verified legitimate" cross-checking registered+enabled+up-to-date+running+signed.
- **DefenderPosture passive-mode cleanup**: when a legit 3rd-party AV is active,
  collapse the 5 Defender info lines into ONE "Defender is correctly passive"
  summary (suppress realtime_passive/never_scanned/tamper/signatures passive
  variants). `$passive = ((-not $rtp) -and ($activeThird.Count -gt 0))`.
- **Layout**: module sidebar now shows on ALL tabs (user chose "keep visible
  everywhere") so the layout doesn't jump/look unbalanced.
- **Local password reset** (Hiren-style) — ONLINE `accounts.go` + `AccountsTab.tsx`
  ("Password Reset" tab): set/blank/unlock/enable/force-change a LOCAL account
  (Set-LocalUser/ADSI; name+pw passed via env vars, never logged). OFFLINE WinPE
  `tools\Reset-LocalPassword.ps1`: utilman.exe→cmd.exe swap (reversible, `-Revert`).
  Rules: local only, refuse BitLocker-locked (no bypass), warn EFS/DPAPI loss,
  authorization gate.
- **WinPE**: `winpe\Build-WinPE.ps1` (assemble), NEW `winpe\Make-Drishti-WinPE.ps1`
  (all-in-one: check ADK → build payload → assemble → write USB `-Usb E:` / `-Iso`),
  rewritten `winpe\README.md` (full walkthrough + boot-menu keys), and
  `winpe\QUICK-REFERENCE.html` (printable one-page bench card). WinPE is built
  ONCE on the bench (needs Windows ADK + WinPE add-on), written to a bootable USB.
- **Docs kept current**: `HOW-TO-USE.md` updated each feature (modules table,
  Repair Chain, Disk Repair, Password Reset, etc.).

---

## 6. Diagnosed hardware issues (for reference)
- Yash's crashes: NVMe (TEAM TM8FPK001T) failing to resume from PCIe ASPM
  "Max power savings" during modern standby → ASPM=Off (applied manually).
- Orphaned 10TB BitLocker drive from a departed admin; old local domain migrated
  to RODC → must query a writable DC / restore a writable DC to VM for the key.

---

## 7. Standing constraints
- Work from `C:\MesLineSideBoard` (global) / project at `C:\DRISHTI\...`.
- IT Manager / Cyber Security context.
- BitLocker & password tools: **recovery, NEVER bypass.** Ownership = Lexington
  PC Clinic / drishtinoc.com.
