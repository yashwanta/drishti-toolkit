/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

import { Fragment, useState } from "react";
import type { Finding } from "../types";

interface Props {
  finding: Finding;
  /** Present only when the registry declares a matching action. */
  onFix?: () => void;
  fixDisabled?: boolean;
}

/**
 * One finding, collapsed to title and summary until clicked. Evidence is the
 * part a technician pastes into a ticket, so it stays selectable and is laid
 * out as a definition list rather than a table.
 */
export function FindingCard({ finding, onFix, fixDisabled }: Props) {
  const [open, setOpen] = useState(finding.severity === "critical");

  const hasDetail =
    (finding.evidence && Object.keys(finding.evidence).length > 0) ||
    !!finding.remediation ||
    !!finding.docUrl;

  return (
    <div className={`finding ${finding.severity}`}>
      <div
        className="finding-head"
        onClick={() => hasDetail && setOpen(!open)}
        role={hasDetail ? "button" : undefined}
        tabIndex={hasDetail ? 0 : undefined}
        onKeyDown={(e) => {
          if (hasDetail && (e.key === "Enter" || e.key === " ")) {
            e.preventDefault();
            setOpen(!open);
          }
        }}
      >
        <span className={`pill ${finding.severity}`}>{finding.severity}</span>
        <span className="finding-title">{finding.title}</span>

        {onFix && (
          <button
            className="btn fix"
            disabled={fixDisabled}
            onClick={(e) => {
              // Without this the click also toggles the details panel.
              e.stopPropagation();
              onFix();
            }}
          >
            Fix…
          </button>
        )}

        {hasDetail && (
          <span style={{ color: "var(--faint)", fontSize: 12 }}>
            {open ? "Hide" : "Details"}
          </span>
        )}
      </div>

      <div className="finding-sum">{finding.summary}</div>

      {open && hasDetail && (
        <div className="detail">
          {finding.evidence && Object.keys(finding.evidence).length > 0 && (
            <dl className="kv">
              {Object.entries(finding.evidence).map(([key, value]) => (
                <Fragment key={key}>
                  <dt>{key}</dt>
                  <dd>{String(value)}</dd>
                </Fragment>
              ))}
            </dl>
          )}

          {finding.remediation && (
            <p className="fix">
              <b>Remediation: </b>
              {finding.remediation}
            </p>
          )}

          {finding.docUrl && (
            <p className="fix">
              <a href={finding.docUrl} target="_blank" rel="noreferrer">
                Reference documentation
              </a>
            </p>
          )}

          <div className="meta">
            <code>{finding.id}</code>
            {finding.module && <> &middot; module {finding.module}</>}
            {finding.actionId && <> &middot; fixable in-app</>}
            {finding.requiresRestart && <> &middot; requires restart</>}
          </div>
        </div>
      )}
    </div>
  );
}
