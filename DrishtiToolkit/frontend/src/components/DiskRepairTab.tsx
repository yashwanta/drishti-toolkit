/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 */

import { useEffect, useState } from "react";
import { listVolumes, repairDrive, type VolumeInfo } from "../bridge";

interface Props {
  elevated: boolean;
}

type Mode = "fix" | "full" | "repairvolume";

const MODES: { id: Mode; label: string; blurb: string }[] = [
  { id: "fix", label: "Fix errors", blurb: "chkdsk /f /x — dismounts the drive and fixes filesystem errors. Standard repair." },
  { id: "full", label: "Full + bad sectors", blurb: "chkdsk /r /x — fixes errors and scans every sector for bad ones. Slow (hours on a big drive)." },
  { id: "repairvolume", label: "Repair-Volume", blurb: "PowerShell Repair-Volume -OfflineScanAndFix — the modern cmdlet equivalent, cleaner output." },
];

/**
 * Targeted disk repair. Pick any lettered volume — an external, a secondary
 * drive, or the system drive — choose a repair depth, and it opens a visible
 * elevated console so you watch chkdsk / Repair-Volume run live. A non-system
 * drive repairs immediately; the system drive is scheduled at the next restart.
 */
export function DiskRepairTab({ elevated }: Props) {
  const [vols, setVols] = useState<VolumeInfo[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string>("");
  const [selected, setSelected] = useState<string>("");
  const [mode, setMode] = useState<Mode>("fix");

  const refresh = () => {
    setLoading(true);
    setError("");
    listVolumes()
      .then((v) => {
        setVols(v);
        if (v.length && !v.some((x) => x.letter === selected)) setSelected(v[0].letter);
      })
      .catch((e) => setError(String(e)))
      .finally(() => setLoading(false));
  };
  useEffect(refresh, []);

  const chosen = vols.find((v) => v.letter === selected);

  const start = () => {
    if (!chosen) return;
    repairDrive(chosen.letter, mode).catch((e) => setError(String(e)));
  };

  return (
    <div className="disk-layout">
      <div className="uninstall-bar">
        <span className="disk-title">Targeted Disk Repair</span>
        <span className="spacer" />
        <button className="btn" onClick={refresh} disabled={loading}>
          Refresh
        </button>
      </div>

      {!elevated && <div className="banner">Restart elevated to repair a drive.</div>}
      {error && <div className="banner danger">{error}</div>}

      <div className="disk-note">
        Pick a volume — an <b>external</b>, a secondary drive, or the system drive — choose a
        repair depth, then run it. It opens a <b>live console</b> so you can watch the progress.
        A non-system drive is dismounted and repaired <b>now</b>; the system drive schedules the
        check at the <b>next restart</b>. Repairs can discard data they can't reconcile — back up
        anything irreplaceable first.
      </div>

      <div className="disk-list">
        {loading && <div className="uninstall-empty">Reading volumes…</div>}
        {!loading && vols.length === 0 && <div className="uninstall-empty">No lettered volumes found.</div>}
        {vols.map((v) => (
          <label key={v.letter} className={`disk-item${selected === v.letter ? " on" : ""}`}>
            <input
              type="radio"
              name="disk"
              checked={selected === v.letter}
              onChange={() => setSelected(v.letter)}
            />
            <div className="disk-info">
              <div className="disk-name">
                <span className="disk-letter">{v.letter}</span>
                {v.label && <span className="disk-label"> {v.label}</span>}
                {v.isSystem && <span className="pill risk-medium">system</span>}
                {v.isRemovable && <span className="pill risk-low">external</span>}
                {v.dirty && <span className="pill risk-high">dirty — needs chkdsk</span>}
              </div>
              <div className="disk-meta">
                {[
                  v.fileSystem,
                  `${v.freeGB} GB free of ${v.sizeGB} GB`,
                  v.health && v.health !== "Healthy" ? `health: ${v.health}` : "",
                ]
                  .filter(Boolean)
                  .join(" · ")}
              </div>
            </div>
          </label>
        ))}
      </div>

      <div className="disk-modes">
        {MODES.map((m) => (
          <label key={m.id} className={`disk-mode${mode === m.id ? " on" : ""}`}>
            <input type="radio" name="mode" checked={mode === m.id} onChange={() => setMode(m.id)} />
            <div>
              <div className="disk-mode-label">{m.label}</div>
              <div className="disk-mode-blurb">{m.blurb}</div>
            </div>
          </label>
        ))}
      </div>

      <div className="uninstall-actionbar">
        <span className="uninstall-selcount">
          {chosen ? `${chosen.letter} · ${MODES.find((m) => m.id === mode)?.label}` : "no drive selected"}
        </span>
        <span className="spacer" />
        <button
          className="btn primary"
          disabled={!elevated || !chosen}
          onClick={start}
          title="Opens a live elevated console to run the repair on the selected drive"
        >
          Repair drive in live console
        </button>
      </div>
    </div>
  );
}
