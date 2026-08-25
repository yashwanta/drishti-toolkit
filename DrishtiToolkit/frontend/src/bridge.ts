/*
 * Drishti Windows Repair Toolkit
 * Copyright (c) Lexington PC Clinic. All rights reserved.
 * Owner:   Lexington PC Clinic - https://www.lexingtonpcclinic.com
 * Product: Drishti NOC - https://www.drishtinoc.com
 * Proprietary and confidential. Unauthorised copying, distribution or
 * rebranding is prohibited. This notice is part of the Software; do not remove.
 */

// Thin wrapper over the Wails runtime.
//
// Two reasons this exists rather than importing wailsjs directly everywhere:
// the generated bindings do not exist until the first `wails build`, and
// running the frontend in a plain browser during UI work should not crash.
// When the Wails runtime is absent we fall back to a small mock so `npm run
// dev` is useful on its own.

import type {
  AppEntry,
  BrowserMemoryReport,
  DeviceProfile,
  Environment,
  Feature,
  Fix,
  FixResult,
  LegacyPanel,
  Module,
  Report,
  ScanEvent,
  Tweak,
  TweakResult,
  OptimizeJob,
  OptimizeComplete,
} from "./types";

interface WailsGo {
  main: {
    App: {
      GetEnvironment(): Promise<Environment>;
      About(): Promise<{
        product: string;
        tagline: string;
        owner: string;
        ownerSite: string;
        productSite: string;
        copyright: string;
        license: string;
        version: string;
        commit: string;
      }>;
      ListInstalledPrograms(): Promise<InstalledProgram[]>;
      DeepUninstall(names: string[], scanOnly: boolean): Promise<void>;
      IsRebootPending(): Promise<boolean>;
      RestartWindows(): Promise<void>;
      AbortRestart(): Promise<void>;
      RunRepairChain(includeChkdsk: boolean): Promise<void>;
      ListVolumes(): Promise<VolumeInfo[]>;
      RepairDrive(letter: string, mode: string): Promise<void>;
      ListLocalAccounts(): Promise<LocalAccount[]>;
      ResetLocalPassword(name: string, mode: string, newPassword: string): Promise<void>;
      ListModules(): Promise<Module[]>;
      DefaultSelection(): Promise<string[]>;
      StartScan(req: {
        modules: string[];
        days: number;
        parallel: number;
      }): Promise<void>;
      CancelScan(): Promise<void>;
      IsScanning(): Promise<boolean>;
      GetReport(): Promise<Report | null>;
      SaveReport(format: string): Promise<string>;
      OpenPath(path: string): Promise<void>;
      ApplyFix(req: { module: string; actionId: string }): Promise<FixResult>;

      DeviceProfile(): Promise<DeviceProfile>;

      ListApps(): Promise<AppEntry[]>;
      AppCategories(): Promise<string[]>;
      InstalledApps(manager: string): Promise<Record<string, boolean>>;
      PackageManagerAvailable(manager: string): Promise<boolean>;
      InstallApps(ids: string[], manager: string): Promise<void>;
      UninstallApps(ids: string[], manager: string): Promise<void>;
      UpgradeApps(ids: string[], manager: string): Promise<void>;
      UpgradeAllApps(manager: string): Promise<void>;

      ListTweaks(): Promise<Tweak[]>;
      TweakStates(): Promise<Record<string, boolean>>;
      ApplyTweaks(ids: string[]): Promise<TweakResult[]>;
      UndoTweaks(ids: string[]): Promise<TweakResult[]>;

      ListFeatures(): Promise<Feature[]>;
      InstallFeatures(ids: string[]): Promise<void>;

      ListFixes(): Promise<Fix[]>;
      RunFix(id: string): Promise<void>;

      ListLegacyPanels(): Promise<LegacyPanel[]>;
      OpenLegacyPanel(id: string): Promise<void>;
      EnableRemoteAccess(): Promise<void>;

      ScanBrowserMemory(): Promise<BrowserMemoryReport>;
      CopyDiagnosticReport(text: string): Promise<void>;
      ExportBrowserMemoryReport(text: string): Promise<string>;
      OpenTaskManager(): Promise<void>;
      OpenChromePerformanceSettings(): Promise<void>;
      OpenEdgePerformanceSettings(): Promise<void>;
      OpenChromeExtensions(): Promise<void>;
      OpenEdgeExtensions(): Promise<void>;
    };
  };
}

interface WailsRuntime {
  EventsOn(name: string, cb: (...data: unknown[]) => void): () => void;
}

declare global {
  interface Window {
    go?: WailsGo;
    runtime?: WailsRuntime;
  }
}

export const isWailsAvailable = (): boolean =>
  typeof window !== "undefined" && !!window.go?.main?.App;

const app = () => {
  if (!window.go?.main?.App) {
    throw new Error(
      "The Wails backend is not available. Run the app via `wails dev` rather than `npm run dev`.",
    );
  }
  return window.go.main.App;
};

export const getEnvironment = (): Promise<Environment> =>
  isWailsAvailable() ? app().GetEnvironment() : Promise.resolve(mockEnvironment);

const mockAbout = {
  tagline: "See what's wrong. Fix what matters.",
  owner: "Lexington PC Clinic",
  ownerSite: "https://www.lexingtonpcclinic.com",
  productSite: "https://www.drishtinoc.com",
  copyright: "© Lexington PC Clinic. All rights reserved.",
  version: "dev",
};
export const getAbout = () =>
  isWailsAvailable() ? app().About() : Promise.resolve(mockAbout);

export interface InstalledProgram {
  name: string;
  publisher: string;
  version: string;
  installLocation: string;
}
export const listInstalledPrograms = (): Promise<InstalledProgram[]> =>
  isWailsAvailable() ? app().ListInstalledPrograms() : Promise.resolve([]);
export const deepUninstall = (names: string[], scanOnly: boolean): Promise<void> =>
  app().DeepUninstall(names, scanOnly);
export const isRebootPending = (): Promise<boolean> =>
  isWailsAvailable() ? app().IsRebootPending() : Promise.resolve(false);
export const restartWindows = (): Promise<void> => app().RestartWindows();
export const abortRestart = (): Promise<void> => app().AbortRestart();
export const runRepairChain = (includeChkdsk: boolean): Promise<void> =>
  app().RunRepairChain(includeChkdsk);

export interface VolumeInfo {
  letter: string;
  label: string;
  fileSystem: string;
  sizeGB: number;
  freeGB: number;
  isSystem: boolean;
  isRemovable: boolean;
  health: string;
  dirty: boolean;
}
export const listVolumes = (): Promise<VolumeInfo[]> =>
  isWailsAvailable() ? app().ListVolumes() : Promise.resolve([]);
export const repairDrive = (letter: string, mode: string): Promise<void> =>
  app().RepairDrive(letter, mode);

export interface LocalAccount {
  name: string;
  fullName: string;
  enabled: boolean;
  isAdmin: boolean;
  locked: boolean;
  passwordRequired: boolean;
  lastLogon: string;
}
export const listLocalAccounts = (): Promise<LocalAccount[]> =>
  isWailsAvailable() ? app().ListLocalAccounts() : Promise.resolve([]);
export const resetLocalPassword = (
  name: string,
  mode: string,
  newPassword: string,
): Promise<void> => app().ResetLocalPassword(name, mode, newPassword);

export const listModules = (): Promise<Module[]> =>
  isWailsAvailable() ? app().ListModules() : Promise.resolve(mockModules);

export const defaultSelection = (): Promise<string[]> =>
  isWailsAvailable()
    ? app().DefaultSelection()
    : Promise.resolve(mockModules.filter((m) => m.defaultOn && m.implemented).map((m) => m.id));

export const startScan = (modules: string[], days: number, parallel: number) =>
  app().StartScan({ modules, days, parallel });

export const cancelScan = () => app().CancelScan();

export const saveReport = (format: string) => app().SaveReport(format);

export const openPath = (path: string) => app().OpenPath(path);

export const applyFix = (module: string, actionId: string): Promise<FixResult> =>
  app().ApplyFix({ module, actionId });

/** Re-reads the stored report, e.g. after a fix has updated a module result. */
export const getReport = (): Promise<Report | null> =>
  isWailsAvailable() ? app().GetReport() : Promise.resolve(null);

/** Subscribes to live scan events. Returns an unsubscribe function. */
export const onScanEvent = (handler: (e: ScanEvent) => void): (() => void) => {
  if (!window.runtime) return () => {};
  return window.runtime.EventsOn("scan:event", (...data: unknown[]) =>
    handler(data[0] as ScanEvent),
  );
};

/** Subscribes to scan completion. Returns an unsubscribe function. */
export const onScanComplete = (handler: (r: Report) => void): (() => void) => {
  if (!window.runtime) return () => {};
  return window.runtime.EventsOn("scan:complete", (...data: unknown[]) =>
    handler(data[0] as Report),
  );
};

// --------------------------------------------------------------------------
// Optimize: apps, tweaks, features, fixes, legacy panels.
// --------------------------------------------------------------------------

export const deviceProfile = (): Promise<DeviceProfile> =>
  isWailsAvailable() ? app().DeviceProfile() : Promise.resolve(mockDeviceProfile);

export const listApps = (): Promise<AppEntry[]> =>
  isWailsAvailable() ? app().ListApps() : Promise.resolve([]);

export const installedApps = (manager: string): Promise<Record<string, boolean>> =>
  isWailsAvailable() ? app().InstalledApps(manager) : Promise.resolve({});

export const packageManagerAvailable = (manager: string): Promise<boolean> =>
  isWailsAvailable() ? app().PackageManagerAvailable(manager) : Promise.resolve(false);

export const installApps = (ids: string[], manager: string) => app().InstallApps(ids, manager);
export const uninstallApps = (ids: string[], manager: string) => app().UninstallApps(ids, manager);
export const upgradeApps = (ids: string[], manager: string) => app().UpgradeApps(ids, manager);
export const upgradeAllApps = (manager: string) => app().UpgradeAllApps(manager);

export const listTweaks = (): Promise<Tweak[]> =>
  isWailsAvailable() ? app().ListTweaks() : Promise.resolve([]);

export const tweakStates = (): Promise<Record<string, boolean>> =>
  isWailsAvailable() ? app().TweakStates() : Promise.resolve({});

export const applyTweaks = (ids: string[]): Promise<TweakResult[]> => app().ApplyTweaks(ids);
export const undoTweaks = (ids: string[]): Promise<TweakResult[]> => app().UndoTweaks(ids);

export const listFeatures = (): Promise<Feature[]> =>
  isWailsAvailable() ? app().ListFeatures() : Promise.resolve([]);
export const installFeatures = (ids: string[]) => app().InstallFeatures(ids);

export const listFixes = (): Promise<Fix[]> =>
  isWailsAvailable() ? app().ListFixes() : Promise.resolve([]);
export const runFix = (id: string) => app().RunFix(id);

export const listLegacyPanels = (): Promise<LegacyPanel[]> =>
  isWailsAvailable() ? app().ListLegacyPanels() : Promise.resolve([]);
export const openLegacyPanel = (id: string) => app().OpenLegacyPanel(id);
export const enableRemoteAccess = () => app().EnableRemoteAccess();

/** Subscribes to streamed Optimize job output (installs, fixes, features). */
export const onOptimizeEvent = (handler: (j: OptimizeJob) => void): (() => void) => {
  if (!window.runtime) return () => {};
  return window.runtime.EventsOn("optimize:event", (...data: unknown[]) =>
    handler(data[0] as OptimizeJob),
  );
};

/** Subscribes to Optimize job completion (install batch, fix, feature install). */
export const onOptimizeComplete = (handler: (c: OptimizeComplete) => void): (() => void) => {
  if (!window.runtime) return () => {};
  return window.runtime.EventsOn("optimize:complete", (...data: unknown[]) =>
    handler(data[0] as OptimizeComplete),
  );
};

const mockDeviceProfile: DeviceProfile = { kind: "unknown", hasBattery: false, chassisType: 0 };

// --------------------------------------------------------------------------
// Browser Memory Diagnostic.
// --------------------------------------------------------------------------

export const scanBrowserMemory = (): Promise<BrowserMemoryReport> =>
  isWailsAvailable() ? app().ScanBrowserMemory() : Promise.resolve(mockBrowserMemoryReport);

export const copyDiagnosticReport = (text: string) => app().CopyDiagnosticReport(text);
export const exportBrowserMemoryReport = (text: string): Promise<string> =>
  app().ExportBrowserMemoryReport(text);

export const openTaskManager = () => app().OpenTaskManager();
export const openChromePerformanceSettings = () => app().OpenChromePerformanceSettings();
export const openEdgePerformanceSettings = () => app().OpenEdgePerformanceSettings();
export const openChromeExtensions = () => app().OpenChromeExtensions();
export const openEdgeExtensions = () => app().OpenEdgeExtensions();

const mockBrowserMemoryReport: BrowserMemoryReport = {
  generatedAt: new Date().toISOString(),
  system: { installedBytes: 0, visibleBytes: 0, usedBytes: 0, availableBytes: 0, usedPercent: 0 },
  browsers: [],
  combinedBrowserBytes: 0,
  combinedBrowserPercent: 0,
  status: "Normal",
  statusReason: "Running in browser preview — no backend to scan.",
};

// --------------------------------------------------------------------------
// Browser-only fallbacks, so UI work does not require a full Wails build.
// --------------------------------------------------------------------------

const mockEnvironment: Environment = {
  toolkit: { name: "Drishti Toolkit", version: "dev (browser)", schema: 1, portable: true },
  host: {
    computerName: "PREVIEW-PC",
    domain: "",
    collectedBy: "preview",
    elevated: false,
    bootTime: "0001-01-01T00:00:00Z",
    osCaption: "Windows 11 Pro",
    osBuild: "22631",
  },
  dataDir: "(browser preview)",
  logPath: "",
  ready: false,
  warnings: [
    "Running in browser preview. Start the app with `wails dev` to talk to the real backend.",
  ],
};

const mockModules: Module[] = [
  {
    id: "Hardware",
    name: "Hardware and firmware",
    description:
      "System, board, BIOS, CPU, GPU, memory, disk inventory with health and driver checks.",
    category: "diagnostics",
    requiresAdmin: false,
    mutating: false,
    winPeSafe: true,
    defaultOn: true,
    estimatedSeconds: 45,
    implemented: true,
  },
];
