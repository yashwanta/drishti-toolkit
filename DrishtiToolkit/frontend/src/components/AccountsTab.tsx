/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 */

import { useEffect, useState } from "react";
import { listLocalAccounts, resetLocalPassword, type LocalAccount } from "../bridge";

interface Props {
  elevated: boolean;
}

type Mode = "set" | "blank" | "unlock" | "enable" | "forcechange";

const MODES: { id: Mode; label: string; blurb: string; needsPw: boolean; danger?: boolean }[] = [
  { id: "set", label: "Set a new password", blurb: "Set a known password. Safest — the account stays usable.", needsPw: true },
  { id: "forcechange", label: "Set + force change at next logon", blurb: "Set a temporary password; the user must change it when they log in.", needsPw: true },
  { id: "blank", label: "Blank the password", blurb: "Empty password. Loses this account's EFS files, saved credentials and DPAPI secrets.", needsPw: false, danger: true },
  { id: "unlock", label: "Unlock account", blurb: "Clear a lockout and enable the account. Password unchanged.", needsPw: false },
  { id: "enable", label: "Enable account", blurb: "Enable a disabled account. Password unchanged.", needsPw: false },
];

/**
 * Local account password reset — the online (running-Windows) counterpart of the
 * WinPE offline tool. LOCAL accounts only; the backend refuses domain accounts.
 */
export function AccountsTab({ elevated }: Props) {
  const [accts, setAccts] = useState<LocalAccount[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [selected, setSelected] = useState("");
  const [mode, setMode] = useState<Mode>("set");
  const [pw, setPw] = useState("");
  const [authorized, setAuthorized] = useState(false);
  const [busy, setBusy] = useState(false);

  const refresh = () => {
    setLoading(true);
    setError("");
    listLocalAccounts()
      .then((a) => {
        setAccts(a);
        if (a.length && !a.some((x) => x.name === selected)) setSelected(a[0].name);
      })
      .catch((e) => setError(String(e)))
      .finally(() => setLoading(false));
  };
  useEffect(refresh, []);

  const chosen = accts.find((a) => a.name === selected);
  const modeDef = MODES.find((m) => m.id === mode)!;
  const canRun =
    elevated && !busy && !!chosen && authorized && (!modeDef.needsPw || pw.length > 0);

  const run = () => {
    if (!chosen) return;
    setBusy(true);
    setError("");
    setNotice("");
    resetLocalPassword(chosen.name, mode, modeDef.needsPw ? pw : "")
      .then(() => {
        setNotice(`Done: ${modeDef.label.toLowerCase()} for "${chosen.name}".`);
        setPw("");
        refresh();
      })
      .catch((e) => setError(String(e)))
      .finally(() => setBusy(false));
  };

  return (
    <div className="disk-layout">
      <div className="uninstall-bar">
        <span className="disk-title">Local Account Password Reset</span>
        <span className="spacer" />
        <button className="btn" onClick={refresh} disabled={loading || busy}>
          Refresh
        </button>
      </div>

      {!elevated && <div className="banner">Restart elevated to reset a password.</div>}
      {error && <div className="banner danger">{error}</div>}
      {notice && <div className="banner" style={{ background: "var(--ok-bg)", color: "var(--ok)" }}>{notice}</div>}

      <div className="disk-note">
        Resets a <b>local</b> Windows account (domain accounts are reset on the domain
        controller). Setting a <b>known</b> password keeps the account fully usable;
        <b> blanking</b> it permanently loses that account's EFS-encrypted files, saved
        browser/Wi-Fi passwords and other DPAPI secrets. Locked out of the machine entirely?
        Use <code>tools\Reset-LocalPassword.ps1</code> from the WinPE rescue media.
      </div>

      <div className="disk-list">
        {loading && <div className="uninstall-empty">Reading accounts…</div>}
        {!loading && accts.length === 0 && <div className="uninstall-empty">No local accounts found.</div>}
        {accts.map((a) => (
          <label key={a.name} className={`disk-item${selected === a.name ? " on" : ""}`}>
            <input type="radio" name="acct" checked={selected === a.name} onChange={() => setSelected(a.name)} />
            <div className="disk-info">
              <div className="disk-name">
                <span className="disk-letter">{a.name}</span>
                {a.fullName && <span className="disk-label"> {a.fullName}</span>}
                {a.isAdmin && <span className="pill risk-medium">admin</span>}
                {!a.enabled && <span className="pill risk-low">disabled</span>}
                {a.locked && <span className="pill risk-high">locked</span>}
                {!a.passwordRequired && <span className="pill risk-low">no password</span>}
              </div>
              <div className="disk-meta">last logon: {a.lastLogon}</div>
            </div>
          </label>
        ))}
      </div>

      <div className="disk-modes">
        {MODES.map((m) => (
          <label key={m.id} className={`disk-mode${mode === m.id ? " on" : ""}`}>
            <input type="radio" name="acctmode" checked={mode === m.id} onChange={() => setMode(m.id)} />
            <div>
              <div className="disk-mode-label">
                {m.label} {m.danger && <span className="pill risk-high">data loss</span>}
              </div>
              <div className="disk-mode-blurb">{m.blurb}</div>
            </div>
          </label>
        ))}
      </div>

      {modeDef.needsPw && (
        <label className="acct-pw">
          New password
          <input
            type="text"
            value={pw}
            onChange={(e) => setPw(e.target.value)}
            placeholder="new password"
            spellCheck={false}
            autoComplete="off"
          />
          <span className="acct-pw-hint">Shown in clear so you can hand it to the user; it is sent to the backend as an environment variable, never logged.</span>
        </label>
      )}

      <label className="acct-auth">
        <input type="checkbox" checked={authorized} onChange={(e) => setAuthorized(e.target.checked)} />
        I am authorized to reset passwords on this machine.
      </label>

      <div className="uninstall-actionbar">
        <span className="uninstall-selcount">
          {chosen ? `${chosen.name} · ${modeDef.label}` : "no account selected"}
        </span>
        <span className="spacer" />
        <button className={`btn ${modeDef.danger ? "danger-solid" : "primary"}`} disabled={!canRun} onClick={run}>
          {busy ? "Working…" : "Apply"}
        </button>
      </div>
    </div>
  );
}
