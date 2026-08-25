// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package main

// Wails bindings for the in-app deep uninstaller: list installed programs,
// and run the reversible deep-uninstall (vendor uninstaller + leftover
// quarantine) with output streamed to the UI.
//
// The heavy lifting stays in tools\Deep-Uninstall.ps1 so the console tool and
// the GUI share one implementation, and one place to keep the quarantine
// safety correct.

import (
	"context"
	"encoding/json"
	"fmt"
	"path/filepath"
	"strings"
	"time"

	"github.com/wailsapp/wails/v2/pkg/runtime"

	"drishti/toolkit/internal/optimize"
	"drishti/toolkit/internal/pshell"
	"drishti/toolkit/internal/sysinfo"
)

// InstalledProgram is one entry in Add/Remove Programs.
type InstalledProgram struct {
	Name            string `json:"name"`
	Publisher       string `json:"publisher"`
	Version         string `json:"version"`
	InstallLocation string `json:"installLocation"`
}

// enumScript lists installed programs from both uninstall hives as JSON.
const enumScript = `
$keys = @(
  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
$seen = @{}
$out = New-Object System.Collections.ArrayList
foreach ($k in $keys) {
  foreach ($app in (Get-ItemProperty -Path $k -ErrorAction SilentlyContinue)) {
    $dn = "$($app.DisplayName)"
    if (-not $dn) { continue }
    if ($app.SystemComponent -eq 1) { continue }
    if ($seen.ContainsKey($dn)) { continue }
    $seen[$dn] = $true
    [void]$out.Add([ordered]@{
      name = $dn
      publisher = "$($app.Publisher)"
      version = "$($app.DisplayVersion)"
      installLocation = "$($app.InstallLocation)"
    })
  }
}
$out | Sort-Object name | ConvertTo-Json -Compress
`

// ListInstalledPrograms returns every entry in Add/Remove Programs.
func (a *App) ListInstalledPrograms() ([]InstalledProgram, error) {
	ctx, cancel := context.WithTimeout(a.ctx, 60*time.Second)
	defer cancel()

	out, err := pshell.Run(ctx, enumScript)
	if err != nil && out == "" {
		return nil, fmt.Errorf("list installed programs: %w", err)
	}

	trimmed := trimJSON(out)
	if trimmed == "" {
		return []InstalledProgram{}, nil
	}

	// A single object comes back unwrapped; normalise to an array.
	if trimmed[0] == '{' {
		trimmed = "[" + trimmed + "]"
	}

	var progs []InstalledProgram
	if err := json.Unmarshal([]byte(trimmed), &progs); err != nil {
		return nil, fmt.Errorf("parse program list: %w", err)
	}
	return progs, nil
}

// DeepUninstall runs the reversible deep-uninstall for one or more programs,
// each in turn, streaming progress to the UI. scanOnly previews the leftovers
// without removing them. Programs are processed sequentially rather than in
// parallel: two uninstallers running at once fight over the installer mutex
// and produce interleaved, unreadable output.
func (a *App) DeepUninstall(names []string, scanOnly bool) error {
	if !sysinfo.IsElevated() {
		return fmt.Errorf("administrative rights are required to uninstall software")
	}
	if len(names) == 0 {
		return fmt.Errorf("no program selected")
	}

	script := filepath.Join(sysinfo.ToolsDir(), "Deep-Uninstall.ps1")
	sink := a.optimizeSink()

	go func() {
		for _, name := range names {
			if name == "" {
				continue
			}
			// -Yes drives the confirmation non-interactively; the quarantine
			// safety (reg export + folder move + restore point) still applies,
			// so a GUI click is as reversible as the console run.
			args := []string{"-Name", name, "-Yes"}
			if scanOnly {
				args = append(args, "-ScanOnly")
			}
			if a.log != nil {
				a.log.Write("optimize.uninstall.start", name, "Deep uninstall started",
					map[string]any{"name": name, "scanOnly": scanOnly})
			}
			err := optimize.RunScriptFile(a.ctx, "uninstall:"+name, script, args, sink)
			msg := ""
			if err != nil {
				msg = err.Error()
			}
			if a.log != nil {
				a.log.Write("optimize.uninstall.done", name, "Deep uninstall finished",
					map[string]any{"name": name, "error": msg})
			}
		}
		runtime.EventsEmit(a.ctx, "optimize:complete",
			map[string]any{"kind": "deep-uninstall", "count": len(names)})
	}()
	return nil
}

// trimJSON strips whitespace and a UTF-8 BOM PowerShell may prepend.
func trimJSON(s string) string {
	s = strings.TrimPrefix(s, "\ufeff")
	return strings.TrimSpace(s)
}
