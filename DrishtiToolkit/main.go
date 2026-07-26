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
	appVersion = "dev"
	appCommit  = ""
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
