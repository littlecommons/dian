import { Color, Icon, List } from "@raycast/api";
import { localDayKey, overdueAsOf } from "./day-rules";
import { DianEntry, timeLabel } from "./dian";
import { DianListActions, StaleNotice, sectionNote } from "./shared-actions";
import { useSnapshot } from "./use-snapshot";

function entryIcon(entry: DianEntry) {
  if (entry.kind === "event")
    return { source: Icon.Circle, tintColor: Color.Red };
  if (entry.kind === "note")
    return { source: Icon.Minus, tintColor: Color.SecondaryText };
  return { source: Icon.Circle, tintColor: Color.PrimaryText };
}

export default function Command() {
  const { snapshot, error, isLoading, freshness, asOf, refresh } =
    useSnapshot();
  const today = snapshot?.days.find((day) => day.day === localDayKey());
  const overdue = snapshot ? overdueAsOf(snapshot) : [];
  const entries = (today?.entries ?? []).filter(
    (entry) => entry.state === "open",
  );
  const projects = today?.projects ?? [];
  const commands = snapshot?.commands;

  return (
    <List
      isLoading={isLoading}
      searchBarPlaceholder="Search today"
      navigationTitle={asOf ? `Today · ${asOf}` : "Today"}
    >
      {error ? (
        <List.EmptyView
          icon={Icon.ExclamationMark}
          title="Today isn’t available yet"
          description={error}
        />
      ) : null}

      <StaleNotice
        freshness={freshness}
        asOf={asOf}
        refresh={refresh}
        knownUntil={today ? undefined : snapshot?.horizonEnd}
      />

      {overdue.length ? (
        <List.Section
          title="Overdue"
          subtitle={sectionNote(overdue.length, asOf)}
        >
          {overdue.map((entry) => (
            <List.Item
              key={entry.id}
              icon={{ source: Icon.ExclamationMark, tintColor: Color.Red }}
              title={entry.title}
              subtitle={entry.home}
              accessories={[entry.due ? { date: new Date(entry.due) } : {}]}
              actions={
                <DianListActions
                  destination="today"
                  refresh={refresh}
                  entry={entry}
                  commands={commands}
                />
              }
            />
          ))}
        </List.Section>
      ) : null}

      {entries.length ? (
        <List.Section
          title="Today"
          subtitle={sectionNote(entries.length, asOf)}
        >
          {entries.map((entry) => (
            <List.Item
              key={entry.id}
              icon={entryIcon(entry)}
              title={entry.title}
              subtitle={entry.detail || entry.home}
              accessories={
                timeLabel(entry.startMinute, entry.durationMinutes)
                  ? [
                      {
                        text: timeLabel(
                          entry.startMinute,
                          entry.durationMinutes,
                        ),
                      },
                    ]
                  : []
              }
              actions={
                <DianListActions
                  destination="today"
                  refresh={refresh}
                  entry={entry}
                  commands={commands}
                />
              }
            />
          ))}
        </List.Section>
      ) : null}

      {projects.length ? (
        <List.Section
          title="Open projects"
          subtitle={sectionNote(projects.length, asOf)}
        >
          {projects.map((project) => (
            <List.Item
              key={project.id}
              icon={{ source: Icon.Flag, tintColor: Color.Red }}
              title={project.title}
              subtitle={project.state}
              accessories={[
                { text: `${Math.round(project.completion * 100)}%` },
              ]}
              actions={
                <DianListActions destination="today" refresh={refresh} />
              }
            />
          ))}
        </List.Section>
      ) : null}

      {snapshot &&
      today &&
      !isLoading &&
      freshness === "live" &&
      !overdue.length &&
      !entries.length &&
      !projects.length ? (
        <List.EmptyView icon={Icon.CheckCircle} title="Nothing owed today" />
      ) : null}
    </List>
  );
}
