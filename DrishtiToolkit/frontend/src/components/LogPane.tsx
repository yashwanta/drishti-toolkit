/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

import { useEffect, useRef } from "react";
import type { ScanEvent } from "../types";

interface Props {
  events: ScanEvent[];
  progress: number;
  running: boolean;
}

/**
 * Live engine output. Auto-scrolls only while pinned to the bottom, so a
 * technician reading something further up is not yanked away mid-sentence.
 */
export function LogPane({ events, progress, running }: Props) {
  const ref = useRef<HTMLDivElement>(null);
  const pinned = useRef(true);

  useEffect(() => {
    const el = ref.current;
    if (el && pinned.current) el.scrollTop = el.scrollHeight;
  }, [events]);

  const handleScroll = () => {
    const el = ref.current;
    if (!el) return;
    pinned.current = el.scrollHeight - el.scrollTop - el.clientHeight < 40;
  };

  return (
    <>
      {running && (
        <div className="bar">
          <div style={{ width: `${Math.min(100, Math.max(0, progress))}%` }} />
        </div>
      )}

      <div className="log" ref={ref} onScroll={handleScroll}>
        {events.length === 0 && (
          <div style={{ color: "var(--faint)" }}>Waiting for engine output…</div>
        )}
        {events.map((e, i) => (
          <div key={i} className={`log-line ${e.kind}`}>
            <span className="log-mod">{e.module}</span>
            <span className="log-msg">
              {e.kind === "progress" ? `${e.percent}% ${e.message}` : e.message}
            </span>
          </div>
        ))}
      </div>
    </>
  );
}
