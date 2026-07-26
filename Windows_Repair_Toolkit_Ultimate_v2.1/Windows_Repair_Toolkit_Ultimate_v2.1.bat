@echo off
setlocal EnableExtensions EnableDelayedExpansion

rem ================================================================
rem Windows Repair Toolkit v2.1
rem Safe, menu-driven repair and diagnostic utility for Windows 10/11
rem Run as Administrator. Review and test before enterprise deployment.
rem ================================================================

rem --- Self-elevate to Administrator ---
set "WRT_SELF=%~f0"
fltmc >nul 2>&1
if not "%errorlevel%"=="0" (
    echo Requesting Administrator privileges...
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
      "Start-Process -FilePath $env:WRT_SELF -Verb RunAs"
    exit /b
)

rem --- Working folders and run log ---
for /f %%I in ('powershell.exe -NoProfile -Command "Get-Date -Format yyyyMMdd_HHmmss"') do set "STAMP=%%I"
set "TOOLROOT=%ProgramData%\WindowsRepairToolkit"
set "LOGDIR=%TOOLROOT%\Logs"
set "REPORTROOT=%TOOLROOT%\Reports"
set "TOOLSDIR=%TOOLROOT%\Tools"
set "LOGFILE=%LOGDIR%\%COMPUTERNAME%_%STAMP%.log"

if not exist "%LOGDIR%" md "%LOGDIR%" >nul 2>&1
if not exist "%REPORTROOT%" md "%REPORTROOT%" >nul 2>&1
if not exist "%TOOLSDIR%" md "%TOOLSDIR%" >nul 2>&1

call :Log "Toolkit started by %USERNAME% on %COMPUTERNAME%."
call :Log "Windows directory: %WINDIR%"
call :Log "System drive: %SystemDrive%"

title Windows Repair Toolkit v2.1
color 1F

:MainMenu
cls
call :Banner

echo  1. Quick health scan                 [No configuration changes]
echo  2. Full Windows system repair         [DISM + SFC + online disk scan]
echo  3. Online disk scan                   [CHKDSK /scan]
echo  4. Schedule disk repair at restart    [CHKDSK /f or /r]
echo  5. Repair network stack               [DNS, Winsock, TCP/IP]
echo  6. Reset Windows Update components    [Preserves old cache folders]
echo  7. Clean temporary files              [Files older than 2 days]
echo  8. Repair Print Spooler                [Deletes pending print jobs]
echo  9. Run Microsoft Defender quick scan
echo  A. Create diagnostic support package
echo  B. Open Windows recovery tools
echo  C. Malware and adware removal tools
echo  D. Crash, BSOD, and hardware diagnostics
echo  E. Universal CPU, GPU, BIOS, and driver tools
echo  F. Password, account, and BitLocker recovery [Safe methods]
echo  0. Exit

echo.
set "MENUCHOICE="
set /p "MENUCHOICE=Select an option: "

if "%MENUCHOICE%"=="1" goto QuickScan
if "%MENUCHOICE%"=="2" goto FullRepair
if "%MENUCHOICE%"=="3" goto DiskScan
if "%MENUCHOICE%"=="4" goto DiskRepair
if "%MENUCHOICE%"=="5" goto NetworkRepair
if "%MENUCHOICE%"=="6" goto WindowsUpdateRepair
if "%MENUCHOICE%"=="7" goto TempCleanup
if "%MENUCHOICE%"=="8" goto SpoolerRepair
if "%MENUCHOICE%"=="9" goto DefenderScan
if /I "%MENUCHOICE%"=="A" goto DiagnosticPackage
if /I "%MENUCHOICE%"=="B" goto RecoveryTools
if /I "%MENUCHOICE%"=="C" goto MalwareRemovalMenu
if /I "%MENUCHOICE%"=="D" goto CrashDiagnosticsMenu
if /I "%MENUCHOICE%"=="E" goto HardwareMenu
if /I "%MENUCHOICE%"=="F" goto AccountRecoveryMenu
if "%MENUCHOICE%"=="0" goto ExitTool

echo.
echo Invalid selection.
timeout /t 2 >nul
goto MainMenu

:QuickScan
cls
call :Banner
echo QUICK HEALTH SCAN
echo ================================================================
echo This option checks Windows, protected system files, and the system
echo drive without intentionally changing configuration.
echo.
call :Log "Quick health scan started."

call :RunCommand "DISM CheckHealth" dism.exe /Online /Cleanup-Image /CheckHealth
call :RunCommand "SFC VerifyOnly" sfc.exe /verifyonly
call :RunCommand "CHKDSK Online Scan" chkdsk.exe %SystemDrive% /scan

call :PhysicalDiskHealth
call :Log "Quick health scan completed."
call :FinishAction
goto MainMenu

:FullRepair
cls
call :Banner
echo FULL WINDOWS SYSTEM REPAIR
echo ================================================================
echo Recommended sequence:
echo   1. Attempt a restore point
echo   2. Check and repair the Windows component store
echo   3. Repair protected Windows system files
echo   4. Run an online file-system scan
echo.
echo Keep the computer connected to AC power and the internet.
echo.
choice /C YN /N /M "Continue with full repair? [Y/N]: "
if errorlevel 2 goto MainMenu

call :Log "Full Windows repair started."

echo.
choice /C YN /N /M "Attempt to create a System Restore point first? [Y/N]: "
if errorlevel 2 goto SkipRestorePoint
call :CreateRestorePoint
:SkipRestorePoint

call :RunCommand "DISM CheckHealth" dism.exe /Online /Cleanup-Image /CheckHealth
call :RunCommand "DISM ScanHealth" dism.exe /Online /Cleanup-Image /ScanHealth
call :RunCommand "DISM RestoreHealth" dism.exe /Online /Cleanup-Image /RestoreHealth
call :RunCommand "SFC ScanNow" sfc.exe /scannow
call :RunCommand "CHKDSK Online Scan" chkdsk.exe %SystemDrive% /scan

call :Log "Full Windows repair completed."
echo.
echo Repair sequence finished. Restart Windows before judging the result.
call :FinishAction
goto MainMenu

:DiskScan
cls
call :Banner
echo ONLINE DISK SCAN
echo ================================================================
echo CHKDSK /scan checks the NTFS system volume while Windows is running.
echo It does not perform the long physical-sector scan used by /r.
echo.
call :Log "Online disk scan started."
call :RunCommand "CHKDSK Online Scan" chkdsk.exe %SystemDrive% /scan
call :Log "Online disk scan completed."
call :FinishAction
goto MainMenu

:DiskRepair
cls
call :Banner
echo SCHEDULE DISK REPAIR
echo ================================================================
echo  1. CHKDSK /f  - Fix file-system errors at restart.
echo  2. CHKDSK /r  - Locate bad sectors and recover readable data.
echo                   This includes /f and can take many hours.
echo  3. Cancel
echo.
echo Back up important files before using /r on a failing drive.
echo.
set "DISKCHOICE="
set /p "DISKCHOICE=Select an option: "
if "%DISKCHOICE%"=="1" (
    call :Log "CHKDSK /f requested for %SystemDrive%."
    echo.
    echo Respond Y when CHKDSK asks to schedule the repair at restart.
    chkdsk.exe %SystemDrive% /f
    call :LogResult "CHKDSK /f scheduling" !errorlevel!
    call :FinishAction
    goto MainMenu
)
if "%DISKCHOICE%"=="2" (
    echo.
    choice /C YN /N /M "Confirm the potentially long /r scan? [Y/N]: "
    if errorlevel 2 goto MainMenu
    call :Log "CHKDSK /r requested for %SystemDrive%."
    echo Respond Y when CHKDSK asks to schedule the repair at restart.
    chkdsk.exe %SystemDrive% /r
    call :LogResult "CHKDSK /r scheduling" !errorlevel!
    call :FinishAction
    goto MainMenu
)
goto MainMenu

:NetworkRepair
cls
call :Banner
echo NETWORK STACK REPAIR
echo ================================================================
echo This flushes the DNS cache and resets Winsock and TCP/IP.
echo It does NOT delete saved Wi-Fi profiles and does NOT reset WinHTTP
echo proxy settings. A restart is normally required.
echo.
echo WARNING: Remote support, VPN, or active network sessions may drop.
echo.
choice /C YN /N /M "Continue with network repair? [Y/N]: "
if errorlevel 2 goto MainMenu

call :Log "Network repair started."
echo Saving the current interface configuration...
netsh.exe interface dump > "%LOGDIR%\NetworkConfig_Before_%STAMP%.txt" 2>&1
ipconfig.exe /all > "%LOGDIR%\IPConfig_Before_%STAMP%.txt" 2>&1
route.exe print > "%LOGDIR%\Routes_Before_%STAMP%.txt" 2>&1
call :Log "Pre-reset network configuration saved in %LOGDIR%."
call :RunCommand "Flush DNS cache" ipconfig.exe /flushdns
call :RunCommand "Reset Winsock" netsh.exe winsock reset
call :RunCommand "Reset TCP/IP" netsh.exe int ip reset "%LOGDIR%\TCPIP_Reset_%STAMP%.log"
call :Log "Network repair completed. Restart required."
echo.
echo Network reset completed. Restart Windows to finish the repair.
call :FinishAction
goto MainMenu

:WindowsUpdateRepair
cls
call :Banner
echo WINDOWS UPDATE COMPONENT RESET
echo ================================================================
echo This stops update services and RENAMES the update cache folders.
echo Installed updates are not removed, but the Settings app may no longer
echo show the old update-history list. Old folders are preserved for review.
echo.
choice /C YN /N /M "Continue with Windows Update reset? [Y/N]: "
if errorlevel 2 goto MainMenu

call :Log "Windows Update component reset started."

call :StopService bits
call :StopService wuauserv
call :StopService cryptsvc
call :StopService msiserver

echo.
echo Renaming Windows Update cache folders...
if exist "%WINDIR%\SoftwareDistribution\DataStore" (
    ren "%WINDIR%\SoftwareDistribution\DataStore" "DataStore.old_%STAMP%" >nul 2>&1
    call :LogResult "Rename SoftwareDistribution\DataStore" !errorlevel!
) else (
    call :Log "SoftwareDistribution\DataStore folder was not present."
)

if exist "%WINDIR%\SoftwareDistribution\Download" (
    ren "%WINDIR%\SoftwareDistribution\Download" "Download.old_%STAMP%" >nul 2>&1
    call :LogResult "Rename SoftwareDistribution\Download" !errorlevel!
) else (
    call :Log "SoftwareDistribution\Download folder was not present."
)

if exist "%WINDIR%\System32\catroot2" (
    ren "%WINDIR%\System32\catroot2" "catroot2.old_%STAMP%" >nul 2>&1
    call :LogResult "Rename catroot2" !errorlevel!
) else (
    call :Log "catroot2 folder was not present."
)

call :StartService cryptsvc
call :StartService bits
call :StartService msiserver
call :StartService wuauserv

call :Log "Windows Update component reset completed."
echo.
echo Update components reset. Restart Windows, then check for updates.
call :FinishAction
goto MainMenu

:TempCleanup
cls
call :Banner
echo TEMPORARY FILE CLEANUP
echo ================================================================
echo Deletes files and folders older than 2 days from:
echo   %TEMP%
echo   %WINDIR%\Temp
echo.
echo Locked or in-use files are skipped. Recycle Bin is not emptied.
echo.
choice /C YN /N /M "Continue with temporary-file cleanup? [Y/N]: "
if errorlevel 2 goto MainMenu

call :Log "Temporary-file cleanup started."
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$cutoff=(Get-Date).AddDays(-2); $paths=@($env:TEMP, (Join-Path $env:WINDIR 'Temp')); foreach($path in $paths){ if(Test-Path -LiteralPath $path){ Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue ^| Where-Object {$_.LastWriteTime -lt $cutoff} ^| Remove-Item -Recurse -Force -ErrorAction SilentlyContinue } }"
call :LogResult "Temporary-file cleanup" !errorlevel!
call :Log "Temporary-file cleanup completed."
call :FinishAction
goto MainMenu

:SpoolerRepair
cls
call :Banner
echo PRINT SPOOLER REPAIR
echo ================================================================
echo This stops the Print Spooler, deletes ALL pending print jobs, and
echo starts the service again. Installed printers and drivers remain.
echo.
choice /C YN /N /M "Delete pending print jobs and restart Spooler? [Y/N]: "
if errorlevel 2 goto MainMenu

call :Log "Print Spooler repair started."
net stop spooler
call :LogResult "Stop Print Spooler" !errorlevel!
if exist "%WINDIR%\System32\spool\PRINTERS\*" (
    del /F /Q "%WINDIR%\System32\spool\PRINTERS\*" >nul 2>&1
    call :LogResult "Clear pending print jobs" !errorlevel!
) else (
    call :Log "No pending print-job files found."
)
net start spooler
call :LogResult "Start Print Spooler" !errorlevel!
call :Log "Print Spooler repair completed."
call :FinishAction
goto MainMenu

:DefenderScan
cls
call :Banner
echo MICROSOFT DEFENDER QUICK SCAN
echo ================================================================
echo This option works when Microsoft Defender Antivirus cmdlets are
echo available. A third-party antivirus product may disable the scan.
echo.
choice /C YN /N /M "Start a Defender quick scan? [Y/N]: "
if errorlevel 2 goto MainMenu

call :Log "Microsoft Defender quick scan requested."
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "if(Get-Command Start-MpScan -ErrorAction SilentlyContinue){ Start-MpScan -ScanType QuickScan; exit 0 } else { Write-Error 'Microsoft Defender cmdlets are unavailable.'; exit 1 }"
call :LogResult "Microsoft Defender quick scan" !errorlevel!
call :FinishAction
goto MainMenu


:MalwareRemovalMenu
cls
call :Banner
echo MALWARE AND ADWARE REMOVAL TOOLS
echo ================================================================
echo  1. Run Malwarebytes malware scan
echo     - Uses licensed Malwarebytes Toolset when detected.
echo     - Otherwise opens the installed Malwarebytes app for a scan.
echo  2. Run Malwarebytes AdwCleaner scan only
echo     - Detects adware, PUPs, and browser hijackers without cleaning.
echo  3. Open Malwarebytes AdwCleaner GUI
echo     - Review detections before selecting Quarantine or Clean.
echo  4. Download or update AdwCleaner from Malwarebytes
echo     - Saves it in the toolkit Tools folder and verifies its signature.
echo  5. Open official Malwarebytes download page
echo  0. Return to main menu
echo.
set "MALCHOICE="
set /p "MALCHOICE=Select an option: "
if "%MALCHOICE%"=="1" goto MalwarebytesScan
if "%MALCHOICE%"=="2" goto AdwCleanerScan
if "%MALCHOICE%"=="3" goto AdwCleanerGUI
if "%MALCHOICE%"=="4" goto AdwCleanerDownload
if "%MALCHOICE%"=="5" (
    call :Log "Opened the official Malwarebytes download page."
    start "" "https://www.malwarebytes.com/mwb-download"
    timeout /t 1 >nul
    goto MalwareRemovalMenu
)
if "%MALCHOICE%"=="0" goto MainMenu

echo.
echo Invalid selection.
timeout /t 2 >nul
goto MalwareRemovalMenu

:MalwarebytesScan
cls
call :Banner
echo MALWAREBYTES MALWARE SCAN
echo ================================================================
echo The toolkit first looks for Malwarebytes Toolset. Toolset is a licensed
echo technician product and supports starting its Portable Scanner from the
echo command line. If Toolset is unavailable, this option opens the installed
echo Malwarebytes consumer app so you can select Scan from its dashboard.
echo.
call :FindMalwarebytesToolset
if defined MBTS_EXE (
    echo Malwarebytes Toolset found:
    echo %MBTS_EXE%
    echo.
    call :VerifyMalwarebytesSignature "%MBTS_EXE%"
    if errorlevel 1 (
        echo.
        echo The file's Malwarebytes digital signature could not be verified.
        echo It will not be launched by this toolkit.
        call :Log "Blocked unverified Malwarebytes Toolset file: %MBTS_EXE%"
        call :FinishAction
        goto MalwareRemovalMenu
    )
    choice /C YN /N /M "Start the Toolset Portable Malware Scanner? [Y/N]: "
    if errorlevel 2 goto MalwareRemovalMenu
    call :Log "Malwarebytes Toolset malware scan launched: %MBTS_EXE%"
    start "" "%MBTS_EXE%" /scan:malware
    echo.
    echo Malwarebytes Toolset was launched. Follow its scan and remediation
    echo prompts. The toolkit does not automatically quarantine detections.
    call :FinishAction
    goto MalwareRemovalMenu
)

call :FindMalwarebytesApp
if defined MB_APP (
    echo Installed Malwarebytes app found:
    echo %MB_APP%
    echo.
    call :VerifyMalwarebytesSignature "%MB_APP%"
    if errorlevel 1 (
        echo.
        echo The file's Malwarebytes digital signature could not be verified.
        echo It will not be launched by this toolkit.
        call :Log "Blocked unverified Malwarebytes app file: %MB_APP%"
        call :FinishAction
        goto MalwareRemovalMenu
    )
    call :Log "Installed Malwarebytes app launched: %MB_APP%"
    start "" "%MB_APP%"
    echo.
    echo In Malwarebytes, select Scan on the main dashboard and review any
    echo detections before quarantining them.
    call :FinishAction
    goto MalwareRemovalMenu
)

echo Malwarebytes is not installed and Malwarebytes Toolset was not found.
echo.
choice /C YN /N /M "Open the official Malwarebytes download page? [Y/N]: "
if errorlevel 2 goto MalwareRemovalMenu
call :Log "Malwarebytes was not found; official download page opened."
start "" "https://www.malwarebytes.com/mwb-download"
timeout /t 1 >nul
goto MalwareRemovalMenu

:AdwCleanerScan
cls
call :Banner
echo MALWAREBYTES ADWCLEANER - SCAN ONLY
echo ================================================================
echo This performs a detection-only scan for adware, potentially unwanted
echo programs, and browser hijackers. Nothing is quarantined by this option.
echo Results are normally written under C:\AdwCleaner\Logs.
echo.
call :EnsureAdwCleaner
if errorlevel 1 goto MalwareRemovalMenu

echo AdwCleaner file:
echo %ADW_EXE%
echo.
choice /C YN /N /M "Accept the Malwarebytes EULA and start scan-only mode? [Y/N]: "
if errorlevel 2 goto MalwareRemovalMenu
call :Log "AdwCleaner scan-only mode started: %ADW_EXE%"
"%ADW_EXE%" /eula
set "ADW_EULA_RC=!errorlevel!"
call :LogResult "AdwCleaner EULA acknowledgement" !ADW_EULA_RC!
if not "!ADW_EULA_RC!"=="0" (
    echo.
    echo AdwCleaner did not accept or complete the EULA step. Scan canceled.
    call :FinishAction
    goto MalwareRemovalMenu
)
"%ADW_EXE%" /scan
set "ADW_SCAN_RC=!errorlevel!"
call :LogResult "AdwCleaner scan-only mode" !ADW_SCAN_RC!
echo.
echo Scan finished. Review the AdwCleaner window and logs before cleaning.
echo Log folder: C:\AdwCleaner\Logs
call :FinishAction
goto MalwareRemovalMenu

:AdwCleanerGUI
cls
call :Banner
echo MALWAREBYTES ADWCLEANER
echo ================================================================
echo AdwCleaner will open in interactive mode. Run Scan Now, review each
echo detection, then choose the appropriate quarantine or cleaning action.
echo Save open work because some cleanup operations may require a restart.
echo.
call :EnsureAdwCleaner
if errorlevel 1 goto MalwareRemovalMenu
call :Log "AdwCleaner GUI launched: %ADW_EXE%"
start "" "%ADW_EXE%"
echo AdwCleaner was launched. Review detections before removing anything.
call :FinishAction
goto MalwareRemovalMenu

:AdwCleanerDownload
cls
call :Banner
echo DOWNLOAD OR UPDATE MALWAREBYTES ADWCLEANER
echo ================================================================
echo Source: Official Malwarebytes download service
echo Destination: %TOOLSDIR%\AdwCleaner\AdwCleaner.exe
echo.
choice /C YN /N /M "Download and replace the managed AdwCleaner copy? [Y/N]: "
if errorlevel 2 goto MalwareRemovalMenu
call :DownloadAdwCleaner
if errorlevel 1 (
    echo.
    echo AdwCleaner was not installed because download or signature
    echo verification failed. Review the run log for details.
) else (
    echo.
    echo AdwCleaner downloaded and its Malwarebytes signature was verified.
)
call :FinishAction
goto MalwareRemovalMenu

:EnsureAdwCleaner
call :FindAdwCleaner
if defined ADW_EXE (
    call :VerifyMalwarebytesSignature "%ADW_EXE%"
    if not errorlevel 1 exit /b 0
    call :Log "Existing AdwCleaner failed signature verification: %ADW_EXE%"
    echo WARNING: An AdwCleaner-named file was found, but its Malwarebytes
    echo digital signature could not be verified. It will not be used.
    set "ADW_EXE="
)

echo Malwarebytes AdwCleaner was not found in the toolkit, Downloads,
echo Desktop, or C:\AdwCleaner.
echo.
choice /C YN /N /M "Download it now from Malwarebytes? [Y/N]: "
if errorlevel 2 exit /b 1
call :DownloadAdwCleaner
exit /b !errorlevel!

:DownloadAdwCleaner
set "ADW_MANAGED_DIR=%TOOLSDIR%\AdwCleaner"
set "ADW_MANAGED_EXE=%ADW_MANAGED_DIR%\AdwCleaner.exe"
if not exist "%ADW_MANAGED_DIR%" md "%ADW_MANAGED_DIR%" >nul 2>&1
call :Log "Downloading AdwCleaner from the official Malwarebytes service."
echo Downloading AdwCleaner...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; Invoke-WebRequest -Uri 'https://downloads.malwarebytes.com/file/adwcleaner' -OutFile '%ADW_MANAGED_EXE%' -UseBasicParsing"
set "ADW_DOWNLOAD_RC=!errorlevel!"
call :LogResult "Download AdwCleaner" !ADW_DOWNLOAD_RC!
if not "!ADW_DOWNLOAD_RC!"=="0" (
    if exist "%ADW_MANAGED_EXE%" del /F /Q "%ADW_MANAGED_EXE%" >nul 2>&1
    exit /b 1
)
call :VerifyMalwarebytesSignature "%ADW_MANAGED_EXE%"
if errorlevel 1 (
    call :Log "Downloaded AdwCleaner failed signature verification and was deleted."
    del /F /Q "%ADW_MANAGED_EXE%" >nul 2>&1
    exit /b 1
)
for /f "delims=" %%H in ('powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "(Get-FileHash -Algorithm SHA256 -LiteralPath '%ADW_MANAGED_EXE%').Hash"') do set "ADW_SHA256=%%H"
call :Log "Verified AdwCleaner SHA256: !ADW_SHA256!"
set "ADW_EXE=%ADW_MANAGED_EXE%"
exit /b 0

:FindAdwCleaner
set "ADW_EXE="
for %%P in (
    "%TOOLSDIR%\AdwCleaner\AdwCleaner.exe"
    "%~dp0AdwCleaner.exe"
    "%USERPROFILE%\Downloads\AdwCleaner.exe"
    "%USERPROFILE%\Desktop\AdwCleaner.exe"
    "C:\AdwCleaner\AdwCleaner.exe"
) do if not defined ADW_EXE if exist "%%~P" set "ADW_EXE=%%~P"
if not defined ADW_EXE if exist "%USERPROFILE%\Downloads" for /f "delims=" %%I in ('dir /B /S /A-D "%USERPROFILE%\Downloads\adwcleaner*.exe" 2^>nul') do if not defined ADW_EXE set "ADW_EXE=%%I"
if not defined ADW_EXE if exist "%USERPROFILE%\Desktop" for /f "delims=" %%I in ('dir /B /S /A-D "%USERPROFILE%\Desktop\adwcleaner*.exe" 2^>nul') do if not defined ADW_EXE set "ADW_EXE=%%I"
exit /b

:FindMalwarebytesToolset
set "MBTS_EXE="
for %%P in (
    "%~dp0MBTSLauncher.exe"
    "%~dp0Malwarebytes\MBTSLauncher.exe"
    "%~dp0MBTS.exe"
    "%~dp0Malwarebytes\MBTS.exe"
    "%TOOLSDIR%\Malwarebytes\MBTSLauncher.exe"
    "%TOOLSDIR%\Malwarebytes\MBTS.exe"
    "C:\Malwarebytes\MBTSLauncher.exe"
) do if not defined MBTS_EXE if exist "%%~P" set "MBTS_EXE=%%~P"
if not defined MBTS_EXE if exist "%~dp0Malwarebytes" for /f "delims=" %%I in ('where /R "%~dp0Malwarebytes" MBTSLauncher.exe 2^>nul') do if not defined MBTS_EXE set "MBTS_EXE=%%I"
if not defined MBTS_EXE if exist "%TOOLSDIR%\Malwarebytes" for /f "delims=" %%I in ('where /R "%TOOLSDIR%\Malwarebytes" MBTS.exe 2^>nul') do if not defined MBTS_EXE set "MBTS_EXE=%%I"
exit /b

:FindMalwarebytesApp
set "MB_APP="
for %%P in (
    "%ProgramFiles%\Malwarebytes\Anti-Malware\Malwarebytes.exe"
    "%ProgramFiles%\Malwarebytes\Anti-Malware\mbam.exe"
    "%ProgramFiles(x86)%\Malwarebytes\Anti-Malware\Malwarebytes.exe"
    "%ProgramFiles(x86)%\Malwarebytes\Anti-Malware\mbam.exe"
) do if not defined MB_APP if exist "%%~P" set "MB_APP=%%~P"
if not defined MB_APP if exist "%ProgramFiles%\Malwarebytes" for /f "delims=" %%I in ('where /R "%ProgramFiles%\Malwarebytes" Malwarebytes.exe 2^>nul') do if not defined MB_APP set "MB_APP=%%I"
if not defined MB_APP if exist "%ProgramFiles%\Malwarebytes" for /f "delims=" %%I in ('where /R "%ProgramFiles%\Malwarebytes" mbam.exe 2^>nul') do if not defined MB_APP set "MB_APP=%%I"
exit /b

:VerifyMalwarebytesSignature
set "VERIFY_FILE=%~1"
set "WRT_VERIFY_FILE=%~1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$s=Get-AuthenticodeSignature -LiteralPath $env:WRT_VERIFY_FILE; if($s.Status -eq 'Valid' -and $s.SignerCertificate -and $s.SignerCertificate.Subject -match 'Malwarebytes'){ Write-Host ('Verified publisher: ' + $s.SignerCertificate.Subject); exit 0 } else { Write-Warning ('Signature status: ' + $s.Status); if($s.SignerCertificate){Write-Warning ('Publisher: ' + $s.SignerCertificate.Subject)}; exit 1 }"
set "VERIFY_RC=!errorlevel!"
call :LogResult "Verify Malwarebytes digital signature for %VERIFY_FILE%" !VERIFY_RC!
exit /b !VERIFY_RC!

:CrashDiagnosticsMenu
cls
call :Banner
echo CRASH, BSOD, AND UNIVERSAL HARDWARE DIAGNOSTICS
echo ================================================================
echo  1. Analyze crashes across NVIDIA, AMD, Intel, CPU, BIOS, and storage
echo  2. Enable reliable Small Memory Dump capture
echo  3. Open universal CPU, GPU, BIOS, and driver tools
echo  4. Open Windows crash-dump folder
echo  5. Open Reliability Monitor
echo  6. Open Event Viewer
echo  0. Return to main menu
echo.
set "CRASHCHOICE="
set /p "CRASHCHOICE=Select an option: "
if "%CRASHCHOICE%"=="1" goto AnalyzeCrashes
if "%CRASHCHOICE%"=="2" goto ConfigureCrashDumps
if "%CRASHCHOICE%"=="3" goto HardwareMenu
if "%CRASHCHOICE%"=="4" goto OpenCrashDumpFolder
if "%CRASHCHOICE%"=="5" (
    start "" perfmon.exe /rel
    timeout /t 1 >nul
    goto CrashDiagnosticsMenu
)
if "%CRASHCHOICE%"=="6" (
    start "" eventvwr.msc
    timeout /t 1 >nul
    goto CrashDiagnosticsMenu
)
if "%CRASHCHOICE%"=="0" goto MainMenu
echo.
echo Invalid selection.
timeout /t 2 >nul
goto CrashDiagnosticsMenu

:AnalyzeCrashes
cls
call :Banner
echo UNIVERSAL CRASH AND HARDWARE EVENT ANALYZER
echo ================================================================
echo This checks recent BugCheck, Kernel-Power, unexpected-shutdown,
echo crash-dump, NVIDIA, AMD, Intel graphics, CPU/firmware, WHEA, BIOS,
echo Secure Boot, and storage events. It also inventories crash dumps,
echo GPU drivers, CPU, motherboard, BIOS, RAM, page-file,
echo reliability history, and DirectX information.
echo.
echo A summary can identify the most likely failure path, but a .DMP file
echo analyzed with WinDbg is still required for a definitive driver finding.
echo.
set "CRASHDAYS=7"
set /p "CRASHDAYS=Number of days to analyze [default 7]: "
if not defined CRASHDAYS set "CRASHDAYS=7"
for /f "delims=0123456789" %%I in ("%CRASHDAYS%") do set "CRASHDAYS=7"
if %CRASHDAYS% LSS 1 set "CRASHDAYS=1"
if %CRASHDAYS% GTR 90 set "CRASHDAYS=90"

set "CRASH_ANALYZER=%~dp0CrashAnalyzer.ps1"
if not exist "%CRASH_ANALYZER%" (
    echo.
    echo ERROR: CrashAnalyzer.ps1 is missing.
    echo Extract the complete toolkit ZIP so the BAT and PS1 remain together.
    call :Log "Crash analyzer helper missing: %CRASH_ANALYZER%"
    call :FinishAction
    goto CrashDiagnosticsMenu
)

call :Log "Crash analysis started for the last %CRASHDAYS% day(s)."
echo.
echo Collecting and correlating crash evidence. This may take a minute...
set "CRASH_SUMMARY="
for /f "usebackq delims=" %%I in (`powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%CRASH_ANALYZER%" -ReportRoot "%REPORTROOT%" -Days %CRASHDAYS%`) do set "CRASH_SUMMARY=%%I"
set "CRASH_RC=!errorlevel!"
call :LogResult "Universal crash and hardware analysis" !CRASH_RC!
if not "!CRASH_RC!"=="0" (
    echo.
    echo Crash analysis failed. Review the toolkit log.
    call :FinishAction
    goto CrashDiagnosticsMenu
)
if defined CRASH_SUMMARY (
    call :Log "Crash analysis summary created: !CRASH_SUMMARY!"
    echo.
    echo Crash analysis completed:
    echo !CRASH_SUMMARY!
    start "" notepad.exe "!CRASH_SUMMARY!"
) else (
    echo.
    echo Analysis completed, but the summary path was not returned.
)
call :FinishAction
goto CrashDiagnosticsMenu

:ConfigureCrashDumps
cls
call :Banner
echo ENABLE SMALL MEMORY DUMPS
echo ================================================================
echo This configures Windows to save a Small Memory Dump after a blue-screen
echo crash under %%SystemRoot%%\Minidump. It does not force a crash and does
echo not change the computer's automatic-restart preference.
echo.
echo Windows also needs a page file on the boot volume. This option checks
echo for one but does not resize or relocate page files automatically.
echo.
choice /C YN /N /M "Enable Small Memory Dump capture? [Y/N]: "
if errorlevel 2 goto CrashDiagnosticsMenu

if not exist "%WINDIR%\Minidump" md "%WINDIR%\Minidump" >nul 2>&1
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\CrashControl" /v CrashDumpEnabled /t REG_DWORD /d 3 /f >nul
call :LogResult "Set CrashDumpEnabled to Small Memory Dump" !errorlevel!
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\CrashControl" /v MinidumpDir /t REG_EXPAND_SZ /d "%%SystemRoot%%\Minidump" /f >nul
call :LogResult "Set MinidumpDir" !errorlevel!
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\CrashControl" /v LogEvent /t REG_DWORD /d 1 /f >nul
call :LogResult "Enable crash event logging" !errorlevel!
reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\CrashControl" /v Overwrite /t REG_DWORD /d 1 /f >nul
call :LogResult "Enable dump overwrite behavior" !errorlevel!

echo.
echo Current page-file status:
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "$p=@(Get-CimInstance Win32_PageFileUsage); $c=Get-CimInstance Win32_ComputerSystem; Write-Host ('Automatic management: ' + $c.AutomaticManagedPagefile); if($p.Count){$p ^| Select Name,AllocatedBaseSize,CurrentUsage,PeakUsage ^| Format-Table -AutoSize; if(-not ($p.Name -like '%SystemDrive%\*')){Write-Warning 'No active page file was detected on the Windows boot volume. Dump creation may fail.'}} else {Write-Warning 'No active page file was detected. Dump creation may fail.'}"
call :LogResult "Check page-file configuration" !errorlevel!

echo.
echo Small Memory Dump capture is configured. Restart Windows before relying
echo on the new setting. If volmgr 161 or 162 continues, verify free disk
echo space, page-file configuration, and storage health.
call :FinishAction
goto CrashDiagnosticsMenu

:HardwareMenu
cls
call :Banner
echo UNIVERSAL CPU, GPU, BIOS, FIRMWARE, AND DRIVER TOOLS
echo ================================================================
echo Uses Windows CIM/WMI and Plug and Play identifiers instead of a fixed
echo list of models. This supports NVIDIA, AMD, Intel, OEM computers, custom
echo builds, and most hardware that Windows can identify.
echo.
echo  1. Full hardware and firmware analysis with HTML technician report
echo  2. Open detected PC or motherboard manufacturer's official support page
echo  3. Open official CPU/chipset and GPU vendor driver pages
echo  4. Export all third-party driver packages for backup
echo  5. Rescan Plug and Play devices and save device inventory
echo  6. Open Device Manager
echo  7. Open System Information
echo  8. Restart into UEFI firmware settings [supported systems only]
echo  0. Return to main menu
echo.
set "HWCHOICE="
set /p "HWCHOICE=Select an option: "
if "%HWCHOICE%"=="1" goto FullHardwareAnalysis
if "%HWCHOICE%"=="2" goto OpenOemSupport
if "%HWCHOICE%"=="3" goto OpenGpuSupport
if "%HWCHOICE%"=="4" goto ExportDriverBackup
if "%HWCHOICE%"=="5" goto RescanHardware
if "%HWCHOICE%"=="6" (
    start "" devmgmt.msc
    timeout /t 1 >nul
    goto HardwareMenu
)
if "%HWCHOICE%"=="7" (
    start "" msinfo32.exe
    timeout /t 1 >nul
    goto HardwareMenu
)
if "%HWCHOICE%"=="8" goto RestartToUefi
if "%HWCHOICE%"=="0" goto MainMenu
echo.
echo Invalid selection.
timeout /t 2 >nul
goto HardwareMenu

:FullHardwareAnalysis
cls
call :Banner
echo UNIVERSAL HARDWARE AND FIRMWARE ANALYSIS
echo ================================================================
echo Collects every CPU socket, display adapter, signed graphics driver,
echo motherboard, BIOS/UEFI, RAM module, physical disk, TPM, Secure Boot,
echo BitLocker status, Device Manager errors, and recent hardware events.
echo.
echo It creates TXT, CSV, JSON, HTML, and ZIP reports. It does not change
echo drivers, flash BIOS, modify overclock settings, or upload information.
echo.
set "HWDAYS=14"
set /p "HWDAYS=Number of event-history days [default 14]: "
if not defined HWDAYS set "HWDAYS=14"
for /f "delims=0123456789" %%I in ("%HWDAYS%") do set "HWDAYS=14"
if %HWDAYS% LSS 1 set "HWDAYS=1"
if %HWDAYS% GTR 90 set "HWDAYS=90"
set "HW_ANALYZER=%~dp0HardwareAnalyzer.ps1"
if not exist "%HW_ANALYZER%" (
    echo.
    echo ERROR: HardwareAnalyzer.ps1 is missing.
    echo Extract the complete toolkit ZIP so all files remain together.
    call :Log "Hardware analyzer helper missing: %HW_ANALYZER%"
    call :FinishAction
    goto HardwareMenu
)
call :Log "Universal hardware analysis started for the last %HWDAYS% day(s)."
echo.
echo Collecting hardware inventory and events. This may take several minutes...
set "HW_SUMMARY="
for /f "usebackq delims=" %%I in (`powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%HW_ANALYZER%" -ReportRoot "%REPORTROOT%" -Days %HWDAYS%`) do set "HW_SUMMARY=%%I"
set "HW_RC=!errorlevel!"
call :LogResult "Universal hardware and firmware analysis" !HW_RC!
if not "!HW_RC!"=="0" (
    echo.
    echo Hardware analysis failed. Review the toolkit log.
    call :FinishAction
    goto HardwareMenu
)
if defined HW_SUMMARY (
    for %%I in ("!HW_SUMMARY!") do set "HW_REPORT_DIR=%%~dpI"
    call :Log "Hardware analysis summary created: !HW_SUMMARY!"
    echo.
    echo Hardware report completed:
    echo !HW_SUMMARY!
    start "" notepad.exe "!HW_SUMMARY!"
    if exist "!HW_REPORT_DIR!Hardware_Report.html" start "" "!HW_REPORT_DIR!Hardware_Report.html"
    start "" explorer.exe "!HW_REPORT_DIR!"
) else (
    echo.
    echo Analysis completed, but the summary path was not returned.
)
call :FinishAction
goto HardwareMenu

:OpenOemSupport
set "VENDOR_HELPER=%~dp0VendorSupport.ps1"
if not exist "%VENDOR_HELPER%" (
    echo ERROR: VendorSupport.ps1 is missing.
    call :FinishAction
    goto HardwareMenu
)
call :Log "Opening detected OEM or motherboard support page."
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%VENDOR_HELPER%" -Mode OEM
call :LogResult "Open detected OEM support page" !errorlevel!
timeout /t 1 >nul
goto HardwareMenu

:OpenGpuSupport
set "VENDOR_HELPER=%~dp0VendorSupport.ps1"
if not exist "%VENDOR_HELPER%" (
    echo ERROR: VendorSupport.ps1 is missing.
    call :FinishAction
    goto HardwareMenu
)
call :Log "Opening official CPU/chipset and GPU vendor support pages."
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%VENDOR_HELPER%" -Mode Silicon
call :LogResult "Open detected silicon vendor support pages" !errorlevel!
timeout /t 1 >nul
goto HardwareMenu

:ExportDriverBackup
cls
call :Banner
echo THIRD-PARTY DRIVER BACKUP
echo ================================================================
echo Exports non-inbox driver packages from the Windows Driver Store.
echo The backup can be large. It does not remove or change active drivers.
echo.
choice /C YN /N /M "Export all third-party drivers now? [Y/N]: "
if errorlevel 2 goto HardwareMenu
set "DRIVERBACKUP=%REPORTROOT%\%COMPUTERNAME%_%STAMP%_DriverBackup"
if not exist "%DRIVERBACKUP%" md "%DRIVERBACKUP%" >nul 2>&1
pnputil.exe /enum-drivers > "%DRIVERBACKUP%\DriverStore_Inventory.txt" 2>&1
pnputil.exe /export-driver * "%DRIVERBACKUP%" >> "%DRIVERBACKUP%\DriverExport_Log.txt" 2>&1
set "DRIVER_RC=!errorlevel!"
call :LogResult "Export third-party driver packages" !DRIVER_RC!
echo.
if "!DRIVER_RC!"=="0" (
    echo Driver backup completed:
    echo %DRIVERBACKUP%
    start "" explorer.exe "%DRIVERBACKUP%"
) else (
    echo Driver export reported an error. Review DriverExport_Log.txt.
)
call :FinishAction
goto HardwareMenu

:RescanHardware
cls
call :Banner
echo PLUG AND PLAY RESCAN AND DEVICE INVENTORY
echo ================================================================
set "PNPDIR=%REPORTROOT%\%COMPUTERNAME%_%STAMP%_PnPInventory"
if not exist "%PNPDIR%" md "%PNPDIR%" >nul 2>&1
pnputil.exe /enum-devices /connected /drivers > "%PNPDIR%\ConnectedDevices_Before.txt" 2>&1
pnputil.exe /scan-devices > "%PNPDIR%\ScanDevices_Result.txt" 2>&1
set "PNP_RC=!errorlevel!"
pnputil.exe /enum-devices /problem /drivers > "%PNPDIR%\ProblemDevices_After.txt" 2>&1
pnputil.exe /enum-devices /connected /drivers > "%PNPDIR%\ConnectedDevices_After.txt" 2>&1
call :LogResult "Plug and Play device rescan" !PNP_RC!
echo.
echo Device rescan completed. Inventory folder:
echo %PNPDIR%
start "" explorer.exe "%PNPDIR%"
call :FinishAction
goto HardwareMenu

:RestartToUefi
cls
call :Banner
echo RESTART INTO UEFI FIRMWARE SETTINGS
echo ================================================================
echo This immediately restarts the computer and requests the UEFI firmware
echo menu. It does not update or flash BIOS. Save all work first.
echo.
echo Before changing firmware settings, make sure the BitLocker recovery key
echo is backed up. Hardware and Secure Boot changes can trigger recovery.
echo.
choice /C YN /N /M "Restart into UEFI firmware now? [Y/N]: "
if errorlevel 2 goto HardwareMenu
call :Log "UEFI firmware restart requested by %USERNAME%."
shutdown.exe /r /fw /t 0
set "UEFI_RC=!errorlevel!"
call :LogResult "Restart into UEFI firmware" !UEFI_RC!
if not "!UEFI_RC!"=="0" (
    echo.
    echo Windows could not request the firmware menu. Use Settings,
    echo System, Recovery, Advanced startup, UEFI Firmware Settings.
    call :FinishAction
    goto HardwareMenu
)
exit /b

:OpenCrashDumpFolder
if not exist "%WINDIR%\Minidump" md "%WINDIR%\Minidump" >nul 2>&1
start "" explorer.exe "%WINDIR%\Minidump"
timeout /t 1 >nul
goto CrashDiagnosticsMenu

:DiagnosticPackage
cls
call :Banner
echo DIAGNOSTIC SUPPORT PACKAGE
echo ================================================================
echo Collects Windows, hardware, driver, network, service, update, disk,
echo Defender, device-error, and recent critical/error event information.
echo No passwords or browser data are intentionally collected.
echo.
choice /C YN /N /M "Create the diagnostic package? [Y/N]: "
if errorlevel 2 goto MainMenu

set "REPORTDIR=%REPORTROOT%\%COMPUTERNAME%_%STAMP%"
set "ZIPFILE=%REPORTROOT%\%COMPUTERNAME%_%STAMP%_Diagnostics.zip"
md "%REPORTDIR%" >nul 2>&1
call :Log "Diagnostic package collection started: %REPORTDIR%"

echo Collecting system information...
systeminfo.exe > "%REPORTDIR%\SystemInfo.txt" 2>&1
ver > "%REPORTDIR%\WindowsVersion.txt" 2>&1
whoami.exe /all > "%REPORTDIR%\UserSecurityContext.txt" 2>&1

echo Collecting driver and device information...
driverquery.exe /v /fo csv > "%REPORTDIR%\Drivers.csv" 2>&1
pnputil.exe /enum-drivers > "%REPORTDIR%\DriverPackages.txt" 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "Get-CimInstance Win32_PnPEntity ^| Where-Object Status -ne 'OK' ^| Select-Object Name,PNPClass,Status,ConfigManagerErrorCode,DeviceID ^| Format-List" ^
  > "%REPORTDIR%\DevicesWithErrors.txt" 2>&1

echo Collecting storage information...
chkdsk.exe %SystemDrive% > "%REPORTDIR%\CHKDSK_Status.txt" 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "Get-CimInstance Win32_LogicalDisk ^| Select-Object DeviceID,VolumeName,FileSystem,DriveType,Size,FreeSpace ^| Format-Table -AutoSize" ^
  > "%REPORTDIR%\LogicalDisks.txt" 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "if(Get-Command Get-PhysicalDisk -ErrorAction SilentlyContinue){ Get-PhysicalDisk ^| Select-Object FriendlyName,SerialNumber,MediaType,HealthStatus,OperationalStatus,Size ^| Format-Table -AutoSize }" ^
  > "%REPORTDIR%\PhysicalDisks.txt" 2>&1

echo Collecting network information...
ipconfig.exe /all > "%REPORTDIR%\IPConfig.txt" 2>&1
route.exe print > "%REPORTDIR%\Routes.txt" 2>&1
arp.exe -a > "%REPORTDIR%\ARP.txt" 2>&1
netstat.exe -abno > "%REPORTDIR%\Netstat.txt" 2>&1
netsh.exe winhttp show proxy > "%REPORTDIR%\WinHTTP_Proxy.txt" 2>&1

echo Collecting services, processes, and updates...
sc.exe query type= service state= all > "%REPORTDIR%\Services.txt" 2>&1
tasklist.exe /svc > "%REPORTDIR%\ProcessesAndServices.txt" 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "Get-HotFix ^| Sort-Object InstalledOn -Descending ^| Format-Table -AutoSize" ^
  > "%REPORTDIR%\InstalledUpdates.txt" 2>&1

echo Collecting Windows health and security status...
dism.exe /Online /Cleanup-Image /CheckHealth > "%REPORTDIR%\DISM_CheckHealth.txt" 2>&1
sfc.exe /verifyonly > "%REPORTDIR%\SFC_VerifyOnly.txt" 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "if(Get-Command Get-MpComputerStatus -ErrorAction SilentlyContinue){ Get-MpComputerStatus ^| Format-List * }" ^
  > "%REPORTDIR%\DefenderStatus.txt" 2>&1

echo Collecting recent critical and error events...
wevtutil.exe qe System /q:"*[System[(Level=1 or Level=2)]]" /c:100 /rd:true /f:text > "%REPORTDIR%\System_Critical_Error_Events.txt" 2>&1
wevtutil.exe qe Application /q:"*[System[(Level=1 or Level=2)]]" /c:100 /rd:true /f:text > "%REPORTDIR%\Application_Critical_Error_Events.txt" 2>&1

echo Creating ZIP archive...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "Compress-Archive -LiteralPath '%REPORTDIR%' -DestinationPath '%ZIPFILE%' -Force"
call :LogResult "Create diagnostic ZIP" !errorlevel!
call :Log "Diagnostic package completed: %ZIPFILE%"

echo.
echo Diagnostic package created:
echo %ZIPFILE%
call :FinishAction
goto MainMenu


:AccountRecoveryMenu
cls
call :Banner
echo SAFE PASSWORD, ACCOUNT, AND BITLOCKER RECOVERY
echo ================================================================
echo This menu uses supported Windows and Microsoft recovery methods.
echo It does NOT edit the offline SAM database, bypass authentication,
echo defeat BitLocker, or install boot-time password-cracking tools.
echo.
echo  1. Create account and BitLocker recovery report [No passwords]
echo  2. Open Microsoft account password reset
echo  3. Open work or school password reset
echo  4. Open Windows Sign-in options
echo  5. Open Local Users and Groups / Computer Management
echo  6. Create a local-account password-reset USB [Preventive]
echo  7. BitLocker recovery and key-backup tools
echo  8. Authorized Windows LAPS retrieval [AD permissions required]
echo  9. YellowKey / WinRE defensive status check [No exploit]
echo  R. Open Reset this PC recovery settings
echo  A. Restart into Advanced Startup [BitLocker key may be required]
echo  0. Return to main menu
echo.
set "ACCOUNTCHOICE="
set /p "ACCOUNTCHOICE=Select an option: "
if "%ACCOUNTCHOICE%"=="1" goto CreateAccountRecoveryReport
if "%ACCOUNTCHOICE%"=="2" goto OpenMicrosoftPasswordReset
if "%ACCOUNTCHOICE%"=="3" goto OpenWorkSchoolPasswordReset
if "%ACCOUNTCHOICE%"=="4" goto OpenSigninOptions
if "%ACCOUNTCHOICE%"=="5" goto OpenLocalAccountManagement
if "%ACCOUNTCHOICE%"=="6" goto CreatePasswordResetDisk
if "%ACCOUNTCHOICE%"=="7" goto BitLockerRecoveryMenu
if "%ACCOUNTCHOICE%"=="8" goto AuthorizedLapsRetrieval
if "%ACCOUNTCHOICE%"=="9" goto YellowKeyDefensiveCheck
if /I "%ACCOUNTCHOICE%"=="R" goto OpenResetThisPc
if /I "%ACCOUNTCHOICE%"=="A" goto RestartAdvancedStartup
if "%ACCOUNTCHOICE%"=="0" goto MainMenu
echo.
echo Invalid selection.
timeout /t 2 >nul
goto AccountRecoveryMenu

:CreateAccountRecoveryReport
cls
call :Banner
echo ACCOUNT AND BITLOCKER RECOVERY REPORT
echo ================================================================
echo The report inventories account type, join state, local users, local
echo administrators, BitLocker status, protector IDs, TPM, Secure Boot,
echo WinRE, LAPS readiness, and possible saved key-file locations.
echo.
echo It intentionally does NOT export passwords or BitLocker recovery keys.
echo.
set "RECOVERY_HELPER=%~dp0RecoveryAssistant.ps1"
if not exist "%RECOVERY_HELPER%" (
    echo ERROR: RecoveryAssistant.ps1 is missing.
    echo Extract the complete toolkit ZIP so all files remain together.
    call :Log "Recovery helper missing: %RECOVERY_HELPER%"
    call :FinishAction
    goto AccountRecoveryMenu
)
call :Log "Account and BitLocker recovery report started."
set "RECOVERY_SUMMARY="
for /f "usebackq delims=" %%I in (`powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%RECOVERY_HELPER%" -ReportRoot "%REPORTROOT%"`) do set "RECOVERY_SUMMARY=%%I"
set "RECOVERY_RC=!errorlevel!"
call :LogResult "Account and BitLocker recovery report" !RECOVERY_RC!
if not "!RECOVERY_RC!"=="0" goto AccountRecoveryReportFailed
if not defined RECOVERY_SUMMARY goto AccountRecoveryReportFailed
echo.
echo Recovery report created:
echo !RECOVERY_SUMMARY!
for %%I in ("!RECOVERY_SUMMARY!") do set "RECOVERY_REPORT_DIR=%%~dpI"
start "" notepad.exe "!RECOVERY_SUMMARY!"
start "" explorer.exe "!RECOVERY_REPORT_DIR!"
goto AccountRecoveryReportDone

:AccountRecoveryReportFailed
echo.
echo Recovery report failed. Review the toolkit log.

:AccountRecoveryReportDone
call :FinishAction
goto AccountRecoveryMenu

:OpenMicrosoftPasswordReset
call :Log "Opening official Microsoft account password reset page."
start "" "https://account.live.com/password/reset"
timeout /t 1 >nul
goto AccountRecoveryMenu

:OpenWorkSchoolPasswordReset
call :Log "Opening official work or school password reset page."
start "" "https://passwordreset.microsoftonline.com/"
timeout /t 1 >nul
goto AccountRecoveryMenu

:OpenSigninOptions
call :Log "Opening Windows Sign-in options."
start "" ms-settings:signinoptions
timeout /t 1 >nul
goto AccountRecoveryMenu

:OpenLocalAccountManagement
call :Log "Opening local account management."
start "" compmgmt.msc
if errorlevel 1 start "" netplwiz.exe
timeout /t 1 >nul
goto AccountRecoveryMenu

:CreatePasswordResetDisk
cls
call :Banner
echo CREATE LOCAL-ACCOUNT PASSWORD-RESET USB
echo ================================================================
echo This is a PREVENTIVE tool for the currently signed-in local account.
echo It does not recover a password after the fact unless the reset disk was
echo created before the password was forgotten. Insert a USB drive first.
echo.
echo Microsoft and work/school accounts use online identity recovery instead.
echo.
choice /C YN /N /M "Launch the password-reset disk wizard? [Y/N]: "
if errorlevel 2 goto AccountRecoveryMenu
call :Log "Local-account password-reset disk wizard launched."
rundll32.exe keymgr.dll,PRShowSaveWizardExW
call :LogResult "Launch password-reset disk wizard" !errorlevel!
call :FinishAction
goto AccountRecoveryMenu

:BitLockerRecoveryMenu
cls
call :Banner
echo BITLOCKER RECOVERY AND KEY-BACKUP TOOLS
echo ================================================================
echo  1. Show BitLocker status and protector IDs [No recovery passwords]
echo  2. Open Manage BitLocker to back up a recovery key
echo  3. Open personal Microsoft-account recovery keys
echo  4. Open work or school recovery keys
echo  5. Search approved locations for saved BitLocker key files [Paths only]
echo  0. Return to password-recovery menu
echo.
set "BITCHOICE="
set /p "BITCHOICE=Select an option: "
if "%BITCHOICE%"=="1" goto ShowBitLockerIdentifiers
if "%BITCHOICE%"=="2" (
    call :Log "Opening Manage BitLocker."
    start "" control.exe /name Microsoft.BitLockerDriveEncryption
    timeout /t 1 >nul
    goto BitLockerRecoveryMenu
)
if "%BITCHOICE%"=="3" (
    call :Log "Opening personal Microsoft account BitLocker recovery page."
    start "" "https://aka.ms/myrecoverykey"
    timeout /t 1 >nul
    goto BitLockerRecoveryMenu
)
if "%BITCHOICE%"=="4" (
    call :Log "Opening work or school BitLocker recovery page."
    start "" "https://aka.ms/aadrecoverykey"
    timeout /t 1 >nul
    goto BitLockerRecoveryMenu
)
if "%BITCHOICE%"=="5" goto CreateAccountRecoveryReport
if "%BITCHOICE%"=="0" goto AccountRecoveryMenu
echo Invalid selection.
timeout /t 2 >nul
goto BitLockerRecoveryMenu

:ShowBitLockerIdentifiers
cls
call :Banner
echo BITLOCKER STATUS AND KEY-PROTECTOR IDENTIFIERS
echo ================================================================
echo Use the recovery-key ID to match the correct authorized 48-digit key.
echo The command below does not display or export recovery passwords.
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "if(Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue){ foreach($v in Get-BitLockerVolume){ Write-Host ('Volume: ' + $v.MountPoint); Write-Host ('Protection: ' + $v.ProtectionStatus + '  Status: ' + $v.VolumeStatus); $rows=@(foreach($k in @($v.KeyProtector)){ [pscustomobject]@{Type=$k.KeyProtectorType;KeyProtectorId=$k.KeyProtectorId} }); $rows ^| Format-Table -AutoSize; Write-Host '' } } else { manage-bde.exe -status; manage-bde.exe -protectors -get $env:SystemDrive }"
call :LogResult "Display BitLocker status and protector IDs" !errorlevel!
call :FinishAction
goto BitLockerRecoveryMenu

:AuthorizedLapsRetrieval
cls
call :Banner
echo AUTHORIZED WINDOWS LAPS RETRIEVAL
echo ================================================================
echo This option queries Active Directory using your existing permissions.
echo It cannot bypass AD permissions. The password is shown only on screen
echo and is not written to the toolkit log or recovery report.
echo.
echo Use this only for a company-owned or otherwise authorized computer.
echo Close the window or clear the screen immediately after use.
echo.
set "LAPS_ACK="
set /p "LAPS_ACK=Type AUTHORIZED to continue: "
if /I not "%LAPS_ACK%"=="AUTHORIZED" goto AccountRecoveryMenu
set "LAPS_COMPUTER="
set /p "LAPS_COMPUTER=Enter the AD computer name: "
if not defined LAPS_COMPUTER goto AccountRecoveryMenu
set "WRT_LAPS_COMPUTER=%LAPS_COMPUTER%"
set "LAPS_HELPER=%~dp0LapsRetrieval.ps1"
if not exist "%LAPS_HELPER%" (
    echo ERROR: LapsRetrieval.ps1 is missing.
    call :FinishAction
    goto AccountRecoveryMenu
)
call :Log "Authorized LAPS retrieval attempted for an AD computer. Password output was not logged."
start "Authorized Windows LAPS Retrieval" /wait powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%LAPS_HELPER%" -ComputerName "%LAPS_COMPUTER%"
set "LAPS_RC=!errorlevel!"
call :LogResult "Authorized LAPS retrieval command" !LAPS_RC!
set "WRT_LAPS_COMPUTER="
cls
goto AccountRecoveryMenu

:YellowKeyDefensiveCheck
cls
call :Banner
echo YELLOWKEY / BITLOCKER DEFENSIVE STATUS CHECK
echo ================================================================
echo YellowKey is a disclosed BitLocker/WinRE vulnerability, not a recovery
echo utility. This toolkit will not include the bypass or proof-of-concept.
echo.
echo This defensive check saves the Windows build, installed hotfixes,
echo WinRE state, BitLocker status, TPM, and Secure Boot information, then
echo opens Microsoft's official CVE page and Windows Update.
echo.
choice /C YN /N /M "Run the defensive status collection? [Y/N]: "
if errorlevel 2 goto AccountRecoveryMenu
set "YELLOWDIR=%REPORTROOT%\%COMPUTERNAME%_%STAMP%_YellowKey_Defensive_Check"
if not exist "%YELLOWDIR%" md "%YELLOWDIR%" >nul 2>&1
systeminfo.exe > "%YELLOWDIR%\SystemInfo.txt" 2>&1
reagentc.exe /info > "%YELLOWDIR%\WinRE_Status.txt" 2>&1
manage-bde.exe -status > "%YELLOWDIR%\BitLocker_Status.txt" 2>&1
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "Get-HotFix ^| Sort-Object InstalledOn -Descending ^| Select HotFixID,Description,InstalledBy,InstalledOn ^| Export-Csv -NoTypeInformation -Encoding UTF8 -LiteralPath '%YELLOWDIR%\Installed_Hotfixes.csv'; try{Get-Tpm ^| Format-List * ^| Out-File -Encoding UTF8 -Width 240 -LiteralPath '%YELLOWDIR%\TPM_Status.txt'}catch{}; try{Confirm-SecureBootUEFI ^| Out-File -Encoding UTF8 -LiteralPath '%YELLOWDIR%\SecureBoot_Status.txt'}catch{$_.Exception.Message ^| Out-File -Encoding UTF8 -LiteralPath '%YELLOWDIR%\SecureBoot_Status.txt'}"
call :LogResult "YellowKey defensive status collection" !errorlevel!
call :Log "YellowKey defensive report created: %YELLOWDIR%"
start "" "https://msrc.microsoft.com/update-guide/vulnerability/CVE-2026-45585"
start "" ms-settings:windowsupdate
start "" explorer.exe "%YELLOWDIR%"
echo.
echo Do not assume patch status from the report alone. Compare the installed
echo build and updates with Microsoft's current CVE guidance.
call :FinishAction
goto AccountRecoveryMenu

:OpenResetThisPc
cls
call :Banner
echo RESET THIS PC
echo ================================================================
echo Back up files first. Confirm the BitLocker recovery key is available.
echo Keep my files preserves personal files but removes installed apps and
echo resets many settings. Review every screen before starting the reset.
echo.
choice /C YN /N /M "Open Windows Recovery settings? [Y/N]: "
if errorlevel 2 goto AccountRecoveryMenu
call :Log "Opening Reset this PC recovery settings."
start "" ms-settings:recovery
timeout /t 1 >nul
goto AccountRecoveryMenu

:RestartAdvancedStartup
cls
call :Banner
echo RESTART INTO ADVANCED STARTUP
echo ================================================================
echo Save all work. An encrypted device may request its BitLocker recovery
echo key before allowing recovery operations.
echo.
choice /C YN /N /M "Restart into Advanced Startup now? [Y/N]: "
if errorlevel 2 goto AccountRecoveryMenu
call :Log "Advanced Startup restart requested by %USERNAME%."
shutdown.exe /r /o /t 0
set "ADV_RC=!errorlevel!"
call :LogResult "Restart into Advanced Startup" !ADV_RC!
if not "!ADV_RC!"=="0" (
    echo Windows could not start Advanced Startup.
    call :FinishAction
    goto AccountRecoveryMenu
)
exit /b

:RecoveryTools
cls
call :Banner
echo WINDOWS RECOVERY TOOLS
echo ================================================================
echo  1. System Restore
echo  2. Windows Memory Diagnostic
echo  3. Event Viewer
echo  4. Reliability Monitor
echo  5. Windows Recovery Settings
echo  6. System Configuration
echo  0. Return to main menu
echo.
set "RECOVERYCHOICE="
set /p "RECOVERYCHOICE=Select an option: "
if "%RECOVERYCHOICE%"=="1" start "" rstrui.exe
if "%RECOVERYCHOICE%"=="2" start "" mdsched.exe
if "%RECOVERYCHOICE%"=="3" start "" eventvwr.msc
if "%RECOVERYCHOICE%"=="4" start "" perfmon.exe /rel
if "%RECOVERYCHOICE%"=="5" start "" ms-settings:recovery
if "%RECOVERYCHOICE%"=="6" start "" msconfig.exe
if "%RECOVERYCHOICE%"=="0" goto MainMenu
if not "%RECOVERYCHOICE%"=="0" timeout /t 1 >nul
goto RecoveryTools

:CreateRestorePoint
echo.
echo Attempting to create a System Restore point...
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "try { Checkpoint-Computer -Description 'Before Windows Repair Toolkit' -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop; Write-Host 'Restore point created.'; exit 0 } catch { Write-Warning $_.Exception.Message; exit 1 }"
call :LogResult "Create System Restore point" !errorlevel!
exit /b

:PhysicalDiskHealth
echo.
echo Physical disk health summary:
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command ^
  "if(Get-Command Get-PhysicalDisk -ErrorAction SilentlyContinue){ Get-PhysicalDisk ^| Select-Object FriendlyName,MediaType,HealthStatus,OperationalStatus,@{N='SizeGB';E={[math]::Round($_.Size/1GB,1)}} ^| Format-Table -AutoSize } else { Write-Host 'Get-PhysicalDisk is unavailable on this system.' }"
call :LogResult "Physical disk health query" !errorlevel!
exit /b

:RunCommand
set "ACTION=%~1"
shift
echo.
echo ----------------------------------------------------------------
echo %ACTION%
echo ----------------------------------------------------------------
call :Log "%ACTION% started."
%1 %2 %3 %4 %5 %6 %7 %8 %9
set "COMMANDRC=!errorlevel!"
call :LogResult "%ACTION%" !COMMANDRC!
exit /b !COMMANDRC!

:StopService
set "SERVICENAME=%~1"
echo Stopping %SERVICENAME%...
net stop "%SERVICENAME%" >nul 2>&1
call :LogResult "Stop service %SERVICENAME%" !errorlevel!
exit /b

:StartService
set "SERVICENAME=%~1"
echo Starting %SERVICENAME%...
net start "%SERVICENAME%" >nul 2>&1
call :LogResult "Start service %SERVICENAME%" !errorlevel!
exit /b

:LogResult
set "RESULTNAME=%~1"
set "RESULTCODE=%~2"
if "%RESULTCODE%"=="0" (
    call :Log "%RESULTNAME% completed successfully. Exit code: %RESULTCODE%"
) else (
    call :Log "%RESULTNAME% returned exit code %RESULTCODE%. Review console output and Windows logs."
)
exit /b

:Log
>>"%LOGFILE%" echo [%date% %time%] %~1
exit /b

:FinishAction
echo.
echo ================================================================
echo Run log: %LOGFILE%
echo ================================================================
pause
exit /b

:Banner
echo ================================================================
echo                 WINDOWS REPAIR TOOLKIT v2.1
echo ================================================================
echo Computer: %COMPUTERNAME%     User: %USERNAME%
echo Log: %LOGFILE%
echo ================================================================
echo.
exit /b

:ExitTool
call :Log "Toolkit closed by user."
cls
call :Banner
echo Toolkit closed. No repair tool replaces a verified backup.
echo.
timeout /t 2 >nul
endlocal
exit /b
