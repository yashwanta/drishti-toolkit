//go:build dev

package main

// autoElevateEnabled reports whether the app should relaunch itself with a UAC
// prompt when started unelevated.
//
// Off in development builds. `wails dev` compiles with the dev build tag, and
// relaunching detaches the new process from the dev server, which kills hot
// reload and exits the session immediately. Run your terminal elevated instead
// and the app inherits those rights.
func autoElevateEnabled() bool { return false }
