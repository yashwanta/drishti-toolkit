// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package optimize

import (
	"strconv"
	"strings"
	"sync"
	"time"
)

// DeviceKind classifies the chassis so a handful of tweaks that make sense on
// one and actively hurt the other (Ultimate Performance on battery, disabling
// hibernation, tray battery percentage) can be gated or warned on correctly.
type DeviceKind string

const (
	DeviceLaptop  DeviceKind = "laptop"
	DeviceDesktop DeviceKind = "desktop"
	DeviceUnknown DeviceKind = "unknown"
)

// Mobile chassis types per the Win32_SystemEnclosure / SMBIOS spec: 8=Portable,
// 9=Laptop, 10=Notebook, 11=Hand Held, 14=Sub Notebook, 30=Tablet, 31=Convertible,
// 32=Detachable.
var mobileChassisTypes = map[int]bool{
	8: true, 9: true, 10: true, 11: true, 14: true, 30: true, 31: true, 32: true,
}

// DeviceProfile is what the UI needs to decide which tweaks to grey out.
type DeviceProfile struct {
	Kind        DeviceKind `json:"kind"`
	HasBattery  bool       `json:"hasBattery"`
	ChassisType int        `json:"chassisType"`
}

var (
	deviceOnce    sync.Once
	deviceProfile DeviceProfile
)

// DetectDevice answers laptop-vs-desktop once per process. The check runs two
// independent signals — a physical battery and the SMBIOS chassis type — and
// trusts either one, because a desktop with a UPS-reported "battery" is rare
// but a laptop misreporting its chassis type is not.
func DetectDevice() DeviceProfile {
	deviceOnce.Do(func() {
		deviceProfile = detectDeviceNow()
	})
	return deviceProfile
}

func detectDeviceNow() DeviceProfile {
	out, err := runPSTimeout(
		`$b = @(Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue).Count
		 $c = (Get-CimInstance -ClassName Win32_SystemEnclosure -ErrorAction SilentlyContinue |
		       Select-Object -First 1 -ExpandProperty ChassisTypes)
		 "$b|$c"`,
		5*time.Second,
	)
	if err != nil {
		return DeviceProfile{Kind: DeviceUnknown}
	}

	line := strings.TrimSpace(out)
	parts := strings.SplitN(line, "|", 2)
	hasBattery := false
	chassis := 0
	if len(parts) > 0 {
		if n, err := strconv.Atoi(strings.TrimSpace(parts[0])); err == nil {
			hasBattery = n > 0
		}
	}
	if len(parts) > 1 {
		// ChassisTypes can come back as "9" or "9 10"-ish depending on
		// enclosure count; take the first token.
		fields := strings.Fields(parts[1])
		if len(fields) > 0 {
			if n, err := strconv.Atoi(fields[0]); err == nil {
				chassis = n
			}
		}
	}

	kind := DeviceDesktop
	if hasBattery || mobileChassisTypes[chassis] {
		kind = DeviceLaptop
	}
	return DeviceProfile{Kind: kind, HasBattery: hasBattery, ChassisType: chassis}
}
