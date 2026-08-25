// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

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
	"bytes"
	"context"
	"io"
	"os/exec"
	"strings"
	"time"

	"drishti/toolkit/internal/procattr"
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

// scanLinesAny splits on CR, LF, or CRLF.
//
// This matters more than it looks. WinGet renders its download and install
// progress as a bar redrawn in place, terminated by a carriage return and no
// newline. A scanner that only breaks on LF therefore receives nothing at all
// until the command finishes, and the UI sits blank through a multi-minute
// download looking exactly like a hang. Breaking on CR as well turns each
// redraw into a line the UI can show.
func scanLinesAny(data []byte, atEOF bool) (advance int, token []byte, err error) {
	if atEOF && len(data) == 0 {
		return 0, nil, nil
	}
	if i := bytes.IndexAny(data, "\r\n"); i >= 0 {
		// Consume CRLF as a single break rather than emitting a blank line.
		if data[i] == '\r' && i+1 < len(data) && data[i+1] == '\n' {
			return i + 2, data[:i], nil
		}
		return i + 1, data[:i], nil
	}
	if atEOF {
		return len(data), data, nil
	}
	return 0, nil, nil
}

// progressGlyphs are the characters WinGet and friends draw progress bars and
// spinners with. A line made of nothing else carries no information a log pane
// can use, and at several redraws per second it drowns everything that does.
const progressGlyphs = "█▒░▓▀▄■▬-\\|/_. \t"

// isNoise reports whether a line is pure progress redraw.
func isNoise(line string) bool {
	trimmed := strings.TrimSpace(line)
	if trimmed == "" {
		return true
	}
	return strings.Trim(trimmed, progressGlyphs) == ""
}

// streamLines pumps a reader into sink, one event per line, dropping progress
// noise. Shared by streamPS and streamExec so both behave identically.
func streamLines(reader io.Reader, id string, sink Sink) {
	scanner := bufio.NewScanner(reader)
	scanner.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)
	scanner.Split(scanLinesAny)

	var last string
	for scanner.Scan() {
		line := strings.TrimRight(scanner.Text(), " \t")
		if isNoise(line) {
			continue
		}
		// A redrawn line repeats identically many times; send it once.
		if line == last {
			continue
		}
		last = line
		sink(Job{ID: id, Kind: "log", Message: line, At: time.Now()})
	}
}

// streamPS runs a script and streams each output line to sink under the given
// job id, then reports a final started/finished/error event.
func streamPS(ctx context.Context, id, script string, sink Sink) error {
	if sink == nil {
		sink = func(Job) {}
	}
	cmd, err := pshell.Command(ctx, script)
	if err != nil {
		sink(Job{ID: id, Kind: "error", Message: err.Error(), At: time.Now()})
		return err
	}

	sink(Job{ID: id, Kind: "started", Message: "starting", At: time.Now()})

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
		streamLines(pipeReader, id, sink)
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

// RunScriptFile runs a PowerShell .ps1 file with arguments, hidden, streaming
// each output line to sink under jobID. Used for the deep uninstaller, which
// lives as a script file shared with the console tool.
func RunScriptFile(ctx context.Context, jobID, scriptPath string, args []string, sink Sink) error {
	if sink == nil {
		sink = func(Job) {}
	}
	shell, err := pshell.Resolve()
	if err != nil {
		sink(Job{ID: jobID, Kind: "error", Message: err.Error(), At: time.Now()})
		return err
	}

	full := append([]string{
		"-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
		"-File", scriptPath,
	}, args...)

	cmd := exec.CommandContext(ctx, shell, full...)
	procattr.Hide(cmd)

	sink(Job{ID: jobID, Kind: "started", Message: "starting", At: time.Now()})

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
		sink(Job{ID: jobID, Kind: "error", Message: waitErr.Error(), At: time.Now()})
		return waitErr
	}
	sink(Job{ID: jobID, Kind: "finished", Message: "done", At: time.Now()})
	return nil
}
