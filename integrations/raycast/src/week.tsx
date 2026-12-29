import { Color, Icon, List } from "@raycast/api";
import { comingWeek, weekEndsEarly } from "./day-rules";
import { dayLabel, timeLabel } from "./dian";
import { DianListActions, StaleNotice, sectionNote } from "./shared-actions";
import { useSnapshot } from "./use-snapshot";

export default function Command() {
  const { snapshot, error, isLoading, freshness, asOf, refresh } =
    useSnapshot();
  const week = snapshot ? comingWeek(snapshot) : [];
  const knownUntil = snapshot ? weekEndsEarly(snapshot) : undefined;
  const days = week.map((day) => ({
    ...day,
    entries: day.entries.filter(
      (entry) =>
        entry.state === "open" &&
        (entry.kind === "task" || entry.kind === "event"),
    ),
  }));
  const count = days.reduce((total, day) => total + day.entries.length, 0);

  return (
    <List
      isLoading={isLoading}
      searchBarPlaceholder="Search the coming week"
      navigationTitle={asOf ? `Coming Week · ${asOf}` : "Coming Week"}
    >
      {error ? (
        <List.EmptyView
          icon={Icon.ExclamationMark}
          title="The coming week isn’t available yet"
          description={error}
        />
      ) : null}

      <StaleNotice
        freshness={freshness}
        asOf={asOf}
        refresh={refresh}
        knownUntil={knownUntil}
      />

      {days.map((day) =>
        day.entries.length ? (
          <List.Section
            key={day.day}
            title={dayLabel(day.day, true)}
            subtitle={sectionNote(day.entries.length, asOf)}
          >
            {day.entries.map((entry) => (
              <List.Item
                key={entry.id}
                icon={{
                  source:
                    entry.kind === "event" ? Icon.Circle : Icon.CheckCircle,
                  tintColor:
                    entry.kind === "event" ? Color.Red : Color.PrimaryText,
                }}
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
                    destination="week"
                    refresh={refresh}
                    entry={entry}
                    commands={snapshot?.commands}
                  />
                }
              />
            ))}
          </List.Section>
        ) : null,
      )}

      {snapshot &&
      !isLoading &&
      freshness === "live" &&
      !knownUntil &&
      count === 0 ? (
        <List.EmptyView
          icon={Icon.Calendar}
          title="Nothing due in the coming week"
        />
      ) : null}
    </List>
  );
}
