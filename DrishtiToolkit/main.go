// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

// Command toolkit is the Drishti Windows repair toolkit.
//
// Run with no arguments it opens the graphical interface. Run with a
// subcommand it operates headlessly for RMM, Intune and scripted use. One
// binary, two faces — see docs/SCHEMA.md for the exit-code contract.
package main

import (
	"embed"
	"fmt"
	"os"
	"slices"

	"github.com/wailsapp/wails/v2"
	"github.com/wailsapp/wails/v2/pkg/options"
	"github.com/wailsapp/wails/v2/pkg/options/assetserver"
	"github.com/wailsapp/wails/v2/pkg/options/windows"

	"drishti/toolkit/internal/cli"
	"drishti/toolkit/internal/schema"
	"drishti/toolkit/internal/sysinfo"
)

// Build metadata, overridden at link time. See build/build.ps1.
var (
	appName    = "Drishti Toolkit"
	appVersion = "3.0.0"
	appCommit  = ""

	// buildEdition controls which product variant this binary represents.
	// "full"  — the production release (default; no trial restrictions).
	// "trial" — the 14-day time-limited build distributed via the website.
	//
	// Set at link time with:
	//   -ldflags "-X main.buildEdition=trial"
	// The build script in build/Build-All.ps1 passes this automatically when
	// the -Trial switch is given.
	buildEdition = "full"
)

//go:embed all:frontend/dist
var assets embed.FS

func main() {
	// Propagate build metadata to the CLI package.
	cli.Name, cli.Version, cli.Commit = appName, appVersion, appCommit

	args := os.Args[1:]
	if cli.IsHeadless(args) {
		os.Exit(cli.Run(args))
	}

	// GUI mode. Diagnostics on a broken machine are mostly useless without
	// administrative rights, so request elevation up front rather than showing
	// a window full of greyed-out modules.
	//
	// Skipped in dev builds: relaunching detaches the process from the Wails
	// dev server and ends the session. Skipped on request via -noelevate.
	if autoElevateEnabled() && !slices.Contains(args, "-noelevate") && !sysinfo.IsElevated() {
		if err := sysinfo.RelaunchElevated(nil); err == nil {
			return
		} else {
			// Elevation declined or unavailable. Carry on unelevated rather
			// than exiting: the UI warns and hides what it cannot run, and
			// read-only hardware inventory is still genuinely useful. Exiting
			// silently here is what made the app appear to vanish.
			fmt.Fprintf(os.Stderr,
				"Elevation was declined or is unavailable (%v).\n"+
					"Continuing with reduced capability; modules needing administrative rights are hidden.\n", err)
		}
	}

	app := NewApp()

	err := wails.Run(&options.App{
		Title:  fmt.Sprintf("%s %s", appName, appVersion),
		Width:  1180,
		Height: 780,
		// A technician's laptop may be 1366x768; do not demand more.
		MinWidth:  900,
		MinHeight: 600,
		AssetServer: &assetserver.Options{
			Assets: assets,
		},
		// #111214 is the Drishti logo's own backdrop and the stylesheet's --bg.
		// Setting it here as well matters for the moment before the webview has
		// painted: the default is white, so a dark-themed app opened with a
		// white flash on every launch, which reads as a fault on a machine the
		// technician is already suspicious of.
		BackgroundColour: &options.RGBA{R: 0x11, G: 0x12, B: 0x14, A: 1},
		OnStartup:  app.startup,
		OnShutdown: app.shutdown,
		Bind: []any{
			app,
		},
		Windows: &windows.Options{
			// Fall back to a clear message rather than an empty window when
			// WebView2 is missing — the one environment where this GUI cannot
			// run is exactly the one where a blank window is most confusing.
			WebviewIsTransparent:              false,
			WindowIsTranslucent:               false,
			DisableWindowIcon:                 false,
			DisableFramelessWindowDecorations: false,
		},
	})

	if err != nil {
		fmt.Fprintf(os.Stderr, `%s could not start the graphical interface.

  %v

This usually means the Microsoft Edge WebView2 Runtime is missing, which is
normal in WinPE and Windows Recovery. Use the console fallback instead:

  toolkit.exe scan -format text

`, appName, err)
		os.Exit(schema.ExitUsage)
	}
}
