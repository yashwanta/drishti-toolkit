/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 */

package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"drishti/toolkit/internal/procattr"
	"drishti/toolkit/internal/sysinfo"
)

// RunRepairChain writes a repair batch script and launches it in a NEW, VISIBLE,
// elevated console window so the technician can watch each command run live.
//
// Everywhere else the toolkit hides its consoles. This one is deliberately the
// opposite: SFC, DISM and chkdsk each print their own native progress, and a
// live console is the clearest possible proof that a 10-20 minute repair is
// actually working. The in-app path can only show an elapsed clock; this shows
// the real thing.
//
// The sequence, in order, is exactly the technician's standard repair chain:
//
//	sfc /scannow
//	dism /online /cleanup-image /checkhealth
//	DISM /Online /Cleanup-Image /ScanHealth
//	DISM /Online /Cleanup-Image /RestoreHealth
//	chkdsk %SystemDrive% /r   (only when includeChkdsk; offered, then scheduled at reboot)
func (a *App) RunRepairChain(includeChkdsk bool) error {
	batch := buildRepairBatch(includeChkdsk)

	path := filepath.Join(sysinfo.DataDir(), "Repair-Chain.bat")
	if err := os.WriteFile(path, []byte(batch), 0o644); err != nil {
		return fmt.Errorf("could not write repair script: %w", err)
	}

	return launchConsoleBatch(path)
}

// launchConsoleBatch opens a batch file in a NEW, VISIBLE, elevated console
// window and returns immediately. Shared by the Repair Chain and the targeted
// Disk Repair: both want a console the technician can watch.
//
// Start-Process -Verb RunAs elevates whether or not the toolkit is already
// elevated (Windows skips the prompt when the parent is elevated). The launcher
// PowerShell is hidden; the cmd window it opens is NOT. Start (not Run): the
// work runs on its own and the toolkit does not block on it.
func launchConsoleBatch(batchPath string) error {
	psCmd := "Start-Process -FilePath 'cmd.exe' -ArgumentList '/k','\"" + batchPath + "\"' -Verb RunAs"
	launcher := exec.Command("powershell.exe",
		"-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", psCmd)
	procattr.Hide(launcher)
	if err := launcher.Start(); err != nil {
		return fmt.Errorf("could not open the console window: %w", err)
	}
	return nil
}

// buildRepairBatch renders the CRLF batch script for the repair chain. Kept as a
// pure function so its output is easy to reason about and test.
func buildRepairBatch(includeChkdsk bool) string {
	var b strings.Builder
	w := func(s string) { b.WriteString(s); b.WriteString("\r\n") }

	total := "4"
	if includeChkdsk {
		total = "5"
	}

	w("@echo off")
	w("setlocal")
	w("title Drishti Repair Chain  -  Lexington PC Clinic")
	w("color 0B")
	w("echo ============================================================")
	w("echo   DRISHTI WINDOWS REPAIR TOOLKIT   -   System Repair Chain")
	w("echo   Lexington PC Clinic      www.drishtinoc.com")
	w("echo ============================================================")
	w("echo   Keep this window open. Each step prints its own progress.")
	w("echo   Total run time is often 10-20 minutes. That is normal.")
	w("echo.")

	// Refuse to run unelevated: every command here needs admin and would fail
	// halfway with confusing "Access is denied" noise otherwise.
	w("net session >nul 2>&1")
	w("if %errorlevel% neq 0 (")
	w("  echo   [!] This window is NOT running as Administrator.")
	w("  echo       Relaunch the Drishti Toolkit elevated, then try again.")
	w("  echo.")
	w("  pause")
	w("  exit /b 1")
	w(")")

	step := func(n, title, cmd string) {
		w("echo.")
		w("echo ------------------------------------------------------------")
		w(fmt.Sprintf("echo   [%s/%s]  %s", n, total, title))
		w("echo ------------------------------------------------------------")
		w(cmd)
	}

	step("1", "SFC  -  scan and repair protected system files", "sfc /scannow")
	step("2", "DISM CheckHealth  -  quick corruption flag check", "dism /online /cleanup-image /checkhealth")
	step("3", "DISM ScanHealth  -  deeper component-store scan", "DISM /Online /Cleanup-Image /ScanHealth")
	step("4", "DISM RestoreHealth  -  repair from Windows Update", "DISM /Online /Cleanup-Image /RestoreHealth")

	if includeChkdsk {
		w("echo.")
		w("echo ------------------------------------------------------------")
		w("echo   [5/5]  CHKDSK /R  -  full disk surface scan")
		w("echo ------------------------------------------------------------")
		w("echo   CHKDSK /R cannot lock the system drive while Windows is")
		w("echo   running, so it is scheduled for the NEXT RESTART.")
		w("echo.")
		w("choice /C YN /M \"Schedule CHKDSK /R on %SystemDrive% at next restart\"")
		w("if errorlevel 2 goto afterchk")
		w("chkdsk %SystemDrive% /r")
		w(":afterchk")
	}

	w("echo.")
	w("echo this is a dummy line")
	w("echo.")
	w("echo ============================================================")
	w("echo   Repair chain complete.")
	w("echo   If RestoreHealth repaired anything, run SFC once more.")
	w("echo   A restart is recommended to finish.")
	w("echo ============================================================")
	w("echo.")
	w("pause")
	return b.String()
}
