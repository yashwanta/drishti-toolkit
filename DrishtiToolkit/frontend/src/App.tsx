/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import {
  applyFix,
  applyTweaks,
  cancelScan,
  defaultSelection,
  deviceProfile,
  enableRemoteAccess,
  getEnvironment,
  getReport,
  installApps,
  installFeatures,
  getAbout,
  installedApps as fetchInstalledApps,
  isRebootPending,
  restartWindows,
  abortRestart,
  runRepairChain,
  listApps,
  listFeatures,
  listFixes,
  listLegacyPanels,
  listModules,
  listTweaks,
  onOptimizeComplete,
  onOptimizeEvent,
  onScanComplete,
  onScanEvent,
  openLegacyPanel,
  openPath,
  packageManagerAvailable,
  runFix,
  saveReport,
  startScan,
  tweakStates as fetchTweakStates,
  uninstallApps,
  undoTweaks,
  upgradeAllApps,
  upgradeApps,
} from "./bridge";
import markUrl from "./assets/drishti-mark.png";
import { AppsTab } from "./components/AppsTab";
import { UninstallTab } from "./components/UninstallTab";
import { DiskRepairTab } from "./components/DiskRepairTab";
import { AccountsTab } from "./components/AccountsTab";
import { BrowserMemoryTab } from "./components/BrowserMemoryTab";
import { ConfigTab } from "./components/ConfigTab";
import { ConfirmFix } from "./components/ConfirmFix";
import { FindingCard } from "./components/FindingCard";
import { LogPane } from "./components/LogPane";
import { ModuleList } from "./components/ModuleList";
import { TweaksTab } from "./components/TweaksTab";
import {
  SEVERITY_ORDER,
  type Action,
  type AppEntry,
  type DeviceProfile,
  type Environment,
  type Feature,
  type Fix,
  type LegacyPanel,
  type Module,
  type OptimizeJob,
  type PackageManager,
  type Report,
  type ScanEvent,
  type Severity,
  type Tweak,
  type TweakResult,
} from "./types";

type Tab = "findings" | "log" | "modules" | "apps" | "uninstall" | "diskrepair" | "accounts" | "tweaks" | "config" | "browsermem";

const SEVERITIES: Severity[] = ["critical", "warning", "info", "ok"];

export default function App() {
  const [env, setEnv] = useState<Environment | null>(null);
  const [about, setAbout] = useState<{
    tagline: string;
    owner: string;
    ownerSite: string;
    productSite: string;
    copyright: string;
    version: string;
  } | null>(null);
  const [modules, setModules] = useState<Module[]>([]);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [events, setEvents] = useState<ScanEvent[]>([]);
  const [report, setReport] = useState<Report | null>(null);
  const [running, setRunning] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [tab, setTab] = useState<Tab>("findings");
  const [days, setDays] = useState(14);
  const [filter, setFilter] = useState<Set<Severity>>(
    new Set<Severity>(["critical", "warning", "info"]),
  );

  // Per-module progress, averaged into a single bar. A shared counter would
  // jump backwards as parallel modules report independently.
  const progressByModule = useRef<Record<string, number>>({});
  const [progress, setProgress] = useState(0);

  // The remediation awaiting confirmation, if any.
  const [pendingFix, setPendingFix] = useState<{
    module: string;
    moduleName: string;
    action: Action;
  } | null>(null);
  const [applying, setApplying] = useState(false);
  const [restartNeeded, setRestartNeeded] = useState(false);
  const [restarting, setRestarting] = useState(false);
  const [repairChkdsk, setRepairChkdsk] = useState(false);

  // ---- Optimize: apps, tweaks, features, fixes, legacy panels ----
  const [device, setDevice] = useState<DeviceProfile>({ kind: "unknown", hasBattery: false, chassisType: 0 });
  const [apps, setApps] = useState<AppEntry[]>([]);
  const [appCategories, setAppCategories] = useState<string[]>([]);
  const [installedAppMap, setInstalledAppMap] = useState<Record<string, boolean>>({});
  const [managerAvailable, setManagerAvailable] = useState<Record<string, boolean>>({});
  const [manager, setManager] = useState<PackageManager>("winget");
  const [tweaks, setTweaks] = useState<Tweak[]>([]);
  const [tweakStateMap, setTweakStateMap] = useState<Record<string, boolean>>({});
  const [tweakResults, setTweakResults] = useState<TweakResult[]>([]);
  const [features, setFeatures] = useState<Feature[]>([]);
  const [fixes, setFixes] = useState<Fix[]>([]);
  const [panels, setPanels] = useState<LegacyPanel[]>([]);
  const [optimizeEvents, setOptimizeEvents] = useState<OptimizeJob[]>([]);
  const [optimizeBusy, setOptimizeBusy] = useState(false);

  const refreshInstalledApps = useCallback((mgr: PackageManager) => {
    fetchInstalledApps(mgr).then(setInstalledAppMap).catch(() => setInstalledAppMap({}));
  }, []);

  const refreshTweakStates = useCallback(() => {
    fetchTweakStates().then(setTweakStateMap).catch(() => {});
  }, []);

  useEffect(() => {
    (async () => {
      try {
        const [environment, available, preset] = await Promise.all([
          getEnvironment(),
          listModules(),
          defaultSelection(),
        ]);
        setEnv(environment);
        setModules(available);
        setSelected(new Set(preset));
        getAbout().then(setAbout).catch(() => {});
        isRebootPending().then((p) => { if (p) setRestartNeeded(true); }).catch(() => {});
      } catch (e) {
        setError(String(e));
      }
    })();

    (async () => {
      try {
        const [dev, appList, wg, choco, tw, feats, fixList, panelList] = await Promise.all([
          deviceProfile(),
          listApps(),
          packageManagerAvailable("winget"),
          packageManagerAvailable("choco"),
          listTweaks(),
          listFeatures(),
          listFixes(),
          listLegacyPanels(),
        ]);
        setDevice(dev);
        setApps(appList);
        setAppCategories([...new Set(appList.map((a) => a.category))]);
        setManagerAvailable({ winget: wg, choco });
        setTweaks(tw);
        setFeatures(feats);
        setFixes(fixList);
        setPanels(panelList);
        refreshTweakStates();
      } catch {
        // Optimize surface is additive — a failure here shouldn't block the
        // diagnostics UI from working.
      }
    })();
  }, [refreshTweakStates]);

  useEffect(() => {
    if (apps.length && managerAvailable[manager]) refreshInstalledApps(manager);
  }, [apps.length, manager, managerAvailable, refreshInstalledApps]);

  useEffect(() => {
    const offEvent = onOptimizeEvent((j) => {
      setOptimizeEvents((prev) => {
        const next = [...prev, j];
        return next.length > 2000 ? next.slice(-2000) : next;
      });
    });
    const offComplete = onOptimizeComplete((c) => {
      setOptimizeBusy(false);
      if (c.errors?.length) setError(c.errors.join("; "));
      else if (c.error) setError(c.error);
      if (
        c.kind === "install-apps" ||
        c.kind === "uninstall-apps" ||
        c.kind === "upgrade-apps" ||
        c.kind === "upgrade-all"
      ) {
        refreshInstalledApps(manager);
      }
    });
    return () => {
      offEvent();
      offComplete();
    };
  }, [manager, refreshInstalledApps]);

  const startOptimizeJob = () => {
    setError("");
    setNotice("");
    setOptimizeEvents([]);
    setOptimizeBusy(true);
  };

  // The button is labelled "Install / Upgrade", so route each selection to the
  // verb that actually does something to it.
  //
  // Sending everything to `install` was the bug behind "Chrome update isn't
  // moving": WinGet answers `install` on an already-installed package with
  // "package already installed" and exits without doing any work, so an
  // out-of-date Chrome sat there looking ignored. Installed apps need
  // `upgrade`; only genuinely absent ones need `install`.
  const handleInstallApps = useCallback(
    (ids: string[]) => {
      const toUpgrade = ids.filter((id) => installedAppMap[id]);
      const toInstall = ids.filter((id) => !installedAppMap[id]);

      startOptimizeJob();

      const work: Promise<void>[] = [];
      if (toInstall.length > 0) work.push(installApps(toInstall, manager));
      if (toUpgrade.length > 0) work.push(upgradeApps(toUpgrade, manager));

      Promise.all(work).catch((e) => {
        setError(String(e));
        setOptimizeBusy(false);
      });
    },
    [manager, installedAppMap],
  );

  const handleUpgradeApps = useCallback(
    (ids: string[]) => {
      startOptimizeJob();
      upgradeApps(ids, manager).catch((e) => {
        setError(String(e));
        setOptimizeBusy(false);
      });
    },
    [manager],
  );

  const handleUninstallApps = useCallback(
    (ids: string[]) => {
      startOptimizeJob();
      uninstallApps(ids, manager).catch((e) => {
        setError(String(e));
        setOptimizeBusy(false);
      });
    },
    [manager],
  );

  const handleUpgradeAll = useCallback(() => {
    startOptimizeJob();
    upgradeAllApps(manager).catch((e) => {
      setError(String(e));
      setOptimizeBusy(false);
    });
  }, [manager]);

  const handleApplyTweaks = useCallback((ids: string[]) => {
    setError("");
    setNotice("");
    setOptimizeBusy(true);
    applyTweaks(ids)
      .then((results) => {
        setTweakResults(results);
        refreshTweakStates();
      })
      .catch((e) => setError(String(e)))
      .finally(() => setOptimizeBusy(false));
  }, [refreshTweakStates]);

  const handleUndoTweaks = useCallback((ids: string[]) => {
    setError("");
    setNotice("");
    setOptimizeBusy(true);
    undoTweaks(ids)
      .then((results) => {
        setTweakResults(results);
        refreshTweakStates();
      })
      .catch((e) => setError(String(e)))
      .finally(() => setOptimizeBusy(false));
  }, [refreshTweakStates]);

  const handleTogglePreference = useCallback(
    (t: Tweak, turnOn: boolean) => {
      setError("");
      const action = turnOn ? applyTweaks([t.id]) : undoTweaks([t.id]);
      setOptimizeBusy(true);
      action
        .then((results) => {
          setTweakResults(results);
          refreshTweakStates();
        })
        .catch((e) => setError(String(e)))
        .finally(() => setOptimizeBusy(false));
    },
    [refreshTweakStates],
  );

  const handlePerformance = useCallback((id: string) => handleApplyTweaks([id]), [handleApplyTweaks]);

  const handleInstallFeatures = useCallback((ids: string[]) => {
    startOptimizeJob();
    installFeatures(ids).catch((e) => {
      setError(String(e));
      setOptimizeBusy(false);
    });
  }, []);

  const handleRunFix = useCallback((id: string) => {
    startOptimizeJob();
    runFix(id).catch((e) => {
      setError(String(e));
      setOptimizeBusy(false);
    });
  }, []);

  const handleOpenPanel = useCallback((id: string) => {
    openLegacyPanel(id).catch((e) => setError(String(e)));
  }, []);

  const handleEnableRemoteAccess = useCallback(() => {
    startOptimizeJob();
    enableRemoteAccess().catch((e) => {
      setError(String(e));
      setOptimizeBusy(false);
    });
  }, []);

  useEffect(() => {
    const offEvent = onScanEvent((e) => {
      setEvents((prev) => {
        // Bound the buffer: a long scan can emit thousands of lines and the
        // oldest are not what anyone is reading.
        const next = [...prev, e];
        return next.length > 2000 ? next.slice(-2000) : next;
      });

      if (e.kind === "progress" && typeof e.percent === "number") {
        progressByModule.current[e.module] = e.percent;
        const values = Object.values(progressByModule.current);
        setProgress(values.reduce((a, b) => a + b, 0) / values.length);
      }
    });

    const offComplete = onScanComplete((r) => {
      setReport(r);
      setRunning(false);
      setProgress(100);
      setTab("findings");
    });

    return () => {
      offEvent();
      offComplete();
    };
  }, []);

  const run = useCallback(async () => {
    setError("");
    setNotice("");
    setEvents([]);
    setProgress(0);
    progressByModule.current = {};
    setRunning(true);
    setTab("log");

    try {
      await startScan([...selected], days, 4);
    } catch (e) {
      setError(String(e));
      setRunning(false);
    }
  }, [selected, days]);

  const stop = useCallback(async () => {
    try {
      await cancelScan();
    } catch (e) {
      setError(String(e));
    }
  }, []);

  const save = useCallback(
    async (format: string) => {
      try {
        const path = await saveReport(format);
        setNotice(`Report saved to ${path}`);
      } catch (e) {
        setError(String(e));
      }
    },
    [],
  );

  /**
   * Resolves a finding's actionId against the registry. A finding can only
   * offer a Fix button when the backend actually declares that action — the
   * frontend never invents one.
   */
  const findAction = useCallback(
    (moduleId?: string, actionId?: string) => {
      if (!moduleId || !actionId) return null;
      const module = modules.find((m) => m.id === moduleId);
      const action = module?.actions?.find((a) => a.id === actionId);
      return module && action ? { module, action } : null;
    },
    [modules],
  );

  const doRestart = useCallback(() => {
    if (!window.confirm("Restart Windows now to finish the repairs?\n\nSave any open work first. You have a few seconds to cancel.")) return;
    setRestarting(true);
    restartWindows().catch((e) => { setError(String(e)); setRestarting(false); });
  }, []);
  const cancelRestart = useCallback(() => {
    abortRestart().finally(() => setRestarting(false));
  }, []);

  const doRepairChain = useCallback(() => {
    const msg = repairChkdsk
      ? "Open a console and run:\n\n  SFC /scannow\n  DISM CheckHealth / ScanHealth / RestoreHealth\n  CHKDSK /R (scheduled at next restart)\n\nThis can take 10-20 minutes. Continue?"
      : "Open a console and run:\n\n  SFC /scannow\n  DISM CheckHealth / ScanHealth / RestoreHealth\n\nThis can take 10-20 minutes. Continue?";
    if (!window.confirm(msg)) return;
    runRepairChain(repairChkdsk).catch((e) => setError(String(e)));
  }, [repairChkdsk]);

  const confirmFix = useCallback(async () => {
    if (!pendingFix) return;
    setApplying(true);
    setError("");
    setNotice("");
    setTab("log");

    try {
      const result = await applyFix(pendingFix.module, pendingFix.action.id);
      if (result.applied) {
        setNotice(
          result.message +
            (result.requiresRestart ? " A restart is required." : ""),
        );
        if (result.requiresRestart) setRestartNeeded(true);
      } else {
        setError(`Not applied: ${result.message}`);
      }
      // The backend swapped in the post-change module result; pull it so the
      // findings list reflects reality rather than the pre-fix snapshot.
      const refreshed = await getReport();
      if (refreshed) setReport(refreshed);
    } catch (e) {
      setError(String(e));
    } finally {
      setApplying(false);
      setPendingFix(null);
    }
  }, [pendingFix]);

  const toggleModule = (id: string) =>
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  const toggleFilter = (s: Severity) =>
    setFilter((prev) => {
      const next = new Set(prev);
      if (next.has(s)) next.delete(s);
      else next.add(s);
      return next;
    });

  const findings = useMemo(() => {
    if (!report) return [];
    return (report.modules ?? [])
      .flatMap((m) => (m.findings ?? []).map((f) => ({ ...f, module: f.module || m.module })))
      .filter((f) => filter.has(f.severity))
      .sort((a, b) => {
        const bySeverity = SEVERITY_ORDER[b.severity] - SEVERITY_ORDER[a.severity];
        return bySeverity !== 0 ? bySeverity : a.id.localeCompare(b.id);
      });
  }, [report, filter]);

  const elevated = env?.host.elevated ?? false;
  const canRun = env?.ready && selected.size > 0 && !running;

  return (
    <div className="app">
      <header className="topbar">
        <div className="brand">
          <img className="brand-mark" src={markUrl} alt="" aria-hidden="true" />
          <span className="brand-text">
            <span className="brand-name">
              {env?.toolkit.name ?? "Drishti Toolkit"}
              <span className="brand-version">{env?.toolkit.version ?? ""}</span>
            </span>
            <span className="brand-tagline">
              {about?.tagline ?? "See what's wrong. Fix what matters."}
            </span>
          </span>
        </div>

        {env && (
          <div className="host">
            <b>{env.host.computerName}</b>
            {env.host.model && ` · ${env.host.manufacturer ?? ""} ${env.host.model}`}
            {env.host.osCaption && ` · ${env.host.osCaption}`}
            {` · ${elevated ? "elevated" : "standard user"}`}
            {device.kind !== "unknown" && ` · ${device.kind}`}
          </div>
        )}

        <div className="spacer" />

        <label className="field">
          Lookback
          <input
            type="number"
            min={1}
            max={90}
            value={days}
            disabled={running}
            onChange={(e) => setDays(Number(e.target.value) || 14)}
          />
          days
        </label>

        {running ? (
          <button className="btn danger" onClick={stop}>
            Cancel
          </button>
        ) : (
          <button className="btn primary" onClick={run} disabled={!canRun}>
            Run scan ({selected.size})
          </button>
        )}

        <div className="repair-chain">
          <button
            className="btn primary repair-btn"
            onClick={doRepairChain}
            disabled={running}
            title="Live console: watch SFC + DISM (+ optional CHKDSK) run, in order. The in-app Smart Repair fix does the same quietly."
          >
            🔧 Repair Chain
          </button>
          <label className="repair-chk" title="Also schedule CHKDSK /R (full disk scan) at next restart">
            <input
              type="checkbox"
              checked={repairChkdsk}
              onChange={(e) => setRepairChkdsk(e.target.checked)}
            />
            +CHKDSK
          </label>
        </div>

        {restarting ? (
          <button className="btn danger-solid" onClick={cancelRestart}>
            Cancel restart
          </button>
        ) : (
          <button
            className={`btn restart-btn${restartNeeded ? " lit" : ""}`}
            onClick={doRestart}
            disabled={!restartNeeded}
            title={restartNeeded ? "A restart is needed to finish repairs" : "No restart needed"}
          >
            ⟳ Restart
          </button>
        )}

        <button className="btn" onClick={() => save("html")} disabled={!report}>
          Save HTML
        </button>
        <button className="btn" onClick={() => save("json")} disabled={!report}>
          Save JSON
        </button>
      </header>

      <div className="body">
        <aside className="sidebar">
            <ModuleList
              modules={modules}
              selected={selected}
              elevated={elevated}
              disabled={running}
              onToggle={toggleModule}
              onSelectAll={() =>
                setSelected(
                  new Set(
                    modules
                      .filter((m) => m.implemented && (!m.requiresAdmin || elevated))
                      .map((m) => m.id),
                  ),
                )
              }
              onClear={() => setSelected(new Set())}
            />
          </aside>

        <main className="main">
          {error && <div className="banner err">{error}</div>}
          {notice && (
            <div className="banner" style={{ background: "var(--info-bg)", color: "var(--info)" }}>
              {notice}
              {env?.dataDir && (
                <>
                  {" · "}
                  <a
                    href="#"
                    onClick={(e) => {
                      e.preventDefault();
                      openPath(env.dataDir);
                    }}
                  >
                    Open folder
                  </a>
                </>
              )}
            </div>
          )}
          {(env?.warnings ?? []).map((w, i) => (
            <div key={i} className="banner">
              {w}
            </div>
          ))}

          <div className="tabs">
            <button
              className={`tab${tab === "findings" ? " on" : ""}`}
              onClick={() => setTab("findings")}
            >
              Findings{report ? ` (${report.summary.total})` : ""}
            </button>
            <button className={`tab${tab === "log" ? " on" : ""}`} onClick={() => setTab("log")}>
              Engine log{events.length ? ` (${events.length})` : ""}
            </button>
            <button
              className={`tab${tab === "modules" ? " on" : ""}`}
              onClick={() => setTab("modules")}
            >
              Module results
            </button>
            <button className={`tab${tab === "apps" ? " on" : ""}`} onClick={() => setTab("apps")}>
              Apps
            </button>
            <button className={`tab${tab === "tweaks" ? " on" : ""}`} onClick={() => setTab("tweaks")}>
              Tweaks
            </button>
            <button className={`tab${tab === "config" ? " on" : ""}`} onClick={() => setTab("config")}>
              Config
            </button>
            <button
              className={`tab${tab === "browsermem" ? " on" : ""}`}
              onClick={() => setTab("browsermem")}
            >
              Browser Memory
            </button>
            <button
              className={`tab${tab === "uninstall" ? " on" : ""}`}
              onClick={() => setTab("uninstall")}
            >
              Uninstall
            </button>
            <button
              className={`tab${tab === "diskrepair" ? " on" : ""}`}
              onClick={() => setTab("diskrepair")}
            >
              Disk Repair
            </button>
            <button
              className={`tab${tab === "accounts" ? " on" : ""}`}
              onClick={() => setTab("accounts")}
            >
              Password Reset
            </button>
          </div>

          {tab === "browsermem" && <BrowserMemoryTab />}

          {tab === "uninstall" && (
            <UninstallTab
              elevated={elevated}
              busy={optimizeBusy}
              events={optimizeEvents}
              onBusy={startOptimizeJob}
            />
          )}

          {tab === "diskrepair" && <DiskRepairTab elevated={elevated} />}
          {tab === "accounts" && <AccountsTab elevated={elevated} />}

          {tab === "apps" && (
            <AppsTab
              apps={apps}
              categories={appCategories}
              installed={installedAppMap}
              managerAvailable={managerAvailable}
              manager={manager}
              onManagerChange={setManager}
              busy={optimizeBusy}
              elevated={elevated}
              onInstall={handleInstallApps}
              onUninstall={handleUninstallApps}
              onUpgrade={handleUpgradeApps}
              onUpgradeAll={handleUpgradeAll}
              events={optimizeEvents}
            />
          )}

          {tab === "tweaks" && (
            <TweaksTab
              tweaks={tweaks}
              states={tweakStateMap}
              device={device}
              busy={optimizeBusy}
              elevated={elevated}
              onApply={handleApplyTweaks}
              onUndo={handleUndoTweaks}
              onToggle={handleTogglePreference}
              onPerformance={handlePerformance}
              events={optimizeEvents}
              lastResults={tweakResults}
            />
          )}

          {tab === "config" && (
            <ConfigTab
              features={features}
              fixes={fixes}
              panels={panels}
              busy={optimizeBusy}
              elevated={elevated}
              onInstallFeatures={handleInstallFeatures}
              onRunFix={handleRunFix}
              onOpenPanel={handleOpenPanel}
              onEnableRemoteAccess={handleEnableRemoteAccess}
              events={optimizeEvents}
            />
          )}

          {tab === "log" && <LogPane events={events} progress={progress} running={running} />}

          {tab === "findings" && !report && (
            <div className="empty">
              <h3>No scan has run yet</h3>
              <p>
                Choose modules on the left and press Run scan. Every module is read-only
                unless it is explicitly marked as able to modify the system.
              </p>
            </div>
          )}

          {tab === "findings" && report && (
            <>
              <div className="tiles">
                {SEVERITIES.map((s) => (
                  <div key={s} className={`tile ${s}`}>
                    <div className="n">{report.summary.bySeverity[s] ?? 0}</div>
                    <div className="l">{s === "ok" ? "Passed" : s}</div>
                  </div>
                ))}
                <div className="tile">
                  <div className="n">{report.summary.modulesRun}</div>
                  <div className="l">Modules run</div>
                </div>
                <div className="tile">
                  <div className="n">{report.summary.modulesFailed}</div>
                  <div className="l">Modules failed</div>
                </div>
              </div>

              <div className="toolbar">
                <span style={{ color: "var(--muted)", fontSize: 12.5 }}>Show</span>
                {SEVERITIES.map((s) => (
                  <button
                    key={s}
                    className={`chip${filter.has(s) ? " on" : ""}`}
                    onClick={() => toggleFilter(s)}
                  >
                    {s === "ok" ? "passed" : s}
                  </button>
                ))}
                <div className="spacer" />
                <span style={{ color: "var(--faint)", fontSize: 12 }}>
                  {findings.length} shown · scan took{" "}
                  {(report.durationMs / 1000).toFixed(1)}s
                </span>
              </div>

              {findings.length === 0 ? (
                <div className="empty">
                  <h3>Nothing matches the current filter</h3>
                  <p>Enable more severity levels above to see the rest of the results.</p>
                </div>
              ) : (
                findings.map((f, i) => {
                  const fixable = findAction(f.module, f.actionId);
                  return (
                    <FindingCard
                      key={`${f.id}-${i}`}
                      finding={f}
                      fixDisabled={running || applying}
                      onFix={
                        fixable
                          ? () =>
                              setPendingFix({
                                module: fixable.module.id,
                                moduleName: fixable.module.name,
                                action: fixable.action,
                              })
                          : undefined
                      }
                    />
                  );
                })
              )}
            </>
          )}

          {tab === "modules" && (
            <>
              {!report && (
                <div className="empty">
                  <h3>No module results yet</h3>
                  <p>Run a scan to see per-module timing and status.</p>
                </div>
              )}
              {report?.modules.map((m) => (
                <div
                  key={m.module}
                  className={`finding ${m.status === "failed" ? "critical" : "ok"}`}
                >
                  <div className="finding-head">
                    <span className={`pill ${m.status === "failed" ? "critical" : "ok"}`}>
                      {m.status}
                    </span>
                    <span className="finding-title">{m.module}</span>
                    <span style={{ color: "var(--faint)", fontSize: 12 }}>
                      {(m.durationMs / 1000).toFixed(1)}s
                    </span>
                  </div>
                  <div className="finding-sum">
                    {m.error
                      ? m.error
                      : `${m.findings.length} finding(s), engine v${m.moduleVersion}`}
                  </div>
                </div>
              ))}
            </>
          )}
        </main>
      </div>

      {pendingFix && (
        <ConfirmFix
          action={pendingFix.action}
          moduleName={pendingFix.moduleName}
          busy={applying}
          onConfirm={confirmFix}
          onCancel={() => setPendingFix(null)}
        />
      )}

      {/* Ownership footer. Renders from the compiled-in About payload, not a
          hard-coded string, so it stays tied to the binary's embedded notice. */}
      <footer className="ownerbar">
        <span>
          {about?.copyright ?? "© Lexington PC Clinic. All rights reserved."}
        </span>
        <span className="spacer" />
        <a href={about?.ownerSite ?? "https://www.lexingtonpcclinic.com"} target="_blank" rel="noreferrer">
          Lexington PC Clinic
        </a>
        <span className="ownerbar-dot">·</span>
        <a href={about?.productSite ?? "https://www.drishtinoc.com"} target="_blank" rel="noreferrer">
          drishtinoc.com
        </a>
        {about?.version && <span className="ownerbar-ver">v{about.version}</span>}
      </footer>
    </div>
  );
}
