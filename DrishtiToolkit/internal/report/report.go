// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

// Package report renders a completed scan into the formats a technician,
// a ticketing system, and a SIEM each need.
package report

import (
	"encoding/json"
	"fmt"
	"html"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"

	"drishti/toolkit/internal/schema"
)

// Format identifies an output renderer.
type Format string

const (
	FormatJSON Format = "json"
	FormatHTML Format = "html"
	FormatText Format = "text"
	FormatCSV  Format = "csv"
)

// ParseFormat validates a user-supplied format name.
func ParseFormat(s string) (Format, error) {
	switch Format(strings.ToLower(strings.TrimSpace(s))) {
	case FormatJSON:
		return FormatJSON, nil
	case FormatHTML:
		return FormatHTML, nil
	case FormatText:
		return FormatText, nil
	case FormatCSV:
		return FormatCSV, nil
	default:
		return "", fmt.Errorf("unknown format %q (want json, html, text or csv)", s)
	}
}

// Extension returns the conventional file extension for a format.
func (f Format) Extension() string {
	switch f {
	case FormatHTML:
		return ".html"
	case FormatText:
		return ".txt"
	case FormatCSV:
		return ".csv"
	default:
		return ".json"
	}
}

// Render produces the report body in the requested format.
func Render(r *schema.Report, f Format) ([]byte, error) {
	switch f {
	case FormatJSON:
		return json.MarshalIndent(r, "", "  ")
	case FormatHTML:
		return renderHTML(r), nil
	case FormatText:
		return renderText(r), nil
	case FormatCSV:
		return renderCSV(r), nil
	default:
		return nil, fmt.Errorf("unsupported format %q", f)
	}
}

// Write renders and saves a report. If out names a directory (or ends in a
// path separator) a filename is generated from the host and timestamp, which
// is what fleet deployments want when pointing every machine at one share.
func Write(r *schema.Report, f Format, out string) (string, error) {
	body, err := Render(r, f)
	if err != nil {
		return "", err
	}

	path := out
	if info, statErr := os.Stat(out); (statErr == nil && info.IsDir()) ||
		strings.HasSuffix(out, string(os.PathSeparator)) || strings.HasSuffix(out, "/") {
		name := fmt.Sprintf("%s-%s%s",
			sanitise(r.Host.ComputerName),
			r.GeneratedAt.Format("20060102-150405"),
			f.Extension())
		path = filepath.Join(out, name)
	}

	if dir := filepath.Dir(path); dir != "" {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			return "", fmt.Errorf("create report directory: %w", err)
		}
	}
	if err := os.WriteFile(path, body, 0o644); err != nil {
		return "", fmt.Errorf("write report: %w", err)
	}
	return path, nil
}

func sanitise(s string) string {
	if s == "" {
		return "unknown-host"
	}
	var b strings.Builder
	for _, r := range s {
		switch {
		case r >= 'a' && r <= 'z', r >= 'A' && r <= 'Z', r >= '0' && r <= '9', r == '-', r == '_':
			b.WriteRune(r)
		default:
			b.WriteByte('-')
		}
	}
	return b.String()
}

// sortedFindings orders findings worst-first, then by module and ID, so the
// top of every report is the thing that most needs attention.
func sortedFindings(r *schema.Report) []schema.Finding {
	findings := r.Findings()
	sort.SliceStable(findings, func(i, j int) bool {
		if findings[i].Severity.Rank() != findings[j].Severity.Rank() {
			return findings[i].Severity.Rank() > findings[j].Severity.Rank()
		}
		if findings[i].Module != findings[j].Module {
			return findings[i].Module < findings[j].Module
		}
		return findings[i].ID < findings[j].ID
	})
	return findings
}

func renderText(r *schema.Report) []byte {
	var b strings.Builder
	line := strings.Repeat("=", 74)

	fmt.Fprintf(&b, "%s\nDRISHTI TOOLKIT REPORT\n%s\n\n", line, line)
	fmt.Fprintf(&b, "Host          : %s\n", r.Host.ComputerName)
	if r.Host.Domain != "" {
		fmt.Fprintf(&b, "Domain        : %s\n", r.Host.Domain)
	}
	if r.Host.Model != "" {
		fmt.Fprintf(&b, "Model         : %s %s\n", r.Host.Manufacturer, r.Host.Model)
	}
	if r.Host.OSCaption != "" {
		fmt.Fprintf(&b, "OS            : %s (build %s)\n", r.Host.OSCaption, r.Host.OSBuild)
	}
	fmt.Fprintf(&b, "Collected by  : %s%s\n", r.Host.CollectedBy, elevationNote(r.Host.Elevated))
	fmt.Fprintf(&b, "Generated     : %s\n", r.GeneratedAt.Format(time.RFC1123))
	fmt.Fprintf(&b, "Toolkit       : %s %s (schema %d)\n\n", r.Toolkit.Name, r.Toolkit.Version, r.Toolkit.Schema)

	fmt.Fprintf(&b, "SUMMARY\n%s\n", strings.Repeat("-", 74))
	fmt.Fprintf(&b, "Overall       : %s\n", strings.ToUpper(string(r.Summary.Worst)))
	fmt.Fprintf(&b, "Modules       : %d run, %d failed\n", r.Summary.ModulesRun, r.Summary.ModulesFailed)
	fmt.Fprintf(&b, "Findings      : %d critical, %d warning, %d info, %d ok\n\n",
		r.Summary.BySeverity["critical"], r.Summary.BySeverity["warning"],
		r.Summary.BySeverity["info"], r.Summary.BySeverity["ok"])

	findings := sortedFindings(r)
	if len(findings) == 0 {
		b.WriteString("No findings recorded.\n")
		return []byte(b.String())
	}

	fmt.Fprintf(&b, "FINDINGS\n%s\n\n", strings.Repeat("-", 74))
	for _, f := range findings {
		// ok findings are proof a check ran; they belong in the report but not
		// competing for attention with the real problems.
		if f.Severity == schema.SeverityOK {
			continue
		}
		fmt.Fprintf(&b, "[%s] %s\n", strings.ToUpper(string(f.Severity)), f.Title)
		fmt.Fprintf(&b, "  id      : %s\n", f.ID)
		fmt.Fprintf(&b, "  summary : %s\n", f.Summary)
		for _, k := range sortedKeys(f.Evidence) {
			fmt.Fprintf(&b, "  %-9s : %v\n", k, f.Evidence[k])
		}
		if f.Remediation != "" {
			fmt.Fprintf(&b, "  fix     : %s\n", f.Remediation)
		}
		if f.DocURL != "" {
			fmt.Fprintf(&b, "  ref     : %s\n", f.DocURL)
		}
		b.WriteString("\n")
	}

	var healthy []string
	for _, f := range findings {
		if f.Severity == schema.SeverityOK {
			healthy = append(healthy, f.Title)
		}
	}
	if len(healthy) > 0 {
		fmt.Fprintf(&b, "CHECKS THAT PASSED\n%s\n", strings.Repeat("-", 74))
		for _, t := range healthy {
			fmt.Fprintf(&b, "  ok  %s\n", t)
		}
		b.WriteString("\n")
	}

	for _, m := range r.Modules {
		if m.Status == schema.StatusFailed {
			fmt.Fprintf(&b, "MODULE FAILED: %s — %s\n", m.Module, m.Error)
		}
	}
	return []byte(b.String())
}

func elevationNote(elevated bool) string {
	if elevated {
		return " (elevated)"
	}
	return " (NOT elevated — results are incomplete)"
}

func renderCSV(r *schema.Report) []byte {
	var b strings.Builder
	b.WriteString("severity,module,id,title,summary,remediation,actionable,host,generatedAt\n")
	host := csvEscape(r.Host.ComputerName)
	stamp := r.GeneratedAt.Format(time.RFC3339)
	for _, f := range sortedFindings(r) {
		fmt.Fprintf(&b, "%s,%s,%s,%s,%s,%s,%t,%s,%s\n",
			f.Severity, csvEscape(f.Module), csvEscape(f.ID), csvEscape(f.Title),
			csvEscape(f.Summary), csvEscape(f.Remediation), f.Actionable(), host, stamp)
	}
	return []byte(b.String())
}

func csvEscape(s string) string {
	if !strings.ContainsAny(s, `",`+"\n\r") {
		return s
	}
	return `"` + strings.ReplaceAll(s, `"`, `""`) + `"`
}

func sortedKeys(m map[string]any) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

// renderHTML produces a self-contained page: no CDN, no external CSS. It has
// to open on a machine with no working network, which is a fair description of
// most machines this toolkit meets.
func renderHTML(r *schema.Report) []byte {
	var b strings.Builder

	b.WriteString(`<!DOCTYPE html><html lang="en"><head><meta charset="utf-8">`)
	b.WriteString(`<meta name="viewport" content="width=device-width,initial-scale=1">`)
	fmt.Fprintf(&b, `<title>Drishti report — %s</title>`, html.EscapeString(r.Host.ComputerName))
	b.WriteString(`<style>
:root{--bg:#f6f7f9;--card:#fff;--ink:#16191d;--muted:#5f6570;--line:#dfe3e8;
--crit:#a32d2d;--critbg:#fceaea;--warn:#854f0b;--warnbg:#fbf0dc;--info:#185fa5;--infobg:#e7f1fb;--ok:#3b6d11;--okbg:#ecf4e0}
@media(prefers-color-scheme:dark){:root{--bg:#15181c;--card:#1d2126;--ink:#e8eaed;--muted:#9aa2ad;--line:#2e343c;
--critbg:#3a1717;--crit:#f09595;--warnbg:#3a2a0c;--warn:#f0c37a;--infobg:#12283f;--info:#8fbdec;--okbg:#1d3110;--ok:#a8d072}}
*{box-sizing:border-box}body{margin:0;padding:32px;background:var(--bg);color:var(--ink);
font:15px/1.6 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
.wrap{max-width:1080px;margin:0 auto}h1{font-size:22px;font-weight:500;margin:0 0 4px}
h2{font-size:17px;font-weight:500;margin:32px 0 12px}
.sub{color:var(--muted);margin:0 0 24px;font-size:14px}
.card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:18px 20px;margin-bottom:14px}
.meta{display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:14px}
.meta div{font-size:13px}.meta b{display:block;color:var(--muted);font-weight:400;margin-bottom:2px}
.tiles{display:grid;grid-template-columns:repeat(auto-fit,minmax(130px,1fr));gap:12px;margin-bottom:24px}
.tile{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:14px 16px}
.tile .n{font-size:26px;font-weight:500;line-height:1.2}.tile .l{font-size:12px;color:var(--muted)}
.f{border-left:4px solid var(--line);border-radius:0}
.f.critical{border-left-color:var(--crit)}.f.warning{border-left-color:var(--warn)}
.f.info{border-left-color:var(--info)}.f.ok{border-left-color:var(--ok)}
.pill{display:inline-block;padding:2px 9px;border-radius:20px;font-size:11px;letter-spacing:.4px;text-transform:uppercase;vertical-align:middle;margin-right:9px}
.pill.critical{background:var(--critbg);color:var(--crit)}.pill.warning{background:var(--warnbg);color:var(--warn)}
.pill.info{background:var(--infobg);color:var(--info)}.pill.ok{background:var(--okbg);color:var(--ok)}
.ttl{font-weight:500;font-size:15px}.sum{color:var(--muted);margin:6px 0 0}
table{border-collapse:collapse;width:100%;margin-top:12px;font-size:13px}
td{padding:5px 10px 5px 0;border-bottom:1px solid var(--line);vertical-align:top}
td:first-child{color:var(--muted);width:170px;white-space:nowrap}
tr:last-child td{border-bottom:none}
.fix{margin-top:10px;font-size:13px}.fix b{font-weight:500}
a{color:var(--info)}code{font:13px ui-monospace,Consolas,monospace;background:var(--bg);padding:1px 5px;border-radius:4px}
.foot{color:var(--muted);font-size:12px;margin-top:36px;border-top:1px solid var(--line);padding-top:14px}
</style></head><body><div class="wrap">`)

	fmt.Fprintf(&b, `<h1>%s</h1>`, html.EscapeString(r.Host.ComputerName))
	fmt.Fprintf(&b, `<p class="sub">%s &middot; %s %s &middot; overall status: <strong>%s</strong></p>`,
		html.EscapeString(r.GeneratedAt.Format(time.RFC1123)),
		html.EscapeString(r.Toolkit.Name), html.EscapeString(r.Toolkit.Version),
		html.EscapeString(strings.ToUpper(string(r.Summary.Worst))))

	b.WriteString(`<div class="tiles">`)
	for _, t := range []struct {
		label string
		count int
		class string
	}{
		{"Critical", r.Summary.BySeverity["critical"], "critical"},
		{"Warning", r.Summary.BySeverity["warning"], "warning"},
		{"Info", r.Summary.BySeverity["info"], "info"},
		{"Passed", r.Summary.BySeverity["ok"], "ok"},
		{"Modules run", r.Summary.ModulesRun, ""},
		{"Modules failed", r.Summary.ModulesFailed, ""},
	} {
		fmt.Fprintf(&b, `<div class="tile"><div class="n">%d</div><div class="l">%s</div></div>`,
			t.count, html.EscapeString(t.label))
	}
	b.WriteString(`</div>`)

	b.WriteString(`<div class="card"><div class="meta">`)
	for _, kv := range [][2]string{
		{"Domain", orDash(r.Host.Domain)},
		{"Manufacturer", orDash(r.Host.Manufacturer)},
		{"Model", orDash(r.Host.Model)},
		{"Serial", orDash(r.Host.Serial)},
		{"Operating system", orDash(r.Host.OSCaption)},
		{"Build", orDash(r.Host.OSBuild)},
		{"Collected by", orDash(r.Host.CollectedBy)},
		{"Elevated", boolLabel(r.Host.Elevated)},
	} {
		fmt.Fprintf(&b, `<div><b>%s</b>%s</div>`, html.EscapeString(kv[0]), html.EscapeString(kv[1]))
	}
	b.WriteString(`</div></div>`)

	findings := sortedFindings(r)
	b.WriteString(`<h2>Findings</h2>`)
	if len(findings) == 0 {
		b.WriteString(`<div class="card">No findings were recorded.</div>`)
	}
	for _, f := range findings {
		sev := html.EscapeString(string(f.Severity))
		fmt.Fprintf(&b, `<div class="card f %s"><span class="pill %s">%s</span><span class="ttl">%s</span>`,
			sev, sev, sev, html.EscapeString(f.Title))
		fmt.Fprintf(&b, `<p class="sum">%s</p>`, html.EscapeString(f.Summary))

		if len(f.Evidence) > 0 {
			b.WriteString(`<table>`)
			for _, k := range sortedKeys(f.Evidence) {
				fmt.Fprintf(&b, `<tr><td>%s</td><td>%s</td></tr>`,
					html.EscapeString(k), html.EscapeString(fmt.Sprintf("%v", f.Evidence[k])))
			}
			b.WriteString(`</table>`)
		}
		if f.Remediation != "" {
			fmt.Fprintf(&b, `<p class="fix"><b>Remediation:</b> %s</p>`, html.EscapeString(f.Remediation))
		}
		if f.DocURL != "" {
			fmt.Fprintf(&b, `<p class="fix"><a href="%s">Reference documentation</a></p>`, html.EscapeString(f.DocURL))
		}
		fmt.Fprintf(&b, `<p class="fix"><code>%s</code> &middot; module <code>%s</code></p></div>`,
			html.EscapeString(f.ID), html.EscapeString(f.Module))
	}

	var failed []schema.ModuleResult
	for _, m := range r.Modules {
		if m.Status == schema.StatusFailed {
			failed = append(failed, m)
		}
	}
	if len(failed) > 0 {
		b.WriteString(`<h2>Modules that did not complete</h2>`)
		for _, m := range failed {
			fmt.Fprintf(&b, `<div class="card f critical"><span class="ttl">%s</span><p class="sum">%s</p></div>`,
				html.EscapeString(m.Module), html.EscapeString(m.Error))
		}
	}

	b.WriteString(`<p class="foot">Generated by Drishti Toolkit. Findings are evidence for a technician, not a diagnosis. Verify before replacing hardware or changing account state.</p>`)
	b.WriteString(`</div></body></html>`)
	return []byte(b.String())
}

func orDash(s string) string {
	if strings.TrimSpace(s) == "" {
		return "—"
	}
	return s
}

func boolLabel(v bool) string {
	if v {
		return "Yes"
	}
	return "No"
}
