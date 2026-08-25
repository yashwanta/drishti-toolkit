// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

// Package schema defines the contract between the Go core and the PowerShell
// engines. It is deliberately the only shared vocabulary between the two
// halves of the toolkit. See docs/SCHEMA.md for the prose specification.
package schema

import (
	"encoding/json"
	"fmt"
	"time"
)

// Version is the current contract version. Engines emit it so the core can
// reject results produced by an incompatible engine build.
const Version = 1

// Severity classifies a finding. Ordering matters: see Rank.
type Severity string

const (
	SeverityOK       Severity = "ok"
	SeverityInfo     Severity = "info"
	SeverityWarning  Severity = "warning"
	SeverityCritical Severity = "critical"
)

// Rank gives a total order over severities so results can be sorted and the
// worst severity in a set can be found. Unknown values rank lowest, which
// keeps a malformed engine from inflating the overall result.
func (s Severity) Rank() int {
	switch s {
	case SeverityCritical:
		return 3
	case SeverityWarning:
		return 2
	case SeverityInfo:
		return 1
	case SeverityOK:
		return 0
	default:
		return -1
	}
}

// Valid reports whether s is a severity the core recognises.
func (s Severity) Valid() bool { return s.Rank() >= 0 }

// ModuleStatus describes how a module run terminated.
type ModuleStatus string

const (
	StatusCompleted ModuleStatus = "completed"
	StatusPartial   ModuleStatus = "partial"
	StatusFailed    ModuleStatus = "failed"
)

// Finding is a single actionable observation. Findings carry judgement;
// Inventory carries facts. Keeping them apart is what stops the findings list
// from degenerating into an unreadable dump.
type Finding struct {
	// ID is stable and dotted: <module>.<subsystem>.<check>. Never rename an
	// ID once shipped — archived reports and RMM alert rules key on it.
	ID       string   `json:"id"`
	Title    string   `json:"title"`
	Severity Severity `json:"severity"`
	Summary  string   `json:"summary"`

	// Evidence is the supporting data, rendered as a table in the UI and the
	// report. Keep it flat and human-legible.
	Evidence map[string]any `json:"evidence,omitempty"`

	// Remediation is always human-readable guidance. ActionID is set only when
	// the core can perform the fix itself.
	Remediation string `json:"remediation,omitempty"`
	DocURL      string `json:"docUrl,omitempty"`
	ActionID    string `json:"actionId,omitempty"`

	// Mutating marks an ActionID that changes system state, which gates it
	// behind confirmation, a restore point, and a rollback ledger entry.
	Mutating        bool     `json:"mutating"`
	RequiresRestart bool     `json:"requiresRestart"`
	Tags            []string `json:"tags,omitempty"`

	// Module is stamped by the core after parsing so a flattened list of
	// findings remains attributable.
	Module string `json:"module,omitempty"`
}

// Actionable reports whether the core can remediate this finding directly.
func (f Finding) Actionable() bool { return f.ActionID != "" }

// ModuleResult is what a single engine writes to its -ResultPath file.
type ModuleResult struct {
	Schema        int          `json:"schema"`
	Module        string       `json:"module"`
	ModuleVersion string       `json:"moduleVersion"`
	Status        ModuleStatus `json:"status"`
	Error         string       `json:"error,omitempty"`

	StartedAt   time.Time `json:"startedAt"`
	CompletedAt time.Time `json:"completedAt"`

	Findings  []Finding      `json:"findings"`
	Inventory map[string]any `json:"inventory,omitempty"`

	// Populated by the core, not the engine.
	DurationMS int64  `json:"durationMs"`
	ExitCode   int    `json:"exitCode"`
	LogPath    string `json:"logPath,omitempty"`
}

// Validate checks a freshly parsed engine result for the mistakes that are
// worth catching loudly: wrong contract version, missing identifiers, and
// severities the core does not understand. A malformed result is treated as a
// module failure rather than being silently half-imported.
func (m *ModuleResult) Validate() error {
	if m.Schema != Version {
		return fmt.Errorf("engine %q emitted schema %d, core expects %d", m.Module, m.Schema, Version)
	}
	if m.Module == "" {
		return fmt.Errorf("engine result is missing the module name")
	}
	switch m.Status {
	case StatusCompleted, StatusPartial, StatusFailed:
	default:
		return fmt.Errorf("engine %q emitted unknown status %q", m.Module, m.Status)
	}
	for i, f := range m.Findings {
		if f.ID == "" {
			return fmt.Errorf("engine %q finding %d has no id", m.Module, i)
		}
		if !f.Severity.Valid() {
			return fmt.Errorf("engine %q finding %q has unknown severity %q", m.Module, f.ID, f.Severity)
		}
	}
	return nil
}

// WorstSeverity returns the highest-ranked severity across the module's
// findings, or SeverityOK when there are none.
func (m *ModuleResult) WorstSeverity() Severity {
	worst := SeverityOK
	for _, f := range m.Findings {
		if f.Severity.Rank() > worst.Rank() {
			worst = f.Severity
		}
	}
	return worst
}

// HostInfo identifies the machine a report was collected from. It is recorded
// once per report so archived reports stay meaningful out of context.
type HostInfo struct {
	ComputerName string    `json:"computerName"`
	Domain       string    `json:"domain,omitempty"`
	OSCaption    string    `json:"osCaption,omitempty"`
	OSBuild      string    `json:"osBuild,omitempty"`
	Manufacturer string    `json:"manufacturer,omitempty"`
	Model        string    `json:"model,omitempty"`
	Serial       string    `json:"serial,omitempty"`
	CollectedBy  string    `json:"collectedBy,omitempty"`
	Elevated     bool      `json:"elevated"`
	BootTime     time.Time `json:"bootTime"`
}

// ToolkitInfo records the provenance of a report.
type ToolkitInfo struct {
	Name     string `json:"name"`
	Version  string `json:"version"`
	Commit   string `json:"commit,omitempty"`
	Schema   int    `json:"schema"`
	Portable bool   `json:"portable"`
}

// Summary is the roll-up the UI header and the CLI exit code are derived from.
type Summary struct {
	Total         int            `json:"total"`
	BySeverity    map[string]int `json:"bySeverity"`
	ModulesRun    int            `json:"modulesRun"`
	ModulesFailed int            `json:"modulesFailed"`
	Worst         Severity       `json:"worst"`
	Actionable    int            `json:"actionable"`
}

// Report is the complete output of a scan: one host, many modules.
type Report struct {
	Schema      int            `json:"schema"`
	Toolkit     ToolkitInfo    `json:"toolkit"`
	Host        HostInfo       `json:"host"`
	GeneratedAt time.Time      `json:"generatedAt"`
	DurationMS  int64          `json:"durationMs"`
	Modules     []ModuleResult `json:"modules"`
	Summary     Summary        `json:"summary"`
}

// Recompute refreshes the summary from the current module results. Call it
// after mutating Modules rather than maintaining counters by hand.
func (r *Report) Recompute() {
	s := Summary{BySeverity: map[string]int{}, Worst: SeverityOK}
	for _, m := range r.Modules {
		s.ModulesRun++
		if m.Status == StatusFailed {
			s.ModulesFailed++
		}
		for _, f := range m.Findings {
			s.Total++
			s.BySeverity[string(f.Severity)]++
			if f.Actionable() {
				s.Actionable++
			}
			if f.Severity.Rank() > s.Worst.Rank() {
				s.Worst = f.Severity
			}
		}
	}
	r.Schema = Version
	r.Summary = s
}

// Findings returns every finding across every module as a single list, each
// stamped with its originating module.
func (r *Report) Findings() []Finding {
	var out []Finding
	for _, m := range r.Modules {
		for _, f := range m.Findings {
			f.Module = m.Module
			out = append(out, f)
		}
	}
	return out
}

// Exit codes returned by the CLI. Documented in docs/SCHEMA.md; RMM and Intune
// detection rules depend on these staying stable.
const (
	ExitClean       = 0 // nothing above info
	ExitWarning     = 1 // at least one warning
	ExitCritical    = 2 // at least one critical
	ExitModuleError = 3 // a module failed to run — incomplete picture
	ExitUsage       = 4 // bad invocation, missing engine, or not elevated
)

// ExitCode maps a finished report onto a process exit code. A failed module
// outranks a critical finding: an incomplete scan is more urgent to fix than a
// known-bad result, because you cannot trust what it did not check.
func (r *Report) ExitCode() int {
	if r.Summary.ModulesFailed > 0 {
		return ExitModuleError
	}
	switch r.Summary.Worst {
	case SeverityCritical:
		return ExitCritical
	case SeverityWarning:
		return ExitWarning
	default:
		return ExitClean
	}
}

// ParseModuleResult decodes and validates an engine's result file.
func ParseModuleResult(data []byte) (*ModuleResult, error) {
	// Engines write UTF-8; strip a BOM if PowerShell added one.
	data = trimBOM(data)
	var m ModuleResult
	if err := json.Unmarshal(data, &m); err != nil {
		return nil, fmt.Errorf("decode engine result: %w", err)
	}
	if err := m.Validate(); err != nil {
		return nil, err
	}
	return &m, nil
}

func trimBOM(b []byte) []byte {
	if len(b) >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF {
		return b[3:]
	}
	return b
}
