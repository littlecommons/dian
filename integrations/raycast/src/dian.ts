import { homedir } from "node:os";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import { readFile } from "node:fs/promises";
import { execFile } from "node:child_process";
import { promisify } from "node:util";

const run = promisify(execFile);

export type DianEntry = {
  id: string;
  title: string;
  detail: string;
  kind: "task" | "event" | "note";
  state: string;
  home: string;
  due?: string;
  startMinute?: number;
  durationMinutes?: number;
};

export type DianProject = {
  id: string;
  title: string;
  state: string;
  start?: string;
  due?: string;
  completion: number;
};

export type DianDay = {
  day: string;
  entries: DianEntry[];
  projects: DianProject[];
  openTasks?: DianEntry[];
};

export type DianSnapshot = {
  schema: number;
  generatedAt: string;
  horizonStart: string;
  horizonEnd: string;
  defaultCatchKind: "task" | "event" | "note";
  overdue: DianEntry[];
  days: DianDay[];
  periods?: { days: { day: string; entries: DianEntry[] }[] }[];
  /** What this build of dian can do to one entry; missing on older builds. */
  commands?: string[];
};

const folder = join(
  homedir(),
  "Library",
  "Containers",
  "com.may.dian",
  "Data",
  "Library",
  "Application Support",
  "Raycast",
);
export const snapshotPath = join(folder, "today.json");
export const searchPath = join(folder, "search.json");
const resultsPath = join(folder, "command-results.json");

export type DianSearchItem = {
  id: string;
  kind: "note" | "task" | "event" | "project";
  title: string;
  content: string;
  subtitle: string;
  destination: string;
  state?: string;
  due?: string;
  startMinute?: number;
};

export type DianSearchSnapshot = {
  schema: number;
  generatedAt: string;
  commands?: string[];
  items: DianSearchItem[];
};

export async function readSnapshot(): Promise<DianSnapshot> {
  const data = await readFile(snapshotPath, "utf8");
  const snapshot = JSON.parse(data) as DianSnapshot;
  // Schema 2 only added to schema 1; both read the same here.
  if (![1, 2].includes(snapshot.schema) || !Array.isArray(snapshot.days)) {
    throw new Error("This dian snapshot needs a newer Raycast extension.");
  }
  return snapshot;
}

export async function readSearchSnapshot(): Promise<DianSearchSnapshot> {
  const data = await readFile(searchPath, "utf8");
  const snapshot = JSON.parse(data) as DianSearchSnapshot;
  if (snapshot.schema !== 1 || !Array.isArray(snapshot.items)) {
    throw new Error("This dian search index needs a newer Raycast extension.");
  }
  return snapshot;
}

export function dianURL(
  command: string,
  values: Record<string, string | undefined> = {},
): string {
  const url = new URL(`dian://${command}`);
  for (const [key, value] of Object.entries(values)) {
    if (value !== undefined && value !== "") url.searchParams.set(key, value);
  }
  return url.toString();
}

export async function launchDian(
  command: string,
  background = false,
): Promise<void> {
  const args = background ? ["-g", dianURL(command)] : [dianURL(command)];
  await run("/usr/bin/open", args);
}

export async function openDianRef(ref: string): Promise<void> {
  await run("/usr/bin/open", [dianURL("open", { ref })]);
}

export async function sendCapture(
  values: Record<string, string | undefined>,
): Promise<void> {
  const args = ["-g", dianURL("capture", values)];
  await run("/usr/bin/open", args);
}

/** Asking doesn't launch dian. */
export async function isDianRunning(): Promise<boolean> {
  const { stdout } = await run("/usr/bin/osascript", [
    "-e",
    'application id "com.may.dian" is running',
  ]);
  return stdout.trim() === "true";
}

/** Start dian behind whatever is in front, so it writes a new snapshot. */
export async function openDianQuietly(): Promise<void> {
  await run("/usr/bin/open", ["-g", "-b", "com.may.dian"]);
}

export type EntryCommand = "complete" | "strike" | "details";

/**
 * Ask dian to act on one entry and wait for its own answer. A link has no
 * reply, so dian writes the outcome beside its snapshot. `undefined` means it
 * never answered, which is not the same as it having worked.
 */
export async function sendEntryCommand(
  command: EntryCommand,
  id: string,
): Promise<string | undefined> {
  const wasRunning = await isDianRunning();
  const request = randomUUID();
  const url = dianURL(command, { id, request });
  await run("/usr/bin/open", command === "details" ? [url] : ["-g", url]);

  const deadline = Date.now() + (wasRunning ? 8_000 : 20_000);
  while (Date.now() < deadline) {
    await new Promise((resolve) => setTimeout(resolve, 200));
    try {
      const log = JSON.parse(await readFile(resultsPath, "utf8")) as {
        results: { request: string; outcome: string }[];
      };
      const answer = log.results.find((result) => result.request === request);
      if (answer) return answer.outcome;
    } catch {
      // Not written yet.
    }
  }
  return undefined;
}

export function dayLabel(key: string, long = false): string {
  const date = new Date(`${key}T12:00:00`);
  return new Intl.DateTimeFormat(undefined, {
    weekday: long ? "long" : "short",
    month: "short",
    day: "numeric",
  }).format(date);
}

export function timeLabel(
  minutes?: number,
  duration?: number,
): string | undefined {
  if (minutes === undefined) return undefined;
  const date = new Date();
  date.setHours(Math.floor(minutes / 60), minutes % 60, 0, 0);
  const start = new Intl.DateTimeFormat(undefined, {
    hour: "numeric",
    minute: "2-digit",
  }).format(date);
  if (!duration) return start;
  const end = new Date(date.getTime() + duration * 60_000);
  return `${start}–${new Intl.DateTimeFormat(undefined, { hour: "numeric", minute: "2-digit" }).format(end)}`;
}
