/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

import { useEffect, useRef, useState } from "react";
import type { Action } from "../types";

interface Props {
  action: Action;
  moduleName: string;
  busy: boolean;
  onConfirm: () => void;
  onCancel: () => void;
}

/** mm:ss from a whole number of seconds. */
function clock(sec: number): string {
  const m = Math.floor(sec / 60);
  const s = sec % 60;
  return `${m}:${s.toString().padStart(2, "0")}`;
}

/**
 * Confirmation gate for a mutating action.
 *
 * High-risk actions require the technician to type the action id rather than
 * click a button. That is deliberate friction: a misplaced click should not be
 * able to rebuild a WMI repository on a production server, and the typing
 * forces a half-second of reading the warning above it.
 *
 * Some repairs (DISM /RestoreHealth, SFC, chkdsk) run for many minutes and the
 * underlying engine captures their output in one blocking call, so there is no
 * live percentage to show. Rather than let the window look frozen, once the
 * action is applying we show a ticking elapsed timer so the technician can see
 * the tool is still working.
 */
export function ConfirmFix({ action, moduleName, busy, onConfirm, onCancel }: Props) {
  const [typed, setTyped] = useState("");
  const [elapsed, setElapsed] = useState(0);
  const startRef = useRef<number>(0);

  const needsTyping = action.risk === "high";
  const canProceed = !busy && (!needsTyping || typed.trim() === action.id);

  // Tick a wall-clock elapsed timer while the action is applying. Reset when it
  // starts so a second attempt counts from zero.
  useEffect(() => {
    if (!busy) {
      setElapsed(0);
      return;
    }
    startRef.current = Date.now();
    setElapsed(0);
    const id = window.setInterval(() => {
      setElapsed(Math.floor((Date.now() - startRef.current) / 1000));
    }, 1000);
    return () => window.clearInterval(id);
  }, [busy]);

  // Actions that are known to run long; used only to soften the wording.
  const longRunning =
    action.requiresRestart ||
    /dism|sfc|chkdsk|restorehealth|scanhealth|repair|rebuild/i.test(
      `${action.id} ${action.name}`,
    );

  return (
    <div className="modal-scrim">
      <div className="modal">
        <div className="modal-head">
          <span className={`pill risk-${action.risk}`}>{action.risk} risk</span>
          <span className="modal-title">{action.name}</span>
        </div>

        <div className="modal-sub">
          {moduleName} &middot; <code>{action.id}</code>
        </div>

        <pre className="modal-body">{action.confirm}</pre>

        {action.bitLockerSensitive && (
          <div className="modal-note">
            This action changes boot configuration. If BitLocker is active it will be
            refused — confirm the recovery key is retrievable and suspend protection first.
          </div>
        )}

        {action.requiresRestart && (
          <div className="modal-note">A restart is required before this takes effect.</div>
        )}

        {needsTyping && !busy && (
          <label className="modal-confirm">
            Type <code>{action.id}</code> to confirm:
            <input
              autoFocus
              value={typed}
              disabled={busy}
              onChange={(e) => setTyped(e.target.value)}
              placeholder={action.id}
              spellCheck={false}
            />
          </label>
        )}

        {busy && (
          <div className="modal-progress">
            <span className="spinner" aria-hidden="true" />
            <div className="modal-progress-text">
              <div className="modal-progress-title">
                Working… <span className="modal-elapsed">{clock(elapsed)}</span>
              </div>
              <div className="modal-progress-sub">
                {longRunning
                  ? "This repair can take several minutes — sometimes 10–20. Please leave the window open; it is still running even while it looks quiet."
                  : "Please leave the window open until this finishes."}
              </div>
            </div>
          </div>
        )}

        <div className="modal-actions">
          <button className="btn" onClick={onCancel} disabled={busy}>
            {busy ? "Running…" : "Cancel"}
          </button>
          <button
            className={`btn ${action.risk === "high" ? "danger-solid" : "primary"}`}
            onClick={onConfirm}
            disabled={!canProceed}
          >
            {busy ? "Applying…" : `Apply ${action.name}`}
          </button>
        </div>

        <div className="modal-foot">
          A restore point is attempted and an undo entry is written to the rollback
          ledger before anything changes.
        </div>
      </div>
    </div>
  );
}
