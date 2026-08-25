// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package browsermem

import (
	"fmt"
	"sort"
	"strings"
	"time"
)

// Thresholds. Two independent checks feed the overall Status: whether the
// system as a whole is under memory pressure, and whether browsers
// specifically account for an outsized share of installed RAM. Either one
// tripping is enough to raise the verdict — a technician needs to know both
// "this machine is low on memory" and "and browsers are why", and they don't
// always coincide (a machine can be critically low on RAM for reasons that
// have nothing to do with the browser, or a browser can be hogging half the
// machine's RAM on a system that still has headroom).
const (
	SystemElevatedPercent = 75.0
	SystemCriticalPercent = 90.0

	BrowserElevatedPercent = 40.0
	BrowserCriticalPercent = 65.0
)

// knownBrowsers is the fixed, ordered catalogue of executables this
// diagnostic looks for. Order here is the order Report.Browsers is rendered
// in, so it stays stable across scans.
var knownBrowsers = []struct {
	Label, Exe string
}{
	{"Google Chrome", "chrome.exe"},
	{"Microsoft Edge", "msedge.exe"},
	{"Mozilla Firefox", "firefox.exe"},
	{"Brave", "brave.exe"},
	{"Opera", "opera.exe"},
}

// FormatBytes renders a byte count the way Task Manager does: base-1024,
// one decimal place above KB, no decimal for bytes/negative/zero.
func FormatBytes(n int64) string {
	if n <= 0 {
		return "0 B"
	}
	const unit = 1024.0
	units := []string{"B", "KB", "MB", "GB", "TB"}
	f := float64(n)
	i := 0
	for f >= unit && i < len(units)-1 {
		f /= unit
		i++
	}
	if i == 0 {
		return fmt.Sprintf("%d %s", n, units[i])
	}
	return fmt.Sprintf("%.1f %s", f, units[i])
}

// ClassifyProcessType reads a browser's --type=<value> command-line flag.
// A process with no --type flag is the browser's own main process. An empty
// commandLine (access denied, or the process exited before it could be
// read) classifies as unknown rather than guessed at.
func ClassifyProcessType(commandLine string) ProcessType {
	if strings.TrimSpace(commandLine) == "" {
		return TypeUnknown
	}
	const flag = "--type="
	idx := strings.Index(commandLine, flag)
	if idx == -1 {
		return TypeBrowserMain
	}
	rest := commandLine[idx+len(flag):]
	end := strings.IndexAny(rest, " \t\"")
	if end != -1 {
		rest = rest[:end]
	}
	switch strings.ToLower(rest) {
	case "renderer":
		return TypeRenderer
	case "gpu-process":
		return TypeGPU
	case "utility":
		return TypeUtility
	case "extension":
		return TypeExtension
	case "broker":
		return TypeBroker
	case "zygote", "zygote-fork":
		return TypeZygote
	case "":
		return TypeUnknown
	default:
		return TypeOther
	}
}

// GroupByBrowser aggregates raw samples into per-browser groups.
//
// Two defences against double-counting: samples are first deduplicated by
// PID (a PID can only be one process, however many times it appears in the
// input), and only PIDs matching one of the five known executables are
// grouped at all — anything else is silently ignored rather than lumped into
// an "other" bucket that would make totals hard to trust.
func GroupByBrowser(samples []ProcessSample) []BrowserGroup {
	seen := make(map[int]ProcessSample, len(samples))
	order := make([]int, 0, len(samples))
	for _, s := range samples {
		if _, ok := seen[s.PID]; !ok {
			order = append(order, s.PID)
		}
		seen[s.PID] = s // last observation for a PID wins
	}

	byExe := map[string][]ProcessSample{}
	for _, pid := range order {
		s := seen[pid]
		exe := strings.ToLower(strings.TrimSpace(s.ExeName))
		byExe[exe] = append(byExe[exe], s)
	}

	var groups []BrowserGroup
	for _, b := range knownBrowsers {
		samples, ok := byExe[b.Exe]
		if !ok || len(samples) == 0 {
			continue
		}
		group := BrowserGroup{Browser: b.Label, ExeName: b.Exe}
		for _, s := range samples {
			ws := s.WorkingSetBytes
			if ws < 0 {
				ws = 0
			}
			group.Processes = append(group.Processes, ProcessInfo{
				PID:             s.PID,
				ExeName:         b.Exe,
				Type:            ClassifyProcessType(s.CommandLine),
				WorkingSetBytes: ws,
				ExePath:         s.ExePath,
			})
			group.WorkingSetBytes += ws
		}
		group.ProcessCount = len(group.Processes)
		sort.Slice(group.Processes, func(i, j int) bool {
			return group.Processes[i].WorkingSetBytes > group.Processes[j].WorkingSetBytes
		})
		groups = append(groups, group)
	}
	return groups
}

// classifyStatus applies the threshold pair and explains which one (if any)
// fired, so the UI has something more useful to say than just a verdict.
func classifyStatus(systemUsedPercent, browserPercentOfInstalled float64) (Status, string) {
	switch {
	case systemUsedPercent >= SystemCriticalPercent:
		return StatusCritical, fmt.Sprintf("System memory is at %.0f%% used, at or above the %.0f%% critical threshold.", systemUsedPercent, SystemCriticalPercent)
	case browserPercentOfInstalled >= BrowserCriticalPercent:
		return StatusCritical, fmt.Sprintf("Browsers alone account for %.0f%% of installed RAM, at or above the %.0f%% critical threshold.", browserPercentOfInstalled, BrowserCriticalPercent)
	case systemUsedPercent >= SystemElevatedPercent:
		return StatusElevated, fmt.Sprintf("System memory is at %.0f%% used, at or above the %.0f%% elevated threshold.", systemUsedPercent, SystemElevatedPercent)
	case browserPercentOfInstalled >= BrowserElevatedPercent:
		return StatusElevated, fmt.Sprintf("Browsers alone account for %.0f%% of installed RAM, at or above the %.0f%% elevated threshold.", browserPercentOfInstalled, BrowserElevatedPercent)
	default:
		return StatusNormal, "System memory and browser memory use are both within normal range."
	}
}

// BuildReport is the pure aggregation step: given system memory facts and a
// raw process sample list (plus any collection warnings), it produces the
// complete Report the UI renders. Nothing here touches the OS, which is what
// makes it straightforward to unit test.
func BuildReport(system SystemMemory, samples []ProcessSample, warnings []string) Report {
	groups := GroupByBrowser(samples)

	var combined int64
	for _, g := range groups {
		combined += g.WorkingSetBytes
	}

	var browserPercent float64
	if system.InstalledBytes > 0 {
		browserPercent = float64(combined) / float64(system.InstalledBytes) * 100
	}

	status, reason := classifyStatus(system.UsedPercent, browserPercent)

	return Report{
		GeneratedAt:            time.Now().UTC(),
		System:                 system,
		Browsers:               groups,
		CombinedBrowserBytes:   combined,
		CombinedBrowserPercent: browserPercent,
		Status:                 status,
		StatusReason:           reason,
		Warnings:               warnings,
	}
}
