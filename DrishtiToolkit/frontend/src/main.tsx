/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

import React from "react";
import { createRoot } from "react-dom/client";
import App from "./App";
import "./styles.css";

/**
 * Catches render errors and shows them.
 *
 * Without this, any exception during render unmounts the tree and leaves a
 * blank white window with no indication of what went wrong — the least
 * diagnosable failure mode there is, in a tool whose entire job is diagnosis.
 */
class ErrorBoundary extends React.Component<
  { children: React.ReactNode },
  { error: Error | null }
> {
  state: { error: Error | null } = { error: null };

  static getDerivedStateFromError(error: Error) {
    return { error };
  }

  componentDidCatch(error: Error, info: React.ErrorInfo) {
    console.error("Render error:", error, info.componentStack);
  }

  render() {
    if (!this.state.error) return this.props.children;

    return (
      <div style={{ padding: 28, fontFamily: "var(--mono)", userSelect: "text" }}>
        <h2 style={{ fontWeight: 500, marginTop: 0, fontFamily: "sans-serif" }}>
          The interface failed to render
        </h2>
        <p style={{ fontFamily: "sans-serif", color: "var(--muted)" }}>
          This is a bug in the toolkit, not a problem with the machine being
          diagnosed. The command line still works:{" "}
          <code>DrishtiToolkit.exe scan -format text</code>
        </p>
        <pre
          style={{
            background: "var(--panel-2)",
            border: "1px solid var(--line)",
            borderRadius: 8,
            padding: 14,
            whiteSpace: "pre-wrap",
            fontSize: 12.5,
          }}
        >
          {this.state.error.message}
          {"\n\n"}
          {this.state.error.stack}
        </pre>
      </div>
    );
  }
}

const container = document.getElementById("root");
if (!container) throw new Error("root element missing from index.html");

createRoot(container).render(
  <React.StrictMode>
    <ErrorBoundary>
      <App />
    </ErrorBoundary>
  </React.StrictMode>,
);
