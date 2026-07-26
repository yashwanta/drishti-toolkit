//go:build !dev

package main

// autoElevateEnabled reports whether the app should relaunch itself with a UAC
// prompt when started unelevated.
//
// On in shipped builds: a technician double-clicking the executable from a USB
// stick should get the elevation prompt immediately, not a window full of
// greyed-out modules. Override with -noelevate.
func autoElevateEnabled() bool { return true }
