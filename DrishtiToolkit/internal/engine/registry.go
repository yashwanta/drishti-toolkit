package engine

import (
	"fmt"
	"sort"
	"strings"
)

// Category groups modules in the UI navigation.
type Category string

const (
	CategoryDiagnostics Category = "diagnostics"
	CategoryRepair      Category = "repair"
	CategorySecurity    Category = "security"
	CategoryRecovery    Category = "recovery"
	CategoryEnterprise  Category = "enterprise"
)

// Module describes a capability the toolkit exposes. The registry is the
// single place the GUI, the CLI and the docs all read from, so adding a module
// means adding one entry here plus one .ps1 file.
type Module struct {
	// ID matches the engine filename without the extension: engines/<ID>.ps1
	ID          string   `json:"id"`
	Name        string   `json:"name"`
	Description string   `json:"description"`
	Category    Category `json:"category"`

	// RequiresAdmin modules are hidden or blocked when not elevated, rather
	// than being allowed to run and produce misleadingly empty results.
	RequiresAdmin bool `json:"requiresAdmin"`

	// Mutating marks modules capable of changing system state when given
	// -Apply. Read-only modules can never be gated behind confirmation, so
	// this flag drives the UI's warning affordances.
	Mutating bool `json:"mutating"`

	// WinPESafe modules work in the reduced WinPE/WinRE environment. The BAT
	// console fallback offers exactly this subset.
	WinPESafe bool `json:"winPeSafe"`

	// DefaultOn modules run in a standard "scan everything" sweep. Slow or
	// noisy modules stay off by default and are opted into.
	DefaultOn bool `json:"defaultOn"`

	// EstimatedSeconds drives the progress estimate before a run starts.
	EstimatedSeconds int `json:"estimatedSeconds"`

	// Implemented is false for modules that are registered as roadmap entries
	// but have no engine yet. The UI shows them greyed out rather than
	// pretending the toolkit does less than it will.
	Implemented bool `json:"implemented"`

	// Actions the module can perform when given -Apply. The UI reads Risk and
	// Confirm from here to build the confirmation dialog, so the warning text
	// lives next to the action definition rather than scattered through the
	// frontend.
	Actions []Action `json:"actions,omitempty"`
}

// Risk classifies how bad it would be to apply an action on the wrong machine.
type Risk string

const (
	// RiskLow is trivially reversible and affects nothing persistent.
	RiskLow Risk = "low"
	// RiskMedium changes persistent state but has a reliable undo.
	RiskMedium Risk = "medium"
	// RiskHigh can break other software or strand a machine. Always confirmed,
	// always backed up first.
	RiskHigh Risk = "high"
)

// Action is one remediation an engine exposes.
type Action struct {
	// ID matches the actionId a finding carries.
	ID          string `json:"id"`
	Name        string `json:"name"`
	Description string `json:"description"`
	Risk        Risk   `json:"risk"`

	// Confirm is shown verbatim in the confirmation dialog. Write it for a
	// technician standing at someone else's desk under time pressure.
	Confirm string `json:"confirm"`

	RequiresRestart bool `json:"requiresRestart"`

	// BitLockerSensitive actions can trigger a recovery key prompt. The engine
	// enforces this too; the flag exists so the UI can warn before the click
	// rather than reporting a refusal after it.
	BitLockerSensitive bool `json:"bitLockerSensitive"`
}

// Action looks up an action by ID within a module.
func (m Module) Action(id string) (Action, bool) {
	for _, a := range m.Actions {
		if a.ID == id {
			return a, true
		}
	}
	return Action{}, false
}

// Registry is the catalogue of known modules.
type Registry struct {
	modules map[string]Module
	order   []string
}

// NewRegistry returns the built-in catalogue.
func NewRegistry() *Registry {
	r := &Registry{modules: map[string]Module{}}
	for _, m := range builtinModules() {
		r.Add(m)
	}
	return r
}

// Add registers a module, replacing any existing entry with the same ID.
func (r *Registry) Add(m Module) {
	if _, exists := r.modules[m.ID]; !exists {
		r.order = append(r.order, m.ID)
	}
	r.modules[m.ID] = m
}

// Get returns a module by ID.
func (r *Registry) Get(id string) (Module, bool) {
	m, ok := r.modules[id]
	return m, ok
}

// All returns every registered module in declaration order.
func (r *Registry) All() []Module {
	out := make([]Module, 0, len(r.order))
	for _, id := range r.order {
		out = append(out, r.modules[id])
	}
	return out
}

// Implemented returns only modules that have a working engine.
func (r *Registry) Implemented() []Module {
	var out []Module
	for _, m := range r.All() {
		if m.Implemented {
			out = append(out, m)
		}
	}
	return out
}

// DefaultSelection returns the module IDs a plain scan should run, filtered by
// what the current privilege level actually permits.
func (r *Registry) DefaultSelection(elevated bool) []string {
	var out []string
	for _, m := range r.All() {
		if !m.Implemented || !m.DefaultOn {
			continue
		}
		if m.RequiresAdmin && !elevated {
			continue
		}
		out = append(out, m.ID)
	}
	return out
}

// Resolve turns a user-supplied module list into concrete IDs. It accepts
// "all", a category name, or explicit IDs, and reports unknown names rather
// than silently running a smaller scan than the operator asked for.
func (r *Registry) Resolve(names []string, elevated bool) ([]string, error) {
	if len(names) == 0 {
		return r.DefaultSelection(elevated), nil
	}

	seen := map[string]bool{}
	var out []string
	var unknown []string

	add := func(id string) {
		if !seen[id] {
			seen[id] = true
			out = append(out, id)
		}
	}

	for _, raw := range names {
		name := strings.ToLower(strings.TrimSpace(raw))
		if name == "" {
			continue
		}

		if name == "all" {
			for _, m := range r.Implemented() {
				if m.RequiresAdmin && !elevated {
					continue
				}
				add(m.ID)
			}
			continue
		}

		if matched := r.byCategory(Category(name), elevated); len(matched) > 0 {
			for _, id := range matched {
				add(id)
			}
			continue
		}

		m, ok := r.modules[name]
		switch {
		case !ok:
			unknown = append(unknown, raw)
		case !m.Implemented:
			unknown = append(unknown, raw+" (registered but not yet implemented)")
		case m.RequiresAdmin && !elevated:
			unknown = append(unknown, raw+" (requires elevation)")
		default:
			add(m.ID)
		}
	}

	if len(unknown) > 0 {
		return nil, fmt.Errorf("cannot run: %s", strings.Join(unknown, ", "))
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("no runnable modules matched the selection")
	}

	sort.Strings(out)
	return out, nil
}

func (r *Registry) byCategory(c Category, elevated bool) []string {
	var out []string
	for _, m := range r.All() {
		if m.Category != c || !m.Implemented {
			continue
		}
		if m.RequiresAdmin && !elevated {
			continue
		}
		out = append(out, m.ID)
	}
	return out
}

// builtinModules is the catalogue. Entries with Implemented:false are the
// roadmap — they appear in the UI as planned so the shape of the finished
// toolkit is visible from day one.
func builtinModules() []Module {
	return []Module{
		{
			ID: "Hardware", Name: "Hardware and firmware",
			Description:      "System, board, BIOS, CPU, GPU, memory, disk inventory with health and driver checks.",
			Category:         CategoryDiagnostics,
			RequiresAdmin:    false,
			WinPESafe:        true,
			DefaultOn:        true,
			EstimatedSeconds: 45,
			Implemented:      true,
		},
		{
			ID: "WmiRepair", Name: "WMI repository",
			Description: "Detects a corrupt WMI repository, which silently breaks most other diagnostics.",
			Category:    CategoryRepair,
			// Runs first in a default sweep: a broken repository makes every
			// other module return empty results that look like clean ones.
			RequiresAdmin:    true,
			Mutating:         true,
			DefaultOn:        true,
			EstimatedSeconds: 25,
			Implemented:      true,
			Actions: []Action{
				{
					ID: "wmi.restart_service", Name: "Restart the WMI service",
					Description: "Restarts Winmgmt and its dependent services.",
					Risk:        RiskLow,
					Confirm: "Restarts the WMI service.\n\n" +
						"Dependent services stop with it and are restarted afterwards. This " +
						"briefly interrupts monitoring agents and management tooling.",
				},
				{
					ID: "wmi.salvage_repository", Name: "Salvage the repository",
					Description: "Merges inconsistent data into a working repository, preserving third-party classes.",
					Risk:        RiskMedium,
					Confirm: "Salvages the WMI repository.\n\n" +
						"The repository folder is backed up first, so this can be rolled back.\n\n" +
						"This is the correct first repair: it preserves classes registered by " +
						"SCCM, antivirus and management agents. Can take several minutes.",
				},
				{
					ID: "wmi.reset_repository", Name: "Reset the repository",
					Description:     "Deletes and rebuilds the repository from shipped MOF files.",
					Risk:            RiskHigh,
					RequiresRestart: true,
					Confirm: "LAST RESORT. Rebuilds the WMI repository from scratch.\n\n" +
						"Third-party WMI classes are LOST. The SCCM client, antivirus and any " +
						"management agent will need repair or reinstall afterwards to re-register.\n\n" +
						"Try Salvage first. Only proceed if salvage has already failed.\n\n" +
						"The repository is backed up first and a restart is required afterwards.",
				},
			},
		},
		{
			ID: "BootRepair", Name: "Boot configuration",
			Description:      "BCD store, EFI system partition, and WinRE registration health with guarded repair.",
			Category:         CategoryRepair,
			RequiresAdmin:    true,
			Mutating:         true,
			WinPESafe:        true,
			DefaultOn:        true,
			EstimatedSeconds: 30,
			Implemented:      true,
			Actions: []Action{
				{
					ID: "boot.clear_safeboot", Name: "Clear safe boot flag",
					Description:        "Stops Windows starting in Safe Mode on every boot.",
					Risk:               RiskMedium,
					RequiresRestart:    true,
					BitLockerSensitive: true,
					Confirm: "Clears the safeboot flag so Windows starts normally.\n\n" +
						"The BCD store is exported first, so this is reversible.\n\n" +
						"If BitLocker is active this will be refused, because a boot change " +
						"would trigger a recovery key prompt on the next restart.",
				},
				{
					ID: "boot.disable_testsigning", Name: "Disable test signing",
					Description:        "Restores driver signature enforcement.",
					Risk:               RiskMedium,
					RequiresRestart:    true,
					BitLockerSensitive: true,
					Confirm: "Turns driver signature enforcement back on.\n\n" +
						"Any driver that only loaded because test signing was enabled will stop " +
						"loading. Confirm no required hardware depends on an unsigned driver first.",
				},
				{
					ID: "boot.enable_winre", Name: "Re-enable recovery environment",
					Description: "Restores Reset this PC, Startup Repair and Advanced Startup.",
					Risk:        RiskLow,
					Confirm: "Re-enables the Windows Recovery Environment.\n\n" +
						"Low risk and easily reversed. If it fails, the recovery partition is " +
						"usually too small to hold the WinRE image.",
				},
				{
					ID: "boot.reset_timeout", Name: "Reset boot menu timeout",
					Description:        "Sets the boot menu timeout back to 30 seconds.",
					Risk:               RiskLow,
					BitLockerSensitive: true,
					Confirm:            "Sets the boot menu timeout to 30 seconds. The previous value is recorded for undo.",
				},
			},
		},
		{
			ID: "Storage", Name: "Storage reliability",
			Description:      "SSD and NVMe wear, temperature, and read/write error counters from reliability data.",
			Category:         CategoryDiagnostics,
			RequiresAdmin:    true,
			DefaultOn:        true,
			EstimatedSeconds: 20,
		},
		{
			ID: "Crash", Name: "Crash and stability",
			Description:      "Bugcheck, WHEA, display reset and kernel power event correlation.",
			Category:         CategoryDiagnostics,
			RequiresAdmin:    true,
			DefaultOn:        true,
			EstimatedSeconds: 60,
		},
		{
			ID: "SystemHealth", Name: "System file and component store",
			Description:      "DISM component store health, SFC state, and CBS log analysis naming unrepairable files.",
			Category:         CategoryRepair,
			RequiresAdmin:    true,
			Mutating:         true,
			DefaultOn:        true,
			EstimatedSeconds: 180,
		},
		{
			ID: "Persistence", Name: "Persistence audit",
			Description:      "Run keys, services, scheduled tasks, WMI subscriptions, COM hijacks, IFEO and LSA providers.",
			Category:         CategorySecurity,
			RequiresAdmin:    true,
			DefaultOn:        true,
			EstimatedSeconds: 90,
		},
		{
			ID: "DefenderPosture", Name: "Defender posture",
			Description:      "Signature age, tamper protection, ASR rules, and an audit of exclusions.",
			Category:         CategorySecurity,
			RequiresAdmin:    true,
			DefaultOn:        true,
			EstimatedSeconds: 20,
		},
		{
			ID: "CredentialHygiene", Name: "Credential hygiene",
			Description:      "WDigest, RunAsPPL, Credential Guard, HVCI, SMB1, LLMNR and NBT-NS posture.",
			Category:         CategorySecurity,
			RequiresAdmin:    true,
			DefaultOn:        true,
			EstimatedSeconds: 15,
		},
		{
			ID: "Recovery", Name: "Account and BitLocker recovery",
			Description:      "Supported account, BitLocker, TPM and LAPS readiness reporting. No bypasses.",
			Category:         CategoryRecovery,
			RequiresAdmin:    true,
			EstimatedSeconds: 30,
		},
		{
			ID: "DomainHealth", Name: "Domain and Entra health",
			Description:      "Secure channel, dsregcmd join state, GPO results, and MDM enrolment diagnostics.",
			Category:         CategoryEnterprise,
			RequiresAdmin:    true,
			EstimatedSeconds: 40,
		},
	}
}
