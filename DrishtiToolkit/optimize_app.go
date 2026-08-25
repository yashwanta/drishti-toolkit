// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package main

// Wails bindings for the Optimize surface: app install/uninstall, tweaks,
// Windows optional features, one-shot fixes, legacy panel launchers.
//
// These are not diagnostic engines — there is no finding, no report, no
// three-channel protocol. Each action is either a direct PowerShell
// change (tweaks, features, fixes) or a launch of a native Windows tool
// (legacy panels, the AutoLogon and WinGet-reinstall fixes). Mutating
// actions still write to the same rollback ledger as ApplyFix, so
// "Undo Selected Tweaks" and the Changes tab both work for them.

import (
	"fmt"
	"strings"
	"time"

	"github.com/wailsapp/wails/v2/pkg/runtime"

	"drishti/toolkit/internal/audit"
	"drishti/toolkit/internal/optimize"
	"drishti/toolkit/internal/sysinfo"
)

// DeviceProfile reports laptop vs desktop so the UI can warn on the handful
// of tweaks (Ultimate Performance, hibernation, S0/S3 sleep) that trade
// battery life for something a desktop wouldn't miss.
func (a *App) DeviceProfile() optimize.DeviceProfile {
	return optimize.DetectDevice()
}

// -------------------------------------------------------------------------
// Apps
// -------------------------------------------------------------------------

func (a *App) ListApps() []optimize.AppEntry {
	return optimize.Apps()
}

func (a *App) AppCategories() []string {
	return optimize.AppCategories()
}

// InstalledApps reports which catalogue apps are already present according
// to the given package manager ("winget" or "choco").
func (a *App) InstalledApps(manager string) (map[string]bool, error) {
	return optimize.InstalledAppIDs(a.ctx, optimize.PackageManager(manager))
}

// PackageManagerAvailable lets the UI grey out a manager the machine doesn't
// have, rather than let every install attempt fail one at a time.
func (a *App) PackageManagerAvailable(manager string) bool {
	return optimize.PackageManager(manager).Available()
}

func (a *App) optimizeSink() optimize.Sink {
	return func(j optimize.Job) {
		runtime.EventsEmit(a.ctx, "optimize:event", j)
	}
}

// InstallApps installs the given catalogue app ids in the background,
// streaming progress as "optimize:event" and a final "optimize:complete".
func (a *App) InstallApps(ids []string, manager string) error {
	return a.runOptimizeJob("install-apps", func() []error {
		return optimize.InstallApps(a.ctx, ids, optimize.PackageManager(manager), a.optimizeSink())
	}, map[string]any{"ids": ids, "manager": manager})
}

// UninstallApps removes the given catalogue app ids.
func (a *App) UninstallApps(ids []string, manager string) error {
	return a.runOptimizeJob("uninstall-apps", func() []error {
		return optimize.UninstallApps(a.ctx, ids, optimize.PackageManager(manager), a.optimizeSink())
	}, map[string]any{"ids": ids, "manager": manager})
}

// UpgradeApps upgrades only the given catalogue app ids. This is what a
// per-app "Update" button needs: upgrading every stale package on the machine
// because the technician clicked Update next to Chrome is not a reasonable
// reading of that click, and on a managed fleet it is an unwelcome surprise.
func (a *App) UpgradeApps(ids []string, manager string) error {
	return a.runOptimizeJob("upgrade-apps", func() []error {
		return optimize.UpgradeApps(a.ctx, ids, optimize.PackageManager(manager), a.optimizeSink())
	}, map[string]any{"ids": ids, "manager": manager})
}

// UpgradeAllApps upgrades everything the package manager considers stale.
func (a *App) UpgradeAllApps(manager string) error {
	return a.runOptimizeJob("upgrade-all", func() []error {
		if err := optimize.UpgradeAll(a.ctx, optimize.PackageManager(manager), a.optimizeSink()); err != nil {
			return []error{err}
		}
		return nil
	}, map[string]any{"manager": manager})
}

// runOptimizeJob runs a package-manager operation on a goroutine and emits
// "optimize:complete" with any per-item errors once it finishes. Deliberately
// independent of the scan `running` flag — installing a browser does not
// contend with the WMI-heavy diagnostic engines the way two scans would.
func (a *App) runOptimizeJob(kind string, run func() []error, detail map[string]any) error {
	if a.log != nil {
		a.log.Write("optimize."+kind+".start", "", "Optimize job started", detail)
	}
	go func() {
		errs := run()
		msgs := make([]string, 0, len(errs))
		for _, e := range errs {
			msgs = append(msgs, e.Error())
		}
		if a.log != nil {
			d := map[string]any{"errors": msgs}
			for k, v := range detail {
				d[k] = v
			}
			a.log.Write("optimize."+kind+".finish", "", "Optimize job finished", d)
		}
		runtime.EventsEmit(a.ctx, "optimize:complete", map[string]any{"kind": kind, "errors": msgs})
	}()
	return nil
}

// -------------------------------------------------------------------------
// Tweaks
// -------------------------------------------------------------------------

func (a *App) ListTweaks() []optimize.Tweak {
	return optimize.Tweaks()
}

// TweakStates reads back the current on/off state of every preference
// toggle in a single PowerShell call.
func (a *App) TweakStates() (map[string]bool, error) {
	return optimize.CheckToggleStates()
}

// ApplyTweaks applies each requested tweak id in turn. Every change (except
// one-shot tweaks, which have nothing to undo) is recorded in the rollback
// ledger *before* it runs, matching the safety chain ApplyFix uses for
// engine-declared actions.
func (a *App) ApplyTweaks(ids []string) []TweakResult {
	return a.runTweaks(ids, true)
}

// UndoTweaks reverts each requested tweak id.
func (a *App) UndoTweaks(ids []string) []TweakResult {
	return a.runTweaks(ids, false)
}

// TweakResult reports what happened to one tweak in a batch.
type TweakResult struct {
	ID      string `json:"id"`
	Applied bool   `json:"applied"`
	Message string `json:"message"`
}

func (a *App) runTweaks(ids []string, apply bool) []TweakResult {
	if !sysinfo.IsElevated() {
		out := make([]TweakResult, len(ids))
		for i, id := range ids {
			out[i] = TweakResult{ID: id, Applied: false, Message: "administrative rights are required"}
		}
		return out
	}

	var out []TweakResult
	session := fmt.Sprintf("gui-tweaks-%d", time.Now().Unix())

	for _, id := range ids {
		t, ok := optimize.FindTweak(id)
		if !ok {
			out = append(out, TweakResult{ID: id, Applied: false, Message: "unknown tweak"})
			continue
		}
		if !apply && t.OneShot {
			out = append(out, TweakResult{ID: id, Applied: false, Message: "one-shot tweak has no undo"})
			continue
		}

		verb := "apply"
		if !apply {
			verb = "undo"
		}

		// Ledger entry is written before the change for every reversible
		// tweak, same rule the engine contract enforces for repair actions:
		// a crash mid-change must still leave a recoverable trail.
		if apply && !t.OneShot && a.ledger != nil {
			a.ledger.Record(audit.Change{
				Session: session, Actor: sysinfo.Host().CollectedBy,
				Module: "Optimize", ActionID: t.ID,
				Summary:         "Applied tweak: " + t.Name,
				UndoCommand:     t.Undo,
				RequiresRestart: t.RequiresRestart,
			})
		}

		var (
			output string
			err    error
		)
		if apply {
			output, err = optimize.ApplyTweak(t)
		} else {
			output, err = optimize.UndoTweak(t)
		}

		if a.log != nil {
			a.log.Write("optimize.tweak."+verb, t.ID, t.Name, map[string]any{"output": output, "error": errString(err)})
		}

		if err != nil {
			out = append(out, TweakResult{ID: id, Applied: false, Message: err.Error()})
			continue
		}
		// Surface what the script actually said. Reporting a bare "done"
		// throws away the only evidence the technician has that anything
		// happened - "Disk Cleanup - done" is indistinguishable from a
		// cleanup that deleted nothing at all.
		message := strings.TrimSpace(output)
		if message == "" {
			message = "done"
		} else {
			// Scripts may emit several lines; the UI shows one.
			message = strings.Join(strings.Fields(strings.ReplaceAll(message, "\n", " ")), " ")
		}
		out = append(out, TweakResult{ID: id, Applied: true, Message: message})
	}
	return out
}

func errString(err error) string {
	if err == nil {
		return ""
	}
	return err.Error()
}

// -------------------------------------------------------------------------
// Windows optional features
// -------------------------------------------------------------------------

func (a *App) ListFeatures() []optimize.Feature {
	return optimize.Features()
}

// InstallFeatures enables each requested feature id, streaming progress
// since DISM-backed features (Hyper-V, WSL, Sandbox) can take minutes.
func (a *App) InstallFeatures(ids []string) error {
	if !sysinfo.IsElevated() {
		return fmt.Errorf("administrative rights are required")
	}
	go func() {
		for _, id := range ids {
			f, ok := optimize.FindFeature(id)
			if !ok {
				continue
			}
			if err := optimize.InstallFeature(a.ctx, f, a.optimizeSink()); err != nil && a.log != nil {
				a.log.Write("optimize.feature.failed", f.ID, err.Error(), nil)
			}
		}
		runtime.EventsEmit(a.ctx, "optimize:complete", map[string]any{"kind": "install-features"})
	}()
	return nil
}

// -------------------------------------------------------------------------
// One-shot fixes
// -------------------------------------------------------------------------

func (a *App) ListFixes() []optimize.Fix {
	return optimize.Fixes()
}

// RunFix runs one fix by id, streaming progress. Same rationale as
// ApplyFix: a fix is a deliberate, single, confirmed act, so it runs alone
// rather than queued behind other work.
func (a *App) RunFix(id string) error {
	if !sysinfo.IsElevated() {
		return fmt.Errorf("administrative rights are required")
	}
	f, ok := optimize.FindFix(id)
	if !ok {
		return fmt.Errorf("unknown fix %q", id)
	}
	go func() {
		err := optimize.RunFix(a.ctx, f, a.optimizeSink())
		if a.log != nil {
			a.log.Write("optimize.fix", f.ID, f.Name, map[string]any{"error": errString(err)})
		}
		runtime.EventsEmit(a.ctx, "optimize:complete", map[string]any{"kind": "fix", "id": id, "error": errString(err)})
	}()
	return nil
}

// -------------------------------------------------------------------------
// Legacy Windows panels + remote access
// -------------------------------------------------------------------------

func (a *App) ListLegacyPanels() []optimize.LegacyPanel {
	return optimize.LegacyPanels()
}

// OpenLegacyPanel launches a native Windows applet by catalogue id. The id
// is resolved against the fixed catalogue before anything reaches exec — an
// arbitrary string from the frontend never becomes a command line.
func (a *App) OpenLegacyPanel(id string) error {
	p, ok := optimize.FindPanel(id)
	if !ok {
		return fmt.Errorf("unknown panel %q", id)
	}
	return optimize.OpenPanel(p)
}

// EnableRemoteAccess turns on the OpenSSH Server capability.
func (a *App) EnableRemoteAccess() error {
	if !sysinfo.IsElevated() {
		return fmt.Errorf("administrative rights are required")
	}
	go func() {
		err := optimize.EnableOpenSSHServer(a.ctx, a.optimizeSink())
		if a.log != nil {
			a.log.Write("optimize.remote_access", "", "OpenSSH Server enable", map[string]any{"error": errString(err)})
		}
		runtime.EventsEmit(a.ctx, "optimize:complete", map[string]any{"kind": "remote-access", "error": errString(err)})
	}()
	return nil
}
