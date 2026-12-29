# dian

A paper-like journal and planner for iPhone, iPad, Mac and Apple Watch, inspired by Ryder Carroll's Bullet Journal
method. You plan by day, week and month, and moving an unfinished task means writing it out again. That effort is the
point: it asks whether the task is still worth doing.

Your journal is plain Markdown files. There's no database, and you can export everything whenever you like.

dian isn't affiliated with or endorsed by Bullet Journal or Ryder Carroll.

## What's unusual on purpose
Some of dian looks like a missing feature until you know why:

- Overdue tasks never roll over by themselves, and the overdue list is never shortened.
- There's no way to strike many tasks at once.
- Recurring tasks and Apple Calendar events are written in by you, one at a time.

Requests to remove these will be declined.

## Privacy
There are no ads, analytics or tracking, and no dian account. Your journal is stored on your device. If the device is
signed in to iCloud, dian syncs it through your own private iCloud database, which the developer can't read. Without
iCloud, dian works on that device only.

A notes lock hides notes on screen. It doesn't encrypt the files.

## Layout
| Path | Purpose |
| --- | --- |
| `dian/Vault/` | The journal itself: Markdown reading and writing, the rules, search and merging. |
| `dian/App/` | The app's start, iCloud sync, backups, notifications, alarms and settings. |
| `dian/Views/` | The screens. |
| `dianWatch/`, `dianWidgets/` | The Apple Watch app and the iPhone and iPad widgets. |
| `integrations/raycast/` | A Raycast extension that talks to the Mac app. |
| `tools/` | The checks. |

## How the journal is stored
Every page is a Markdown file in a folder the app owns:

```
index.md  settings.md  habits.md  recurring.md  inbox.md
daily/2026-07-29.md   weekly/2026-W31.md   monthly/2026-07.md
projects/   areas/   notes/
```

Details that Markdown has no place for sit in a comment at the end of the line, so the file still reads normally
anywhere else:

```markdown
- [ ] Do homework <!--dian id=t_a1b2 kind=task imp=7 flex=3 due=2026-07-30-->
- ○ Dentist <!--dian id=e_x9 kind=event at=14:30 dur=45-->
```

`[ ]` is open, `[x]` done, `[>]` moved, `[<]` scheduled for later and `[-]` struck. `○` is an event and `—` a note.

## Rules the code must keep
1. A task lives in one place. Moving it writes a new entry and leaves the old one marked `[>]`, pointing at the new one.
2. The page is the deadline. A due date is never edited by itself: it comes from the page the task is on.
3. Deleting an entry also deletes the `[>]` marks that lead to it. Striking keeps the record.
4. A subtask can't be due after its project ends.
5. An entry's state only changes through an action, such as completing, striking or moving it.
6. dian's own wording is lowercase. What people write, and the headings saved in their files, are never changed.

Some comments mention a "spec" or a decision number. Those are the developer's private notes and aren't needed to
follow the code.

## Build it
You need Xcode 27. The app has no third-party packages.

```sh
xcodebuild -project dian.xcodeproj -scheme dian -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$TMPDIR/dian" CODE_SIGNING_ALLOWED=NO build
```

To run it on your own device, choose your team in Xcode and replace the `com.may.dian` bundle IDs, the app group and
the iCloud container (`iCloud.com.may.dian`) with your own.

## Checks
The rules for the journal files run without a simulator:

```sh
tools/vault-harness/run.sh
```

This runs them and builds the iOS and macOS apps:

```sh
tools/verify.sh
```

## License
The code is under the [MIT license](LICENSE). You can use, change and share it, including in paid apps.

The name "dian", the app icon and the artwork (`dian/AppIcon.icon` and `integrations/raycast/assets`) are not included.
Neither are the little commons name and bird (`dian/App/LittleCommonsIntro.swift`) or the icons of its other apps
(`dian/Assets.xcassets/LittleCommons`). If you publish your own version, give it another name and icon, and leave those
out.
