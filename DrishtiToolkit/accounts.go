/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 */

package main

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"regexp"
	"strings"
	"time"

	"drishti/toolkit/internal/procattr"
	"drishti/toolkit/internal/pshell"
	"drishti/toolkit/internal/sysinfo"
)

// LocalAccount describes one local Windows account for the reset picker.
type LocalAccount struct {
	Name             string `json:"name"`
	FullName         string `json:"fullName"`
	Enabled          bool   `json:"enabled"`
	IsAdmin          bool   `json:"isAdmin"`
	Locked           bool   `json:"locked"`
	PasswordRequired bool   `json:"passwordRequired"`
	LastLogon        string `json:"lastLogon"`
}

const listAccountsScript = `
$ErrorActionPreference = 'SilentlyContinue'
$admins = @()
try { $admins = @(Get-LocalGroupMember -Group 'Administrators' | ForEach-Object { ($_.Name -split '\\')[-1] }) } catch { }
$list = @()
foreach ($u in (Get-LocalUser)) {
    $nm = "$($u.Name)"
    $locked = $false
    try { $ad = [ADSI]("WinNT://./" + $nm + ",user"); $locked = [bool]$ad.IsAccountLocked } catch { }
    $ll = 'never'
    try { if ($u.LastLogon) { $ll = $u.LastLogon.ToString('yyyy-MM-dd') } } catch { }
    $list += [pscustomobject]@{
        name             = $nm
        fullName         = "$($u.FullName)"
        enabled          = [bool]$u.Enabled
        isAdmin          = ($admins -contains $nm)
        locked           = $locked
        passwordRequired = [bool]$u.PasswordRequired
        lastLogon        = $ll
    }
}
$list | ConvertTo-Json -Depth 3
`

// ListLocalAccounts returns the machine's local accounts for the reset picker.
func (a *App) ListLocalAccounts() ([]LocalAccount, error) {
	out, err := pshell.RunTimeout(listAccountsScript, 30*time.Second)
	if err != nil && strings.TrimSpace(out) == "" {
		return nil, fmt.Errorf("could not read local accounts: %w", err)
	}
	out = strings.TrimSpace(out)
	if out == "" {
		return []LocalAccount{}, nil
	}
	if strings.HasPrefix(out, "{") {
		out = "[" + out + "]"
	}
	var accts []LocalAccount
	if err := json.Unmarshal([]byte(out), &accts); err != nil {
		return nil, fmt.Errorf("could not parse account list: %w", err)
	}
	return accts, nil
}

// A local account name: no backslash (that would be a DOMAIN account, which is
// reset on the domain controller, not here) and no shell/quoting metacharacters.
var localAcctRe = regexp.MustCompile(`^[^"\\/\[\]:;|=,+*?<>@\r\n\t]{1,64}$`)

// ResetLocalPassword resets, blanks, unlocks, enables, or force-expires a LOCAL
// account's password. Online counterpart of the WinPE offline tool.
//
// The account name and new password are passed as environment variables, never
// interpolated into the command string, so neither is exposed on a command line
// or in a log. Requires elevation. LOCAL accounts only.
//
// modes:
//
//	"set"         set a new known password (preserves nothing that the old one
//	              protected, but a *known* password keeps the account usable)
//	"blank"       empty password - loses EFS/DPAPI/saved credentials for it
//	"unlock"      clear an account lockout (and enable it)
//	"enable"      enable a disabled account
//	"forcechange" set the password (or blank) and require a change at next logon
func (a *App) ResetLocalPassword(name, mode, newPassword string) error {
	if !sysinfo.IsElevated() {
		return fmt.Errorf("administrative rights are required to reset a password")
	}
	name = strings.TrimSpace(name)
	if strings.Contains(name, "\\") {
		return fmt.Errorf("%q looks like a domain account - only LOCAL accounts can be reset here; reset a domain account on the domain controller", name)
	}
	if !localAcctRe.MatchString(name) {
		return fmt.Errorf("invalid local account name")
	}

	var script string
	switch mode {
	case "set":
		if newPassword == "" {
			return fmt.Errorf("a new password is required for the 'set' mode")
		}
		script = `$sec = ConvertTo-SecureString $env:DRISHTI_NEWPW -AsPlainText -Force; Set-LocalUser -Name $env:DRISHTI_ACCT -Password $sec -ErrorAction Stop; Enable-LocalUser -Name $env:DRISHTI_ACCT -ErrorAction SilentlyContinue; 'OK'`
	case "blank":
		script = `$u = [ADSI]("WinNT://./" + $env:DRISHTI_ACCT + ",user"); $u.SetPassword(""); $u.SetInfo(); 'OK'`
	case "unlock":
		script = `$u = [ADSI]("WinNT://./" + $env:DRISHTI_ACCT + ",user"); $u.IsAccountLocked = $false; $u.SetInfo(); Enable-LocalUser -Name $env:DRISHTI_ACCT -ErrorAction SilentlyContinue; 'OK'`
	case "enable":
		script = `Enable-LocalUser -Name $env:DRISHTI_ACCT -ErrorAction Stop; 'OK'`
	case "forcechange":
		script = `$u = [ADSI]("WinNT://./" + $env:DRISHTI_ACCT + ",user"); if ($env:DRISHTI_NEWPW) { $u.SetPassword($env:DRISHTI_NEWPW) } else { $u.SetPassword("") }; $u.SetInfo(); $u.PasswordExpired = 1; $u.SetInfo(); Enable-LocalUser -Name $env:DRISHTI_ACCT -ErrorAction SilentlyContinue; 'OK'`
	default:
		return fmt.Errorf("unknown reset mode %q", mode)
	}

	shell, err := pshell.Resolve()
	if err != nil {
		return err
	}
	cmd := exec.Command(shell, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script)
	procattr.Hide(cmd)
	cmd.Env = append(os.Environ(),
		"DRISHTI_ACCT="+name,
		"DRISHTI_NEWPW="+newPassword,
	)
	out, err := cmd.CombinedOutput()
	if err != nil {
		msg := strings.TrimSpace(string(out))
		if msg == "" {
			msg = err.Error()
		}
		return fmt.Errorf("password action failed: %s", msg)
	}
	return nil
}
