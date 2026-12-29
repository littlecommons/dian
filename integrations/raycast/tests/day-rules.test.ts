import assert from "node:assert/strict";
import { test } from "node:test";
import {
  addDays,
  ageLabel,
  comingWeek,
  isOverdue,
  localDayKey,
  overdueAsOf,
  weekEndsEarly,
} from "../src/day-rules.ts";

const due = (key: string) => new Date(`${key}T00:00:00`).toISOString();
const task = (id: string, day: string, state = "open", kind = "task") => ({
  id,
  title: id,
  detail: "",
  kind: kind as "task",
  state,
  home: day,
  due: due(day),
});

// Written on 19 December, read on the 28th, as happened.
const first = "2026-12-19";
const today = "2026-12-28";
const snapshot = {
  schema: 2,
  generatedAt: "2026-12-19T07:30:01Z",
  horizonStart: first,
  horizonEnd: addDays(first, 13),
  defaultCatchKind: "task" as const,
  overdue: [task("old", "2026-12-10")],
  days: Array.from({ length: 14 }, (_, n) => {
    const day = addDays(first, n);
    return {
      day,
      projects: [],
      entries: [
        task(`t-${day}`, day),
        task(`done-${day}`, day, "done"),
        task(`e-${day}`, day, "open", "event"),
      ],
      openTasks: [task("week-task", "2026-12-27")],
    };
  }),
};

test("the coming week starts today, not on the file's first day", () => {
  const days = comingWeek(snapshot, today).map((day) => day.day);
  assert.equal(days[0], today);
  assert.equal(days.length, 5);
  assert.equal(weekEndsEarly(snapshot, today), "2027-01-01");
  assert.equal(weekEndsEarly(snapshot, first), undefined);
});

test("nothing is known once today is past the file's last day", () => {
  assert.deepEqual(comingWeek(snapshot, "2027-01-05"), []);
});

test("tasks whose day passed since the file was written are overdue", () => {
  const ids = overdueAsOf(snapshot, today).map((entry) => entry.id);
  // 9 passed days, the week's task once, and dian's own.
  assert.equal(ids.length, 11);
  assert.equal(new Set(ids).size, ids.length);
  assert.ok(ids.includes("week-task"));
  assert.equal(ids.at(-1), "old");
  assert.ok(!ids.some((id) => id.startsWith("done") || id.startsWith("e-")));
  assert.ok(!ids.includes(`t-${today}`));
});

test("a fresh file adds nothing to dian's own overdue list", () => {
  assert.deepEqual(
    overdueAsOf(snapshot, first).map((entry) => entry.id),
    ["old"],
  );
});

test("the overdue list is never capped", () => {
  const many = Array.from({ length: 900 }, (_, n) => task(`o${n}`, first));
  assert.equal(
    overdueAsOf({ ...snapshot, overdue: many }, today).length,
    911 - 1,
  );
});

test("a task due today is not overdue, an undated one never is", () => {
  assert.equal(isOverdue(task("a", today), today), false);
  assert.equal(isOverdue({ kind: "task", state: "open" }, today), false);
});

test("age is a time today and a date otherwise", () => {
  const now = new Date("2026-12-28T15:00:00");
  assert.equal(
    ageLabel(new Date("2026-12-19T12:00:00").toISOString(), now),
    "19 Dec",
  );
  assert.match(
    ageLabel(new Date("2026-12-28T09:05:00").toISOString(), now),
    /9:05|09:05/,
  );
  assert.equal(localDayKey(now), today);
});
