/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

import { useMemo, useState } from "react";
import type { DeviceProfile, OptimizeJob, Tweak, TweakResult } from "../types";

interface Props {
  tweaks: Tweak[];
  states: Record<string, boolean>;
  device: DeviceProfile;
  busy: boolean;
  elevated: boolean;
  onApply: (ids: string[]) => void;
  onUndo: (ids: string[]) => void;
  onToggle: (tweak: Tweak, turnOn: boolean) => void;
  onPerformance: (id: string) => void;
  events: OptimizeJob[];
  lastResults: TweakResult[];
}

/** Checklist section shared by Essential and Advanced tweaks. */
function ChecklistSection({
  title,
  tweaks,
  selected,
  onToggleSelect,
  device,
}: {
  title: string;
  tweaks: Tweak[];
  selected: Set<string>;
  onToggleSelect: (id: string) => void;
  device: DeviceProfile;
}) {
  return (
    <div className="opt-group">
      <div className="cat" style={{ padding: "8px 0 6px" }}>
        {title}
      </div>
      {tweaks.map((t) => {
        const warn = device.kind === "laptop" ? t.laptopWarning : undefined;
        return (
          <label key={t.id} className="opt-check-row" title={t.description}>
            <input
              type="checkbox"
              checked={selected.has(t.id)}
              onChange={() => onToggleSelect(t.id)}
            />
            <span style={{ minWidth: 0 }}>
              <span>{t.name}</span>
              {t.caution && <span className="tag warn">caution</span>}
              {t.requiresRestart && <span className="tag">restart</span>}
              {warn && selected.has(t.id) && <div className="mod-desc" style={{ color: "var(--warning)" }}>{warn}</div>}
            </span>
          </label>
        );
      })}
    </div>
  );
}

export function TweaksTab({
  tweaks,
  states,
  device,
  busy,
  elevated,
  onApply,
  onUndo,
  onToggle,
  onPerformance,
  events,
  lastResults,
}: Props) {
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [confirmPerf, setConfirmPerf] = useState<string | null>(null);

  const essential = useMemo(() => tweaks.filter((t) => t.section === "essential"), [tweaks]);
  const advanced = useMemo(() => tweaks.filter((t) => t.section === "advanced"), [tweaks]);
  const preferences = useMemo(() => tweaks.filter((t) => t.section === "preference"), [tweaks]);
  const performance = useMemo(() => tweaks.filter((t) => t.section === "performance"), [tweaks]);

  const toggleSelect = (id: string) =>
    setSelected((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  const runPerformance = (id: string) => {
    const t = performance.find((p) => p.id === id);
    if (device.kind === "laptop" && t?.laptopWarning && confirmPerf !== id) {
      setConfirmPerf(id);
      return;
    }
    setConfirmPerf(null);
    onPerformance(id);
  };

  return (
    <div className="optimize-layout">
      <div className="optimize-body">
        <main className="opt-main">
          <ChecklistSection
            title="Essential Tweaks"
            tweaks={essential}
            selected={selected}
            onToggleSelect={toggleSelect}
            device={device}
          />
          <ChecklistSection
            title="Advanced Tweaks — CAUTION"
            tweaks={advanced}
            selected={selected}
            onToggleSelect={toggleSelect}
            device={device}
          />

          {lastResults.length > 0 && (
            <div className="opt-group">
              <div className="cat" style={{ padding: "8px 0 6px" }}>
                Last run
              </div>
              {lastResults.map((r) => (
                <div key={r.id} className={`finding ${r.applied ? "ok" : "critical"}`} style={{ marginBottom: 6, padding: "8px 12px" }}>
                  <b>{r.id}</b> — {r.message}
                </div>
              ))}
            </div>
          )}
        </main>

        <aside className="opt-side">
          <div className="cat">Customize Preferences</div>
          {preferences.map((t) => {
            const on = !!states[t.id];
            const warn = device.kind === "laptop" ? t.laptopWarning : undefined;
            return (
              <label key={t.id} className="switch-row" title={t.description}>
                <span>{t.name}</span>
                <span className="switch" data-on={on}>
                  <input
                    type="checkbox"
                    checked={on}
                    disabled={busy || !elevated}
                    onChange={() => onToggle(t, !on)}
                  />
                  <span className="switch-track" />
                </span>
                {warn && <div className="mod-desc" style={{ color: "var(--warning)" }}>{warn}</div>}
              </label>
            );
          })}

          <div className="cat">Performance Plans</div>
          {device.kind === "laptop" && (
            <div className="banner">This machine looks like a laptop — Ultimate Performance is not recommended off charger.</div>
          )}
          {performance.map((t) => (
            <div key={t.id}>
              <button
                className="btn block"
                disabled={busy || !elevated}
                onClick={() => runPerformance(t.id)}
              >
                {t.name}
              </button>
              {confirmPerf === t.id && (
                <div className="modal-note" style={{ margin: "4px 0 8px" }}>
                  {t.laptopWarning}
                  <div style={{ marginTop: 8 }}>
                    <button className="btn danger-solid" onClick={() => runPerformance(t.id)}>
                      Apply anyway
                    </button>{" "}
                    <button className="btn" onClick={() => setConfirmPerf(null)}>
                      Cancel
                    </button>
                  </div>
                </div>
              )}
            </div>
          ))}
        </aside>
      </div>

      <div className="toolbar">
        <button
          className="btn primary"
          disabled={busy || !elevated || selected.size === 0}
          onClick={() => onApply([...selected])}
        >
          Run Tweaks ({selected.size})
        </button>
        <button
          className="btn danger"
          disabled={busy || !elevated || selected.size === 0}
          onClick={() => onUndo([...selected])}
        >
          Undo Selected Tweaks
        </button>
        {!elevated && <span style={{ color: "var(--warning)", fontSize: 12.5 }}>Restart elevated to apply tweaks.</span>}
      </div>

      {(busy || events.length > 0) && (
        <div className="log opt-log">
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
