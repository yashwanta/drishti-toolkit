/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

import { useState } from "react";
import type { Feature, Fix, LegacyPanel, OptimizeJob } from "../types";

interface Props {
  features: Feature[];
  fixes: Fix[];
  panels: LegacyPanel[];
  busy: boolean;
  elevated: boolean;
  onInstallFeatures: (ids: string[]) => void;
  onRunFix: (id: string) => void;
  onOpenPanel: (id: string) => void;
  onEnableRemoteAccess: () => void;
  events: OptimizeJob[];
}

export function ConfigTab({
  features,
  fixes,
  panels,
  busy,
  elevated,
  onInstallFeatures,
  onRunFix,
  onOpenPanel,
  onEnableRemoteAccess,
  events,
}: Props) {
  const [selectedFeatures, setSelectedFeatures] = useState<Set<string>>(new Set());

  const toggle = (id: string) =>
    setSelectedFeatures((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  return (
    <div className="optimize-layout">
      <div className="optimize-body">
        <main className="opt-main">
          <div className="opt-group">
            <div className="cat" style={{ padding: "8px 0 6px" }}>
              Features
            </div>
            {features.map((f) => (
              <label key={f.id} className="opt-check-row" title={f.description}>
                <input
                  type="checkbox"
                  checked={selectedFeatures.has(f.id)}
                  onChange={() => toggle(f.id)}
                />
                <span>{f.name}</span>
              </label>
            ))}
            <button
              className="btn primary block"
              style={{ marginTop: 8 }}
              disabled={busy || !elevated || selectedFeatures.size === 0}
              onClick={() => onInstallFeatures([...selectedFeatures])}
            >
              Install Features ({selectedFeatures.size})
            </button>
          </div>

          <div className="opt-group">
            <div className="cat" style={{ padding: "8px 0 6px" }}>
              Fixes
            </div>
            {fixes.map((f) => (
              <button
                key={f.id}
                className="btn block"
                title={f.description}
                disabled={busy || !elevated}
                onClick={() => onRunFix(f.id)}
              >
                {f.name}
                {f.requiresRestart && <span className="tag">restart</span>}
              </button>
            ))}
          </div>
        </main>

        <aside className="opt-side">
          <div className="cat">Legacy Windows Panels</div>
          {panels.map((p) => (
            <button key={p.id} className="btn block" onClick={() => onOpenPanel(p.id)}>
              {p.name}
            </button>
          ))}

          <div className="cat">Remote Access</div>
          <button className="btn block" disabled={busy || !elevated} onClick={onEnableRemoteAccess}>
            OpenSSH Server - Enable
          </button>
        </aside>
      </div>

      {!elevated && (
        <div className="banner">Restart elevated to install features, run fixes, or enable OpenSSH.</div>
      )}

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
