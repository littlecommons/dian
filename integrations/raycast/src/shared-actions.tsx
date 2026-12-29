import {
  Action,
  ActionPanel,
  closeMainWindow,
  Color,
  Icon,
  Keyboard,
  List,
  showHUD,
  showToast,
  Toast,
} from "@raycast/api";
import { isOverdue } from "./day-rules";
import { dayLabel, EntryCommand, launchDian, sendEntryCommand } from "./dian";
import type { Freshness } from "./use-dian-file";

type ActionableEntry = {
  id: string;
  title: string;
  kind: string;
  state?: string;
  due?: string;
};

type Refresh = () => Promise<void>;

/** What dian said no to, in its own words. */
const refusals: Record<string, string> = {
  overdue: "Overdue: migrate it first in dian",
  notATask: "Only tasks can be completed",
  alreadyClosed: "It was already done or struck",
  moved: "It has moved to another page",
  external: "It belongs to Apple Calendar or Reminders",
  missing: "It’s no longer in dian",
  busy: "Finish what’s open in dian first",
};

async function perform(
  command: EntryCommand,
  entry: ActionableEntry,
  refresh: Refresh,
) {
  const toast = await showToast({
    style: Toast.Style.Animated,
    title: command === "details" ? "Opening in dian…" : "Asking dian…",
  });
  try {
    const outcome = await sendEntryCommand(command, entry.id);
    if (outcome === "opened") {
      await toast.hide();
      await closeMainWindow();
      return;
    }
    if (outcome === "completed" || outcome === "struck") {
      toast.style = Toast.Style.Success;
      toast.title = outcome === "completed" ? "Completed" : "Struck";
      toast.message = entry.title;
    } else {
      toast.style = Toast.Style.Failure;
      toast.title = outcome
        ? (refusals[outcome] ?? "dian didn’t accept that")
        : "dian didn’t answer";
      toast.message = outcome ? entry.title : "Check the entry in dian.";
    }
    await refresh();
  } catch (error) {
    toast.style = Toast.Style.Failure;
    toast.title = "Couldn’t reach dian";
    toast.message = error instanceof Error ? error.message : String(error);
  }
}

/**
 * Details, Complete and Strike for one entry. There is deliberately no bulk
 * form, and dian applies its own rules: these only avoid offering what it
 * would refuse. Older builds ignore the links, so they get an explanation.
 */
export function EntryActions({
  entry,
  commands,
  refresh,
}: {
  entry: ActionableEntry;
  commands?: string[];
  refresh: Refresh;
}) {
  if (!commands?.length) {
    return (
      <ActionPanel.Section title="Entry">
        <Action
          title="Complete or Strike Needs a Newer Dian"
          icon={Icon.Info}
          onAction={() =>
            showToast({
              style: Toast.Style.Failure,
              title: "Update dian on this Mac first",
              message: "This version can’t complete or strike from Raycast.",
            })
          }
        />
      </ActionPanel.Section>
    );
  }
  const isOpen = entry.state === "open";
  return (
    <ActionPanel.Section title="Entry">
      {commands.includes("details") ? (
        <Action
          title="Open Details in Dian"
          icon={Icon.Sidebar}
          shortcut={Keyboard.Shortcut.Common.Open}
          onAction={() => perform("details", entry, refresh)}
        />
      ) : null}
      {isOpen && entry.kind === "task" && commands.includes("complete") ? (
        isOverdue(entry) ? (
          <Action
            title="Complete: Migrate It First"
            icon={Icon.ExclamationMark}
            shortcut={{ modifiers: ["cmd"], key: "d" }}
            onAction={() =>
              showToast({
                style: Toast.Style.Failure,
                title: refusals.overdue,
                message: entry.title,
                primaryAction: {
                  title: "Open Details in Dian",
                  onAction: () => void perform("details", entry, refresh),
                },
              })
            }
          />
        ) : (
          <Action
            title="Complete"
            icon={Icon.CheckCircle}
            shortcut={{ modifiers: ["cmd"], key: "d" }}
            onAction={() => perform("complete", entry, refresh)}
          />
        )
      ) : null}
      {isOpen && commands.includes("strike") ? (
        <Action
          title="Strike"
          icon={Icon.Minus}
          shortcut={{ modifiers: ["ctrl"], key: "x" }}
          onAction={() => perform("strike", entry, refresh)}
        />
      ) : null}
    </ActionPanel.Section>
  );
}

export function DianListActions({
  destination,
  refresh,
  entry,
  commands,
}: {
  destination: "today" | "week";
  refresh: Refresh;
  entry?: ActionableEntry;
  commands?: string[];
}) {
  const label =
    destination === "today" ? "Open Today in Dian" : "Open This Week in Dian";
  return (
    <ActionPanel>
      <Action
        title={label}
        icon={Icon.ArrowRight}
        onAction={async () => launchDian(destination)}
      />
      {entry ? (
        <EntryActions entry={entry} commands={commands} refresh={refresh} />
      ) : null}
      <Action
        title="Refresh"
        icon={Icon.ArrowClockwise}
        shortcut={Keyboard.Shortcut.Common.Refresh}
        onAction={refresh}
      />
    </ActionPanel>
  );
}

/** "4 · as of 19 Dec": the age stays beside every count while it's old. */
export function sectionNote(count?: number, asOf?: string): string | undefined {
  return (
    [count === undefined ? undefined : String(count), asOf]
      .filter(Boolean)
      .join(" · ") || undefined
  );
}

/**
 * A first row that says the list is old, and until when dian knows. Shown
 * once refreshing has failed, not while it's still trying, so rows don't
 * jump under the cursor (the section notes and title say it meanwhile).
 */
export function StaleNotice({
  freshness,
  asOf,
  refresh,
  knownUntil,
}: {
  freshness: Freshness;
  asOf?: string;
  refresh: Refresh;
  knownUntil?: string;
}) {
  const isStale = freshness === "stale" && asOf;
  const endsEarly = freshness === "live" && knownUntil;
  if (!isStale && !endsEarly) return null;
  const end = knownUntil ? `it ends on ${dayLabel(knownUntil)}` : undefined;
  return (
    <List.Item
      icon={{ source: Icon.Clock, tintColor: Color.Orange }}
      title={
        isStale ? `This list is ${asOf}` : "dian hasn’t planned this far yet"
      }
      subtitle={
        isStale
          ? ["dian hasn’t refreshed it", end].filter(Boolean).join("; ")
          : `${end}. Reopen dian to extend it`
      }
      actions={<DianListActions destination="today" refresh={refresh} />}
    />
  );
}

export async function openDestination(destination: "today" | "week") {
  await launchDian(destination);
  await showHUD(
    destination === "today"
      ? "Opening Today in dian"
      : "Opening this week in dian",
  );
}
