// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

// Package cli implements the headless mode of the toolkit. The same binary
// that shows a GUI runs unattended under an RMM agent or an Intune
// remediation script when given a subcommand.
package cli

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"drishti/toolkit/internal/audit"
	"drishti/toolkit/internal/engine"
	"drishti/toolkit/internal/report"
	"drishti/toolkit/internal/schema"
	"drishti/toolkit/internal/sysinfo"
)

// Build metadata, injected at link time by build.ps1.
var (
	Name    = "Drishti Toolkit"
	Version = "dev"
	Commit  = ""
)

// IsHeadless reports whether the arguments request CLI mode. With no
// arguments the binary opens the GUI, which is what a technician
// double-clicking it from a USB stick expects.
func IsHeadless(args []string) bool {
	for _, a := range args {
		if !strings.HasPrefix(a, "-") {
			return true
		}
		// Allow `toolkit.exe --help` to reach the CLI help rather than
		// silently opening a window.
		if a == "-h" || a == "--help" || a == "-help" {
			return true
		}
	}
	return false
}

// Run dispatches a subcommand and returns the process exit code.
func Run(args []string) int {
	if len(args) == 0 {
		usage(os.Stdout)
		return schema.ExitUsage
	}

	switch args[0] {
	case "scan":
		return runScan(args[1:])
	case "list":
		return runList(args[1:])
	case "fix":
		return runFix(args[1:])
	case "ledger":
		return runLedger(args[1:])
	case "version":
		fmt.Printf("%s %s", Name, Version)
		if Commit != "" {
			fmt.Printf(" (%s)", Commit)
		}
		fmt.Printf("\nEngine contract: schema v%d\n", schema.Version)
		return 0
	case "-h", "--help", "-help", "help":
		usage(os.Stdout)
		return 0
	default:
		fmt.Fprintf(os.Stderr, "unknown command %q\n\n", args[0])
		usage(os.Stderr)
		return schema.ExitUsage
	}
}

func usage(w io.Writer) {
	fmt.Fprintf(w, `%s %s — Windows diagnostics and repair

USAGE
  toolkit.exe                     Open the graphical interface
  toolkit.exe <command> [flags]   Run headless

COMMANDS
  scan      Run diagnostic modules and write a report
  list      List available modules and their repair actions
  fix       Apply a single repair action
  ledger    Show recorded changes and how to undo them
  version   Print version information

FIX FLAGS
  -module string   Module that owns the action (required)
  -action string   Action id to apply (required)
  -yes             Skip the confirmation prompt. Required when unattended.
  -config string   Org policy file restricting which actions may run

  Repairs are never applied by "scan". Each one is a separate, explicit
  command. Run "list" to see the actions a module exposes and their risk.

SCAN FLAGS
  -modules string   Comma-separated module IDs, a category, or "all" (default: standard set)
  -format string    json, html, text or csv (default "json")
  -out string       Output file or directory. A directory gets a generated filename.
  -days int         Lookback window for event-log modules (default 14)
  -parallel int     Maximum concurrent modules (default 4)
  -timeout duration Per-module timeout (default 10m)
  -config string    Org policy file restricting mutating actions
  -quiet            Suppress progress output; write only the report

EXIT CODES
  0  clean          no findings above info
  1  warning        at least one warning finding
  2  critical       at least one critical finding
  3  module error   a module failed to run — the scan is incomplete
  4  usage error    bad invocation, missing engine, or insufficient privilege

EXAMPLES
  toolkit.exe scan -format html -out C:\Reports\
  toolkit.exe scan -modules security -format json -out \\fileserver\health\
  toolkit.exe scan -modules Hardware,Crash -days 30 -out .\report.txt -format text
  toolkit.exe list -format json
  toolkit.exe fix -module WmiRepair -action wmi.salvage_repository
  toolkit.exe ledger -pending

`, Name, Version)
}

func runScan(args []string) int {
	fs := flag.NewFlagSet("scan", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)

	modules := fs.String("modules", "", "comma-separated module IDs, a category, or \"all\"")
	formatName := fs.String("format", "json", "output format: json, html, text, csv")
	out := fs.String("out", "", "output file or directory")
	days := fs.Int("days", 14, "lookback window in days for event-log modules")
	parallel := fs.Int("parallel", 4, "maximum concurrent modules")
	timeout := fs.Duration("timeout", engine.DefaultTimeout, "per-module timeout")
	configPath := fs.String("config", "", "org policy file")
	quiet := fs.Bool("quiet", false, "suppress progress output")

	if err := fs.Parse(args); err != nil {
		return schema.ExitUsage
	}

	format, err := report.ParseFormat(*formatName)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return schema.ExitUsage
	}

	elevated := sysinfo.IsElevated()
	registry := engine.NewRegistry()

	var requested []string
	if strings.TrimSpace(*modules) != "" {
		requested = strings.Split(*modules, ",")
	}
	selected, err := registry.Resolve(requested, elevated)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		if !elevated {
			fmt.Fprintln(os.Stderr, "hint: many modules need administrative rights; run elevated for a complete scan")
		}
		return schema.ExitUsage
	}

	dataDir := sysinfo.DataDir()
	runner, err := engine.NewRunner(sysinfo.EnginesDir(), filepath.Join(dataDir, "work"))
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return schema.ExitUsage
	}

	session := fmt.Sprintf("cli-%d", time.Now().Unix())
	log, err := audit.NewLog(filepath.Join(dataDir, "audit"), session, os.Getenv("USERNAME"))
	if err != nil {
		// Losing the audit log is worth a warning but not worth refusing to
		// diagnose a broken machine.
		fmt.Fprintf(os.Stderr, "warning: audit log unavailable: %v\n", err)
	}
	defer log.Close()
	log.Write("scan.start", "", "Headless scan started", map[string]any{
		"modules": selected, "elevated": elevated, "format": string(format),
	})

	if !*quiet {
		fmt.Fprintf(os.Stderr, "Running %d module(s): %s\n", len(selected), strings.Join(selected, ", "))
		if !elevated {
			fmt.Fprintln(os.Stderr, "Note: not elevated — modules requiring administrative rights were skipped.")
		}
	}

	sink := engine.SinkFunc(func(e engine.Event) {
		if *quiet {
			return
		}
		switch e.Kind {
		case engine.EventProgress:
			fmt.Fprintf(os.Stderr, "  [%s] %3d%% %s\n", e.Module, e.Percent, e.Message)
		case engine.EventError:
			fmt.Fprintf(os.Stderr, "  [%s] ERROR %s\n", e.Module, e.Message)
		case engine.EventStarted, engine.EventFinished:
			fmt.Fprintf(os.Stderr, "  [%s] %s\n", e.Module, e.Message)
		}
	})

	started := time.Now()
	results := runner.RunAll(context.Background(), selected, engine.RunOptions{
		Days:       *days,
		ConfigPath: *configPath,
		Timeout:    *timeout,
	}, sink, *parallel)

	rep := &schema.Report{
		Toolkit: schema.ToolkitInfo{
			Name: Name, Version: Version, Commit: Commit,
			Schema: schema.Version, Portable: sysinfo.IsPortable(),
		},
		Host:        hostFromResults(results),
		GeneratedAt: sysinfo.Now(),
		DurationMS:  time.Since(started).Milliseconds(),
		Modules:     results,
	}
	rep.Recompute()

	log.Write("scan.finish", "", "Headless scan finished", map[string]any{
		"findings": rep.Summary.Total,
		"worst":    string(rep.Summary.Worst),
		"failed":   rep.Summary.ModulesFailed,
	})

	if *out == "" {
		body, err := report.Render(rep, format)
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			return schema.ExitUsage
		}
		os.Stdout.Write(body)
		if format != report.FormatJSON {
			fmt.Println()
		}
	} else {
		path, err := report.Write(rep, format, *out)
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			return schema.ExitUsage
		}
		if !*quiet {
			fmt.Fprintf(os.Stderr, "\nReport written to %s\n", path)
		}
	}

	if !*quiet {
		fmt.Fprintf(os.Stderr, "Result: %d critical, %d warning, %d info across %d module(s)\n",
			rep.Summary.BySeverity["critical"], rep.Summary.BySeverity["warning"],
			rep.Summary.BySeverity["info"], rep.Summary.ModulesRun)
	}

	return rep.ExitCode()
}

// hostFromResults enriches the cheap Go-side host facts with anything the
// Hardware engine collected, so reports carry model and serial without the
// core having to duplicate the CIM queries.
func hostFromResults(results []schema.ModuleResult) schema.HostInfo {
	host := sysinfo.Host()
	for _, m := range results {
		raw, ok := m.Inventory["system"]
		if !ok {
			continue
		}
		fields, ok := raw.(map[string]any)
		if !ok {
			continue
		}
		assign := func(key string, target *string) {
			if *target != "" {
				return
			}
			if v, ok := fields[key].(string); ok && v != "" {
				*target = v
			}
		}
		assign("manufacturer", &host.Manufacturer)
		assign("model", &host.Model)
		assign("serialNumber", &host.Serial)
		assign("osCaption", &host.OSCaption)
		assign("osBuild", &host.OSBuild)
		assign("domain", &host.Domain)
	}
	return host
}

func runList(args []string) int {
	fs := flag.NewFlagSet("list", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	formatName := fs.String("format", "text", "output format: text or json")
	if err := fs.Parse(args); err != nil {
		return schema.ExitUsage
	}

	registry := engine.NewRegistry()
	modules := registry.All()

	if strings.EqualFold(*formatName, "json") {
		enc := json.NewEncoder(os.Stdout)
		enc.SetIndent("", "  ")
		if err := enc.Encode(modules); err != nil {
			fmt.Fprintln(os.Stderr, err)
			return schema.ExitUsage
		}
		return 0
	}

	elevated := sysinfo.IsElevated()
	byCategory := map[engine.Category][]engine.Module{}
	var categories []string
	for _, m := range modules {
		if _, seen := byCategory[m.Category]; !seen {
			categories = append(categories, string(m.Category))
		}
		byCategory[m.Category] = append(byCategory[m.Category], m)
	}
	sort.Strings(categories)

	fmt.Printf("%s %s — available modules\n\n", Name, Version)
	for _, c := range categories {
		fmt.Printf("%s\n%s\n", strings.ToUpper(c), strings.Repeat("-", len(c)))
		for _, m := range byCategory[engine.Category(c)] {
			status := "ready"
			switch {
			case !m.Implemented:
				status = "planned"
			case m.RequiresAdmin && !elevated:
				status = "needs admin"
			}
			flags := []string{}
			if m.Mutating {
				flags = append(flags, "can modify system")
			}
			if m.WinPESafe {
				flags = append(flags, "WinPE safe")
			}
			if m.DefaultOn {
				flags = append(flags, "in default scan")
			}

			fmt.Printf("  %-20s %-12s %s\n", m.ID, "["+status+"]", m.Description)
			if len(flags) > 0 {
				fmt.Printf("  %-20s %-12s %s\n", "", "", strings.Join(flags, " · "))
			}
			for _, a := range m.Actions {
				fmt.Printf("  %-20s %-12s   fix -action %s  [%s risk] %s\n",
					"", "", a.ID, a.Risk, a.Description)
			}
		}
		fmt.Println()
	}
	return 0
}

// runFix applies exactly one remediation action.
//
// Kept as its own subcommand rather than a flag on `scan` so that no
// invocation can ever change a machine as a side effect of inspecting it.
func runFix(args []string) int {
	fs := flag.NewFlagSet("fix", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)

	moduleName := fs.String("module", "", "module that owns the action")
	actionID := fs.String("action", "", "action id to apply")
	configPath := fs.String("config", "", "org policy file")
	assumeYes := fs.Bool("yes", false, "skip the confirmation prompt")
	timeout := fs.Duration("timeout", engine.DefaultTimeout, "action timeout")

	if err := fs.Parse(args); err != nil {
		return schema.ExitUsage
	}
	if *moduleName == "" || *actionID == "" {
		fmt.Fprintln(os.Stderr, "both -module and -action are required")
		fmt.Fprintln(os.Stderr, "run 'toolkit.exe list' to see available actions")
		return schema.ExitUsage
	}

	if !sysinfo.IsElevated() {
		fmt.Fprintln(os.Stderr, "administrative rights are required to apply a fix")
		return schema.ExitUsage
	}

	registry := engine.NewRegistry()
	module, ok := registry.Get(*moduleName)
	if !ok {
		fmt.Fprintf(os.Stderr, "unknown module %q\n", *moduleName)
		return schema.ExitUsage
	}
	// Only registry-declared actions are reachable. An unrecognised string must
	// never make it as far as the engine's -ActionId parameter.
	action, ok := module.Action(*actionID)
	if !ok {
		fmt.Fprintf(os.Stderr, "module %q does not declare an action %q\n\navailable actions:\n", *moduleName, *actionID)
		for _, a := range module.Actions {
			fmt.Fprintf(os.Stderr, "  %-28s [%s] %s\n", a.ID, a.Risk, a.Description)
		}
		return schema.ExitUsage
	}

	fmt.Printf("\n%s — %s\n", module.Name, action.Name)
	fmt.Printf("Risk: %s\n\n%s\n\n", strings.ToUpper(string(action.Risk)), action.Confirm)

	if !*assumeYes {
		// High-risk actions demand the action id typed out. An accidental "y"
		// should not be able to rebuild a WMI repository on a production server.
		if action.Risk == engine.RiskHigh {
			fmt.Printf("This is a HIGH RISK action. Type the action id to confirm: ")
			var typed string
			fmt.Scanln(&typed)
			if strings.TrimSpace(typed) != action.ID {
				fmt.Println("Cancelled — input did not match.")
				return schema.ExitUsage
			}
		} else {
			fmt.Print("Proceed? [y/N]: ")
			var answer string
			fmt.Scanln(&answer)
			if !strings.EqualFold(strings.TrimSpace(answer), "y") {
				fmt.Println("Cancelled.")
				return schema.ExitUsage
			}
		}
	}

	dataDir := sysinfo.DataDir()
	runner, err := engine.NewRunner(sysinfo.EnginesDir(), filepath.Join(dataDir, "work"))
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return schema.ExitUsage
	}

	session := fmt.Sprintf("cli-fix-%d", time.Now().Unix())
	log, err := audit.NewLog(filepath.Join(dataDir, "audit"), session, os.Getenv("USERNAME"))
	if err != nil {
		fmt.Fprintf(os.Stderr, "warning: audit log unavailable: %v\n", err)
	}
	defer log.Close()
	log.Write("fix.start", *moduleName, "Applying remediation", map[string]any{
		"actionId": *actionID, "risk": string(action.Risk),
	})

	sink := engine.SinkFunc(func(e engine.Event) {
		switch e.Kind {
		case engine.EventProgress:
			fmt.Printf("  %3d%% %s\n", e.Percent, e.Message)
		case engine.EventError:
			fmt.Fprintf(os.Stderr, "  ERROR %s\n", e.Message)
		case engine.EventLog, engine.EventStatus:
			fmt.Printf("  %s\n", e.Message)
		}
	})

	fmt.Println()
	result, err := runner.Run(context.Background(), *moduleName, engine.RunOptions{
		Apply:      true,
		ActionID:   *actionID,
		ConfigPath: *configPath,
		LedgerPath: filepath.Join(dataDir, "audit", "rollback-ledger.json"),
		Session:    session,
		Timeout:    *timeout,
		Days:       14,
	}, sink)

	if err != nil {
		fmt.Fprintf(os.Stderr, "\nThe action did not complete: %v\n", err)
		log.Write("fix.failed", *moduleName, err.Error(), nil)
		return schema.ExitModuleError
	}

	// Refusals arrive as findings, not errors — a policy or BitLocker refusal
	// is a correct outcome rather than a malfunction.
	refused := ""
	for _, f := range result.Findings {
		switch f.ID {
		case "common.action.denied_by_policy",
			"common.action.not_elevated",
			"bootrepair.action.blocked_by_bitlocker",
			"wmirepair.action.backup_failed",
			"bootrepair.action.backup_failed":
			refused = f.Summary
		}
	}

	fmt.Println()
	if refused != "" {
		fmt.Printf("NOT APPLIED: %s\n", refused)
		log.Write("fix.refused", *moduleName, refused, nil)
		return schema.ExitWarning
	}

	fmt.Printf("Applied: %s\n", action.Name)
	if action.RequiresRestart {
		fmt.Println("A restart is required before the change takes effect.")
	}
	fmt.Printf("Undo information recorded. Review with: %s ledger -pending\n", "toolkit.exe")

	log.Write("fix.finish", *moduleName, "Remediation applied", map[string]any{"actionId": *actionID})

	rep := &schema.Report{Modules: []schema.ModuleResult{*result}}
	rep.Recompute()
	return rep.ExitCode()
}

func runLedger(args []string) int {
	fs := flag.NewFlagSet("ledger", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	asJSON := fs.Bool("json", false, "emit JSON")
	pendingOnly := fs.Bool("pending", false, "show only changes that have not been reverted")
	if err := fs.Parse(args); err != nil {
		return schema.ExitUsage
	}

	ledger, err := audit.NewLedger(filepath.Join(sysinfo.DataDir(), "audit"))
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return schema.ExitUsage
	}

	var changes []audit.Change
	if *pendingOnly {
		changes, err = ledger.Pending()
	} else {
		changes, err = ledger.All()
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return schema.ExitUsage
	}

	if *asJSON {
		enc := json.NewEncoder(os.Stdout)
		enc.SetIndent("", "  ")
		enc.Encode(changes)
		return 0
	}

	if len(changes) == 0 {
		fmt.Println("No changes recorded. The toolkit has not modified this system.")
		return 0
	}

	fmt.Printf("Recorded changes (%d)\n\n", len(changes))
	for _, c := range changes {
		state := "APPLIED"
		if c.Reverted {
			state = "REVERTED"
		}
		fmt.Printf("[%s] %s\n", state, c.Summary)
		fmt.Printf("  id     : %s\n", c.ID)
		fmt.Printf("  when   : %s by %s\n", c.At.Format(time.RFC1123), c.Actor)
		fmt.Printf("  module : %s (%s)\n", c.Module, c.ActionID)
		if c.RestorePoint != "" {
			fmt.Printf("  restore: %s\n", c.RestorePoint)
		}
		if c.UndoCommand != "" {
			fmt.Printf("  undo   : %s\n", c.UndoCommand)
		}
		fmt.Println()
	}
	return 0
}
