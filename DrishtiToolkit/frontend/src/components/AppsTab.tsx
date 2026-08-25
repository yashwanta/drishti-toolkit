/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

import { useMemo, useState } from "react";
import type { AppEntry, OptimizeJob } from "../types";

interface Props {
  apps: AppEntry[];
  categories: string[];
  installed: Record<string, boolean>;
  managerAvailable: Record<string, boolean>;
  manager: "winget" | "choco";
  onManagerChange: (m: "winget" | "choco") => void;
  busy: boolean;
  elevated: boolean;
  onInstall: (ids: string[]) => void;
  onUninstall: (ids: string[]) => void;
  onUpgrade: (ids: string[]) => void;
  onUpgradeAll: () => void;
  events: OptimizeJob[];
}

/**
 * The app install tab: a category filter bar, a checklist grouped by
 * category, and the actions that operate on whatever is checked.
 */
export function AppsTab({
  apps,
  categories,
  installed,
  managerAvailable,
  manager,
  onManagerChange,
  busy,
  elevated,
  onInstall,
  onUninstall,
  onUpgrade,
  onUpgradeAll,
  events,
}: Props) {
  const [activeCategory, setActiveCategory] = useState<string>("All");
  const [fossOnly, setFossOnly] = useState(false);
  const [showInstalledOnly, setShowInstalledOnly] = useState(false);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [collapsed, setCollapsed] = useState<Set<string>>(new Set());

  const visibleCategories = activeCategory === "All" ? categories : [activeCategory];

  const filtered = useMemo(() => {
    return apps.filter((a) => {
      if (fossOnly && !a.foss) return false;
      if (showInstalledOnly && !installed[a.id]) return false;
      return true;
    });
  }, [apps, fossOnly, showInstalledOnly, installed]);

  const toggle = (id: string) =>
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  const toggleCollapsed = (cat: string) =>
    setCollapsed((prev) => {
      const next = new Set(prev);
      if (next.has(cat)) next.delete(cat);
      else next.add(cat);
      return next;
    });

  const managerReady = managerAvailable[manager];

  // Split the selection so the buttons can say what they will actually do.
  // "Install / Upgrade (3)" is honest; the technician can see at a glance that
  // two of those are upgrades and one is a fresh install, rather than clicking
  // and guessing from the log.
  const selectedIds = [...selected];
  const selectedInstalled = selectedIds.filter((id) => installed[id]);
  const selectedMissing = selectedIds.filter((id) => !installed[id]);

  return (
    <div className="optimize-layout">
      <div className="cat-bar">
        <button
          className={`chip${activeCategory === "All" ? " on" : ""}`}
          onClick={() => setActiveCategory("All")}
        >
          All
        </button>
        {categories.map((c) => (
          <button
            key={c}
            className={`chip${activeCategory === c ? " on" : ""}`}
            onClick={() => setActiveCategory(c)}
          >
            {c}
          </button>
        ))}
      </div>

      <div className="optimize-body">
        <aside className="opt-side">
          <div className="cat">Actions</div>
          <button
            className="btn primary block"
            disabled={busy || !elevated || selected.size === 0 || !managerReady}
            onClick={() => onInstall(selectedIds)}
            title={
              selectedIds.length === 0
                ? undefined
                : `${selectedMissing.length} to install, ${selectedInstalled.length} to upgrade`
            }
          >
            Install / Upgrade ({selected.size})
          </button>
          {selectedInstalled.length > 0 && (
            <div className="hint" style={{ fontSize: 11, color: "var(--faint)", margin: "-4px 0 6px" }}>
              {selectedMissing.length} to install, {selectedInstalled.length} to upgrade
            </div>
          )}
          <button
            className="btn block"
            disabled={busy || !elevated || selectedInstalled.length === 0 || !managerReady}
            onClick={() => onUpgrade(selectedInstalled)}
          >
            Upgrade Selected ({selectedInstalled.length})
          </button>
          <button
            className="btn danger block"
            disabled={busy || !elevated || selected.size === 0 || !managerReady}
            onClick={() => onUninstall(selectedIds)}
          >
            Uninstall Applications
          </button>
          <button className="btn block" disabled={busy || !elevated || !managerReady} onClick={onUpgradeAll}>
            Upgrade all Applications
          </button>

          <div className="cat">Package Manager</div>
          <label className="radio-row">
            <input
              type="radio"
              name="manager"
              checked={manager === "choco"}
              onChange={() => onManagerChange("choco")}
            />
            Chocolatey{!managerAvailable.choco && <span className="tag warn">not found</span>}
          </label>
          <label className="radio-row">
            <input
              type="radio"
              name="manager"
              checked={manager === "winget"}
              onChange={() => onManagerChange("winget")}
            />
            WinGet{!managerAvailable.winget && <span className="tag warn">not found</span>}
          </label>

          <div className="cat">Selection</div>
          <label className="radio-row">
            <input type="checkbox" checked={fossOnly} onChange={(e) => setFossOnly(e.target.checked)} />
            <span style={{ color: "var(--ok)" }}>Free and Open Source Software</span>
          </label>
          <button className="btn block" disabled={selected.size === 0} onClick={() => setSelected(new Set())}>
            Clear Selection
          </button>
          <button className="btn block" onClick={() => setCollapsed(new Set(categories))}>
            Collapse All Categories
          </button>
          <button className="btn block" onClick={() => setCollapsed(new Set())}>
            Expand All Categories
          </button>
          <button className="btn block" disabled style={{ opacity: 0.7 }}>
            Selected Apps: {selected.size}
          </button>
          <label className="radio-row">
            <input
              type="checkbox"
              checked={showInstalledOnly}
              onChange={(e) => setShowInstalledOnly(e.target.checked)}
            />
            Show Installed Apps
          </label>

          {!elevated && (
            <div className="banner" style={{ marginTop: 12 }}>
              Restart elevated to install or uninstall software.
            </div>
          )}
        </aside>

        <main className="opt-main">
          {visibleCategories.map((cat) => {
            const inCat = filtered.filter((a) => a.category === cat);
            if (inCat.length === 0) return null;
            const isCollapsed = collapsed.has(cat);
            return (
              <div key={cat} className="opt-group">
                <div className="opt-group-head" onClick={() => toggleCollapsed(cat)}>
                  <span className="opt-disclosure">{isCollapsed ? "+" : "-"}</span>
                  {cat}
                  <span className="opt-count">{inCat.length}</span>
                </div>
                {!isCollapsed && (
                  <div className="opt-grid">
                    {inCat.map((a) => (
                      <label key={a.id} className="opt-item" title={a.description}>
                        <input type="checkbox" checked={selected.has(a.id)} onChange={() => toggle(a.id)} />
                        <span>{a.name}</span>
                        {a.foss && <span className="tag" style={{ color: "var(--ok)" }}>FOSS</span>}
                        {installed[a.id] && <span className="tag">installed</span>}
                      </label>
                    ))}
                  </div>
                )}
              </div>
            );
          })}
        </main>
      </div>

      {(busy || events.length > 0) && (
        <div className="log opt-log">
          {events.length === 0 && <div style={{ color: "var(--faint)" }}>Working…</div>}
          {events.slice(-200).map((e, i) => (
            <div key={i} className={`log-line ${e.kind}`}>
              <span className="log-mod">{e.id}</span>
              <span className="log-msg">{e.message}</span>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
