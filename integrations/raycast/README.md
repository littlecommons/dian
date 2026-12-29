# dian for Raycast

This is a local Raycast extension, not in the Raycast Store, for the production/TestFlight Mac
build of dian. It has four workflows:

- **Quick Catch** files text through dian's `dian://capture` bridge. Voice
  capture opens dian directly on its recorder.
- **Today** shows overdue entries, today's log/calendar, and active projects.
- **Coming Week** shows open tasks and events over the next seven days.
- **Search dian** searches note names and contents, tasks, events, and projects
  from a prebuilt local index. Locked notes are deliberately excluded.

## Old data

dian writes its snapshots only while it's running, and only when something
changes. So the lists never trust the file's own idea of today
(`src/day-rules.ts`, checked by `npm test`):

- Coming Week starts on the real today, and says where dian's list ends if
  that's before the week does.
- An open task whose day has passed since the file was written is overdue. The
  overdue list is never capped.
- If dian isn't running, opening a list starts it quietly in the background and
  re-reads until it has written again. Meanwhile, and if it never does, the
  title and every section say "as of 19 Dec". While dian *is* running, an old
  file is normal and nothing is said.

The extension accepts package schemas 1 and 2. When `WatchTodayPackage`'s
schema is raised, `readSnapshot` in `src/dian.ts` has to learn the new number,
or Today and Coming Week stop loading.

## Acting on an entry

Entries in Today, Coming Week and Search offer **Open Details** (`⌘O`),
**Complete** (`⌘D`, tasks) and **Strike** (`⌃X`), one entry at a time; there is
no bulk form on purpose. They send `dian://details`, `dian://complete` and
`dian://strike` with the entry's `id` and a `request` id, and dian applies its
own rules: an overdue task still has to be migrated first.

A link has no reply, so dian writes its answer to `Raycast/command-results.json`
and the extension shows that answer. No answer is reported as no answer, never
as success. Each snapshot lists the `commands` the installed app supports; an
older dian gets an explanation instead of the actions.

dian's URL surface also has `dian://overdue` (Today with the Overdue screen
pushed), added for the iPhone widgets. Raycast doesn't use it, but the Mac app
accepts it like any other command; it only navigates.

The two `Open … in dian` commands are no-view commands intended for global
Raycast hotkeys. You can also press `↵` from either list.

## Run locally

1. Install and open the production/TestFlight Mac build of dian once. This
   registers `dian://` and writes the local Raycast snapshot.
2. In this folder run `npm install`, then `npm run dev`.
   Once it says it's ready you can stop it; the extension stays installed.
3. Assign global hotkeys in Raycast Settings → Extensions → dian.

The extension reads dian's compact `Raycast/today.json` and
`Raycast/search.json` projections, and `Raycast/command-results.json`. It does not read or edit Markdown directly
and it does not implement sync; the production Mac app refreshes both local
snapshots whenever the vault changes.
