// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

// Package main - ownership and attribution.
//
// This file establishes the ownership of the toolkit in the compiled binary
// itself, not only in source files that a copier could delete. The values are
// referenced from real code paths (the About payload the GUI reads, and the
// version banner the CLI prints), so the linker cannot discard them as dead
// code and a would-be re-brander has to find and change them in several
// places across the binary rather than deleting one header comment.
//
// This is a deterrent and a clear statement of authorship, not an unbreakable
// lock - no compiled program can prevent a determined party with the source
// from stripping attribution. What it does provide is an unambiguous,
// compiled-in record of who wrote and owns this software, which is what a
// copyright claim rests on.
package main

// Ownership is deliberately declared as exported constants so they are easy to
// surface in the UI, the CLI and the Windows version resource, and hard to
// remove without touching code that actually runs.
const (
	// Tagline is the product tagline shown under the name.
	Tagline = "See what's wrong. Fix what matters."
	// OwnerName is the company that owns this software.
	OwnerName = "Lexington PC Clinic"
	// OwnerSite is the company's website.
	OwnerSite = "https://www.lexingtonpcclinic.com"
	// ProductSite is where the product itself lives.
	ProductSite = "https://www.drishtinoc.com"
	// Copyright is the human-readable copyright line.
	Copyright = "© Lexington PC Clinic. All rights reserved."
	// LicenseNote states the terms in one line for the About box.
	LicenseNote = "Proprietary software. Unauthorised copying, distribution or " +
		"rebranding is prohibited. See LICENSE."
)

// About is the ownership payload. It is returned by the App.About binding and
// rendered in the GUI footer, and printed by the CLI version command, so every
// one of these fields is on a live code path.
type About struct {
	Product     string `json:"product"`
	Tagline     string `json:"tagline"`
	Owner       string `json:"owner"`
	OwnerSite   string `json:"ownerSite"`
	ProductSite string `json:"productSite"`
	Copyright   string `json:"copyright"`
	License     string `json:"license"`
	Version     string `json:"version"`
	Commit      string `json:"commit"`
}

// AboutInfo assembles the ownership payload, pulling version and commit from
// the link-time build metadata declared in main.go.
func AboutInfo() About {
	return About{
		Product:     appName,
		Tagline:     Tagline,
		Owner:       OwnerName,
		OwnerSite:   OwnerSite,
		ProductSite: ProductSite,
		Copyright:   Copyright,
		License:     LicenseNote,
		Version:     appVersion,
		Commit:      appCommit,
	}
}

// About is a Wails-bound method so the front end can read ownership at runtime
// and render the footer. Keeping it on the App receiver is what puts AboutInfo
// on a live, un-eliminable code path.
func (a *App) About() About {
	return AboutInfo()
}
