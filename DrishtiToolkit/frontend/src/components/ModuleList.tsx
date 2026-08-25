/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

import { CATEGORY_LABELS, type Category, type Module } from "../types";

interface Props {
  modules: Module[];
  selected: Set<string>;
  elevated: boolean;
  disabled: boolean;
  onToggle: (id: string) => void;
  onSelectAll: () => void;
  onClear: () => void;
}

/**
 * The module picker. Modules that cannot run are shown rather than hidden —
 * a greyed-out "needs admin" entry teaches the technician something, whereas a
 * missing one just looks like the toolkit does less than it does.
 */
export function ModuleList({
  modules,
  selected,
  elevated,
  disabled,
  onToggle,
  onSelectAll,
  onClear,
}: Props) {
  const categories = [...new Set(modules.map((m) => m.category))] as Category[];

  const isBlocked = (m: Module) => !m.implemented || (m.requiresAdmin && !elevated);

  return (
    <>
      <div className="side-head">
        <span>Modules</span>
        <span>
          <button onClick={onSelectAll} disabled={disabled}>
            All
          </button>
          {" · "}
          <button onClick={onClear} disabled={disabled}>
            None
          </button>
        </span>
      </div>

      {categories.map((category) => (
        <div key={category}>
          <div className="cat">{CATEGORY_LABELS[category] ?? category}</div>

          {modules
            .filter((m) => m.category === category)
            .map((m) => {
              const blocked = isBlocked(m);
              return (
                <label
                  key={m.id}
                  className={`mod${blocked ? " disabled" : ""}`}
                  title={blocked ? reasonBlocked(m, elevated) : m.description}
                >
                  <input
                    type="checkbox"
                    checked={selected.has(m.id)}
                    disabled={blocked || disabled}
                    onChange={() => onToggle(m.id)}
                  />
                  <div style={{ minWidth: 0 }}>
                    <div className="mod-name">{m.name}</div>
                    <div className="mod-desc">{m.description}</div>
                    <div className="mod-tags">
                      {!m.implemented && <span className="tag plan">planned</span>}
                      {m.requiresAdmin && !elevated && (
                        <span className="tag warn">needs admin</span>
                      )}
                      {m.mutating && <span className="tag warn">can modify</span>}
                      {m.winPeSafe && <span className="tag">WinPE safe</span>}
                    </div>
                  </div>
                </label>
              );
            })}
        </div>
      ))}
    </>
  );
}

function reasonBlocked(m: Module, elevated: boolean): string {
  if (!m.implemented) return "Not implemented yet — on the roadmap.";
  if (m.requiresAdmin && !elevated)
    return "Requires administrative rights. Restart the toolkit elevated.";
  return "";
}
