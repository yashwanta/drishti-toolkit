// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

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
