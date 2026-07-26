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

// Run executes a script and returns combined stdout+stderr. Intended for
// short, synchronous commands where nothing needs to stream to the UI.
func Run(ctx context.Context, script string) (string, error) {
	shell, err := Resolve()
	if err != nil {
		return "", err
	}
	cmd := exec.CommandContext(ctx, shell,
		"-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script)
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
