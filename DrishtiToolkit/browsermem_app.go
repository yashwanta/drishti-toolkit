// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package main

// Wails bindings for the Browser Memory Diagnostic.
//
// This is read-only by design: it reports process/memory facts and opens
// native Windows or browser UI (Task Manager, chrome://settings/performance,
// etc.) so the technician — or the machine's owner — decides what to do
// about it. Nothing here terminates a process, edits the hosts file, writes
// a firewall rule, installs/removes an extension, or changes a browser
// policy. See internal/browsermem's package doc for why: this tool explains
// what's using memory and points at the browser's own controls, it doesn't
// act on the technician's behalf.
//
// It also never requires elevation — a Standard user can see exactly as much
// about their own browser's memory use as an administrator can.

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"time"

	"github.com/wailsapp/wails/v2/pkg/runtime"

	"drishti/toolkit/internal/browsermem"
)

// ScanBrowserMemory runs one collection + analysis pass. Typically well
// under a second (a couple of CIM queries), so this returns synchronously
// rather than streaming — Wails already dispatches the call on its own
// goroutine, so the UI thread is never blocked waiting for it.
func (a *App) ScanBrowserMemory() (*browsermem.Report, error) {
	system, samples, warnings, err := browsermem.Collect(a.ctx)
	if err != nil {
		return nil, err
	}
	report := browsermem.BuildReport(system, samples, warnings)

	if a.log != nil {
		a.log.Write("browsermem.scan", "", "Browser memory scan", map[string]any{
			"status":        string(report.Status),
			"browsers":      len(report.Browsers),
			"combinedBytes": report.CombinedBrowserBytes,
			"warnings":      len(report.Warnings),
		})
	}
	return &report, nil
}

// CopyDiagnosticReport puts the given text (built client-side from the last
// scan) onto the system clipboard.
func (a *App) CopyDiagnosticReport(text string) error {
	return runtime.ClipboardSetText(a.ctx, text)
}

// ExportBrowserMemoryReport writes the given report text to a timestamped
// file under the toolkit's own reports folder and returns the path.
func (a *App) ExportBrowserMemoryReport(text string) (string, error) {
	dir := filepath.Join(a.dataDir, "reports")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", fmt.Errorf("create reports directory: %w", err)
	}
	name := fmt.Sprintf("browser-memory-%s.txt", time.Now().Format("20060102-150405"))
	path := filepath.Join(dir, name)
	if err := os.WriteFile(path, []byte(text), 0o644); err != nil {
		return "", fmt.Errorf("write report: %w", err)
	}
	if a.log != nil {
		a.log.Write("browsermem.export", "", "Browser memory report exported", map[string]any{"path": path})
	}
	return path, nil
}

// The following open native Windows/browser UI by a fixed, literal
// destination only — never a caller-supplied string — so there is no path by
// which frontend input could reach a shell or become a command-injection
// vector. explorer.exe is used rather than cmd.exe's `start` because it takes
// its argument as a single literal parameter with no further re-parsing.

func (a *App) OpenTaskManager() error {
	return exec.Command("taskmgr.exe").Start()
}

func (a *App) OpenChromePerformanceSettings() error {
	return openURL("chrome://settings/performance")
}

func (a *App) OpenEdgePerformanceSettings() error {
	return openURL("edge://settings/system")
}

func (a *App) OpenChromeExtensions() error {
	return openURL("chrome://extensions")
}

func (a *App) OpenEdgeExtensions() error {
	return openURL("edge://extensions")
}

func openURL(url string) error {
	return exec.Command("explorer.exe", url).Start()
}
