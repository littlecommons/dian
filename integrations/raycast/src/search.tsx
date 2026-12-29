import { Action, ActionPanel, Color, Icon, List } from "@raycast/api";
import { useMemo, useState } from "react";
import {
  DianSearchItem,
  DianSearchSnapshot,
  openDianRef,
  readSearchSnapshot,
  searchPath,
} from "./dian";
import { EntryActions, StaleNotice, sectionNote } from "./shared-actions";
import { useDianFile } from "./use-dian-file";

type IndexedItem = DianSearchItem & {
  normalizedTitle: string;
  normalizedContent: string;
};

function normalize(value: string) {
  return value
    .normalize("NFKD")
    .replace(/\p{Diacritic}/gu, "")
    .toLocaleLowerCase();
}

function score(item: IndexedItem, terms: string[]) {
  if (
    !terms.every(
      (term) =>
        item.normalizedTitle.includes(term) ||
        item.normalizedContent.includes(term),
    )
  )
    return -1;
  return terms.reduce((total, term) => {
    if (item.normalizedTitle === term) return total + 1_000;
    if (item.normalizedTitle.startsWith(term)) return total + 250;
    if (item.normalizedTitle.includes(term)) return total + 100;
    return total + 10;
  }, 0);
}

function snippet(item: DianSearchItem, query: string) {
  if (!item.content) return item.subtitle;
  const compact = item.content.replace(/\s+/g, " ").trim();
  const firstTerm = normalize(query).split(/\s+/).find(Boolean);
  const offset = firstTerm ? normalize(compact).indexOf(firstTerm) : 0;
  const start = Math.max(0, offset - 45);
  const value = compact.slice(start, start + 150);
  return `${start > 0 ? "…" : ""}${value}${start + 150 < compact.length ? "…" : ""}`;
}

function icon(item: DianSearchItem) {
  switch (item.kind) {
    case "note":
      return { source: Icon.Document, tintColor: Color.SecondaryText };
    case "event":
      return { source: Icon.Circle, tintColor: Color.Red };
    case "project":
      return { source: Icon.Flag, tintColor: Color.Red };
    default:
      return { source: Icon.CheckCircle, tintColor: Color.PrimaryText };
  }
}

export default function Command() {
  const [query, setQuery] = useState("");
  const { data, error, isLoading, freshness, asOf, refresh } =
    useDianFile<DianSearchSnapshot>(searchPath, readSearchSnapshot);
  const items = useMemo<IndexedItem[]>(
    () =>
      (data?.items ?? []).map((item) => ({
        ...item,
        normalizedTitle: normalize(item.title),
        normalizedContent: normalize(`${item.content} ${item.subtitle}`),
      })),
    [data],
  );

  const results = useMemo(() => {
    const terms = normalize(query).split(/\s+/).filter(Boolean);
    if (!terms.length) return items.slice(0, 100);
    return items
      .map((item) => ({ item, score: score(item, terms) }))
      .filter((result) => result.score >= 0)
      .sort(
        (a, b) =>
          b.score - a.score ||
          a.item.title.localeCompare(b.item.title, undefined, {
            numeric: true,
          }),
      )
      .slice(0, 150)
      .map((result) => result.item);
  }, [items, query]);

  return (
    <List
      isLoading={isLoading}
      filtering={false}
      onSearchTextChange={setQuery}
      throttle
      searchBarPlaceholder="Search notes, tasks, events, projects…"
      navigationTitle={asOf ? `Search dian · ${asOf}` : "Search dian"}
    >
      {error ? (
        <List.EmptyView
          icon={Icon.ExclamationMark}
          title="Search isn’t available yet"
          description={error}
        />
      ) : null}
      {!error && !isLoading && results.length === 0 ? (
        <List.EmptyView
          icon={Icon.MagnifyingGlass}
          title="No results"
          description={asOf ? `Searched dian ${asOf}.` : undefined}
        />
      ) : null}
      {query ? null : (
        <StaleNotice freshness={freshness} asOf={asOf} refresh={refresh} />
      )}
      <List.Section
        title={query ? "Results" : "Everything"}
        subtitle={sectionNote(undefined, asOf)}
      >
        {results.map((item) => (
          <List.Item
            key={item.id}
            icon={icon(item)}
            title={item.title}
            subtitle={snippet(item, query)}
            accessories={[
              { tag: item.kind },
              ...(item.state ? [{ text: item.state }] : []),
            ]}
            actions={
              <ActionPanel>
                <Action
                  title="Open in Dian"
                  icon={Icon.ArrowRight}
                  onAction={() => openDianRef(item.destination)}
                />
                {item.id.startsWith("entry:") ? (
                  <EntryActions
                    entry={{ ...item, id: item.id.slice("entry:".length) }}
                    commands={data?.commands}
                    refresh={refresh}
                  />
                ) : null}
              </ActionPanel>
            }
          />
        ))}
      </List.Section>
    </List>
  );
}
