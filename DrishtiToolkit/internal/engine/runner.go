// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

// Package engine invokes PowerShell modules and turns their output into
// schema.ModuleResult values. It owns the three-channel protocol described in
// docs/SCHEMA.md: stdout for progress, a result file for data, exit code for
// success.
package engine

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"drishti/toolkit/internal/schema"
)

// Event is a progress notification emitted while a module runs. The GUI turns
// these into a live log pane and progress bar; the CLI prints them.
type Event struct {
	Module  string    `json:"module"`
	Kind    EventKind `json:"kind"`
	Percent int       `json:"percent,omitempty"`
	Message string    `json:"message"`
	At      time.Time `json:"at"`
}

type EventKind string

const (
	EventLog      EventKind = "log"
	EventProgress EventKind = "progress"
	EventStatus   EventKind = "status"
	EventStarted  EventKind = "started"
	EventFinished EventKind = "finished"
	EventError    EventKind = "error"
)

// Sink receives events as they happen. Implementations must be safe for
// concurrent use — modules run in parallel.
type Sink interface {
	Emit(Event)
}

// SinkFunc adapts a function to the Sink interface.
type SinkFunc func(Event)

func (f SinkFunc) Emit(e Event) { f(e) }

// discardSink is used when the caller does not want events.
type discardSink struct{}

func (discardSink) Emit(Event) {}

// RunOptions controls a single module invocation.
type RunOptions struct {
	// Apply switches the module out of read-only mode. Without it a module
	// must not change system state.
	Apply bool
	// ActionID selects which remediation to apply. Meaningful only with Apply.
	ActionID string
	// ConfigPath points at the org policy file, if any.
	ConfigPath string
	// Days is the lookback window for event-log-backed modules.
	Days int
	// Timeout bounds a single module. Zero means DefaultTimeout.
	Timeout time.Duration
	// LedgerPath is where a mutating engine records its undo entry. Engines
	// write to the ledger themselves, before making a change, so that a crash
	// mid-repair still leaves a recoverable trail.
	LedgerPath string
	// Session tags ledger entries so a run can be traced end to end.
	Session string
}

// DefaultTimeout bounds a module run. Hardware and event-log collection on a
// slow spinning disk genuinely can take minutes, so this is generous; the goal
// is to catch a hung module, not to rush a slow one.
const DefaultTimeout = 10 * time.Minute

// Runner executes PowerShell engines.
type Runner struct {
	// EnginesDir holds the .ps1 files.
	EnginesDir string
	// PowerShell is the interpreter path. Resolved by NewRunner.
	PowerShell string
	// WorkDir is where result files and per-module logs are written.
	WorkDir string

	mu sync.Mutex
}

// NewRunner locates PowerShell and prepares a working directory.
//
// Windows PowerShell 5.1 is preferred over PowerShell 7 despite being older:
// it is present on every Windows 10/11 install, which is the entire point of a
// portable toolkit. pwsh is used only when powershell.exe is somehow absent.
func NewRunner(enginesDir, workDir string) (*Runner, error) {
	if enginesDir == "" {
		return nil, errors.New("engines directory not set")
	}
	if _, err := os.Stat(enginesDir); err != nil {
		return nil, fmt.Errorf("engines directory %q: %w", enginesDir, err)
	}
	if err := os.MkdirAll(workDir, 0o755); err != nil {
		return nil, fmt.Errorf("create work directory: %w", err)
	}

	shell, err := findPowerShell()
	if err != nil {
		return nil, err
	}

	return &Runner{
		EnginesDir: enginesDir,
		PowerShell: shell,
		WorkDir:    workDir,
	}, nil
}

func findPowerShell() (string, error) {
	// Absolute path first: PATH can be hijacked, and in a repair context it is
	// frequently broken outright.
	if root := os.Getenv("SystemRoot"); root != "" {
		candidate := filepath.Join(root, "System32", "WindowsPowerShell", "v1.0", "powershell.exe")
		if _, err := os.Stat(candidate); err == nil {
			return candidate, nil
		}
	}
	for _, name := range []string{"powershell.exe", "pwsh.exe", "pwsh"} {
		if path, err := exec.LookPath(name); err == nil {
			return path, nil
		}
	}
	return "", errors.New("no PowerShell interpreter found (looked for powershell.exe and pwsh)")
}

// Run executes one module and returns its parsed result.
//
// A module is considered failed if it exits non-zero, times out, or writes a
// result file the core cannot validate. In every one of those cases a
// synthesised failed ModuleResult is returned alongside the error, so a caller
// aggregating a scan always has something to put in the report.
func (r *Runner) Run(ctx context.Context, module string, opts RunOptions, sink Sink) (*schema.ModuleResult, error) {
	if sink == nil {
		sink = discardSink{}
	}
	started := time.Now()

	emit := func(kind EventKind, msg string, pct int) {
		sink.Emit(Event{Module: module, Kind: kind, Message: msg, Percent: pct, At: time.Now()})
	}

	scriptPath := filepath.Join(r.EnginesDir, module+".ps1")
	if _, err := os.Stat(scriptPath); err != nil {
		err = fmt.Errorf("engine %q not found at %s", module, scriptPath)
		emit(EventError, err.Error(), 0)
		return failedResult(module, started, err, -1), err
	}

	timeout := opts.Timeout
	if timeout <= 0 {
		timeout = DefaultTimeout
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()

	resultPath := filepath.Join(r.WorkDir, fmt.Sprintf("%s-%d.json", module, time.Now().UnixNano()))
	defer os.Remove(resultPath)

	args := []string{
		"-NoProfile",
		"-NonInteractive",
		"-ExecutionPolicy", "Bypass",
		"-File", scriptPath,
		"-ResultPath", resultPath,
	}
	if opts.Days > 0 {
		args = append(args, "-Days", strconv.Itoa(opts.Days))
	}
	if opts.ConfigPath != "" {
		args = append(args, "-ConfigPath", opts.ConfigPath)
	}
	if opts.LedgerPath != "" {
		args = append(args, "-LedgerPath", opts.LedgerPath)
	}
	if opts.Session != "" {
		args = append(args, "-Session", opts.Session)
	}
	if opts.Apply {
		// -Apply is only ever passed alongside an explicit action. A bare
		// -Apply would leave it to the engine to decide what to change, which
		// is exactly the ambiguity this contract exists to remove.
		if opts.ActionID == "" {
			err := fmt.Errorf("refusing to run %q with -Apply but no action id", module)
			emit(EventError, err.Error(), 0)
			return failedResult(module, started, err, -1), err
		}
		args = append(args, "-Apply", "-ActionId", opts.ActionID)
	}

	cmd := exec.CommandContext(ctx, r.PowerShell, args...)
	cmd.Dir = r.EnginesDir
	// Hide the PowerShell console window — technicians should not see a flash
	// of a black terminal every time a module runs.
	cmd.SysProcAttr = &syscall.SysProcAttr{
		HideWindow:    true,
		CreationFlags: 0x08000000, // CREATE_NO_WINDOW
	}

	// Merge stdout and stderr into one ordered stream. PowerShell writes
	// warnings to stderr, and interleaving them with progress in original
	// order is far more useful to a technician than two separate logs.
	pipeReader, pipeWriter := io.Pipe()
	cmd.Stdout = pipeWriter
	cmd.Stderr = pipeWriter

	emit(EventStarted, fmt.Sprintf("Running %s", module), 0)

	if err := cmd.Start(); err != nil {
		pipeWriter.Close()
		err = fmt.Errorf("start engine %q: %w", module, err)
		emit(EventError, err.Error(), 0)
		return failedResult(module, started, err, -1), err
	}

	// Open the transcript file before the engine starts so lines are written
	// incrementally.  A transcript written only at process-exit is lost when
	// the application is killed mid-scan (e.g. user closes the window while
	// a hung DISM is running) — incremental writes survive that scenario and
	// let technicians see exactly where the engine was when it stopped.
	logFile, logPath := r.createTranscriptFile(module)

	var transcript strings.Builder
	done := make(chan struct{})
	go func() {
		defer close(done)
		defer func() {
			if logFile != nil {
				logFile.Close()
			}
		}()
		scanner := bufio.NewScanner(pipeReader)
		// Engines can emit long inventory lines; the 64KB default is not enough.
		scanner.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)
		for scanner.Scan() {
			line := scanner.Text()
			transcript.WriteString(line)
			transcript.WriteByte('\n')
			if logFile != nil {
				fmt.Fprintln(logFile, line)
			}
			kind, pct, msg := parseLine(line)
			sink.Emit(Event{Module: module, Kind: kind, Percent: pct, Message: msg, At: time.Now()})
		}
	}()

	waitErr := cmd.Wait()
	// Closing the write end unblocks the scanner goroutine so it can drain and
	// exit. Without this the <-done below deadlocks.
	pipeWriter.Close()
	<-done
	pipeReader.Close()

	exitCode := 0
	var exitErr *exec.ExitError
	if errors.As(waitErr, &exitErr) {
		exitCode = exitErr.ExitCode()
	} else if waitErr != nil {
		exitCode = -1
	}

	// logPath was set by createTranscriptFile; nothing more to write.

	if ctx.Err() == context.DeadlineExceeded {
		err := fmt.Errorf("engine %q exceeded its %s timeout", module, timeout)
		emit(EventError, err.Error(), 0)
		res := failedResult(module, started, err, exitCode)
		res.LogPath = logPath
		return res, err
	}

	// When the engine exits non-zero it still tries to write a result file via
	// Complete-Module -Failed. Prefer that over a bare synthesised result: it
	// carries the actual error text the script captured in its catch block.
	data, readErr := os.ReadFile(resultPath)
	if readErr != nil {
		var noFileErr error
		if waitErr != nil {
			noFileErr = fmt.Errorf("engine %q exited with code %d and wrote no result file", module, exitCode)
		} else {
			noFileErr = fmt.Errorf("engine %q exited cleanly but wrote no result file", module)
		}
		emit(EventError, noFileErr.Error(), 0)
		res := failedResult(module, started, noFileErr, exitCode)
		res.LogPath = logPath
		return res, noFileErr
	}

	result, parseErr := schema.ParseModuleResult(data)
	if parseErr != nil {
		emit(EventError, parseErr.Error(), 0)
		res := failedResult(module, started, parseErr, exitCode)
		res.LogPath = logPath
		return res, parseErr
	}

	result.DurationMS = time.Since(started).Milliseconds()
	result.ExitCode = exitCode
	result.LogPath = logPath

	if waitErr != nil {
		// Non-zero exit with a valid result file: the script's catch block ran.
		// Return the result so the UI shows the error detail, alongside err.
		err := fmt.Errorf("engine %q exited with code %d: %s", module, exitCode, result.Error)
		emit(EventError, err.Error(), 0)
		return result, err
	}

	emit(EventFinished, fmt.Sprintf("%s finished: %d finding(s), worst %s",
		module, len(result.Findings), result.WorstSeverity()), 100)

	return result, nil
}

// RunAll executes several modules concurrently and assembles a report.
//
// Concurrency is bounded: CIM queries and event-log reads contend badly, and a
// machine sick enough to need this toolkit is not one to hammer with twenty
// parallel WMI calls.
func (r *Runner) RunAll(ctx context.Context, modules []string, opts RunOptions, sink Sink, maxParallel int) []schema.ModuleResult {
	if maxParallel <= 0 {
		maxParallel = 4
	}
	// A sweep is always read-only. Applying a fix is a deliberate, single,
	// confirmed act — never something that rides along with a scan.
	opts.Apply = false
	opts.ActionID = ""
	results := make([]schema.ModuleResult, len(modules))
	sem := make(chan struct{}, maxParallel)
	var wg sync.WaitGroup

	for i, module := range modules {
		wg.Add(1)
		go func(index int, name string) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()

			// A panic in one module must not take down the whole scan.
			defer func() {
				if rec := recover(); rec != nil {
					results[index] = *failedResult(name, time.Now(),
						fmt.Errorf("internal panic: %v", rec), -1)
				}
			}()

			res, _ := r.Run(ctx, name, opts, sink)
			results[index] = *res
		}(i, module)
	}
	wg.Wait()
	return results
}

// createTranscriptFile opens a fresh log file for a module run so lines can
// be written incrementally as they arrive.  Writing line-by-line (rather than
// buffering until process exit) means the log survives if the application is
// killed while an engine is still running — e.g. a hung DISM call.
//
// The caller is responsible for closing the returned *os.File.  An empty path
// is returned (and a nil file) when the file cannot be created; callers must
// tolerate nil without panicking.
func (r *Runner) createTranscriptFile(module string) (*os.File, string) {
	r.mu.Lock()
	defer r.mu.Unlock()

	name := fmt.Sprintf("%s-%s.log", module, time.Now().Format("20060102-150405"))
	path := filepath.Join(r.WorkDir, name)
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
	if err != nil {
		return nil, ""
	}
	return f, path
}

// writeTranscript is kept as a fallback for callers that still have a content
// string and no pre-opened file (e.g. error paths that bypass createTranscriptFile).
func (r *Runner) writeTranscript(module, content string) string {
	if content == "" {
		return ""
	}
	r.mu.Lock()
	defer r.mu.Unlock()

	name := fmt.Sprintf("%s-%s.log", module, time.Now().Format("20060102-150405"))
	path := filepath.Join(r.WorkDir, name)
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		return ""
	}
	return path
}

// parseLine interprets the @PROGRESS and @STATUS prefixes from the engine
// contract. Anything else is an ordinary log line.
func parseLine(line string) (EventKind, int, string) {
	trimmed := strings.TrimSpace(line)

	if rest, ok := strings.CutPrefix(trimmed, "@PROGRESS "); ok {
		percentText, message, _ := strings.Cut(rest, " ")
		percent, err := strconv.Atoi(percentText)
		if err != nil {
			// Malformed progress line: keep the text rather than dropping it.
			return EventLog, 0, trimmed
		}
		if percent < 0 {
			percent = 0
		}
		if percent > 100 {
			percent = 100
		}
		return EventProgress, percent, message
	}

	if rest, ok := strings.CutPrefix(trimmed, "@STATUS "); ok {
		return EventStatus, 0, rest
	}

	return EventLog, 0, line
}

func failedResult(module string, started time.Time, err error, exitCode int) *schema.ModuleResult {
	return &schema.ModuleResult{
		Schema:      schema.Version,
		Module:      module,
		Status:      schema.StatusFailed,
		Error:       err.Error(),
		StartedAt:   started.UTC(),
		CompletedAt: time.Now().UTC(),
		DurationMS:  time.Since(started).Milliseconds(),
		ExitCode:    exitCode,
		Findings:    []schema.Finding{},
	}
}
