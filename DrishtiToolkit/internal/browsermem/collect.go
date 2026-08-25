// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package browsermem

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"time"

	"drishti/toolkit/internal/pshell"
)

// browserFilter is the WMI/CIM filter clause for the five executables this
// diagnostic looks for. One query enumerates every one of them, which is
// what keeps a process from ever being read twice.
const browserFilter = `Name='chrome.exe' OR Name='msedge.exe' OR Name='firefox.exe' OR Name='brave.exe' OR Name='opera.exe'`

// collectScript gathers everything in one PowerShell invocation: installed
// and visible RAM from Win32_OperatingSystem/Win32_ComputerSystem, and every
// matching browser process from a single Win32_Process query (which carries
// WorkingSetSize, CommandLine and ExecutablePath together, so there is no
// second pass to reconcile against the first). CommandLine/ExecutablePath
// come back $null for processes CIM can't inspect (a different user's
// session, or one that exited mid-query) — ConvertTo-Json renders that as
// JSON null, which the Go side treats as "unknown", not an error.
const collectScript = `
$ErrorActionPreference = 'SilentlyContinue'
$cs = Get-CimInstance Win32_ComputerSystem
$os = Get-CimInstance Win32_OperatingSystem
[array]$procs = Get-CimInstance Win32_Process -Filter "` + browserFilter + `" | ForEach-Object {
  [PSCustomObject]@{
    pid  = $_.ProcessId
    name = $_.Name
    cmd  = $_.CommandLine
    path = $_.ExecutablePath
    ws   = $_.WorkingSetSize
  }
}
[PSCustomObject]@{
  installed = [int64]$cs.TotalPhysicalMemory
  visible   = [int64]($os.TotalVisibleMemorySize * 1024)
  free      = [int64]($os.FreePhysicalMemory * 1024)
  procs     = $procs
} | ConvertTo-Json -Depth 4 -Compress
`

type rawProcess struct {
	PID  int     `json:"pid"`
	Name string  `json:"name"`
	Cmd  *string `json:"cmd"`
	Path *string `json:"path"`
	WS   *int64  `json:"ws"`
}

type rawPayload struct {
	Installed int64        `json:"installed"`
	Visible   int64        `json:"visible"`
	Free      int64        `json:"free"`
	Procs     []rawProcess `json:"procs"`
}

// Collect gathers current system memory and browser process facts. It never
// returns an error for an individual process it couldn't fully inspect —
// those become entries with blank/zero fields plus a line in warnings — only
// for a failure severe enough that no data could be gathered at all (no
// PowerShell interpreter, or CIM itself unreachable).
func Collect(ctx context.Context) (SystemMemory, []ProcessSample, []string, error) {
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()

	out, err := pshell.Run(ctx, collectScript)
	if err != nil {
		return SystemMemory{}, nil, nil, fmt.Errorf("collect browser memory data: %w", err)
	}

	trimmed := strings.TrimSpace(out)
	if trimmed == "" {
		return SystemMemory{}, nil, nil, fmt.Errorf("collect browser memory data: no output from PowerShell")
	}

	var payload rawPayload
	if err := json.Unmarshal([]byte(trimmed), &payload); err != nil {
		return SystemMemory{}, nil, nil, fmt.Errorf("parse browser memory data: %w", err)
	}

	system := SystemMemory{
		InstalledBytes: payload.Installed,
		VisibleBytes:   payload.Visible,
		AvailableBytes: payload.Free,
	}
	system.UsedBytes = system.VisibleBytes - system.AvailableBytes
	if system.UsedBytes < 0 {
		system.UsedBytes = 0
	}
	if system.VisibleBytes > 0 {
		system.UsedPercent = float64(system.UsedBytes) / float64(system.VisibleBytes) * 100
	}
	// Installed RAM is occasionally unavailable (some VMs, some OEM firmware
	// tables). Fall back to visible memory so percentages elsewhere in the
	// report still have a sane denominator instead of dividing by zero.
	if system.InstalledBytes <= 0 {
		system.InstalledBytes = system.VisibleBytes
	}

	var warnings []string
	samples := make([]ProcessSample, 0, len(payload.Procs))
	for _, p := range payload.Procs {
		s := ProcessSample{PID: p.PID, ExeName: strings.ToLower(p.Name)}
		if p.WS != nil {
			s.WorkingSetBytes = *p.WS
		}
		if p.Cmd != nil {
			s.CommandLine = *p.Cmd
		}
		if p.Path != nil {
			s.ExePath = *p.Path
		}
		if p.Cmd == nil && p.Path == nil && p.WS == nil {
			warnings = append(warnings, fmt.Sprintf("PID %d (%s) could not be fully inspected — it may have exited during the scan, or belongs to another user session.", p.PID, p.Name))
		}
		samples = append(samples, s)
	}

	return system, samples, warnings, nil
}
