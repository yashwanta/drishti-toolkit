// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

package browsermem

import (
	"testing"
)

func TestFormatBytes(t *testing.T) {
	cases := []struct {
		in   int64
		want string
	}{
		{0, "0 B"},
		{-5, "0 B"},
		{1, "1 B"},
		{1023, "1023 B"},
		{1024, "1.0 KB"},
		{1536, "1.5 KB"},
		{1024 * 1024, "1.0 MB"},
		{int64(1.5 * 1024 * 1024), "1.5 MB"},
		{1024 * 1024 * 1024, "1.0 GB"},
		{4 * 1024 * 1024 * 1024, "4.0 GB"},
	}
	for _, c := range cases {
		if got := FormatBytes(c.in); got != c.want {
			t.Errorf("FormatBytes(%d) = %q, want %q", c.in, got, c.want)
		}
	}
}

func TestClassifyProcessType(t *testing.T) {
	cases := []struct {
		cmd  string
		want ProcessType
	}{
		{"", TypeUnknown},
		{`"C:\chrome.exe" --profile-directory=Default`, TypeBrowserMain},
		{`"C:\chrome.exe" --type=renderer --lang=en-US`, TypeRenderer},
		{`"C:\chrome.exe" --type=gpu-process`, TypeGPU},
		{`"C:\chrome.exe" --type=utility --utility-sub-type=network`, TypeUtility},
		{`"C:\chrome.exe" --type=broker`, TypeBroker},
		{`"C:\chrome.exe" --type=zygote`, TypeZygote},
		{`"C:\chrome.exe" --type=extension`, TypeExtension},
		{`"C:\chrome.exe" --type=something-unheard-of`, TypeOther},
	}
	for _, c := range cases {
		if got := ClassifyProcessType(c.cmd); got != c.want {
			t.Errorf("ClassifyProcessType(%q) = %q, want %q", c.cmd, got, c.want)
		}
	}
}

func TestGroupByBrowserDedupesByPID(t *testing.T) {
	// The same PID appearing twice (e.g. a duplicate row from a racing CIM
	// query) must be counted once, not twice.
	samples := []ProcessSample{
		{PID: 100, ExeName: "chrome.exe", WorkingSetBytes: 200 * 1024 * 1024, CommandLine: "--type=renderer"},
		{PID: 100, ExeName: "chrome.exe", WorkingSetBytes: 200 * 1024 * 1024, CommandLine: "--type=renderer"},
		{PID: 101, ExeName: "chrome.exe", WorkingSetBytes: 300 * 1024 * 1024},
	}
	groups := GroupByBrowser(samples)
	if len(groups) != 1 {
		t.Fatalf("expected 1 browser group, got %d", len(groups))
	}
	g := groups[0]
	if g.ProcessCount != 2 {
		t.Errorf("ProcessCount = %d, want 2 (PID 100 must count once)", g.ProcessCount)
	}
	want := int64(500 * 1024 * 1024)
	if g.WorkingSetBytes != want {
		t.Errorf("WorkingSetBytes = %d, want %d", g.WorkingSetBytes, want)
	}
}

func TestGroupByBrowserIgnoresUnknownExecutables(t *testing.T) {
	samples := []ProcessSample{
		{PID: 1, ExeName: "chrome.exe", WorkingSetBytes: 100},
		{PID: 2, ExeName: "notepad.exe", WorkingSetBytes: 999999},
	}
	groups := GroupByBrowser(samples)
	if len(groups) != 1 || groups[0].Browser != "Google Chrome" {
		t.Fatalf("expected only Chrome to be grouped, got %+v", groups)
	}
}

func TestGroupByBrowserStableOrder(t *testing.T) {
	// Order should follow knownBrowsers, not input order.
	samples := []ProcessSample{
		{PID: 1, ExeName: "msedge.exe", WorkingSetBytes: 10},
		{PID: 2, ExeName: "chrome.exe", WorkingSetBytes: 10},
		{PID: 3, ExeName: "firefox.exe", WorkingSetBytes: 10},
	}
	groups := GroupByBrowser(samples)
	if len(groups) != 3 {
		t.Fatalf("expected 3 groups, got %d", len(groups))
	}
	want := []string{"Google Chrome", "Microsoft Edge", "Mozilla Firefox"}
	for i, w := range want {
		if groups[i].Browser != w {
			t.Errorf("groups[%d] = %q, want %q", i, groups[i].Browser, w)
		}
	}
}

func TestGroupByBrowserHandlesDisappearingProcess(t *testing.T) {
	// A process that exited between the initial listing and the detail
	// lookup shows up with zeroed/blank fields. It must still be counted
	// (it was running), just contribute no memory and classify as unknown
	// rather than crash or panic.
	samples := []ProcessSample{
		{PID: 42, ExeName: "chrome.exe", WorkingSetBytes: 0, CommandLine: "", ExePath: ""},
		{PID: 43, ExeName: "chrome.exe", WorkingSetBytes: 150 * 1024 * 1024, CommandLine: "--type=renderer"},
	}
	groups := GroupByBrowser(samples)
	if len(groups) != 1 {
		t.Fatalf("expected 1 group, got %d", len(groups))
	}
	g := groups[0]
	if g.ProcessCount != 2 {
		t.Errorf("ProcessCount = %d, want 2", g.ProcessCount)
	}
	var sawUnknown bool
	for _, p := range g.Processes {
		if p.PID == 42 {
			if p.Type != TypeUnknown {
				t.Errorf("exited process type = %q, want %q", p.Type, TypeUnknown)
			}
			if p.WorkingSetBytes != 0 {
				t.Errorf("exited process working set = %d, want 0", p.WorkingSetBytes)
			}
			sawUnknown = true
		}
	}
	if !sawUnknown {
		t.Fatal("exited process (PID 42) missing from group")
	}
}

func TestGroupByBrowserNegativeWorkingSetClampsToZero(t *testing.T) {
	// Defensive: a malformed/negative sample must not make totals negative.
	samples := []ProcessSample{{PID: 1, ExeName: "chrome.exe", WorkingSetBytes: -100}}
	groups := GroupByBrowser(samples)
	if groups[0].WorkingSetBytes != 0 {
		t.Errorf("WorkingSetBytes = %d, want 0", groups[0].WorkingSetBytes)
	}
}

func gb(n int64) int64 { return n * 1024 * 1024 * 1024 }

func TestBuildReportStatusNormal(t *testing.T) {
	system := SystemMemory{InstalledBytes: gb(16), VisibleBytes: gb(16), UsedBytes: gb(4), AvailableBytes: gb(12), UsedPercent: 25}
	samples := []ProcessSample{{PID: 1, ExeName: "chrome.exe", WorkingSetBytes: gb(1)}}
	report := BuildReport(system, samples, nil)
	if report.Status != StatusNormal {
		t.Errorf("Status = %q, want Normal (system 25%%, browser ~6%% of 16GB)", report.Status)
	}
}

func TestBuildReportStatusElevatedBySystemPressure(t *testing.T) {
	system := SystemMemory{InstalledBytes: gb(16), VisibleBytes: gb(16), UsedBytes: gb(13), AvailableBytes: gb(3), UsedPercent: 80}
	report := BuildReport(system, nil, nil)
	if report.Status != StatusElevated {
		t.Errorf("Status = %q, want Elevated (system at 80%%)", report.Status)
	}
}

func TestBuildReportStatusCriticalBySystemPressure(t *testing.T) {
	system := SystemMemory{InstalledBytes: gb(16), VisibleBytes: gb(16), UsedBytes: gb(15), AvailableBytes: gb(1), UsedPercent: 95}
	report := BuildReport(system, nil, nil)
	if report.Status != StatusCritical {
		t.Errorf("Status = %q, want Critical (system at 95%%)", report.Status)
	}
}

func TestBuildReportStatusElevatedByBrowserShare(t *testing.T) {
	// System pressure itself is fine, but browsers alone eat 50% of installed RAM.
	system := SystemMemory{InstalledBytes: gb(16), VisibleBytes: gb(16), UsedBytes: gb(9), AvailableBytes: gb(7), UsedPercent: 56}
	samples := []ProcessSample{{PID: 1, ExeName: "chrome.exe", WorkingSetBytes: gb(8)}}
	report := BuildReport(system, samples, nil)
	if report.Status != StatusElevated {
		t.Errorf("Status = %q, want Elevated (browsers at 50%% of installed RAM)", report.Status)
	}
}

func TestBuildReportStatusCriticalByBrowserShare(t *testing.T) {
	system := SystemMemory{InstalledBytes: gb(16), VisibleBytes: gb(16), UsedBytes: gb(11), AvailableBytes: gb(5), UsedPercent: 69}
	samples := []ProcessSample{{PID: 1, ExeName: "chrome.exe", WorkingSetBytes: gb(11)}}
	report := BuildReport(system, samples, nil)
	if report.Status != StatusCritical {
		t.Errorf("Status = %q, want Critical (browsers at ~69%% of installed RAM)", report.Status)
	}
}

func TestBuildReportCombinedBytesSumsAllBrowsers(t *testing.T) {
	system := SystemMemory{InstalledBytes: gb(16)}
	samples := []ProcessSample{
		{PID: 1, ExeName: "chrome.exe", WorkingSetBytes: 100},
		{PID: 2, ExeName: "chrome.exe", WorkingSetBytes: 200},
		{PID: 3, ExeName: "msedge.exe", WorkingSetBytes: 300},
	}
	report := BuildReport(system, samples, nil)
	if report.CombinedBrowserBytes != 600 {
		t.Errorf("CombinedBrowserBytes = %d, want 600", report.CombinedBrowserBytes)
	}
}

func TestBuildReportNoInstalledBytesDoesNotDivideByZero(t *testing.T) {
	system := SystemMemory{} // zero value, e.g. collection failed to determine installed RAM
	samples := []ProcessSample{{PID: 1, ExeName: "chrome.exe", WorkingSetBytes: 100}}
	report := BuildReport(system, samples, nil) // must not panic
	if report.CombinedBrowserPercent != 0 {
		t.Errorf("CombinedBrowserPercent = %v, want 0 when InstalledBytes is 0", report.CombinedBrowserPercent)
	}
}

func TestBuildReportCarriesWarningsThrough(t *testing.T) {
	report := BuildReport(SystemMemory{}, nil, []string{"1 process could not be inspected"})
	if len(report.Warnings) != 1 {
		t.Fatalf("expected warnings to pass through, got %+v", report.Warnings)
	}
}

func TestBuildReportNoBrowsersRunning(t *testing.T) {
	report := BuildReport(SystemMemory{InstalledBytes: gb(16), UsedPercent: 10}, nil, nil)
	if len(report.Browsers) != 0 {
		t.Errorf("expected no browser groups, got %d", len(report.Browsers))
	}
	if report.Status != StatusNormal {
		t.Errorf("Status = %q, want Normal", report.Status)
	}
}
