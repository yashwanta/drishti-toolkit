# Drishti WinPE — Rescue Media

By **Lexington PC Clinic** — <https://www.drishtinoc.com>
© Lexington PC Clinic. All rights reserved.

A bootable WinPE USB/ISO carrying the Drishti Toolkit and its recovery tools
(BitLocker key hunt/unlock, offline **password reset**), for machines that won't
boot Windows or where you need to work on a drive offline.

> WinPE is **not** shipped ready-made — you build the USB **once** on your
> workbench PC, then reuse it on any machine. Rebuild only when you want a newer
> toolkit on the stick.

---

## Step 1 — one-time prerequisites (free from Microsoft)

Install both on the machine you BUILD the media on (not the target):

1. **Windows ADK** — <https://learn.microsoft.com/windows-hardware/get-started/adk-install>
2. **Windows PE add-on for the ADK** — same version, same page.

The add-on supplies the optional components the tools need; without it the
BitLocker tools cannot run.

---

## Step 2 — build the USB (one command)

1. Build the toolkit once, in a **normal** terminal:

   ```powershell
   cd "C:\DRISHTI\Drishti- Windows-repairtool-kit\DrishtiToolkit"
   .\build\Build-All.ps1
   ```

2. Open **"Deployment and Imaging Tools Environment"** from the Start menu →
   right-click → **Run as administrator**. (This special prompt puts `copype`,
   `dism`, and `MakeWinPEMedia` on PATH — a normal PowerShell won't work.)

3. Plug in an **8 GB+ USB stick** (it will be **wiped**), note its drive letter
   (say `E:`), then run the all-in-one:

   ```powershell
   cd "C:\DRISHTI\Drishti- Windows-repairtool-kit\DrishtiToolkit"
   powershell -ExecutionPolicy Bypass -File .\winpe\Make-Drishti-WinPE.ps1 -Usb E:
   ```

That single script checks the ADK is present, uses your `build\bin` payload,
assembles WinPE, and writes the bootable USB (it asks you to confirm the drive
letter before wiping). Add `-Iso` to also produce `C:\WinPE_Drishti\Drishti-WinPE.iso`.

**Options**

| Flag | Effect |
|---|---|
| `-Usb E:` | Write a bootable USB on drive `E:` (wipes it). |
| `-Iso` | Also build a bootable `.iso` to burn or mount. |
| `-Rebuild` | Force a fresh toolkit build first (needs `wails` on PATH). |
| `-Version 3.0.1` | Version to stamp when it rebuilds. |

### Doing it by hand (if you prefer the individual steps)

```powershell
# from the ADK "Deployment and Imaging Tools Environment" prompt
powershell -ExecutionPolicy Bypass -File .\winpe\Build-WinPE.ps1 -MakeIso   # assemble
MakeWinPEMedia /UFD C:\WinPE_Drishti E:                                       # write USB
```

---

## Step 3 — boot a target machine from it

1. Plug the USB into the target PC.
2. Power on and open the **one-time boot menu**, then choose the USB:
   - **Dell** F12 · **HP** F9 / Esc · **Lenovo** F12 · **ASUS/Acer** F12 or Esc ·
     **generic** F12 / F11 / F8 / Esc. (For UEFI/Secure Boot machines, pick the
     entry that starts with **"UEFI: <USB name>"**.)
3. It boots straight into a console sitting in **`X:\Drishti`** with a banner.

> In WinPE, the RAM disk is **X:**. The machine's real Windows drive is usually
> **D:** here (not C:). Run a tool's `-List` first to see the right letter.

---

## Step 4 — run the recovery tools

```powershell
cd X:\Drishti

# --- Local password reset (locked out of the machine) ---
powershell -ExecutionPolicy Bypass .\tools\Reset-LocalPassword.ps1 -List
powershell -ExecutionPolicy Bypass .\tools\Reset-LocalPassword.ps1 -Target D: -Enable -IAmAuthorized
#   then reboot, click Ease of Access at the login screen for a SYSTEM prompt:
#     net user "Name" NewPass123!      (set)   /   net user "Name" ""   (blank)
#   ALWAYS revert afterwards:
powershell -ExecutionPolicy Bypass .\tools\Reset-LocalPassword.ps1 -Target D: -Revert

# --- BitLocker: find the recovery key ID on a locked drive ---
powershell -ExecutionPolicy Bypass .\tools\BitLocker-KeyHunt.ps1 -Drive D:
# once you have the 48-digit password (from a writable DC / escrow):
powershell -ExecutionPolicy Bypass .\tools\Unlock-BitLocker.ps1 -Drive D: -RecoveryPassword <48-digits>
```

The graphical app (`DrishtiToolkit.exe`) can also be launched, but on a headless
rescue the command line and the `tools\` scripts are usually quicker.

---

## What gets added to WinPE

| Component | Why |
|---|---|
| WinPE-SecureStartup | `manage-bde` and the BitLocker driver — required for unlock/key-hunt |
| WinPE-WMI | the WMI classes most engines read |
| WinPE-NetFx, WinPE-PowerShell, WinPE-Scripting | so the engines and tools run |
| WinPE-StorageWMI, WinPE-DismCmdlets, WinPE-EnhancedStorage | storage and servicing cmdlets |

---

## Notes & limits

- **WinPE resets on every reboot** — nothing on the RAM disk (X:) persists. Save
  exported data (reports, key CSVs) to the target drive or the USB stick.
- **No encryption bypass.** The BitLocker tools mount an encrypted volume for
  reading only with a key **you** supply. The offline password reset **refuses a
  BitLocker-locked drive** — unlock it with the recovery key first.
- **Local accounts only** for password reset; domain accounts are reset on the
  domain controller.
- **Authorized machines only** — the password-reset tool requires you to confirm
  authorization before it will run, and leaving the login-screen prompt in place
  is a backdoor, so always run `-Revert`.
- Secure Boot generally boots Microsoft-signed WinPE fine. If a machine refuses,
  select the **UEFI USB** entry explicitly; only disable Secure Boot as a last
  resort and turn it back on afterwards.
