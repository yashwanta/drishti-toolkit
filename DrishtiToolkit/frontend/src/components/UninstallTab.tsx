/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

import { useEffect, useMemo, useState } from "react";
import {
  deepUninstall,
  listInstalledPrograms,
  type InstalledProgram,
} from "../bridge";
import type { OptimizeJob } from "../types";

interface Props {
  elevated: boolean;
  busy: boolean;
  events: OptimizeJob[];
  onBusy: () => void;
}

/**
 * Deep uninstaller: tick the programs to remove, then act on the whole
 * selection from the bar at the bottom. Removal is reversible - the backend
 * quarantines leftover files and registry keys rather than deleting them, and
 * takes a restore point first.
 */
export function UninstallTab({ elevated, busy, events, onBusy }: Props) {
  const [programs, setPrograms] = useState<InstalledProgram[]>([]);
  const [query, setQuery] = useState("");
  const [loading, setLoading] = useState(true);
  const [checked, setChecked] = useState<Set<string>>(new Set());

  const refresh = () => {
    setLoading(true);
    listInstalledPrograms()
      .then(setPrograms)
      .catch(() => setPrograms([]))
      .finally(() => setLoading(false));
  };
  useEffect(refresh, []);

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return programs;
    return programs.filter(
      (p) => p.name.toLowerCase().includes(q) || p.publisher.toLowerCase().includes(q),
    );
  }, [programs, query]);

  const toggle = (name: string) =>
    setChecked((prev) => {
      const next = new Set(prev);
      next.has(name) ? next.delete(name) : next.add(name);
      return next;
    });

  const run = (scanOnly: boolean) => {
    const names = [...checked];
    if (names.length === 0) return;
    onBusy();
    deepUninstall(names, scanOnly).catch(() => {});
  };

  const allVisibleChecked =
    filtered.length > 0 && filtered.every((p) => checked.has(p.name));

  return (
    <div className="uninstall-layout">
      <div className="uninstall-bar">
        <input
          className="uninstall-search"
          placeholder="Search installed programs…"
          value={query}
          onChange={(e) => setQuery(e.target.value)}
        />
        <span className="uninstall-count">
          {loading ? "loading…" : `${filtered.length} of ${programs.length}`}
        </span>
        <button className="btn" onClick={refresh} disabled={loading || busy}>
          Refresh
        </button>
      </div>

      {!elevated && <div className="banner">Restart elevated to uninstall software.</div>}

      <div className="uninstall-note">
        Tick the programs to remove, then use the bar below. Each program's own
        uninstaller runs, then leftover files and registry keys are{" "}
        <b>quarantined</b> (moved aside and exported), not deleted — and a restore
        point is taken first. Undo from{" "}
        <code>ProgramData\DrishtiToolkit\Quarantine</code>.
      </div>

      <label className="uninstall-selectall">
        <input
          type="checkbox"
          checked={allVisibleChecked}
          onChange={(e) =>
            setChecked((prev) => {
              const next = new Set(prev);
              filtered.forEach((p) =>
                e.target.checked ? next.add(p.name) : next.delete(p.name),
              );
              return next;
            })
          }
        />
        Select all shown
      </label>

      <div className="uninstall-list">
        {filtered.map((p) => (
          <label key={p.name} className={`uninstall-item${checked.has(p.name) ? " on" : ""}`}>
            <input
              type="checkbox"
              checked={checked.has(p.name)}
              onChange={() => toggle(p.name)}
            />
            <div className="uninstall-info">
              <div className="uninstall-name">{p.name}</div>
              <div className="uninstall-meta">
                {[p.publisher, p.version].filter(Boolean).join(" · ")}
              </div>
            </div>
          </label>
        ))}
        {!loading && filtered.length === 0 && (
          <div className="uninstall-empty">No matching programs.</div>
        )}
      </div>

      <div className="uninstall-actionbar">
        <span className="uninstall-selcount">{checked.size} selected</span>
        <span className="spacer" />
        <button
          className="btn"
          disabled={!elevated || busy || checked.size === 0}
          onClick={() => run(true)}
          title="Uninstall, then show what leftovers would be removed — removes nothing"
        >
          Preview leftovers
        </button>
        <button
          className="btn danger-solid"
          disabled={!elevated || busy || checked.size === 0}
          onClick={() => run(false)}
        >
          Uninstall + Clean ({checked.size})
        </button>
        <button className="btn" disabled={checked.size === 0} onClick={() => setChecked(new Set())}>
          Clear
        </button>
      </div>

      {(busy || events.length > 0) && (
        <div className="log opt-log">
          {events.length === 0 && <div style={{ color: "var(--faint)" }}>Working…</div>}
          {events.slice(-300).map((e, i) => (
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
