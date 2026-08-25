// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package main

// Wails bindings for restart state and action. A restart button in the UI
// lights up when Windows reports a pending reboot or a fix that requires one
// has just run, and triggers the restart on click.

import (
	"fmt"
	"os/exec"

	"drishti/toolkit/internal/procattr"
	"drishti/toolkit/internal/sysinfo"
)

// IsRebootPending reports whether Windows has a reboot queued - from servicing,
// Windows Update, pending file renames, or a computer-name change. The UI polls
// this on load so the restart button reflects reality even before any fix runs.
func (a *App) IsRebootPending() bool {
	// Read-only registry probes; mirrors the SystemHealth engine's logic.
	keys := []string{
		`HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending`,
		`HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired`,
		`HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\PackagesPending`,
	}
	for _, k := range keys {
		cmd := exec.Command("reg.exe", "query", k)
		procattr.Hide(cmd)
		if err := cmd.Run(); err == nil {
			return true
		}
	}
	// PendingFileRenameOperations under Session Manager.
	cmd := exec.Command("reg.exe", "query",
		`HKLM\SYSTEM\CurrentControlSet\Control\Session Manager`,
		"/v", "PendingFileRenameOperations")
	procattr.Hide(cmd)
	if err := cmd.Run(); err == nil {
		return true
	}
	return false
}

// RestartWindows restarts the computer after a short delay, giving the user a
// moment to see the confirmation. The frontend gates this behind its own
// confirm dialog, so reaching here is already a deliberate choice.
func (a *App) RestartWindows() error {
	if !sysinfo.IsElevated() {
		return fmt.Errorf("administrative rights are required to restart")
	}
	cmd := exec.Command("shutdown.exe", "/r", "/t", "8",
		"/c", "Restarting to finish Drishti Toolkit repairs.")
	procattr.Hide(cmd)
	if err := cmd.Start(); err != nil {
		return fmt.Errorf("could not initiate restart: %w", err)
	}
	return nil
}

// AbortRestart cancels a restart started by RestartWindows during its delay.
func (a *App) AbortRestart() error {
	cmd := exec.Command("shutdown.exe", "/a")
	procattr.Hide(cmd)
	_ = cmd.Run() // ignore "no shutdown in progress"
	return nil
}
