package optimize

import (
	"context"
	"fmt"
	"os/exec"
	"strings"
	"time"
)

// PackageManager is the backend used to install/uninstall/upgrade apps.
// WinGet ships with Windows 10/11; Chocolatey is opt-in and must already be
// installed on the machine — this package never installs a package manager
// on the technician's behalf.
type PackageManager string

const (
	WinGet     PackageManager = "winget"
	Chocolatey PackageManager = "choco"
)

// Available reports whether the manager's executable is on PATH.
func (m PackageManager) Available() bool {
	_, err := exec.LookPath(string(m))
	return err == nil
}

// idFor returns the package id this manager knows the app by, or "" if the
// catalogue has no id for that manager (e.g. a Chocolatey-only shop asking
// for an app only published on WinGet).
func idFor(a AppEntry, m PackageManager) string {
	if m == Chocolatey {
		return a.Choco
	}
	return a.Winget
}

// InstalledAppIDs returns the set of our catalogue AppEntry.ID values that
// winget/choco reports as already installed, so the UI can grey out
// "Install" and enable "Uninstall" per app without a slow per-app probe.
func InstalledAppIDs(ctx context.Context, m PackageManager) (map[string]bool, error) {
	if !m.Available() {
		return nil, fmt.Errorf("%s is not installed or not on PATH", m)
	}

	var args []string
	switch m {
	case WinGet:
		args = []string{"list", "--accept-source-agreements"}
	case Chocolatey:
		args = []string{"list", "--limit-output"}
	}

	ctx, cancel := context.WithTimeout(ctx, 60*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, string(m), args...).CombinedOutput()
	if err != nil {
		return nil, fmt.Errorf("%s list failed: %w", m, err)
	}
	text := string(out)

	installed := map[string]bool{}
	if m == Chocolatey {
		for _, line := range strings.Split(text, "\n") {
			line = strings.TrimSpace(line)
			if line == "" {
				continue
			}
			// "package.id|1.2.3"
			pkgID := strings.ToLower(strings.SplitN(line, "|", 2)[0])
			for _, a := range Apps() {
				if a.Choco != "" && strings.ToLower(a.Choco) == pkgID {
					installed[a.ID] = true
				}
			}
		}
		return installed, nil
	}

	// WinGet's table output has no stable column separator we can rely on
	// across locales and terminal widths, but the package id is always a
	// single token — matching each catalogue id's literal text against the
	// whole listing is more robust than parsing columns.
	for _, a := range Apps() {
		if a.Winget != "" && strings.Contains(text, a.Winget) {
			installed[a.ID] = true
		}
	}
	return installed, nil
}

// InstallApps installs each requested app in turn, streaming output under a
// job id per app so the UI can show per-app progress and a running log.
func InstallApps(ctx context.Context, ids []string, m PackageManager, sink Sink) []error {
	return forEachApp(ctx, ids, m, sink, "install", func(pkgID string, m PackageManager) []string {
		if m == Chocolatey {
			return []string{"install", pkgID, "-y", "--no-progress"}
		}
		return []string{"install", "--id", pkgID, "--exact", "--silent",
			"--accept-package-agreements", "--accept-source-agreements"}
	})
}

// UninstallApps removes each requested app in turn.
func UninstallApps(ctx context.Context, ids []string, m PackageManager, sink Sink) []error {
	return forEachApp(ctx, ids, m, sink, "uninstall", func(pkgID string, m PackageManager) []string {
		if m == Chocolatey {
			return []string{"uninstall", pkgID, "-y"}
		}
		return []string{"uninstall", "--id", pkgID, "--exact", "--silent",
			"--accept-source-agreements"}
	})
}

// UpgradeAll upgrades every package the manager considers upgradeable.
func UpgradeAll(ctx context.Context, m PackageManager, sink Sink) error {
	if !m.Available() {
		return fmt.Errorf("%s is not installed or not on PATH", m)
	}
	var args []string
	if m == Chocolatey {
		args = []string{"upgrade", "all", "-y"}
	} else {
		args = []string{"upgrade", "--all", "--silent",
			"--accept-package-agreements", "--accept-source-agreements"}
	}
	return streamExec(ctx, "upgrade-all", string(m), args, sink)
}

func forEachApp(
	ctx context.Context, ids []string, m PackageManager, sink Sink, verb string,
	argsFor func(pkgID string, m PackageManager) []string,
) []error {
	var errs []error
	if !m.Available() {
		err := fmt.Errorf("%s is not installed or not on PATH", m)
		if sink != nil {
			sink(Job{ID: verb, Kind: "error", Message: err.Error(), At: time.Now()})
		}
		return []error{err}
	}

	catalog := map[string]AppEntry{}
	for _, a := range Apps() {
		catalog[a.ID] = a
	}

	for _, id := range ids {
		app, ok := catalog[id]
		if !ok {
			errs = append(errs, fmt.Errorf("unknown app %q", id))
			continue
		}
		pkgID := idFor(app, m)
		if pkgID == "" {
			err := fmt.Errorf("%s has no %s package id", app.Name, m)
			errs = append(errs, err)
			if sink != nil {
				sink(Job{ID: id, Kind: "error", Message: err.Error(), At: time.Now()})
			}
			continue
		}
		if err := streamExec(ctx, id, string(m), argsFor(pkgID, m), sink); err != nil {
			errs = append(errs, fmt.Errorf("%s %s: %w", verb, app.Name, err))
		}
	}
	return errs
}

// streamExec runs an arbitrary executable (winget/choco), streaming combined
// output line by line under jobID.
func streamExec(ctx context.Context, jobID, name string, args []string, sink Sink) error {
	if sink == nil {
		sink = func(Job) {}
	}
	sink(Job{ID: jobID, Kind: "started", Message: strings.Join(append([]string{name}, args...), " "), At: time.Now()})

	cmd := exec.CommandContext(ctx, name, args...)
	out, err := cmd.CombinedOutput()
	for _, line := range strings.Split(string(out), "\n") {
		line = strings.TrimSpace(line)
		if line != "" {
			sink(Job{ID: jobID, Kind: "log", Message: line, At: time.Now()})
		}
	}
	if err != nil {
		sink(Job{ID: jobID, Kind: "error", Message: err.Error(), At: time.Now()})
		return err
	}
	sink(Job{ID: jobID, Kind: "finished", Message: "done", At: time.Now()})
	return nil
}
