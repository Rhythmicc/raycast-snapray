import { getPreferenceValues } from "@raycast/api";
import { execFile } from "child_process";
import fs from "fs";
import os from "os";
import path from "path";
import { promisify } from "util";

const execFileAsync = promisify(execFile);

export interface ExtensionPreferences {
  saveDirectory?: string;
  imageFormat?: string;
  recordingFps?: string;
  enableElementSnap?: boolean;
  autoRoundedCorners?: boolean;
  revealInFinderAfterSave?: boolean;
  copyPathAfterRecord?: boolean;
}

export interface HelperStatus {
  installed: boolean;
  screenRecording: boolean;
  accessibility: boolean;
  appPath: string;
  version: string;
  updatedAt?: string;
}

export interface HistoryItem {
  id: string;
  type: "image" | "video";
  action: "copy" | "save" | "record";
  filePath: string;
  thumbnailPath?: string;
  width: number;
  height: number;
  durationSeconds?: number;
  createdAt: string;
}

export const SUPPORT_DIR = path.join(
  os.homedir(),
  "Library",
  "Application Support",
  "SnapRay",
);
export const HELPER_APP_PATH = path.join(SUPPORT_DIR, "SnapRayHelper.app");
export const HELPER_BIN_PATH = path.join(
  HELPER_APP_PATH,
  "Contents",
  "MacOS",
  "SnapRayHelper",
);
export const CONFIG_FILE_PATH = path.join(SUPPORT_DIR, "config.json");
export const HISTORY_FILE_PATH = path.join(SUPPORT_DIR, "history.json");
export const STATUS_FILE_PATH = path.join(SUPPORT_DIR, "status.json");

export function ensureSupportDir(): void {
  if (!fs.existsSync(SUPPORT_DIR)) {
    fs.mkdirSync(SUPPORT_DIR, { recursive: true });
  }
}

export function isHelperInstalled(): boolean {
  return fs.existsSync(HELPER_BIN_PATH);
}

export function syncPreferencesToConfig(): void {
  ensureSupportDir();
  const prefs = getPreferenceValues<ExtensionPreferences>();
  const config = {
    saveDir:
      (prefs.saveDirectory || "~/Pictures/SnapRay").trim() ||
      "~/Pictures/SnapRay",
    imageFormat: prefs.imageFormat === "jpeg" ? "jpeg" : "png",
    jpegQuality: 0.92,
    recordingFps: prefs.recordingFps === "60" ? 60 : 30,
    enableElementSnap: prefs.enableElementSnap ?? true,
    autoRoundedCorners: prefs.autoRoundedCorners ?? true,
    revealInFinderAfterSave: prefs.revealInFinderAfterSave ?? false,
    copyPathAfterRecord: prefs.copyPathAfterRecord ?? true,
  };
  fs.writeFileSync(CONFIG_FILE_PATH, JSON.stringify(config, null, 2), "utf8");
}

export async function openHelperUrl(
  url: string,
  background = false,
): Promise<void> {
  if (isHelperInstalled()) {
    const args = background
      ? ["-g", "-a", HELPER_APP_PATH, url]
      : ["-a", HELPER_APP_PATH, url];
    await execFileAsync("open", args);
  } else {
    const args = background ? ["-g", url] : [url];
    await execFileAsync("open", args);
  }
}

export async function resetHelperPermissions(): Promise<void> {
  try {
    await execFileAsync("pkill", ["-x", "SnapRayHelper"]);
  } catch {
    // Helper wasn't running
  }
  await sleep(200);
  try {
    await execFileAsync("/usr/bin/tccutil", [
      "reset",
      "ScreenCapture",
      "com.snapray.helper",
    ]);
  } catch {
    // Ignore if entry did not exist
  }
  try {
    await execFileAsync("/usr/bin/tccutil", [
      "reset",
      "Accessibility",
      "com.snapray.helper",
    ]);
  } catch {
    // Ignore if entry did not exist
  }
}

function readPersistedStatus(): HelperStatus | null {
  if (!fs.existsSync(STATUS_FILE_PATH)) {
    return null;
  }
  try {
    const parsed = JSON.parse(
      fs.readFileSync(STATUS_FILE_PATH, "utf8"),
    ) as Partial<HelperStatus>;
    return {
      installed: true,
      screenRecording: Boolean(parsed.screenRecording),
      accessibility: Boolean(parsed.accessibility),
      appPath: parsed.appPath || HELPER_APP_PATH,
      version: parsed.version || "1.0.0",
      updatedAt: parsed.updatedAt,
    };
  } catch {
    return null;
  }
}

export async function getHelperStatus(): Promise<HelperStatus> {
  if (!isHelperInstalled()) {
    return {
      installed: false,
      screenRecording: false,
      accessibility: false,
      appPath: HELPER_APP_PATH,
      version: "Not Built",
    };
  }

  // Query live status via LaunchServices-launched SnapRayHelper.app so TCC reflects
  // SnapRayHelper's own bundle identity (not Raycast's child-process TCC context).
  const prevMtime = fs.existsSync(STATUS_FILE_PATH)
    ? fs.statSync(STATUS_FILE_PATH).mtimeMs
    : 0;

  try {
    await openHelperUrl("snapray://refresh-status", true);
    for (let i = 0; i < 10; i++) {
      await sleep(120);
      if (fs.existsSync(STATUS_FILE_PATH)) {
        const nextMtime = fs.statSync(STATUS_FILE_PATH).mtimeMs;
        if (nextMtime > prevMtime) {
          const fresh = readPersistedStatus();
          if (fresh) return fresh;
        }
      }
    }
  } catch {
    // Fall back to persisted status below
  }

  return (
    readPersistedStatus() ?? {
      installed: true,
      screenRecording: false,
      accessibility: false,
      appPath: HELPER_APP_PATH,
      version: "1.0.0",
    }
  );
}

export function loadHistory(): HistoryItem[] {
  if (!fs.existsSync(HISTORY_FILE_PATH)) {
    return [];
  }
  try {
    const raw = fs.readFileSync(HISTORY_FILE_PATH, "utf8");
    const parsed = JSON.parse(raw) as HistoryItem[];
    if (!Array.isArray(parsed)) return [];
    return parsed.filter(
      (item) =>
        typeof item.filePath === "string" && fs.existsSync(item.filePath),
    );
  } catch {
    return [];
  }
}

export function removeHistoryItem(id: string): HistoryItem[] {
  const existing = loadHistory();
  const next = existing.filter((item) => item.id !== id);
  ensureSupportDir();
  fs.writeFileSync(HISTORY_FILE_PATH, JSON.stringify(next, null, 2), "utf8");
  return next;
}

export function clearHistory(): void {
  ensureSupportDir();
  fs.writeFileSync(HISTORY_FILE_PATH, "[]", "utf8");
}

export function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

export function formatDuration(seconds?: number): string {
  if (seconds === undefined || Number.isNaN(seconds)) return "";
  const rounded = Math.max(1, Math.round(seconds));
  const mins = Math.floor(rounded / 60);
  const secs = rounded % 60;
  return mins > 0 ? `${mins}m ${secs}s` : `${secs}s`;
}

export function formatTimestamp(iso: string): string {
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return iso;
  return date.toLocaleString(undefined, {
    month: "short",
    day: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });
}
