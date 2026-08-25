// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package optimize

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os/exec"
	"strings"
	"time"

	"drishti/toolkit/internal/procattr"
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

// wingetExitMeaning translates the exit codes WinGet uses to say "there was
// nothing to do" into plain language, and reports whether the code should be
// treated as success.
//
// WinGet exits non-zero for outcomes that are not failures. "This package is
// already at the latest version" comes back as 0x8A15002B, and reporting that
// to the technician as a red error next to Chrome is actively misleading -
// they will go looking for a problem that does not exist.
//
// Codes are HRESULTs, so Go's ExitCode() returns them sign-extended; compare
// against the unsigned value.
func wingetExitMeaning(code int) (string, bool) {
	switch uint32(code) {
	case 0x8A15002B:
		return "already at the latest version - no upgrade applicable", true
	case 0x8A150014:
		return "no matching package found in the configured sources", false
	case 0x8A150062:
		return "the package is already installed", true
	case 0x8A15010C:
		return "cancelled", false
	case 0x8A150045:
		return "another package operation is already running - WinGet allows only one at a time", false
	}
	return "", false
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
		args = []string{"list", "--accept-source-agreements", "--disable-interactivity"}
	case Chocolatey:
		args = []string{"list", "--limit-output"}
	}

	ctx, cancel := context.WithTimeout(ctx, 60*time.Second)
	defer cancel()

	cmd := exec.CommandContext(ctx, string(m), args...)
	procattr.Hide(cmd)
	out, err := cmd.CombinedOutput()
	if err != nil {
		// An older WinGet rejects --disable-interactivity outright. Retry
		// without it rather than reporting the whole app list as unavailable.
		if m == WinGet && strings.Contains(string(out), "disable-interactivity") {
			retry := exec.CommandContext(ctx, string(m), "list", "--accept-source-agreements")
			procattr.Hide(retry)
			out, err = retry.CombinedOutput()
		}
		if err != nil {
			return nil, fmt.Errorf("%s list failed: %w", m, err)
		}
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
	// single whitespace-delimited token. Matching tokens rather than doing a
	// substring search stops "Google.Chrome" reporting as installed because
	// "Google.ChromeRemoteDesktop" happens to be present.
	tokens := map[string]bool{}
	for _, field := range strings.Fields(text) {
		tokens[strings.ToLower(field)] = true
	}
	for _, a := range Apps() {
		if a.Winget != "" && tokens[strings.ToLower(a.Winget)] {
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

// UpgradeApps upgrades specific apps, which is what the per-app "Update"
// button in the UI needs. Upgrading everything when the technician asked for
// one package is not a reasonable interpretation of that click.
func UpgradeApps(ctx context.Context, ids []string, m PackageManager, sink Sink) []error {
	return forEachApp(ctx, ids, m, sink, "upgrade", func(pkgID string, m PackageManager) []string {
		if m == Chocolatey {
			return []string{"upgrade", pkgID, "-y", "--no-progress"}
		}
		return []string{"upgrade", "--id", pkgID, "--exact", "--silent",
			"--accept-package-agreements", "--accept-source-agreements"}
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
// output to the UI as it arrives.
//
// The previous implementation called CombinedOutput, which blocks until the
// process exits and only then replays every line at once. For a package
// install that means the log pane stays empty for the entire download and the
// technician has no way to tell a slow download from a hung one. Start/Wait
// with a pipe is the whole fix.
func streamExec(ctx context.Context, jobID, name string, args []string, sink Sink) error {
	if sink == nil {
		sink = func(Job) {}
	}
	sink(Job{
		ID:      jobID,
		Kind:    "started",
		Message: strings.Join(append([]string{name}, args...), " "),
		At:      time.Now(),
	})

	cmd := exec.CommandContext(ctx, name, args...)
	procattr.Hide(cmd)

	pipeReader, pipeWriter := io.Pipe()
	cmd.Stdout = pipeWriter
	cmd.Stderr = pipeWriter

	if err := cmd.Start(); err != nil {
		pipeWriter.Close()
		sink(Job{ID: jobID, Kind: "error", Message: err.Error(), At: time.Now()})
		return err
	}

	done := make(chan struct{})
	go func() {
		defer close(done)
		streamLines(pipeReader, jobID, sink)
	}()

	waitErr := cmd.Wait()
	pipeWriter.Close()
	<-done
	pipeReader.Close()

	if waitErr != nil {
		exitCode := -1
		var exitErr *exec.ExitError
		if errors.As(waitErr, &exitErr) {
			exitCode = exitErr.ExitCode()
		}

		if name == string(WinGet) {
			if meaning, benign := wingetExitMeaning(exitCode); meaning != "" {
				if benign {
					sink(Job{ID: jobID, Kind: "finished", Message: meaning, At: time.Now()})
					return nil
				}
				sink(Job{ID: jobID, Kind: "error", Message: meaning, At: time.Now()})
				return fmt.Errorf("%s: %s", name, meaning)
			}
			// An unrecognised WinGet code is far more useful as a hex HRESULT
			// than as the sign-extended decimal Go hands back.
			msg := fmt.Sprintf("%s exited with 0x%08X", name, uint32(exitCode))
			sink(Job{ID: jobID, Kind: "error", Message: msg, At: time.Now()})
			return errors.New(msg)
		}

		sink(Job{ID: jobID, Kind: "error", Message: waitErr.Error(), At: time.Now()})
		return waitErr
	}

	sink(Job{ID: jobID, Kind: "finished", Message: "done", At: time.Now()})
	return nil
}
