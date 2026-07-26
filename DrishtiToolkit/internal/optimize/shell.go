// Package optimize implements the toolkit's "Optimize" surface: app
// installation, system tweaks, optional features, one-shot fixes, and legacy
// panel launchers. Unlike internal/engine, these are not diagnostic modules —
// there is no finding, no report. Each action is either a direct, reversible
// configuration change or a launch of a native Windows tool.
//
// Safety posture carried over from the rest of the toolkit: nothing here
// downloads or executes a third-party binary, and nothing handles a
// credential. Where a real-world tool (Sysinternals Autologon, a WinGet
// reinstall) would normally fetch something from the internet, the action
// instead opens the matching native Windows UI or Store listing so the
// technician completes it themselves.
package optimize

import (
	"bufio"
	"context"
	"io"
	"os/exec"
	"time"

	"drishti/toolkit/internal/pshell"
)

// runPS runs a PowerShell script and returns combined stdout+stderr. Intended
// for short, synchronous commands (opening a control panel applet, toggling a
// registry value) where nothing needs to stream to the UI.
func runPS(ctx context.Context, script string) (string, error) {
	return pshell.Run(ctx, script)
}

// runPSTimeout is runPS with a bound, for commands that talk to services or
// the network and could otherwise hang a UI action forever.
func runPSTimeout(script string, timeout time.Duration) (string, error) {
	return pshell.RunTimeout(script, timeout)
}

// Job identifies a long-running streamed action for the UI (an app install, a
// feature install, a system scan). Mirrors engine.Event's shape closely enough
// that the frontend can reuse the same log rendering.
type Job struct {
	ID      string    `json:"id"`
	Kind    string    `json:"kind"` // log | started | finished | error
	Message string    `json:"message"`
	At      time.Time `json:"at"`
}

// Sink receives Job events as they happen.
type Sink func(Job)

// streamPS runs a script and streams each output line to sink under the given
// job id, then reports a final started/finished/error event.
func streamPS(ctx context.Context, id, script string, sink Sink) error {
	if sink == nil {
		sink = func(Job) {}
	}
	shell, err := pshell.Resolve()
	if err != nil {
		sink(Job{ID: id, Kind: "error", Message: err.Error(), At: time.Now()})
		return err
	}

	sink(Job{ID: id, Kind: "started", Message: "starting", At: time.Now()})

	cmd := exec.CommandContext(ctx, shell,
		"-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script)

	// Merge stdout and stderr into one ordered stream, same rationale as
	// engine.Runner: PowerShell writes warnings to stderr and interleaving
	// them in original order matters more than separating the channels.
	pipeReader, pipeWriter := io.Pipe()
	cmd.Stdout = pipeWriter
	cmd.Stderr = pipeWriter

	if err := cmd.Start(); err != nil {
		pipeWriter.Close()
		sink(Job{ID: id, Kind: "error", Message: err.Error(), At: time.Now()})
		return err
	}

	done := make(chan struct{})
	go func() {
		defer close(done)
		scanner := bufio.NewScanner(pipeReader)
		scanner.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)
		for scanner.Scan() {
			line := scanner.Text()
			if line == "" {
				continue
			}
			sink(Job{ID: id, Kind: "log", Message: line, At: time.Now()})
		}
	}()

	waitErr := cmd.Wait()
	pipeWriter.Close()
	<-done
	pipeReader.Close()

	if waitErr != nil {
		sink(Job{ID: id, Kind: "error", Message: waitErr.Error(), At: time.Now()})
		return waitErr
	}
	sink(Job{ID: id, Kind: "finished", Message: "done", At: time.Now()})
	return nil
}
