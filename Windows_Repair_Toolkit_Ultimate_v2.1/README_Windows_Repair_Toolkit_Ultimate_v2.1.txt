WINDOWS REPAIR TOOLKIT ULTIMATE v2.1
====================================

PURPOSE
-------
A menu-driven Windows 10/11 technician toolkit for operating-system repair,
malware/adware scanning, crash collection, universal hardware diagnostics,
and supported password/account/BitLocker recovery workflows.

The toolkit does not keep a fragile hard-coded database of every CPU, GPU,
BIOS, or motherboard model. It uses Windows CIM/WMI classes, signed-driver
records, and Plug and Play hardware IDs. This allows it to identify most
hardware that Windows itself can identify, including multiple CPU sockets and
multiple GPUs.

FILES
-----
Windows_Repair_Toolkit_Ultimate_v2.1.bat  Main elevated launcher and repair menu
CrashAnalyzer.ps1                         Crash and event correlation engine
HardwareAnalyzer.ps1                      Universal hardware/firmware report engine
VendorSupport.ps1                         Opens detected manufacturers' official pages
RecoveryAssistant.ps1                     Safe account/BitLocker recovery report
LapsRetrieval.ps1                         Authorized on-screen AD LAPS retrieval helper
README_Windows_Repair_Toolkit_Ultimate_v2.1.txt
SHA256SUMS.txt

INSTALLATION
------------
1. Extract the entire ZIP to a local folder. Do not run the BAT from inside ZIP.
2. Keep the BAT and all PS1 files together.
3. Double-click Windows_Repair_Toolkit_Ultimate_v2.1.bat.
4. Accept the Administrator prompt.
5. Start with Quick health scan or option E, Full hardware analysis.

SAFE PASSWORD, ACCOUNT, AND BITLOCKER RECOVERY
----------------------------------------------
Option F uses supported recovery methods and intentionally excludes offline
SAM edits, authentication bypasses, password cracking, and BitLocker bypasses.

Included functions:
- Create a recovery report without exporting passwords or 48-digit keys
- Detect local/domain/workgroup and Microsoft Entra join information
- Inventory local users and local Administrators membership
- Show BitLocker volume status and key-protector identifiers
- Check TPM, Secure Boot, WinRE, and Windows LAPS readiness
- Locate likely saved BitLocker recovery-key FILE PATHS in the current user's
  top-level Desktop/Documents/OneDrive folders and connected removable drives
- Open official Microsoft-account and work/school password-recovery pages
- Open Windows Sign-in options and local account management
- Launch the preventive local-account password-reset USB wizard
- Open Manage BitLocker for supported recovery-key backup
- Open personal or work/school BitLocker recovery-key portals
- Retrieve an AD-backed Windows LAPS password only when the signed-in
  technician already has permission; the password is shown in a separate
  temporary window and is not written to toolkit logs
- Open Reset this PC and Advanced Startup with BitLocker warnings

Verify ownership and authorization before changing an account or retrieving a
managed local administrator credential. Store recovered credentials only in an
approved password manager or ticketing workflow.

YELLOWKEY / CVE-2026-45585
--------------------------
YellowKey is a disclosed BitLocker/Windows Recovery Environment vulnerability;
it is not a legitimate password-recovery utility. The toolkit does NOT include
the exploit, proof-of-concept files, instructions to reproduce the bypass, or
a downloader for them.

Option F > 9 performs defensive collection only:
- Windows version/build and system information
- Installed hotfix inventory
- WinRE status
- BitLocker status
- TPM and Secure Boot status
- Opens the official Microsoft Security Response Center CVE page
- Opens Windows Update

Do not infer patched/unpatched status from a build number alone. Compare the
collected information with Microsoft's current Security Update Guide guidance.

UNIVERSAL HARDWARE REPORT
-------------------------
Option E > 1 collects:
- System OEM, exact model, serial number, UUID, Windows build and last boot
- Motherboard manufacturer, product, revision and serial number
- BIOS/UEFI manufacturer, exact version, release date and SMBIOS version
- Every detected CPU: model, manufacturer, socket, cores, threads and clock data
- Every detected GPU: NVIDIA, AMD, Intel, Microsoft Basic Display or other
- Graphics driver version, date, provider, INF and Plug and Play identifier
- RAM module manufacturer, part number, size, speed and slot
- Disk model, firmware, serial, bus, capacity and Windows health status
- TPM, Secure Boot, BitLocker and page-file status when available
- Device Manager problem devices and important signed drivers
- WHEA, CPU/firmware, GPU, display recovery, BIOS/UEFI, storage and crash events
- Official OEM, motherboard, CPU/chipset and GPU support destinations

Reports are written under:
C:\ProgramData\WindowsRepairToolkit\Reports

Report formats:
- Technician summary TXT
- Detailed CSV files
- Machine-readable JSON
- Browser-friendly HTML dashboard
- ZIP copy of the full report folder

CRASH ANALYSIS
--------------
Option D covers:
- NVIDIA providers such as nvlddmkm
- AMD providers such as amdkmdag, amdwddmg, atikmdag and atikmpag
- Intel graphics providers and Display event 4101
- WHEA hardware events
- CPU/firmware power events
- BIOS/UEFI/Secure Boot events
- BugCheck 1001, Kernel-Power 41, EventLog 6008 and volmgr dump failures
- Storage/controller events
- Minidump, page-file, reliability and DirectX evidence

A crash dump analyzed with Microsoft WinDbg is still required for a definitive
module finding. Event Viewer is evidence, not a crystal ball.

DRIVER AND FIRMWARE SAFETY
--------------------------
- The toolkit can inventory, back up and rescan drivers.
- It does not silently delete display drivers.
- It does not automatically flash BIOS/UEFI.
- BIOS updates must match the exact system model or motherboard revision.
- Save work and back up the BitLocker recovery key before firmware changes.
- Use AC power during laptop firmware work.
- Driver Verifier is intentionally not auto-enabled because Microsoft warns it
  can crash a computer and is intended for testing/debugging systems.

MALWARE TOOLS
-------------
- Microsoft Defender quick scan
- Installed Malwarebytes or licensed Malwarebytes Toolset launcher
- Malwarebytes AdwCleaner scan-only mode and interactive GUI
- AdwCleaner download is signature-checked before launch
- Detections are not automatically quarantined; technician review is required

INTERNET REQUIREMENTS
---------------------
Most diagnostics and local repairs work offline. Internet access is required
for online account recovery, cloud-hosted BitLocker keys, Windows Update,
AdwCleaner downloads/definition updates, and vendor driver/support pages.
Windows LAPS retrieval also requires connectivity to the applicable directory
service unless the necessary directory data is otherwise locally available.

LIMITATIONS
-----------
- A BitLocker-encrypted volume still requires an authorized recovery key or
  supported protector. The toolkit does not decrypt or bypass it.
- Reset this PC may require the BitLocker recovery key and removes installed
  applications even when Keep my files is selected.
- A password-reset disk helps only the local account for which it was created,
  and it must be created before the password is forgotten.
- No software utility can guarantee support for literally every future or
  proprietary device model.
- Temperature, fan speed, voltage and PSU health are not exposed through one
  universal Windows interface. OEM diagnostics or trusted monitoring software
  may still be required.
- Windows-reported driver dates can reflect packaging metadata rather than the
  public release date.
- WMI data can be incomplete when firmware or drivers do not publish it.
- Hardware replacement decisions require physical testing and, when possible,
  substitution with known-good components.

OFFICIAL REFERENCES
-------------------
Microsoft account/local account password recovery:
https://support.microsoft.com/windows/security/identity-signin/change-or-reset-your-local-account-password-in-windows

Create a local-account password-reset disk:
https://support.microsoft.com/windows/security/identity-signin/create-a-password-reset-disk-for-a-local-account-in-windows

Find a BitLocker recovery key:
https://support.microsoft.com/windows/security/encryption/find-your-bitlocker-recovery-key

Back up a BitLocker recovery key:
https://support.microsoft.com/windows/security/encryption/back-up-your-bitlocker-recovery-key

Windows LAPS PowerShell:
https://learn.microsoft.com/windows-server/identity/laps/laps-management-powershell

Reset this PC:
https://support.microsoft.com/windows/experience/backup-recovery/reset-your-pc

CVE-2026-45585:
https://msrc.microsoft.com/update-guide/vulnerability/CVE-2026-45585

Microsoft PnPUtil:
https://learn.microsoft.com/windows-hardware/drivers/devtest/pnputil

Microsoft Driver Verifier warning:
https://learn.microsoft.com/windows-hardware/drivers/devtest/driver-verifier

TESTING STATUS
--------------
The package has been statically checked for duplicate/missing BAT labels,
internal file references, balanced basic PowerShell delimiters, unsafe offline
password-bypass commands, and ZIP integrity. It must still be tested on
representative Windows 10 and Windows 11 lab systems before production or
customer deployment.
