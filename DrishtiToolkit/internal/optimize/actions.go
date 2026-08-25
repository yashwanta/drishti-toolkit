// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package optimize

import (
	"context"
	"encoding/json"
	"fmt"
	"os/exec"
	"strings"
	"time"
)

// ByID indexes helpers, mirroring engine.Registry.Get but for the much
// simpler catalogues in this package — no categories, no elevation matrix,
// just "does this id exist".

func FindTweak(id string) (Tweak, bool) {
	for _, t := range Tweaks() {
		if t.ID == id {
			return t, true
		}
	}
	return Tweak{}, false
}

func FindFeature(id string) (Feature, bool) {
	for _, f := range Features() {
		if f.ID == id {
			return f, true
		}
	}
	return Feature{}, false
}

func FindFix(id string) (Fix, bool) {
	for _, f := range Fixes() {
		if f.ID == id {
			return f, true
		}
	}
	return Fix{}, false
}

func FindPanel(id string) (LegacyPanel, bool) {
	for _, p := range LegacyPanels() {
		if p.ID == id {
			return p, true
		}
	}
	return LegacyPanel{}, false
}

// DefaultTweakTimeout bounds a tweak that does not ask for longer. Most of
// them write one registry value and return immediately.
const DefaultTweakTimeout = 2 * time.Minute

// ApplyTweak runs a tweak's Apply script and returns its combined output.
func ApplyTweak(t Tweak) (string, error) {
	timeout := DefaultTweakTimeout
	if t.TimeoutSeconds > 0 {
		timeout = time.Duration(t.TimeoutSeconds) * time.Second
	}
	return runPSTimeout(t.Apply, timeout)
}

// UndoTweak runs a tweak's Undo script. Callers must check t.OneShot first —
// one-shot tweaks have no Undo script to run.
func UndoTweak(t Tweak) (string, error) {
	if t.Undo == "" {
		return "", fmt.Errorf("%s has no undo action", t.Name)
	}
	return runPSTimeout(t.Undo, 2*time.Minute)
}

// CheckTweakState evaluates a toggle tweak's Check script and reports whether
// it is currently "on". Non-toggle tweaks always report false.
func CheckTweakState(t Tweak) bool {
	if !t.Toggle || t.Check == "" {
		return false
	}
	out, err := runPSTimeout(t.Check, 10*time.Second)
	return err == nil && strings.TrimSpace(out) == "1"
}

// CheckToggleStates evaluates every preference tweak's Check script in a
// single PowerShell invocation and returns id -> on/off. One process launch
// for ~20 checks instead of one each keeps opening the Tweaks tab fast.
func CheckToggleStates() (map[string]bool, error) {
	var b strings.Builder
	b.WriteString("$__r = [ordered]@{}\n")
	for _, t := range Tweaks() {
		if !t.Toggle || t.Check == "" {
			continue
		}
		b.WriteString("$__r['" + t.ID + "'] = [string]($__v = " + t.Check + ")\n")
	}
	b.WriteString("$__r | ConvertTo-Json -Compress")

	out, err := runPSTimeout(b.String(), 30*time.Second)
	if err != nil {
		return nil, fmt.Errorf("check tweak states: %w", err)
	}
	trimmed := strings.TrimSpace(out)
	if trimmed == "" {
		return map[string]bool{}, nil
	}

	var raw map[string]string
	if err := json.Unmarshal([]byte(trimmed), &raw); err != nil {
		return nil, fmt.Errorf("parse tweak states: %w", err)
	}
	states := map[string]bool{}
	for id, v := range raw {
		states[id] = strings.TrimSpace(v) == "1"
	}
	return states, nil
}

// InstallFeature runs a feature's enable script, streamed since DISM-backed
// features can take a while.
func InstallFeature(ctx context.Context, f Feature, sink Sink) error {
	return streamPS(ctx, f.ID, f.Enable, sink)
}

// RunFix runs a one-shot fix, streamed since some (system corruption scan,
// Windows Update reset) take minutes.
func RunFix(ctx context.Context, f Fix, sink Sink) error {
	return streamPS(ctx, f.ID, f.Command, sink)
}

// OpenPanel launches a legacy Windows applet directly — no shell, no
// interpolation, just the literal executable and arguments the catalogue
// declared, so nothing derived from user input ever reaches exec.Command.
func OpenPanel(p LegacyPanel) error {
	cmd := exec.Command(p.Command, p.Args...)
	return cmd.Start()
}

// EnableOpenSSHServer installs and starts the OpenSSH Server capability —
// the one "Remote Access" action, kept out of the Feature catalogue because
// it also needs a firewall rule and a service start, not just a DISM enable.
func EnableOpenSSHServer(ctx context.Context, sink Sink) error {
	const script = `$cap = Get-WindowsCapability -Online -Name 'OpenSSH.Server*' | Select-Object -First 1
if ($cap -and $cap.State -ne 'Installed') {
  Add-WindowsCapability -Online -Name $cap.Name | Out-Null
}
Set-Service sshd -StartupType Automatic
Start-Service sshd
if (-not (Get-NetFirewallRule -Name sshd -ErrorAction SilentlyContinue)) {
  New-NetFirewallRule -Name sshd -DisplayName 'OpenSSH Server (sshd)' -Enabled True -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 | Out-Null
}
Write-Output 'OpenSSH Server enabled and listening on port 22.'`
	return streamPS(ctx, "openssh_enable", script, sink)
}
