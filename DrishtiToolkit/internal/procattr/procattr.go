// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

// Package procattr centralises the process attributes every child process the
// toolkit launches must carry.
//
// It exists because forgetting them is invisible in code review and obvious to
// the person using the tool: a technician clicking "Update Chrome" gets a black
// console window thrown in their face, and on a machine mid-repair that looks
// indistinguishable from something having gone wrong. internal/engine got this
// right from the start; internal/optimize and internal/pshell did not, and the
// only durable fix is one place to call.
package procattr

import (
	"os/exec"
	"syscall"
)

// createNoWindow is CREATE_NO_WINDOW from the Windows process creation flags.
// HideWindow alone is not enough for a console application: it sets
// STARTF_USESHOWWINDOW/SW_HIDE, which a console subsystem process still
// briefly honours as a hidden-then-shown window. CREATE_NO_WINDOW stops the
// console being allocated at all.
const createNoWindow = 0x08000000

// Hide configures a command to run without allocating a console window.
//
// Call this on EVERY exec.Cmd the toolkit creates. The one exception would be
// a process deliberately launched for the technician to interact with, and
// there are none of those today.
func Hide(cmd *exec.Cmd) {
	if cmd == nil {
		return
	}
	cmd.SysProcAttr = &syscall.SysProcAttr{
		HideWindow:    true,
		CreationFlags: createNoWindow,
	}
}
