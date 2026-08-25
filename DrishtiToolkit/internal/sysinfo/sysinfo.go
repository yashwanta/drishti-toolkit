// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

// Package sysinfo answers questions about the machine the toolkit is running
// on: are we elevated, where should data live, what host is this.
package sysinfo

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"drishti/toolkit/internal/procattr"
	"drishti/toolkit/internal/schema"
)

// IsElevated reports whether the process holds administrative rights.
//
// The check is deliberately behavioural rather than token-based: it attempts a
// write into a location only administrators can write to. Token group checks
// via syscall are cleaner but need cgo-free Windows API bindings and behave
// inconsistently under UAC split tokens, whereas this answers the question the
// toolkit actually cares about — "can we do administrative work".
func IsElevated() bool {
	if runtime.GOOS != "windows" {
		return os.Geteuid() == 0
	}

	root := os.Getenv("SystemRoot")
	if root == "" {
		root = `C:\Windows`
	}
	probe := filepath.Join(root, "System32", "config", "drishti-elevation-probe.tmp")

	f, err := os.OpenFile(probe, os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return false
	}
	f.Close()
	os.Remove(probe)
	return true
}

// RelaunchElevated restarts the current executable with an elevation prompt
// and returns once the request has been made. The caller should exit
// immediately afterwards: two copies of a repair tool running at once is a way
// to corrupt something.
func RelaunchElevated(args []string) error {
	exe, err := os.Executable()
	if err != nil {
		return err
	}

	// Start-Process -Verb RunAs is the only elevation path that works without
	// linking against shell32, and it is available on every target system.
	quoted := make([]string, 0, len(args))
	for _, a := range args {
		quoted = append(quoted, "'"+strings.ReplaceAll(a, "'", "''")+"'")
	}

	psArgs := []string{
		"-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command",
		"Start-Process -FilePath '" + strings.ReplaceAll(exe, "'", "''") + "' -Verb RunAs",
	}
	if len(quoted) > 0 {
		psArgs[len(psArgs)-1] += " -ArgumentList " + strings.Join(quoted, ",")
	}

	// Run, not Start. Start reports success as soon as PowerShell launches,
	// which is before the user has answered the UAC prompt — so a declined
	// prompt looked like a successful relaunch and the caller exited, making
	// the application appear to vanish. Start-Process throws when elevation is
	// refused, so waiting for PowerShell to exit surfaces that as an error.
	//
	// This waits only for the short-lived PowerShell process, not for the
	// elevated application it spawns.
	//
	// -WindowStyle Hidden governs the window PowerShell itself would show; it
	// does not stop a console being allocated, which flashes a black box on the
	// way to the UAC prompt. CREATE_NO_WINDOW does. The UAC dialog is drawn by
	// the consent UI on its own desktop and is unaffected.
	relaunch := exec.Command("powershell.exe", psArgs...)
	procattr.Hide(relaunch)
	if err := relaunch.Run(); err != nil {
		return fmt.Errorf("elevation request was refused or failed: %w", err)
	}
	return nil
}

// DataDir is where reports, logs and the rollback ledger live.
//
// Portable mode is the default: if a writable "Data" directory can be created
// next to the executable, use it, so a technician's USB stick carries its own
// history and leaves nothing behind on the customer machine. Only when the
// executable sits on read-only media do we fall back to ProgramData.
func DataDir() string {
	if exe, err := os.Executable(); err == nil {
		portable := filepath.Join(filepath.Dir(exe), "Data")
		if err := os.MkdirAll(portable, 0o755); err == nil && isWritable(portable) {
			return portable
		}
	}

	base := os.Getenv("ProgramData")
	if base == "" {
		base = os.TempDir()
	}
	dir := filepath.Join(base, "DrishtiToolkit")
	os.MkdirAll(dir, 0o755)
	return dir
}

// EnginesDir locates the PowerShell engines relative to the executable.
func EnginesDir() string {
	if exe, err := os.Executable(); err == nil {
		candidate := filepath.Join(filepath.Dir(exe), "engines")
		if _, err := os.Stat(candidate); err == nil {
			return candidate
		}
	}
	// Development fallback: running via `go run` or `wails dev` from the
	// project root.
	if wd, err := os.Getwd(); err == nil {
		candidate := filepath.Join(wd, "engines")
		if _, err := os.Stat(candidate); err == nil {
			return candidate
		}
	}
	return "engines"
}

// ToolsDir locates the standalone tools folder relative to the executable,
// mirroring EnginesDir. Used by the in-app deep uninstaller to find
// Deep-Uninstall.ps1.
func ToolsDir() string {
	if exe, err := os.Executable(); err == nil {
		candidate := filepath.Join(filepath.Dir(exe), "tools")
		if _, err := os.Stat(candidate); err == nil {
			return candidate
		}
	}
	if wd, err := os.Getwd(); err == nil {
		candidate := filepath.Join(wd, "tools")
		if _, err := os.Stat(candidate); err == nil {
			return candidate
		}
	}
	return "tools"
}

func isWritable(dir string) bool {
	probe := filepath.Join(dir, ".write-probe")
	f, err := os.OpenFile(probe, os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return false
	}
	f.Close()
	os.Remove(probe)
	return true
}

// Host collects identifying facts about the current machine for the report
// header. It is intentionally cheap and dependency-free — the Hardware engine
// does the thorough version.
func Host() schema.HostInfo {
	name, _ := os.Hostname()
	user := os.Getenv("USERNAME")
	if user == "" {
		user = os.Getenv("USER")
	}
	domain := os.Getenv("USERDOMAIN")
	if strings.EqualFold(domain, name) {
		// USERDOMAIN mirrors the machine name on workgroup systems; reporting
		// it as a domain would be misleading.
		domain = ""
	}

	return schema.HostInfo{
		ComputerName: name,
		Domain:       domain,
		CollectedBy:  user,
		Elevated:     IsElevated(),
	}
}

// IsPortable reports whether the toolkit is running from removable or
// self-contained media rather than an installed location.
func IsPortable() bool {
	exe, err := os.Executable()
	if err != nil {
		return false
	}
	programFiles := os.Getenv("ProgramFiles")
	if programFiles == "" {
		return true
	}
	return !strings.HasPrefix(strings.ToLower(exe), strings.ToLower(programFiles))
}

// Now returns UTC time, centralised so reports never mix local and UTC stamps.
func Now() time.Time { return time.Now().UTC() }
