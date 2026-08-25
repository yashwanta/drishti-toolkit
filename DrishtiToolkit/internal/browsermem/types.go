// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

// Package browsermem implements the Browser Memory Diagnostic: how much of
// the machine's RAM Chrome, Edge, Firefox, Brave and Opera are using right
// now, broken down per process.
//
// This is read-only and stays that way. collect.go is the only file that
// touches the OS (a couple of CIM queries); everything in analyze.go is a
// pure function over data already in hand, which is what makes it possible
// to unit-test thresholds and grouping without a real browser running.
//
// Privacy: a process's command line is used only to classify its role
// (renderer, GPU, utility, ...) and is discarded immediately afterwards. It
// is never stored on ProcessInfo, never serialised, never shown in the UI or
// an exported report — a command line can occasionally carry a URL, and this
// diagnostic reports memory, not browsing activity.
package browsermem

import "time"

// ProcessSample is one raw process observation, before classification.
// CommandLine is intentionally not part of ProcessInfo — see the package
// doc comment.
type ProcessSample struct {
	PID             int
	ExeName         string // e.g. "chrome.exe", lowercase
	WorkingSetBytes int64  // 0 if the process exited before this could be read
	CommandLine     string // may be empty: access denied, or process gone
	ExePath         string // may be empty: access denied, or process gone
}

// ProcessType classifies a browser process's role. Browsers pass this on
// their command line as --type=<value>; a process with no --type flag is the
// main/browser process itself.
type ProcessType string

const (
	TypeBrowserMain ProcessType = "browser (main)"
	TypeRenderer    ProcessType = "renderer"
	TypeGPU         ProcessType = "gpu-process"
	TypeUtility     ProcessType = "utility"
	TypeExtension   ProcessType = "extension"
	TypeBroker      ProcessType = "broker"
	TypeZygote      ProcessType = "zygote"
	TypeOther       ProcessType = "other"
	TypeUnknown     ProcessType = "unknown" // couldn't be determined (access denied, or exited)
)

// ProcessInfo is what the UI and any exported report actually see.
type ProcessInfo struct {
	PID             int         `json:"pid"`
	ExeName         string      `json:"exeName"`
	Type            ProcessType `json:"type"`
	WorkingSetBytes int64       `json:"workingSetBytes"`
	ExePath         string      `json:"exePath,omitempty"`
}

// BrowserGroup aggregates every known process for one browser.
type BrowserGroup struct {
	Browser         string        `json:"browser"` // display name, e.g. "Google Chrome"
	ExeName         string        `json:"exeName"`
	ProcessCount    int           `json:"processCount"`
	WorkingSetBytes int64         `json:"workingSetBytes"`
	Processes       []ProcessInfo `json:"processes"`
}

// SystemMemory is installed-RAM and current usage, independent of any browser.
type SystemMemory struct {
	InstalledBytes int64   `json:"installedBytes"` // raw hardware capacity (Win32_ComputerSystem)
	VisibleBytes   int64   `json:"visibleBytes"`   // usable by the OS, slightly less than installed
	UsedBytes      int64   `json:"usedBytes"`
	AvailableBytes int64   `json:"availableBytes"`
	UsedPercent    float64 `json:"usedPercent"` // of VisibleBytes
}

// Status is the diagnostic's one-word verdict.
type Status string

const (
	StatusNormal   Status = "Normal"
	StatusElevated Status = "Elevated"
	StatusCritical Status = "Critical"
)

// Report is the complete result of one scan.
type Report struct {
	GeneratedAt time.Time    `json:"generatedAt"`
	System      SystemMemory `json:"system"`

	// Browsers lists only browsers with at least one running process, in a
	// fixed, stable order (Chrome, Edge, Firefox, Brave, Opera).
	Browsers []BrowserGroup `json:"browsers"`

	CombinedBrowserBytes   int64   `json:"combinedBrowserBytes"`
	CombinedBrowserPercent float64 `json:"combinedBrowserPercent"` // of InstalledBytes

	Status       Status `json:"status"`
	StatusReason string `json:"statusReason"`

	// Warnings surfaces non-fatal problems during collection (a process
	// exited mid-scan, its path couldn't be read) so the UI can say so
	// instead of silently under-reporting.
	Warnings []string `json:"warnings,omitempty"`
}
