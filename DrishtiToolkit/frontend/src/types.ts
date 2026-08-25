/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

// Mirrors internal/schema/schema.go and internal/engine.
//
// Wails generates bindings into wailsjs/ on build, but hand-maintaining these
// types keeps the editor useful before the first generation and documents the
// contract in one readable place.

export type Severity = "ok" | "info" | "warning" | "critical";

export const SEVERITY_ORDER: Record<Severity, number> = {
  critical: 3,
  warning: 2,
  info: 1,
  ok: 0,
};

export interface Finding {
  id: string;
  title: string;
  severity: Severity;
  summary: string;
  evidence?: Record<string, string | number | boolean>;
  remediation?: string;
  docUrl?: string;
  actionId?: string;
  mutating: boolean;
  requiresRestart: boolean;
  tags?: string[];
  module?: string;
}

export type ModuleStatus = "completed" | "partial" | "failed";

export interface ModuleResult {
  schema: number;
  module: string;
  moduleVersion: string;
  status: ModuleStatus;
  error?: string;
  startedAt: string;
  completedAt: string;
  findings: Finding[];
  inventory?: Record<string, unknown>;
  durationMs: number;
  exitCode: number;
  logPath?: string;
}

export interface HostInfo {
  computerName: string;
  domain?: string;
  osCaption?: string;
  osBuild?: string;
  manufacturer?: string;
  model?: string;
  serial?: string;
  collectedBy?: string;
  elevated: boolean;
  /** RFC3339. Go always sends this field; it is the zero time when unknown. */
  bootTime: string;
}

export interface ToolkitInfo {
  name: string;
  version: string;
  commit?: string;
  schema: number;
  portable: boolean;
}

export interface Summary {
  total: number;
  bySeverity: Partial<Record<Severity, number>>;
  modulesRun: number;
  modulesFailed: number;
  worst: Severity;
  actionable: number;
}

export interface Report {
  schema: number;
  toolkit: ToolkitInfo;
  host: HostInfo;
  generatedAt: string;
  durationMs: number;
  modules: ModuleResult[];
  summary: Summary;
}

export type Category =
  | "diagnostics"
  | "repair"
  | "security"
  | "recovery"
  | "enterprise";

export type Risk = "low" | "medium" | "high";

export interface Action {
  id: string;
  name: string;
  description: string;
  risk: Risk;
  /** Shown verbatim in the confirmation dialog. */
  confirm: string;
  requiresRestart: boolean;
  bitLockerSensitive: boolean;
}

export interface Module {
  id: string;
  name: string;
  description: string;
  category: Category;
  requiresAdmin: boolean;
  mutating: boolean;
  winPeSafe: boolean;
  defaultOn: boolean;
  estimatedSeconds: number;
  implemented: boolean;
  actions?: Action[];
}

export interface FixResult {
  applied: boolean;
  message: string;
  requiresRestart: boolean;
  result?: ModuleResult;
}

export interface Environment {
  toolkit: ToolkitInfo;
  host: HostInfo;
  dataDir: string;
  logPath: string;
  ready: boolean;
  warnings: string[];
}

export type EventKind =
  | "log"
  | "progress"
  | "status"
  | "started"
  | "finished"
  | "error";

export interface ScanEvent {
  module: string;
  kind: EventKind;
  percent?: number;
  message: string;
  at: string;
}

export const CATEGORY_LABELS: Record<Category, string> = {
  diagnostics: "Diagnostics",
  repair: "Repair",
  security: "Security",
  recovery: "Recovery",
  enterprise: "Enterprise",
};

// ---------------------------------------------------------------------------
// Optimize: apps, tweaks, features, fixes, legacy panels.
// Mirrors internal/optimize. These are direct configuration actions, not
// diagnostic findings — no report, no severity.
// ---------------------------------------------------------------------------

export type DeviceKind = "laptop" | "desktop" | "unknown";

export interface DeviceProfile {
  kind: DeviceKind;
  hasBattery: boolean;
  chassisType: number;
}

export type PackageManager = "winget" | "choco";

export interface AppEntry {
  id: string;
  name: string;
  category: string;
  description: string;
  winget: string;
  choco?: string;
  foss: boolean;
}

export type TweakSection = "essential" | "advanced" | "preference" | "performance";

export interface Tweak {
  id: string;
  name: string;
  section: TweakSection;
  description: string;
  caution: boolean;
  laptopWarning?: string;
  requiresRestart: boolean;
  toggle: boolean;
  oneShot: boolean;
}

export interface TweakResult {
  id: string;
  applied: boolean;
  message: string;
}

export interface Feature {
  id: string;
  name: string;
  description: string;
}

export interface Fix {
  id: string;
  name: string;
  description: string;
  requiresRestart: boolean;
}

export interface LegacyPanel {
  id: string;
  name: string;
}

export interface OptimizeJob {
  id: string;
  kind: "log" | "started" | "finished" | "error";
  message: string;
  at: string;
}

export interface OptimizeComplete {
  kind: string;
  id?: string;
  errors?: string[];
  error?: string;
}

// ---------------------------------------------------------------------------
// Browser Memory Diagnostic. Mirrors internal/browsermem. Read-only: process
// and memory facts only, never a command line, URL, cookie or history entry.
// ---------------------------------------------------------------------------

export type ProcessType =
  | "browser (main)"
  | "renderer"
  | "gpu-process"
  | "utility"
  | "extension"
  | "broker"
  | "zygote"
  | "other"
  | "unknown";

export interface BrowserProcessInfo {
  pid: number;
  exeName: string;
  type: ProcessType;
  workingSetBytes: number;
  exePath?: string;
}

export interface BrowserGroup {
  browser: string;
  exeName: string;
  processCount: number;
  workingSetBytes: number;
  processes: BrowserProcessInfo[];
}

export interface SystemMemory {
  installedBytes: number;
  visibleBytes: number;
  usedBytes: number;
  availableBytes: number;
  usedPercent: number;
}

export type BrowserMemStatus = "Normal" | "Elevated" | "Critical";

export interface BrowserMemoryReport {
  generatedAt: string;
  system: SystemMemory;
  browsers: BrowserGroup[];
  combinedBrowserBytes: number;
  combinedBrowserPercent: number;
  status: BrowserMemStatus;
  statusReason: string;
  warnings?: string[];
}
