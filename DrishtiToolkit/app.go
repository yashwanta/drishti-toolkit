// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package main

import (
	"context"
	"fmt"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/wailsapp/wails/v2/pkg/runtime"

	"drishti/toolkit/internal/audit"
	"drishti/toolkit/internal/engine"
	"drishti/toolkit/internal/report"
	"drishti/toolkit/internal/schema"
	"drishti/toolkit/internal/sysinfo"
)

// App is the Wails binding surface. Every exported method here becomes an
// async function the React frontend can call. Keep the surface small and the
// payloads JSON-friendly.
type App struct {
	ctx      context.Context
	registry *engine.Registry
	runner   *engine.Runner
	log      *audit.Log
	ledger   *audit.Ledger
	dataDir  string

	mu      sync.Mutex
	current *schema.Report
	running bool
	cancel  context.CancelFunc
}

// NewApp constructs the application backend.
func NewApp() *App {
	return &App{registry: engine.NewRegistry()}
}

// startup runs once the Wails runtime is ready.
func (a *App) startup(ctx context.Context) {
	a.ctx = ctx
	a.dataDir = sysinfo.DataDir()

	// Initialise trial/license state. Must happen before any bound method is
	// callable, so it goes first. RecordFirstRun is idempotent — it stamps the
	// first-run date exactly once and is a no-op on every subsequent launch.
	trialManager = newTrialManager(a.dataDir)
	trialManager.RecordFirstRun()

	session := fmt.Sprintf("gui-%d", time.Now().Unix())
	if log, err := audit.NewLog(filepath.Join(a.dataDir, "audit"), session, sysinfo.Host().CollectedBy); err == nil {
		a.log = log
	}
	if ledger, err := audit.NewLedger(filepath.Join(a.dataDir, "audit")); err == nil {
		a.ledger = ledger
	}

	runner, err := engine.NewRunner(sysinfo.EnginesDir(), filepath.Join(a.dataDir, "work"))
	if err != nil {
		// Surface this immediately rather than failing on first scan: a
		// missing engines folder means the package was extracted wrongly,
		// which is the single most common deployment mistake.
		runtime.EventsEmit(ctx, "fatal", fmt.Sprintf(
			"Engines could not be loaded: %v\n\nExtract the whole toolkit folder and keep the engines directory next to the executable.", err))
		return
	}
	a.runner = runner
}

func (a *App) shutdown(context.Context) {
	if a.log != nil {
		a.log.Close()
	}
}

// -------------------------------------------------------------------------
// Bound methods
// -------------------------------------------------------------------------

// Environment describes the running toolkit to the UI.
type Environment struct {
	Toolkit  schema.ToolkitInfo `json:"toolkit"`
	Host     schema.HostInfo    `json:"host"`
	DataDir  string             `json:"dataDir"`
	LogPath  string             `json:"logPath"`
	Ready    bool               `json:"ready"`
	Warnings []string           `json:"warnings"`
}

// GetEnvironment returns startup context for the UI header.
func (a *App) GetEnvironment() Environment {
	host := sysinfo.Host()

	// Initialised empty, never nil. Go marshals a nil slice as JSON null, and
	// the frontend iterates this — a null here is a blank window, not a
	// missing warning.
	warnings := []string{}
	if !host.Elevated {
		warnings = append(warnings,
			"Not running as administrator. Modules that need elevation are unavailable and results will be incomplete.")
	}
	if a.runner == nil {
		warnings = append(warnings,
			"PowerShell engines were not found. Keep the engines folder next to the executable.")
	}

	logPath := ""
	if a.log != nil {
		logPath = a.log.Path()
	}

	return Environment{
		Toolkit: schema.ToolkitInfo{
			Name: appName, Version: appVersion, Commit: appCommit,
			Schema: schema.Version, Portable: sysinfo.IsPortable(),
		},
		Host:     host,
		DataDir:  a.dataDir,
		LogPath:  logPath,
		Ready:    a.runner != nil,
		Warnings: warnings,
	}
}

// ListModules returns the module catalogue for the sidebar.
func (a *App) ListModules() []engine.Module {
	return a.registry.All()
}

// DefaultSelection returns the modules a standard scan would run.
func (a *App) DefaultSelection() []string {
	return a.registry.DefaultSelection(sysinfo.IsElevated())
}

// ScanRequest is what the UI sends when the operator presses Run.
type ScanRequest struct {
	Modules  []string `json:"modules"`
	Days     int      `json:"days"`
	Parallel int      `json:"parallel"`
}

// StartScan runs the selected modules in the background. Progress arrives on
// the frontend as "scan:event" and the finished report as "scan:complete".
//
// It returns an error rather than starting a second concurrent scan: two
// module sets contending for WMI produces results neither run can be trusted
// to have collected properly.
func (a *App) StartScan(req ScanRequest) error {
	if a.runner == nil {
		return fmt.Errorf("engines are not available")
	}

	a.mu.Lock()
	if a.running {
		a.mu.Unlock()
		return fmt.Errorf("a scan is already running")
	}
	a.running = true
	ctx, cancel := context.WithCancel(a.ctx)
	a.cancel = cancel
	a.mu.Unlock()

	elevated := sysinfo.IsElevated()
	selected, err := a.registry.Resolve(req.Modules, elevated)
	if err != nil {
		// Release the context we just created before bailing out, otherwise a
		// rejected scan leaks a timer for the life of the process.
		cancel()
		a.finish(nil)
		return err
	}

	days := req.Days
	if days <= 0 {
		days = 14
	}
	parallel := req.Parallel
	if parallel <= 0 {
		parallel = 4
	}

	a.log.Write("scan.start", "", "GUI scan started", map[string]any{
		"modules": selected, "days": days,
	})

	go func() {
		defer cancel()
		started := time.Now()

		sink := engine.SinkFunc(func(e engine.Event) {
			runtime.EventsEmit(a.ctx, "scan:event", e)
		})

		results := a.runner.RunAll(ctx, selected, engine.RunOptions{Days: days}, sink, parallel)

		rep := &schema.Report{
			Toolkit: schema.ToolkitInfo{
				Name: appName, Version: appVersion, Commit: appCommit,
				Schema: schema.Version, Portable: sysinfo.IsPortable(),
			},
			Host:        a.enrichedHost(results),
			GeneratedAt: sysinfo.Now(),
			DurationMS:  time.Since(started).Milliseconds(),
			Modules:     results,
		}
		rep.Recompute()

		a.log.Write("scan.finish", "", "GUI scan finished", map[string]any{
			"findings": rep.Summary.Total,
			"worst":    string(rep.Summary.Worst),
			"failed":   rep.Summary.ModulesFailed,
		})

		a.finish(rep)
		runtime.EventsEmit(a.ctx, "scan:complete", rep)
	}()

	return nil
}

// CancelScan stops an in-flight scan.
func (a *App) CancelScan() {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.cancel != nil {
		a.cancel()
		a.log.Write("scan.cancel", "", "Scan cancelled by operator", nil)
	}
}

// IsScanning reports whether a scan is in flight, so the UI can restore state
// after a hot reload.
func (a *App) IsScanning() bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.running
}

// GetReport returns the most recent completed report, or nil.
func (a *App) GetReport() *schema.Report {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.current
}

// SaveReport writes the current report and returns the path it was saved to.
func (a *App) SaveReport(format string) (string, error) {
	a.mu.Lock()
	current := a.current
	a.mu.Unlock()

	if current == nil {
		return "", fmt.Errorf("no report to save — run a scan first")
	}
	f, err := report.ParseFormat(format)
	if err != nil {
		return "", err
	}

	dir := filepath.Join(a.dataDir, "reports")
	path, err := report.Write(current, f, dir+string(filepath.Separator))
	if err != nil {
		return "", err
	}

	a.log.Write("report.save", "", "Report exported", map[string]any{"path": path, "format": format})
	return path, nil
}

// OpenPath reveals a file or folder in Explorer.
func (a *App) OpenPath(path string) error {
	if strings.TrimSpace(path) == "" {
		return fmt.Errorf("no path given")
	}
	runtime.BrowserOpenURL(a.ctx, path)
	return nil
}

// FixRequest asks the backend to apply one remediation.
type FixRequest struct {
	Module   string `json:"module"`
	ActionID string `json:"actionId"`
}

// FixResult reports what happened.
type FixResult struct {
	Applied         bool             `json:"applied"`
	Message         string           `json:"message"`
	RequiresRestart bool             `json:"requiresRestart"`
	Result          *schema.ModuleResult `json:"result,omitempty"`
}

// ApplyFix runs a single remediation action.
//
// The safety chain is: the action must be declared in the registry, the module
// must be elevated-eligible, no scan may be in flight, and the engine itself
// re-checks -Apply, elevation, org policy and (for boot changes) BitLocker
// before touching anything. The engine writes its own ledger entry before the
// change, so a crash mid-repair still leaves an undo record.
//
// Deliberately synchronous. A repair is a single confirmed act the technician
// waits for, not a background job.
func (a *App) ApplyFix(req FixRequest) (*FixResult, error) {
	if a.runner == nil {
		return nil, fmt.Errorf("engines are not available")
	}
	if !sysinfo.IsElevated() {
		return nil, fmt.Errorf("administrative rights are required to apply a fix")
	}

	module, ok := a.registry.Get(req.Module)
	if !ok {
		return nil, fmt.Errorf("unknown module %q", req.Module)
	}
	// Only actions declared in the registry can be invoked. Without this an
	// arbitrary string from the frontend would reach the engine's -ActionId.
	action, ok := module.Action(req.ActionID)
	if !ok {
		return nil, fmt.Errorf("module %q does not declare an action %q", req.Module, req.ActionID)
	}

	a.mu.Lock()
	if a.running {
		a.mu.Unlock()
		return nil, fmt.Errorf("a scan is running — wait for it to finish before applying a fix")
	}
	a.running = true
	ctx, cancel := context.WithCancel(a.ctx)
	a.cancel = cancel
	a.mu.Unlock()

	defer func() {
		cancel()
		a.finish(nil)
	}()

	session := fmt.Sprintf("gui-fix-%d", time.Now().Unix())
	a.log.Write("fix.start", req.Module, "Applying remediation", map[string]any{
		"actionId": req.ActionID, "risk": string(action.Risk),
	})

	sink := engine.SinkFunc(func(e engine.Event) {
		runtime.EventsEmit(a.ctx, "scan:event", e)
	})

	result, err := a.runner.Run(ctx, req.Module, engine.RunOptions{
		Apply:      true,
		ActionID:   req.ActionID,
		LedgerPath: filepath.Join(a.dataDir, "audit", "rollback-ledger.json"),
		Session:    session,
		Days:       14,
	}, sink)

	if err != nil {
		a.log.Write("fix.failed", req.Module, err.Error(), map[string]any{"actionId": req.ActionID})
		return &FixResult{Applied: false, Message: err.Error(), Result: result}, err
	}

	// The engine reports refusals as findings rather than errors, because a
	// policy or BitLocker refusal is a legitimate outcome, not a malfunction.
	refused := ""
	for _, f := range result.Findings {
		switch f.ID {
		case "common.action.denied_by_policy",
			"common.action.not_elevated",
			"bootrepair.action.blocked_by_bitlocker",
			"wmirepair.action.backup_failed",
			"bootrepair.action.backup_failed":
			refused = f.Summary
		}
	}

	a.log.Write("fix.finish", req.Module, "Remediation finished", map[string]any{
		"actionId": req.ActionID, "refused": refused != "",
	})

	// Refresh the stored report so the UI reflects post-change state.
	a.mu.Lock()
	if a.current != nil {
		for i := range a.current.Modules {
			if a.current.Modules[i].Module == req.Module {
				a.current.Modules[i] = *result
				break
			}
		}
		a.current.Recompute()
	}
	a.mu.Unlock()

	if refused != "" {
		return &FixResult{Applied: false, Message: refused, Result: result}, nil
	}

	return &FixResult{
		Applied:         true,
		Message:         fmt.Sprintf("%s completed. Re-run the module to confirm the fix held.", action.Name),
		RequiresRestart: action.RequiresRestart,
		Result:          result,
	}, nil
}

// ListChanges returns the rollback ledger for the Changes tab.
func (a *App) ListChanges() ([]audit.Change, error) {
	if a.ledger == nil {
		return nil, fmt.Errorf("ledger unavailable")
	}
	return a.ledger.All()
}

// -------------------------------------------------------------------------

func (a *App) finish(rep *schema.Report) {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.running = false
	a.cancel = nil
	if rep != nil {
		a.current = rep
	}
}

func (a *App) enrichedHost(results []schema.ModuleResult) schema.HostInfo {
	host := sysinfo.Host()
	for _, m := range results {
		fields, ok := m.Inventory["system"].(map[string]any)
		if !ok {
			continue
		}
		assign := func(key string, target *string) {
			if *target != "" {
				return
			}
			if v, ok := fields[key].(string); ok && v != "" {
				*target = v
			}
		}
		assign("manufacturer", &host.Manufacturer)
		assign("model", &host.Model)
		assign("serialNumber", &host.Serial)
		assign("osCaption", &host.OSCaption)
		assign("osBuild", &host.OSBuild)
		assign("domain", &host.Domain)
	}
	return host
}
