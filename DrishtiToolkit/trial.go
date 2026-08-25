// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package main

// Trial edition — 14-day time-limited build with license key activation.
//
// This file compiles into EVERY build (full and trial alike). The restrictions
// only activate when buildEdition == "trial", which is set at link time:
//
//   -ldflags "-X main.buildEdition=trial"
//
// The full production build leaves buildEdition at its default value of "full",
// so none of this code has any effect there.
//
// License key format:
//   DRSK-{CUSTID}-{CHECKSUM}
//
//   CUSTID    - 3-8 uppercase alphanumeric chars you assign per customer (e.g. LPC001)
//   CHECKSUM  - first 16 hex chars of HMAC-SHA256(licenseSecret, "DRISHTI-LICENSE:"+CUSTID)
//
// Keys are generated offline with tools/New-DrishtiLicense.ps1. No internet
// connection or server is required for validation.

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// licenseSecret is the HMAC signing key. It is NEVER hardcoded in source —
// it is injected at link time so it does not appear in the public repository.
//
// Build the trial binary with:
//   -ldflags "-X main.licenseSecret=YOUR_ACTUAL_SECRET -X main.buildEdition=trial"
//
// The placeholder "UNLICENSED" means a binary built without the flag cannot
// validate any key. Keep the real value in your build script or CI secret,
// and make sure it matches $Secret in tools/New-DrishtiLicense.ps1.
var licenseSecret = "UNLICENSED"

// licenseKeyPrefix is the human-readable prefix on every key so customers
// recognise what they are typing.
const licenseKeyPrefix = "DRSK"

// trialDayLimit is how many days the trial runs before locking.
const trialDayLimit = 14

// trialManager is the package-level instance initialised in app.startup.
var trialManager *TrialManager

// ---------------------------------------------------------------------------
// Persistent state
// ---------------------------------------------------------------------------

// trialState is written to disk once the app first runs and updated on each
// significant event (disclaimer acceptance, license activation).
type trialState struct {
	FirstRun           time.Time `json:"firstRun"`
	DisclaimerAccepted time.Time `json:"disclaimerAccepted"`
	LicenseKey         string    `json:"licenseKey"`
	LicenseCustomer    string    `json:"licenseCustomer"`
}

// ---------------------------------------------------------------------------
// TrialStatus — returned to the frontend
// ---------------------------------------------------------------------------

// TrialStatus is the payload GetTrialStatus returns. The frontend uses it to
// decide which screen to show on startup.
//
// Decision tree the frontend should follow, in order:
//
//  1. IsTrial == false → full licensed build; skip all trial UI entirely.
//  2. DisclaimerAccepted == false → show disclaimer modal first.
//  3. IsLicensed == true → show normal UI with "Licensed" badge.
//  4. IsExpired == true → show license-expired screen with key entry field.
//  5. Otherwise → show normal UI with trial banner (DaysRemaining, ExpiresAt).
type TrialStatus struct {
	// IsTrial is true only in a build compiled with -ldflags "-X main.buildEdition=trial".
	IsTrial bool `json:"isTrial"`
	// IsLicensed is true once a valid license key has been entered and saved.
	IsLicensed bool `json:"isLicensed"`
	// IsExpired is true when the 14-day window has closed and no license key exists.
	IsExpired bool `json:"isExpired"`
	// DisclaimerAccepted is true once the user has ticked all boxes and confirmed.
	DisclaimerAccepted bool `json:"disclaimerAccepted"`
	// DaysRemaining counts down from 14 to 0. Zero when expired or licensed.
	DaysRemaining int `json:"daysRemaining"`
	// DaysUsed is how many days have elapsed since first run.
	DaysUsed int `json:"daysUsed"`
	// Customer is the customer identifier embedded in the activated license key.
	Customer string `json:"customer"`
	// ExpiresAt is the calendar date the trial ends (ISO 8601, e.g. "2026-09-07").
	ExpiresAt string `json:"expiresAt"`
}

// ---------------------------------------------------------------------------
// TrialManager
// ---------------------------------------------------------------------------

// TrialManager manages trial state: first-run recording, disclaimer acceptance
// and license key validation/persistence.
type TrialManager struct {
	path  string
	state trialState
}

// newTrialManager loads existing state from disk (or starts fresh) and returns
// a ready manager. dataDir should be the toolkit's per-machine data directory.
func newTrialManager(dataDir string) *TrialManager {
	tm := &TrialManager{path: filepath.Join(dataDir, "trial.json")}
	tm.load()
	return tm
}

// load reads state from disk. Errors are silently ignored: a missing or corrupt
// file means "first run", and the file will be written fresh on first save.
func (tm *TrialManager) load() {
	data, err := os.ReadFile(tm.path)
	if err != nil {
		return
	}
	_ = json.Unmarshal(data, &tm.state)
}

// save writes state to disk, creating the directory if needed.
func (tm *TrialManager) save() error {
	if err := os.MkdirAll(filepath.Dir(tm.path), 0o755); err != nil {
		return err
	}
	data, err := json.MarshalIndent(tm.state, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(tm.path, data, 0o644)
}

// RecordFirstRun stamps the first-run time once, on the very first launch.
// Subsequent calls are no-ops so the clock never resets.
func (tm *TrialManager) RecordFirstRun() {
	if tm.state.FirstRun.IsZero() {
		tm.state.FirstRun = time.Now().UTC()
		_ = tm.save()
	}
}

// AcceptDisclaimer records that the user has read and accepted the disclaimer.
func (tm *TrialManager) AcceptDisclaimer() error {
	tm.state.DisclaimerAccepted = time.Now().UTC()
	return tm.save()
}

// ActivateLicense validates key and, if valid, persists it so subsequent
// launches are immediately licensed.
func (tm *TrialManager) ActivateLicense(key string) error {
	customer, err := validateLicenseKey(key)
	if err != nil {
		return err
	}
	tm.state.LicenseKey = key
	tm.state.LicenseCustomer = customer
	return tm.save()
}

// Status computes the current trial status from persisted state.
func (tm *TrialManager) Status() TrialStatus {
	// Full builds: no trial restrictions at all.
	if buildEdition != "trial" {
		return TrialStatus{
			IsTrial:            false,
			IsLicensed:         true,
			DisclaimerAccepted: !tm.state.DisclaimerAccepted.IsZero(),
		}
	}

	// Trial build with a valid license — restrictions lifted, trial banner gone.
	if tm.state.LicenseKey != "" {
		return TrialStatus{
			IsTrial:            true,
			IsLicensed:         true,
			DisclaimerAccepted: !tm.state.DisclaimerAccepted.IsZero(),
			Customer:           tm.state.LicenseCustomer,
		}
	}

	// Unlicensed trial — compute days.
	tm.RecordFirstRun() // idempotent; stamps on first call only
	elapsed := time.Since(tm.state.FirstRun)
	daysUsed := int(elapsed.Hours() / 24)
	daysRemaining := trialDayLimit - daysUsed
	if daysRemaining < 0 {
		daysRemaining = 0
	}
	expiresAt := tm.state.FirstRun.AddDate(0, 0, trialDayLimit)

	return TrialStatus{
		IsTrial:            true,
		IsLicensed:         false,
		IsExpired:          daysUsed >= trialDayLimit,
		DisclaimerAccepted: !tm.state.DisclaimerAccepted.IsZero(),
		DaysRemaining:      daysRemaining,
		DaysUsed:           daysUsed,
		ExpiresAt:          expiresAt.Format("2006-01-02"),
	}
}

// ---------------------------------------------------------------------------
// License key validation
// ---------------------------------------------------------------------------

// validateLicenseKey parses and validates a key of the form DRSK-{CUSTID}-{CHECKSUM}.
// Returns the customer ID on success, or an error on any mismatch.
//
// The function is deliberately written so that an invalid key produces the same
// error message regardless of which part failed — do not leak which component
// failed, as that assists brute-forcing.
func validateLicenseKey(raw string) (string, error) {
	// Normalise: strip spaces, uppercase. Allows the user to type with spaces
	// or paste from an email where line-wrapping may have introduced them.
	key := strings.ToUpper(strings.ReplaceAll(strings.TrimSpace(raw), " ", ""))

	const badKey = "license key is not valid — contact Lexington PC Clinic to obtain or verify your key"

	parts := strings.SplitN(key, "-", 3)
	if len(parts) != 3 {
		return "", fmt.Errorf(badKey)
	}
	if parts[0] != licenseKeyPrefix {
		return "", fmt.Errorf(badKey)
	}

	custID := parts[1]
	checksum := parts[2]

	if len(custID) < 3 || len(custID) > 8 {
		return "", fmt.Errorf(badKey)
	}
	if len(checksum) != 16 {
		return "", fmt.Errorf(badKey)
	}

	expected := computeChecksum(custID)
	// Use hmac.Equal for constant-time comparison.
	if !hmac.Equal([]byte(checksum), []byte(expected)) {
		return "", fmt.Errorf(badKey)
	}

	return custID, nil
}

// computeChecksum returns the first 16 uppercase hex characters of
// HMAC-SHA256(licenseSecret, "DRISHTI-LICENSE:"+custID).
// This must match the PowerShell implementation in tools/New-DrishtiLicense.ps1.
func computeChecksum(custID string) string {
	mac := hmac.New(sha256.New, []byte(licenseSecret))
	mac.Write([]byte("DRISHTI-LICENSE:" + custID))
	sum := mac.Sum(nil)
	// 8 bytes → 16 uppercase hex chars.
	return strings.ToUpper(fmt.Sprintf("%x", sum[:8]))
}

// ---------------------------------------------------------------------------
// Wails-bound methods on App
// ---------------------------------------------------------------------------

// GetTrialStatus returns the current trial/license state for the frontend to
// render the appropriate startup screen or persistent trial banner.
//
// Call this immediately on app load, before rendering any other UI. Check
// DisclaimerAccepted first — if false, show the disclaimer modal regardless of
// trial state, because the disclaimer applies to the full version too.
func (a *App) GetTrialStatus() TrialStatus {
	if trialManager == nil {
		// Should not happen after startup; defensive return.
		return TrialStatus{IsTrial: false, IsLicensed: true, DisclaimerAccepted: true}
	}
	return trialManager.Status()
}

// AcceptDisclaimer records that the user has read and accepted all four
// disclaimer items. Call this when the user ticks all boxes and clicks Accept.
// Returns an error only if the state file cannot be written (very rare).
func (a *App) AcceptDisclaimer() error {
	if trialManager == nil {
		return nil
	}
	return trialManager.AcceptDisclaimer()
}

// ActivateLicense validates the supplied key. On success it is saved and
// subsequent GetTrialStatus calls return IsLicensed: true. On failure the
// error message is safe to show directly in the UI.
func (a *App) ActivateLicense(key string) error {
	if trialManager == nil {
		return fmt.Errorf("trial manager is not initialised")
	}
	return trialManager.ActivateLicense(key)
}
