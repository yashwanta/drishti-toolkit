// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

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

		m, ok := r.modules[strings.TrimSpace(raw)]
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
			ID: "DriverHealth", Name: "Driver health and updates",
			Description: "Driver inventory, problem devices, and safe updates from Windows Update and the OEM tool - never a third-party driver database.",
			Category:    CategoryDiagnostics,
			RequiresAdmin: true,
			// Mutating only through the Windows Update driver-install action,
			// which applies vendor-signed WHQL drivers and is rolled back per
			// device in Device Manager. It never uses a third-party catalogue.
			Mutating:         true,
			DefaultOn:        true,
			// The Windows Update driver search is the slow part and needs the
			// machine online.
			EstimatedSeconds: 60,
			Implemented:      true,
			Actions: []Action{
				{
					ID: "driverhealth.open_intel_tool", Name: "Open Intel graphics tool",
					Description: "Launches Intel Driver & Support Assistant if installed, or opens its download page.",
					Risk:        RiskLow,
					Confirm: "Opens Intel's own tool for the current graphics driver. Nothing is installed automatically.",
				},
				{
					ID: "driverhealth.open_nvidia_tool", Name: "Open NVIDIA app",
					Description: "Launches the NVIDIA app if installed, or opens its download page.",
					Risk:        RiskLow,
					Confirm: "Opens NVIDIA's own app for the current Game Ready or Studio driver. Nothing is installed automatically.",
				},
				{
					ID: "driverhealth.open_oem_tool", Name: "Open the OEM update tool",
					Description: "Runs the OEM update scan (e.g. Dell Command Update) if installed, or opens its download page.",
					Risk:        RiskLow,
					Confirm: "Launches the OEM's own update tool - the correct source for BIOS/firmware and platform drivers.\n\n" +
						"If the tool is installed it runs a scan; if not, its download page opens. Applying firmware updates from the OEM tool may require a restart on mains power.",
				},
				{
					ID: "driverhealth.install_wu_drivers", Name: "Install driver updates from Windows Update",
					Description: "Downloads and installs the vendor-signed driver updates Windows Update offers.",
					Risk:            RiskMedium,
					RequiresRestart: true,
					Confirm: "Installs the driver updates Windows Update has for this machine.\n\n" +
						"These are WHQL, vendor-signed drivers hosted by Microsoft - the safe ones. This does NOT use a " +
						"third-party driver database (Driver Booster and its kind), which cause more problems than they " +
						"solve.\n\n" +
						"If one update misbehaves, roll back THAT device in Device Manager (Driver tab > Roll Back Driver) - " +
						"do not roll them all back. A restart may be needed.",
				},
			},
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
			Description: "Drive wear, temperature and error counters, SMART attributes, filesystem integrity, and the power settings that make healthy drives drop out.",
			Category:    CategoryDiagnostics,
			// Reliability counters and the SMART WMI classes both require
			// elevation; without it the module can see disks but not their health.
			RequiresAdmin: true,
			// Mutating only in one narrow sense: the module can relax a power
			// policy. It never writes to a disk, a volume or a filesystem -
			// diagnosing storage by modifying it is how data gets lost.
			Mutating:         true,
			DefaultOn:        true,
			EstimatedSeconds: 25,
			Implemented:      true,
			Actions: []Action{
				{
					ID: "storage.pcie_aspm_moderate", Name: "Relax PCIe link power management",
					Description: "Sets PCI Express link state power management to Moderate so the drive is not put into a state it may not resume from.",
					Risk:        RiskLow,
					Confirm: "Changes PCI Express link state power management from Maximum to Moderate power savings, on both mains and battery.\n\n" +
						"This is a diagnostic as much as a fix: if the delayed-write failures and crash-dump errors stop over the following days, the drive was failing to wake from a deep link state. " +
						"The cost is a small amount of battery life. The previous value is recorded, so Undo puts it back exactly.",
				},
			},
		},
		{
			ID: "Crash", Name: "Crash and stability",
			Description: "Bugcheck codes read from dump headers, correlated with unexpected shutdowns and display resets.",
			Category:    CategoryDiagnostics,
			// Reading minidump headers and the System log both need elevation.
			RequiresAdmin: true,
			// Mutating only in the sense that it can turn dump collection on.
			// Neither action touches the fault itself.
			Mutating:         true,
			DefaultOn:        true,
			EstimatedSeconds: 60,
			Implemented:      true,
			Actions: []Action{
				{
					ID: "crash.enable_dumps", Name: "Enable crash dumps",
					Description:     "Selects automatic memory dump so the next bugcheck can be analysed.",
					Risk:            RiskLow,
					RequiresRestart: true,
					Confirm: "Sets the crash dump type to automatic memory dump.\n\n" +
						"This changes nothing about the current fault - it makes the NEXT crash " +
						"produce a dump that names the faulting driver. A restart is required, and " +
						"the dump needs a page file on the system drive to be written.",
				},
				{
					ID: "crash.disable_autoreboot", Name: "Keep the blue screen on screen",
					Description: "Stops Windows restarting instantly after a bugcheck.",
					Risk:        RiskLow,
					Confirm: "Disables automatic restart on system failure so the stop code stays readable.\n\n" +
						"Useful on a machine that reboots before anyone can read the screen. Switch it " +
						"back on afterwards - an unattended machine will otherwise sit on a blue screen " +
						"instead of recovering by itself.",
				},
			},
		},
		{
			ID: "SystemHealth", Name: "System file and component store",
			Description: "Component store state, WinSxS size, and CBS log analysis that names the files SFC could not repair.",
			Category:    CategoryRepair,
			RequiresAdmin: true,
			Mutating:      true,
			DefaultOn:     true,
			// Detection only reads recorded state - the corruption flag, the
			// store analysis and CBS.log. The scans that take a quarter of an
			// hour are actions, so a routine sweep stays a routine sweep.
			EstimatedSeconds: 120,
			Implemented:      true,
			Actions: []Action{
				{
					ID: "systemhealth.scan_health", Name: "Scan the component store",
					Description: "Inspects every component for damage, rather than reading the flag a previous scan left behind.",
					Risk:        RiskLow,
					Confirm: "Runs DISM /ScanHealth, which takes five to ten minutes.\n\n" +
						"Read-only: it inspects the component store and reports, it does not change anything. " +
						"Use this when the quick check says \"no recorded corruption\" but the machine behaves as though there is some.",
				},
				{
					ID: "systemhealth.restore_health", Name: "Repair the component store",
					Description: "Replaces damaged components with known-good copies from Windows Update.",
					Risk:        RiskMedium,
					RequiresRestart: true,
					Confirm: "Runs DISM /RestoreHealth. Ten to twenty minutes, and it needs internet access to Windows Update.\n\n" +
						"This REPLACES damaged files and cannot be undone - that is the point of it, but it is why this is not a low-risk action. " +
						"If Windows Update is unreachable it fails with 0x800F081F and you will need a matching Windows ISO as the source.",
				},
				{
					ID: "systemhealth.sfc_scannow", Name: "Repair system files (SFC)",
					Description: "Verifies protected system files and restores damaged ones from the component store.",
					Risk:        RiskMedium,
					RequiresRestart: true,
					Confirm: "Runs SFC /scannow. Five to fifteen minutes.\n\n" +
						"Repair the component store FIRST if it is damaged. SFC restores files by copying them out of the store, " +
						"so running it against a damaged store is what produces the familiar \"unable to fix some of them\" result.",
				},
				{
					ID: "systemhealth.component_cleanup", Name: "Reclaim component store space",
					Description: "Removes superseded component versions from WinSxS.",
					Risk:        RiskLow,
					Confirm: "Runs DISM /StartComponentCleanup. Five to fifteen minutes.\n\n" +
						"Deliberately does NOT use /ResetBase, so already-installed updates can still be uninstalled afterwards. " +
						"Expect to reclaim far less than the size Explorer reports for WinSxS - most of that folder is hard links to files that exist elsewhere.",
				},
			},
		},
		{
			ID: "Persistence", Name: "Persistence audit",
			Description: "The autostart surface - run keys, services, tasks, WMI subscriptions, IFEO, AppInit, Winlogon and LSA - reporting only what does not look vendor-shipped.",
			Category:    CategorySecurity,
			// Reading service configuration, scheduled tasks and the WMI
			// subscription namespace all need elevation.
			RequiresAdmin: true,
			// Read-only by design. Removing persistence without knowing what
			// the machine is for breaks working software, so this module
			// reports and leaves the decision to a person.
			DefaultOn: true,
			// Dominated by Authenticode verification on every autostart target;
			// results are cached per path, but a first run is not instant.
			EstimatedSeconds: 90,
			Implemented:      true,
		},
		{
			ID: "DefenderPosture", Name: "Defender posture",
			Description: "Whether Defender is actually engaged, how current it is, what has been excluded from it, and which detections were never cleaned.",
			Category:    CategorySecurity,
			RequiresAdmin: true,
			// Mutating only through two narrow actions: pulling signatures and
			// re-enabling real-time protection. It never changes exclusions or
			// policy - those decisions need to know what the machine is for.
			Mutating:         true,
			DefaultOn:        true,
			EstimatedSeconds: 25,
			Implemented:      true,
			Actions: []Action{
				{
					ID: "defender.update_signatures", Name: "Update Defender signatures",
					Description: "Pulls the latest antivirus definitions now.",
					Risk:        RiskLow,
					Confirm: "Runs an immediate signature update.\n\n" +
						"Worth knowing this treats the symptom: Defender gets its signatures through Windows Update, " +
						"so definitions that are weeks old usually mean Windows Update is broken. Updating by hand buys a few days.",
				},
				{
					ID: "defender.enable_realtime", Name: "Re-enable real-time protection",
					Description: "Turns Defender real-time monitoring back on.",
					Risk:        RiskLow,
					Confirm: "Re-enables real-time protection.\n\n" +
						"Do NOT use this on a machine running a third-party antivirus - Windows puts Defender in passive mode " +
						"deliberately there, and forcing both on causes real problems.\n\n" +
						"If Tamper Protection is on, this will be refused, which is Tamper Protection working correctly.",
				},
			},
		},
		{
			ID: "SecurityProduct", Name: "Security product posture",
			Description: "Vendor-neutral: which antivirus or EDR is actually protecting this machine, and whether its agent is really running.",
			Category:    CategorySecurity,
			RequiresAdmin: true,
			// Read-only. It reports what is protecting the machine; it never
			// touches anyone's agent.
			DefaultOn:        true,
			EstimatedSeconds: 15,
			Implemented:      true,
		},
		{
			ID: "AdwareCleanup", Name: "PUA and adware cleanup",
			Description: "Finds fake optimisers, bundleware and browser hijacks, and clears the reversible ones. Not a malware remover.",
			Category:    CategorySecurity,
			RequiresAdmin: true,
			// Mutating through narrow, reversible actions only: the Defender PUA
			// setting and browser policy hijacks. It never auto-uninstalls a
			// program, because an uninstall is not reliably reversible.
			Mutating:         true,
			DefaultOn:        true,
			EstimatedSeconds: 30,
			Implemented:      true,
			Actions: []Action{
				{
					ID: "adware.enable_pua_protection", Name: "Enable PUA protection",
					Description: "Turns on Defender's block-mode protection against potentially unwanted applications.",
					Risk:        RiskLow,
					Confirm: "Enables Defender PUA protection in block mode.\n\n" +
						"Blocks bundleware and fake optimisers at download time going forward. It does not " +
						"remove anything already installed. On a machine using third-party antivirus, Defender " +
						"is passive and this may not apply - use that product's equivalent setting.",
				},
				{
					ID: "adware.reset_browser_policy", Name: "Clear browser hijack",
					Description: "Removes a policy-enforced home page or search provider on Chrome and Edge.",
					Risk:        RiskLow,
					Confirm: "Clears policy-enforced home-page and search settings on Chrome and Edge.\n\n" +
						"Do NOT run this if your organisation sets the home page or search engine by policy " +
						"deliberately - it will clear those too. Every value removed is recorded and can be " +
						"restored from the Changes tab.",
				},
			},
		},
		{
			ID: "OrphanedApps", Name: "Orphaned software entries",
			Description: "Finds ghost entries in Add/Remove Programs where the application directory is gone - left behind by broken or incomplete uninstalls.",
			Category:    CategoryDiagnostics,
			RequiresAdmin: true,
			// Mutating only through the remove action. Detection is a pure
			// registry read - it never touches files or keys.
			Mutating:         true,
			DefaultOn:        true,
			EstimatedSeconds: 25,
			Implemented:      true,
			Actions: []Action{
				{
					ID: "orphanedapps.remove_entries", Name: "Remove orphaned entries",
					Description: "Deletes uninstall registry keys whose application install directory no longer exists.",
					Risk:        RiskLow,
					Confirm: "Removes registry keys for software whose install directory is missing.\n\n" +
						"These ghost entries appear in Add/Remove Programs as programs that cannot actually " +
						"be uninstalled - clicking Uninstall either errors or does nothing because the " +
						"application is already gone.\n\n" +
						"Each key is exported with reg export before deletion, so the exact state can be " +
						"restored from the Changes tab if needed. Files on disk are not touched.",
				},
			},
		},
		{
			ID: "NetworkIntegrity", Name: "Network integrity",
			Description: "Proxy hijacks, hosts-file blocking, DNS tampering and other silent redirection of browsing - with reversible cleanup.",
			Category:    CategorySecurity,
			RequiresAdmin: true,
			// Mutating only through reversible network-setting resets: clear the
			// proxy, reset WinHTTP, restore the hosts file. Each is ledgered and
			// backed up before it changes anything.
			Mutating:         true,
			DefaultOn:        true,
			EstimatedSeconds: 20,
			Implemented:      true,
			Actions: []Action{
				{
					ID: "network.clear_proxy", Name: "Clear the browser proxy",
					Description: "Turns off the WinINET proxy and removes any manual proxy server and auto-config URL.",
					Risk:        RiskLow,
					Confirm: "Clears the browser proxy and PAC URL.\n\n" +
						"This is the fix for the support-scam \"internet is blocked\" trick. Do NOT run it if this machine " +
						"legitimately uses a corporate proxy - that would cut it off. The previous value is recorded and " +
						"restorable from the Changes tab.",
				},
				{
					ID: "network.reset_winhttp", Name: "Reset the system (WinHTTP) proxy",
					Description: "Resets the system-wide WinHTTP proxy to direct access.",
					Risk:        RiskLow,
					Confirm: "Resets the WinHTTP proxy that Windows Update and services use, to direct.\n\n" +
						"Fixes update and activation failures caused by a stale or hostile system proxy. Skip it if a proxy is genuinely required here.",
				},
				{
					ID: "network.reset_hosts", Name: "Restore the hosts file",
					Description: "Backs up and resets the hosts file to the Windows default.",
					Risk:        RiskMedium,
					Confirm: "Resets the hosts file to the Windows default.\n\n" +
						"Clears any domain that was blocked (to stop security tools updating) or redirected (to an attacker). " +
						"The current hosts file is backed up first, so a legitimate entry can be restored. Ad-blockers and " +
						"developers use this file too - check the finding's list before resetting.",
				},
			},
		},
		{
			ID: "CredentialHygiene", Name: "Credential hygiene",
			Description: "What an attacker landing here could harvest: credentials in memory, on disk, and on the wire - and the controls around them.",
			Category:    CategorySecurity,
			RequiresAdmin: true,
			Mutating:      true,
			DefaultOn:     true,
			EstimatedSeconds: 25,
			Implemented:      true,
			Actions: []Action{
				{
					ID: "credhygiene.disable_wdigest", Name: "Stop WDigest caching plaintext passwords",
					Description: "Sets UseLogonCredential to 0 so logon passwords are not held in memory in clear text.",
					Risk:            RiskLow,
					RequiresRestart: true,
					Confirm: "Sets WDigest UseLogonCredential to 0.\n\n" +
						"Nothing supported still needs WDigest, so this is about as safe as hardening gets. " +
						"Sessions already signed in keep whatever is cached until they sign out or the machine restarts.",
				},
				{
					ID: "credhygiene.enable_runasppl", Name: "Enable LSA protection",
					Description: "Runs lsass as a protected process so its memory cannot be read by other administrative processes.",
					Risk:            RiskMedium,
					RequiresRestart: true,
					Confirm: "Sets RunAsPPL to 2 and requires a restart.\n\n" +
						"This blocks credential-dumping tools from reading lsass - and it can also block LEGITIMATE software that " +
						"reads lsass: some endpoint agents, password managers and debuggers.\n\n" +
						"After the restart, check that nothing has broken. The Wininit event source records anything LSA refused to load.",
				},
				{
					ID: "credhygiene.disable_smb1", Name: "Disable SMB1",
					Description: "Switches off the SMB1 server protocol.",
					Risk:            RiskMedium,
					RequiresRestart: true,
					Confirm: "Disables the SMB1 protocol.\n\n" +
						"KNOW WHAT USES IT FIRST. Pre-2010 NAS units, multifunction printers with scan-to-folder, and any XP or " +
						"Server 2003 host will stop connecting.\n\n" +
						"SMB1 is the protocol WannaCry and NotPetya spread over and has no meaningful signing. If something breaks, " +
						"the right fix is replacing that device rather than re-enabling SMB1.",
				},
			},
		},
		{
			ID: "Recovery", Name: "Account and BitLocker recovery",
			Description: "Whether this machine can be recovered by someone authorised: key escrow, TPM health, administrative access and rollback points. Readiness reporting only - no bypasses.",
			Category:    CategoryRecovery,
			RequiresAdmin: true,
			// Read-only, and deliberately so. This module reports whether
			// recovery material exists and is escrowed; it never reads,
			// displays or reconstructs a recovery password, and it never
			// touches an account password.
			EstimatedSeconds: 35,
			Implemented:      true,
		},
		{
			ID: "DomainHealth", Name: "Domain and Entra health",
			Description: "Secure channel, clock skew, hybrid join completeness, Group Policy application and MDM enrolment.",
			Category:    CategoryEnterprise,
			RequiresAdmin: true,
			// Read-only. Repairing a secure channel resets a machine account
			// password, which has effects in the directory beyond this device,
			// so the module reports the break and names the fix rather than
			// performing it.
			EstimatedSeconds: 45,
			Implemented:      true,
		},
	}
}
