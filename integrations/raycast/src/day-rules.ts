// Which day things fall on, worked out from the real clock. dian rewrites its
// snapshot only when something changes, so the file's first day is often not
// today. No Raycast imports here: `npm test` runs these rules on their own.
import type { DianDay, DianEntry, DianSnapshot } from "./dian";

export function localDayKey(date = new Date()): string {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, "0");
  const day = String(date.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

export function addDays(key: string, count: number): string {
  // Noon, so a clock change never lands on the wrong day.
  const date = new Date(`${key}T12:00:00`);
  date.setDate(date.getDate() + count);
  return localDayKey(date);
}

/** Placement is the deadline: an open task whose day has passed is overdue. */
export function isOverdue(
  entry: { kind: string; state?: string; due?: string },
  today = localDayKey(),
): boolean {
  return (
    entry.kind === "task" &&
    entry.state === "open" &&
    entry.due !== undefined &&
    localDayKey(new Date(entry.due)) < today
  );
}

/**
 * Everything overdue on the real today: dian's own list, plus the tasks whose
 * day passed since it was written. Never capped. Latest missed first, as in
 * the app.
 */
export function overdueAsOf(
  snapshot: DianSnapshot,
  today = localDayKey(),
): DianEntry[] {
  const found = new Map(snapshot.overdue.map((entry) => [entry.id, entry]));
  const others = [
    ...snapshot.days.flatMap((day) => [
      ...day.entries,
      ...(day.openTasks ?? []),
    ]),
    ...(snapshot.periods ?? []).flatMap((period) =>
      period.days.flatMap((day) => day.entries),
    ),
  ];
  for (const entry of others) {
    if (!found.has(entry.id) && isOverdue(entry, today))
      found.set(entry.id, entry);
  }
  return [...found.values()].sort(
    (a, b) => Date.parse(b.due ?? "") - Date.parse(a.due ?? "") || 0,
  );
}

/** The seven days from the real today that the snapshot knows about. */
export function comingWeek(
  snapshot: DianSnapshot,
  today = localDayKey(),
): DianDay[] {
  const last = addDays(today, 6);
  return snapshot.days.filter((day) => day.day >= today && day.day <= last);
}

/** The last day dian knows about, when that is before the week's end. */
export function weekEndsEarly(
  snapshot: DianSnapshot,
  today = localDayKey(),
): string | undefined {
  return snapshot.horizonEnd < addDays(today, 6)
    ? snapshot.horizonEnd
    : undefined;
}

/** "9:05 AM" for today, "19 Dec" for any other day. */
export function ageLabel(generatedAt: string, now = new Date()): string {
  const date = new Date(generatedAt);
  return localDayKey(date) === localDayKey(now)
    ? new Intl.DateTimeFormat(undefined, {
        hour: "numeric",
        minute: "2-digit",
      }).format(date)
    : new Intl.DateTimeFormat("en-GB", {
        day: "numeric",
        month: "short",
      }).format(date);
}
