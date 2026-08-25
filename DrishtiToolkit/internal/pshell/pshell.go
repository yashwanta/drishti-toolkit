// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

// Package pshell resolves and invokes a PowerShell interpreter. It is the one
// place that logic lives — internal/optimize and internal/browsermem both
// need it, and previously each carried its own copy.
package pshell

import (
	"bytes"
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"time"

	"drishti/toolkit/internal/procattr"
)

// Resolve locates an interpreter the same way internal/engine does: the
// absolute Windows PowerShell path first, since PATH is frequently broken on
// a machine that needs repair, falling back to whatever is on PATH.
func Resolve() (string, error) {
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
	return "", fmt.Errorf("no PowerShell interpreter found")
}

// Command builds a PowerShell invocation with the toolkit's standard flags and
// a hidden console. Use this rather than exec.Command directly, so no caller
// can accidentally flash a black window at the technician.
func Command(ctx context.Context, script string) (*exec.Cmd, error) {
	shell, err := Resolve()
	if err != nil {
		return nil, err
	}
	cmd := exec.CommandContext(ctx, shell,
		"-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script)
	procattr.Hide(cmd)
	return cmd, nil
}

// Run executes a script and returns combined stdout+stderr. Intended for
// short, synchronous commands where nothing needs to stream to the UI.
func Run(ctx context.Context, script string) (string, error) {
	cmd, err := Command(ctx, script)
	if err != nil {
		return "", err
	}
	var out bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &out
	err = cmd.Run()
	return out.String(), err
}

// RunTimeout is Run bounded by a fresh context, for callers that don't
// already have one to hand.
func RunTimeout(script string, timeout time.Duration) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	return Run(ctx, script)
}
