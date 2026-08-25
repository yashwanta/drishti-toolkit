# Drishti Toolkit — Trial Edition Build Guide

**Internal document — Lexington PC Clinic / Drishti NOC**

This document explains how to build the trial binary, generate license keys for
paying customers, and what the React frontend needs to implement to show the
disclaimer and trial screens.

---

## 1. What the trial edition is

The trial edition is the **same binary** as the full product, compiled with one
extra link-time flag. No separate codebase, no forked branch. The flag is:

```
-ldflags "-X main.buildEdition=trial"
```

When that variable is `"full"` (the default), the trial logic in `trial.go` is
entirely inert — it compiles in but never runs. When it is `"trial"`, the
14-day clock starts on first launch and the frontend shows the disclaimer,
banner, and expiry screens described below.

---

## 2. Building the trial binary

### With the existing build script (recommended)

The `-Trial` switch was added to `build/Build-All.ps1`. Run this from the repo root:

```powershell
.\build\Build-All.ps1 -Trial -LicenseSecret "DrishtiNOC-LexPC-2026-K9mXvQ7rZ"
```

Output: `build\bin\DrishtiToolkit-Trial.exe`  
(The script adds `-Trial` to the output filename automatically.)

### Manual (if you need to build by hand)

```powershell
wails build -clean -platform windows/amd64 `
    -ldflags "-X main.buildEdition=trial -X main.appVersion=3.0.0-Trial -X 'main.licenseSecret=DrishtiNOC-LexPC-2026-K9mXvQ7rZ'"
```

> **Security note:** `licenseSecret` is never stored in the source code or the
> public repository. It lives only in this document (keep it private), in
> `tools/New-DrishtiLicense.ps1` (never committed to git), and in the compiled
> binary. If it ever leaks, change it here and in `New-DrishtiLicense.ps1`,
> rebuild the trial binary, and re-issue keys to existing customers.

Rename the output exe to `DrishtiToolkit-Trial.exe` before distributing.

### What to ship

The trial ZIP for your website should contain:

```
DrishtiToolkit-Trial.exe    ← the trial binary
engines\                    ← all .ps1 engines (identical to full version)
tools\                      ← helper scripts (BitLocker, password reset, etc.)
HOW-TO-USE.md               ← instructions the disclaimer points to
LICENSE                     ← required for distribution
```

**Do NOT include** `New-DrishtiLicense.ps1` or any internal files.

---

## 3. How the 14-day trial works

- On first launch the app writes `%ProgramData%\DrishtiToolkit\trial.json` with
  the current UTC timestamp as `firstRun`.
- On every subsequent launch it reads that file and computes days elapsed.
- After 14 days the frontend receives `IsExpired: true` and should block scans
  and show the license entry screen.
- A valid license key sets `IsLicensed: true` permanently (persisted in the same
  file) and removes all trial restrictions.

---

## 4. Generating license keys for paying customers

**Keep `tools/New-DrishtiLicense.ps1` private. Do NOT distribute it.**

Run it on your own machine whenever a customer pays:

```powershell
# Run from the DrishtiToolkit source root (or anywhere you keep the script)
.\tools\New-DrishtiLicense.ps1 -CustomerID LPC001 -Note "ABC Accounting, Tokyo"
```

Output:
```
  Customer ID : LPC001
  Note        : ABC Accounting, Tokyo
  License Key : DRSK-LPC001-A3F9B2C1D4E5F678

  Send this key to your customer.
  They enter it in the trial app under: Activate full version.
```

**CustomerID scheme:** use a prefix + sequential number you control.
`LPC001`, `LPC002`, … lets you track which key went to which customer.

**Key format:** `DRSK-{CUSTID}-{CHECKSUM}`
- Checksum is HMAC-SHA256 of the secret + customer ID, offline-verifiable.
- No server, no internet required for validation.
- If the secret ever leaks, rotate it in `trial.go` and `New-DrishtiLicense.ps1`
  together, rebuild, and re-issue keys to existing customers.

---

## 5. Frontend integration — what React needs to implement

The Go backend exposes three new Wails-bound methods. Wire them into the
frontend startup flow as follows.

### Bound methods

```typescript
// Returns the trial/license state. Call on every app load, before any UI.
window.go.main.App.GetTrialStatus(): Promise<TrialStatus>

// Records disclaimer acceptance. Call when user clicks "Accept" on the modal.
window.go.main.App.AcceptDisclaimer(): Promise<void>

// Validates and saves a license key. Show the returned error string in the UI.
window.go.main.App.ActivateLicense(key: string): Promise<void>
```

### TrialStatus shape

```typescript
interface TrialStatus {
  isTrial: boolean           // false on full build — skip all trial UI
  isLicensed: boolean        // true once a valid key has been entered
  isExpired: boolean         // true after 14 days with no key
  disclaimerAccepted: boolean
  daysRemaining: number      // counts down to 0
  daysUsed: number
  customer: string           // customer ID from the license key, or ""
  expiresAt: string          // "YYYY-MM-DD", empty if licensed
}
```

### Startup decision tree (in order)

```
1. status = await GetTrialStatus()
2. if (!status.isTrial)           → full build; show normal UI, no trial logic
3. if (!status.disclaimerAccepted) → show <DisclaimerModal> (see below)
4. if (status.isLicensed)         → show normal UI with "Licensed" badge
5. if (status.isExpired)          → show <LicenseExpiredScreen> with key entry
6. else                           → show normal UI with <TrialBanner>
```

### DisclaimerModal — required checkboxes

Show all four. The "Accept" button is disabled until all four are ticked.
Call `AcceptDisclaimer()` on confirm; the modal must not reappear on next launch.

```
[ ] I will only use this tool on computers I own or am authorised to service.
[ ] I have read the HOW-TO-USE.md instructions before running any scan or repair.
[ ] This is a diagnostic and repair tool — it is NOT an antivirus or malware remover.
[ ] I understand that Lexington PC Clinic provides this software as-is, without
    warranty, and is not liable for data loss or system changes caused by its use.
```

Below the checkboxes, a link to HOW-TO-USE.md (open with `window.go.main.App.OpenPath()`).

### TrialBanner (shown during active trial)

Persistent banner at the top of the UI while `isTrial && !isLicensed && !isExpired`.

```
⏱ Trial — X day(s) remaining (expires YYYY-MM-DD)  [Enter license key]
```

Clicking "Enter license key" opens the `<ActivateLicenseModal>`.

### LicenseExpiredScreen (shown when expired with no key)

Replaces the main UI entirely (or covers it with a modal that cannot be dismissed).

```
Your 14-day trial of Drishti Toolkit has expired.

To continue using all features, contact Lexington PC Clinic:
  https://www.lexingtonpcclinic.com
  https://www.drishtinoc.com

License key: [__________________]  [Activate]

Error message (if key invalid): shown in red below the input.
```

### ActivateLicenseModal (reached from banner or expired screen)

```typescript
async function activate(key: string) {
  try {
    await window.go.main.App.ActivateLicense(key)
    // Success: refresh status and proceed to normal UI
    status = await GetTrialStatus()
  } catch (err) {
    // Show err.message in red — the Go error is already user-friendly
  }
}
```

---

## 6. The disclaimer text (for reference)

**Title:** Before you begin — please read

**Body:**

> Drishti Toolkit is a Windows diagnostics, repair and security-posture tool
> for use by trained technicians and IT professionals. It can modify Windows
> settings, remove registry entries, and run system repairs. Used correctly it
> saves hours of work. Used carelessly it can cause unintended changes.
>
> Please confirm the following before proceeding:

*Four checkboxes as listed in Section 5 above.*

> By clicking Accept, you confirm you have read and understood the above.

**Footer link:** Open HOW-TO-USE.md

---

## 7. MEMORY.md updates

Add to MEMORY.md after implementing:

```
- Trial build: .\build\Build-All.ps1 -Trial  →  build\bin\DrishtiToolkit-Trial.exe
- License keys: .\tools\New-DrishtiLicense.ps1 -CustomerID LPC001
- licenseSecret in trial.go must match $Secret in New-DrishtiLicense.ps1
- Frontend: call GetTrialStatus() on load; see TRIAL-BUILD.md §5 for decision tree
```
