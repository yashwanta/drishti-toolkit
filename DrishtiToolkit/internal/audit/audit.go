// Drishti Windows Repair Toolkit
// Copyright (c) Lexington PC Clinic. All rights reserved.
// Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
// Product: Drishti NOC - https://www.drishtinoc.com
// Proprietary and confidential. Unauthorised copying, distribution or
// rebranding is prohibited. This notice is part of the Software; do not remove.

// Package audit records everything the toolkit does and everything it changed.
//
// Two separate records are kept, because they answer different questions:
//
//   - The transcript answers "what happened during this session", and is
//     append-only JSON Lines so a crashed run still leaves a readable trail.
//   - The ledger answers "what did we change and how do we put it back", and
//     is the thing that makes a mutating action safe to hand to a junior tech.
package audit

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"time"
)

// Entry is one line in the session transcript.
type Entry struct {
	At      time.Time      `json:"at"`
	Session string         `json:"session"`
	Actor   string         `json:"actor"`
	Kind    string         `json:"kind"`
	Module  string         `json:"module,omitempty"`
	Message string         `json:"message"`
	Detail  map[string]any `json:"detail,omitempty"`
}

// Log is an append-only session transcript.
type Log struct {
	mu      sync.Mutex
	file    *os.File
	session string
	actor   string
	path    string
}

// NewLog opens (or creates) today's transcript in dir.
func NewLog(dir, session, actor string) (*Log, error) {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, fmt.Errorf("create audit directory: %w", err)
	}
	path := filepath.Join(dir, fmt.Sprintf("session-%s.jsonl", time.Now().Format("20060102")))
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644)
	if err != nil {
		return nil, fmt.Errorf("open audit log: %w", err)
	}
	l := &Log{file: f, session: session, actor: actor, path: path}
	l.Write("session.start", "", "Toolkit session started", nil)
	return l, nil
}

// Path returns the transcript file location, for surfacing in the UI.
func (l *Log) Path() string { return l.path }

// Write appends an entry. Audit failures are never fatal — losing the log is
// bad, but aborting a repair half-way because logging failed is worse.
func (l *Log) Write(kind, module, message string, detail map[string]any) {
	if l == nil || l.file == nil {
		return
	}
	l.mu.Lock()
	defer l.mu.Unlock()

	entry := Entry{
		At:      time.Now().UTC(),
		Session: l.session,
		Actor:   l.actor,
		Kind:    kind,
		Module:  module,
		Message: message,
		Detail:  detail,
	}
	if data, err := json.Marshal(entry); err == nil {
		l.file.Write(append(data, '\n'))
		l.file.Sync()
	}
}

// Close finalises the transcript.
func (l *Log) Close() error {
	if l == nil || l.file == nil {
		return nil
	}
	l.Write("session.end", "", "Toolkit session ended", nil)
	l.mu.Lock()
	defer l.mu.Unlock()
	err := l.file.Close()
	l.file = nil
	return err
}

// -------------------------------------------------------------------------
// Rollback ledger
// -------------------------------------------------------------------------

// Change records one mutating action and how to reverse it.
type Change struct {
	ID       string    `json:"id"`
	At       time.Time `json:"at"`
	Session  string    `json:"session"`
	Actor    string    `json:"actor"`
	Module   string    `json:"module"`
	ActionID string    `json:"actionId"`
	Summary  string    `json:"summary"`

	// Before and After capture the state either side of the change, in
	// whatever shape the module finds meaningful.
	Before map[string]any `json:"before,omitempty"`
	After  map[string]any `json:"after,omitempty"`

	// UndoCommand is the exact PowerShell that reverses this change. An action
	// that cannot supply one does not get an ActionID in the first place —
	// see docs/SCHEMA.md.
	UndoCommand string `json:"undoCommand"`

	RestorePoint    string `json:"restorePoint,omitempty"`
	RequiresRestart bool   `json:"requiresRestart"`
	Reverted        bool   `json:"reverted"`
	RevertedAt      string `json:"revertedAt,omitempty"`
}

// Ledger is the durable record of mutating actions.
type Ledger struct {
	mu   sync.Mutex
	path string
}

// NewLedger opens the ledger in dir.
func NewLedger(dir string) (*Ledger, error) {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, fmt.Errorf("create ledger directory: %w", err)
	}
	return &Ledger{path: filepath.Join(dir, "rollback-ledger.json")}, nil
}

// Record appends a change. It must be called *before* the change is applied,
// so that a crash mid-change still leaves a recoverable trail.
func (l *Ledger) Record(c Change) error {
	l.mu.Lock()
	defer l.mu.Unlock()

	changes, err := l.readLocked()
	if err != nil {
		return err
	}
	if c.ID == "" {
		c.ID = fmt.Sprintf("chg-%d", time.Now().UnixNano())
	}
	if c.At.IsZero() {
		c.At = time.Now().UTC()
	}
	changes = append(changes, c)
	return l.writeLocked(changes)
}

// All returns every recorded change, newest last.
func (l *Ledger) All() ([]Change, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.readLocked()
}

// Pending returns changes that have not been reverted.
func (l *Ledger) Pending() ([]Change, error) {
	all, err := l.All()
	if err != nil {
		return nil, err
	}
	var out []Change
	for _, c := range all {
		if !c.Reverted {
			out = append(out, c)
		}
	}
	return out, nil
}

// MarkReverted flags a change as undone.
func (l *Ledger) MarkReverted(id string) error {
	l.mu.Lock()
	defer l.mu.Unlock()

	changes, err := l.readLocked()
	if err != nil {
		return err
	}
	found := false
	for i := range changes {
		if changes[i].ID == id {
			changes[i].Reverted = true
			changes[i].RevertedAt = time.Now().UTC().Format(time.RFC3339)
			found = true
			break
		}
	}
	if !found {
		return fmt.Errorf("no ledger entry with id %q", id)
	}
	return l.writeLocked(changes)
}

func (l *Ledger) readLocked() ([]Change, error) {
	data, err := os.ReadFile(l.path)
	if os.IsNotExist(err) {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("read ledger: %w", err)
	}
	if len(data) == 0 {
		return nil, nil
	}
	var changes []Change
	if err := json.Unmarshal(data, &changes); err != nil {
		return nil, fmt.Errorf("parse ledger: %w", err)
	}
	return changes, nil
}

// writeLocked persists atomically. A truncated ledger is worse than no ledger,
// because it silently claims changes were never made.
func (l *Ledger) writeLocked(changes []Change) error {
	data, err := json.MarshalIndent(changes, "", "  ")
	if err != nil {
		return err
	}
	tmp := l.path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		return fmt.Errorf("write ledger: %w", err)
	}
	return os.Rename(tmp, l.path)
}
