import { useState } from "react";
import type { Action } from "../types";

interface Props {
  action: Action;
  moduleName: string;
  busy: boolean;
  onConfirm: () => void;
  onCancel: () => void;
}

/**
 * Confirmation gate for a mutating action.
 *
 * High-risk actions require the technician to type the action id rather than
 * click a button. That is deliberate friction: a misplaced click should not be
 * able to rebuild a WMI repository on a production server, and the typing
 * forces a half-second of reading the warning above it.
 */
export function ConfirmFix({ action, moduleName, busy, onConfirm, onCancel }: Props) {
  const [typed, setTyped] = useState("");

  const needsTyping = action.risk === "high";
  const canProceed = !busy && (!needsTyping || typed.trim() === action.id);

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

        {needsTyping && (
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

        <div className="modal-actions">
          <button className="btn" onClick={onCancel} disabled={busy}>
            Cancel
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
