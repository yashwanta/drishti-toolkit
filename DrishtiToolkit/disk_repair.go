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
	"path/filepath"
	"regexp"
	"strings"
	"time"

	"drishti/toolkit/internal/pshell"
	"drishti/toolkit/internal/sysinfo"
)

// VolumeInfo describes one lettered volume for the Disk Repair picker.
type VolumeInfo struct {
	Letter      string  `json:"letter"`      // "D:"
	Label       string  `json:"label"`       // volume label, may be empty
	FileSystem  string  `json:"fileSystem"`  // NTFS, exFAT, FAT32, ...
	SizeGB      float64 `json:"sizeGB"`
	FreeGB      float64 `json:"freeGB"`
	IsSystem    bool    `json:"isSystem"`    // holds Windows - repair must be scheduled at reboot
	IsRemovable bool    `json:"isRemovable"` // USB / external
	Health      string  `json:"health"`      // Get-Volume HealthStatus
	Dirty       bool    `json:"dirty"`       // dirty bit set: Windows already wants a chkdsk
}

// listVolumesScript enumerates lettered volumes as JSON. fsutil reports the
// dirty bit; Get-Disk BusType tells us whether it is external (USB).
const listVolumesScript = `
$ErrorActionPreference = 'SilentlyContinue'
$sys = ($env:SystemDrive).TrimEnd(':')
$list = @()
foreach ($v in (Get-Volume | Where-Object { $_.DriveLetter })) {
    $dl = "$($v.DriveLetter)"
    $removable = $false
    try {
        $disk = Get-Partition -DriveLetter $dl | Get-Disk
        if ($disk -and $disk.BusType -eq 'USB') { $removable = $true }
    } catch { }
    $dirty = $false
    try {
        $q = & fsutil dirty query "$($dl):" 2>$null
        if ($q -and ($q -match 'is Dirty')) { $dirty = $true }
    } catch { }
    $list += [pscustomobject]@{
        letter      = "$($dl):"
        label       = "$($v.FileSystemLabel)"
        fileSystem  = "$($v.FileSystem)"
        sizeGB      = [math]::Round(($v.Size / 1GB), 1)
        freeGB      = [math]::Round(($v.SizeRemaining / 1GB), 1)
        isSystem    = ($dl -eq $sys)
        isRemovable = $removable
        health      = "$($v.HealthStatus)"
        dirty       = $dirty
    }
}
$list | ConvertTo-Json -Depth 3
`

// ListVolumes returns every lettered volume on the machine for the picker.
func (a *App) ListVolumes() ([]VolumeInfo, error) {
	out, err := pshell.RunTimeout(listVolumesScript, 30*time.Second)
	if err != nil && strings.TrimSpace(out) == "" {
		return nil, fmt.Errorf("could not read volumes: %w", err)
	}
	out = strings.TrimSpace(out)
	if out == "" {
		return []VolumeInfo{}, nil
	}
	// ConvertTo-Json emits a bare object (not an array) for a single volume.
	if strings.HasPrefix(out, "{") {
		out = "[" + out + "]"
	}
	var vols []VolumeInfo
	if err := json.Unmarshal([]byte(out), &vols); err != nil {
		return nil, fmt.Errorf("could not parse volume list: %w", err)
	}
	return vols, nil
}

var driveLetterRe = regexp.MustCompile(`^[A-Za-z]:$`)

// RepairDrive opens a visible, elevated console and runs the chosen repair on
// one drive. Modes:
//
//	"fix"          chkdsk X: /f /x          - fix filesystem errors (dismounts)
//	"full"         chkdsk X: /r /x          - fix errors + full bad-sector scan
//	"repairvolume" Repair-Volume -OfflineScanAndFix  - modern cmdlet equivalent
//
// A non-system drive repairs immediately (chkdsk dismounts it). The SYSTEM
// drive cannot be locked while Windows runs, so chkdsk / Repair-Volume schedule
// the check at the next restart - the console explains this and offers it.
func (a *App) RepairDrive(letter, mode string) error {
	letter = strings.ToUpper(strings.TrimSpace(letter))
	if !driveLetterRe.MatchString(letter) {
		return fmt.Errorf("invalid drive: %q (expected a letter like D:)", letter)
	}
	dl := strings.TrimSuffix(letter, ":") // "D"

	var title, cmdLine, human string
	switch mode {
	case "fix":
		title = "chkdsk /f /x"
		cmdLine = fmt.Sprintf("chkdsk %s /f /x", letter)
		human = "fix filesystem errors (the drive is dismounted first)"
	case "full":
		title = "chkdsk /r /x"
		cmdLine = fmt.Sprintf("chkdsk %s /r /x", letter)
		human = "fix errors AND scan every sector for bad sectors - this can take HOURS on a large drive"
	case "repairvolume":
		title = "Repair-Volume -OfflineScanAndFix"
		cmdLine = fmt.Sprintf(
			"powershell.exe -NoProfile -ExecutionPolicy Bypass -Command \"Repair-Volume -DriveLetter %s -OfflineScanAndFix -Verbose\"", dl)
		human = "run the PowerShell Repair-Volume cmdlet (offline scan and fix)"
	default:
		return fmt.Errorf("unknown repair mode: %q", mode)
	}

	batch := buildDiskRepairBatch(letter, title, cmdLine, human)
	path := filepath.Join(sysinfo.DataDir(), "Disk-Repair.bat")
	if err := os.WriteFile(path, []byte(batch), 0o644); err != nil {
		return fmt.Errorf("could not write repair script: %w", err)
	}
	return launchConsoleBatch(path)
}

func buildDiskRepairBatch(letter, title, cmdLine, human string) string {
	var b strings.Builder
	w := func(s string) { b.WriteString(s); b.WriteString("\r\n") }

	w("@echo off")
	w("setlocal")
	w("title Drishti Disk Repair  -  " + letter + "  " + title)
	w("color 0B")
	w("echo ============================================================")
	w("echo   DRISHTI WINDOWS REPAIR TOOLKIT   -   Targeted Disk Repair")
	w("echo   Lexington PC Clinic      www.drishtinoc.com")
	w("echo ============================================================")
	w("echo   Drive  : " + letter)
	w("echo   Action : " + human)
	w("echo.")
	w("echo   Keep this window open. Progress prints below in real time.")
	w("echo.")

	// Elevation guard.
	w("net session >nul 2>&1")
	w("if %errorlevel% neq 0 (")
	w("  echo   [!] This window is NOT running as Administrator - the repair will fail.")
	w("  echo       Relaunch the Drishti Toolkit elevated, then try again.")
	w("  echo.")
	w("  pause")
	w("  exit /b 1")
	w(")")

	w("echo   WARNING: repairing a volume can DISCARD data it cannot reconcile.")
	w("echo   Back up anything irreplaceable on " + letter + " before continuing.")
	w("echo.")
	w("choice /C YN /M \"Repair " + letter + " now\"")
	w("if errorlevel 2 goto cancelled")

	w("echo.")
	w("echo ------------------------------------------------------------")
	w("echo   Running: " + cmdLine)
	w("echo ------------------------------------------------------------")
	w(cmdLine)
	w("echo.")
	w("echo ------------------------------------------------------------")
	w("echo   Finished. Exit code %errorlevel%.")
	w("echo   If the drive is the system drive, the check was scheduled for")
	w("echo   the next restart instead of running now.")
	w("echo ------------------------------------------------------------")
	w("goto done")

	w(":cancelled")
	w("echo.")
	w("echo   Cancelled - nothing was changed on " + letter + ".")

	w(":done")
	w("echo.")
	w("pause")
	return b.String()
}
