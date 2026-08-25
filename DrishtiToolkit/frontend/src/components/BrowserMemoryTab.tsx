/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

import { useCallback, useState } from "react";
import {
  copyDiagnosticReport,
  exportBrowserMemoryReport,
  openChromeExtensions,
  openChromePerformanceSettings,
  openEdgeExtensions,
  openEdgePerformanceSettings,
  openTaskManager,
  scanBrowserMemory,
} from "../bridge";
import type { BrowserGroup, BrowserMemoryReport } from "../types";

function formatBytes(n: number): string {
  if (n <= 0) return "0 B";
  const units = ["B", "KB", "MB", "GB", "TB"];
  let f = n;
  let i = 0;
  while (f >= 1024 && i < units.length - 1) {
    f /= 1024;
    i++;
  }
  return i === 0 ? `${n} ${units[i]}` : `${f.toFixed(1)} ${units[i]}`;
}

function statusClass(status: BrowserMemoryReport["status"]): string {
  if (status === "Critical") return "critical";
  if (status === "Elevated") return "warning";
  return "ok";
}

/** Builds the plain-text report used for both Copy and Export. Only process
 * and memory facts — never a command line, URL, or history entry. */
function buildReportText(report: BrowserMemoryReport): string {
  const lines: string[] = [];
  lines.push("Drishti Toolkit — Browser Memory Diagnostic");
  lines.push(`Generated: ${new Date(report.generatedAt).toLocaleString()}`);
  lines.push(`Status: ${report.status} — ${report.statusReason}`);
  lines.push("");
  lines.push("System memory");
  lines.push(`  Installed RAM:     ${formatBytes(report.system.installedBytes)}`);
  lines.push(`  Used:              ${formatBytes(report.system.usedBytes)} (${report.system.usedPercent.toFixed(0)}%)`);
  lines.push(`  Available:         ${formatBytes(report.system.availableBytes)}`);
  lines.push("");
  lines.push(
    `Combined browser memory: ${formatBytes(report.combinedBrowserBytes)} (${report.combinedBrowserPercent.toFixed(1)}% of installed RAM)`,
  );
  lines.push("");
  for (const g of report.browsers) {
    lines.push(`${g.browser} (${g.exeName}) — ${g.processCount} process(es), ${formatBytes(g.workingSetBytes)}`);
    for (const p of g.processes) {
      lines.push(`  PID ${p.pid}  ${p.type.padEnd(14)}  ${formatBytes(p.workingSetBytes)}${p.exePath ? `  ${p.exePath}` : ""}`);
    }
    lines.push("");
  }
  if (report.warnings?.length) {
    lines.push("Warnings:");
    for (const w of report.warnings) lines.push(`  - ${w}`);
  }
  return lines.join("\n");
}

function Info({ text }: { text: string }) {
  return (
    <span className="info-dot" title={text}>
      i
    </span>
  );
}

function BrowserCard({ group }: { group: BrowserGroup }) {
  const [open, setOpen] = useState(false);
  return (
    <div className="opt-group">
      <div className="opt-group-head" onClick={() => setOpen((o) => !o)}>
        <span className="opt-disclosure">{open ? "-" : "+"}</span>
        {group.browser}
        <span className="opt-count">
          {group.processCount} process{group.processCount === 1 ? "" : "es"} · {formatBytes(group.workingSetBytes)}
        </span>
      </div>
      {open && (
        <table className="proc-table">
          <thead>
            <tr>
              <th>PID</th>
              <th>Type</th>
              <th>Memory</th>
              <th>Executable</th>
            </tr>
          </thead>
          <tbody>
            {group.processes.map((p) => (
              <tr key={p.pid}>
                <td className="mono">{p.pid}</td>
                <td>{p.type}</td>
                <td className="mono">{formatBytes(p.workingSetBytes)}</td>
                <td className="mono" title={p.exePath} style={{ maxWidth: 320, overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>
                  {p.exePath ?? "—"}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
    </div>
  );
}

export function BrowserMemoryTab() {
  const [report, setReport] = useState<BrowserMemoryReport | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  const scan = useCallback(async () => {
    setLoading(true);
    setError("");
    setNotice("");
    try {
      const r = await scanBrowserMemory();
      setReport(r);
    } catch (e) {
      setError(String(e));
    } finally {
      setLoading(false);
    }
  }, []);

  const copyReport = useCallback(async () => {
    if (!report) return;
    try {
      await copyDiagnosticReport(buildReportText(report));
      setNotice("Diagnostic report copied to clipboard.");
    } catch (e) {
      setError(String(e));
    }
  }, [report]);

  const exportReport = useCallback(async () => {
    if (!report) return;
    try {
      const path = await exportBrowserMemoryReport(buildReportText(report));
      setNotice(`Report exported to ${path}`);
    } catch (e) {
      setError(String(e));
    }
  }, [report]);

  const openAction = (fn: () => Promise<void>) => () =>
    fn().catch((e) => setError(String(e)));

  return (
    <div className="optimize-layout">
      <div className="banner" style={{ background: "var(--info-bg)", color: "var(--info)" }}>
        Chrome and Microsoft Edge run multiple separate processes for tabs, extensions, GPU
        acceleration, renderers and site isolation. A high process count on its own is normal and
        is not, by itself, a problem — this is what keeps a crashing tab or a misbehaving
        extension from taking the whole browser down.
      </div>

      {error && <div className="banner err">{error}</div>}
      {notice && <div className="banner" style={{ background: "var(--ok-bg)", color: "var(--ok)" }}>{notice}</div>}

      <div className="toolbar">
        <button className="btn primary" onClick={scan} disabled={loading}>
          {loading ? "Scanning…" : report ? "Refresh" : "Scan Browser Memory"}
        </button>
        {report && (
          <>
            <button className="btn" onClick={openAction(openTaskManager)}>Open Task Manager</button>
            <button className="btn" onClick={openAction(openChromePerformanceSettings)}>Chrome Performance</button>
            <button className="btn" onClick={openAction(openEdgePerformanceSettings)}>Edge Performance</button>
            <button className="btn" onClick={openAction(openChromeExtensions)}>Chrome Extensions</button>
            <button className="btn" onClick={openAction(openEdgeExtensions)}>Edge Extensions</button>
            <button className="btn" onClick={copyReport}>Copy Report</button>
            <button className="btn" onClick={exportReport}>Export Report</button>
          </>
        )}
      </div>

      {!report && !loading && (
        <div className="empty">
          <h3>No scan has run yet</h3>
          <p>Press "Scan Browser Memory" to see installed RAM, current usage, and per-process
            memory for any running Chrome, Edge, Firefox, Brave or Opera processes.</p>
        </div>
      )}

      {report && (
        <>
          <div className={`banner ${statusClass(report.status)}`}>
            <b>{report.status}.</b> {report.statusReason}
          </div>

          <div className="tiles">
            <div className="tile">
              <div className="n">{formatBytes(report.system.installedBytes)}</div>
              <div className="l">Installed RAM</div>
            </div>
            <div className="tile">
              <div className="n">{formatBytes(report.system.usedBytes)}</div>
              <div className="l">Used ({report.system.usedPercent.toFixed(0)}%)</div>
            </div>
            <div className="tile">
              <div className="n">{formatBytes(report.system.availableBytes)}</div>
              <div className="l">Available</div>
            </div>
            <div className="tile">
              <div className="n">{formatBytes(report.combinedBrowserBytes)}</div>
              <div className="l">Combined browser memory ({report.combinedBrowserPercent.toFixed(1)}%)</div>
            </div>
          </div>

          {report.warnings && report.warnings.length > 0 && (
            <div className="banner">
              {report.warnings.map((w, i) => <div key={i}>{w}</div>)}
            </div>
          )}

          {report.browsers.length === 0 ? (
            <div className="empty">
              <h3>No supported browser processes found</h3>
              <p>Chrome, Edge, Firefox, Brave and Opera are all currently closed.</p>
            </div>
          ) : (
            report.browsers.map((g) => <BrowserCard key={g.exeName} group={g} />)
          )}

          <div className="opt-group">
            <div className="cat" style={{ padding: "8px 0 6px" }}>Recommendations</div>
            <ul className="rec-list">
              <li>Enable <b>Memory Saver</b> (Chrome) or <b>Sleeping Tabs</b> (Edge) to free memory from tabs you haven't used in a while.</li>
              <li>Close media-heavy tabs (video calls, streaming, editors) you're not actively using — these are usually the largest renderer processes.</li>
              <li>Review your extensions and disable ones you don't actively use — each one can run its own background process.</li>
              <li>If a specific site or tab seems to be misbehaving, test it in an Incognito/InPrivate window first to rule out an extension.</li>
              <li>Press <code>Shift+Esc</code> inside Chrome or Edge to open the browser's own Task Manager — the safest place to inspect or end an individual tab or extension process.</li>
              <li>Subframes named after ad networks (for example <code>doubleclick.net</code>) are advertising frames embedded in a page <Info text="A subframe is embedded content inside a page — most commonly an ad, a video player, or an embedded widget. Seeing one does not mean anything is wrong." />, not something wrong with your system.</li>
              <li>A reputable content blocker and blocking third-party cookies in your browser's privacy settings can reduce the number of ad-related subframes and their memory use. This toolkit does not install extensions or change browser settings automatically — reviewing and applying that is up to you.</li>
            </ul>
          </div>

          <div className="mod-desc" style={{ marginTop: 4 }}>
            <Info text="The Omnibox is the browser's combined address and search bar at the top of the window." /> Omnibox ·{" "}
            <Info text="Multiple processes let a crash or hang in one tab, extension, or plugin stay contained instead of taking down the whole browser." /> Multi-process isolation
          </div>
        </>
      )}
    </div>
  );
}
