//
//  EntryActions.swift
//  dian
//
//  What every entry surface offers, decided in one place: the glyph, the
//  long-press menu, the swipes, the Mac hover buttons and the action chips in
//  details all read these rules, so they can't drift apart again.
//
//  None of this weakens the store's own rules. `VaultStore.canComplete` still
//  refuses an overdue task whatever a view asks for; these rules only make the
//  refusal visible ("Done — migrate it first") instead of leaving it silent.
//

import Foundation

/// What a tap on an entry's glyph does (entry-consistency spec 5.1).
enum GlyphAction: Equatable {
    /// An open task that may be completed: `•` → `✕`.
    case complete
    /// A done task: `✕` → `•`.
    case reopen
    /// An open task that is overdue. Nothing changes; the row says why.
    case refuseOverdue
    /// Struck entries, events and notes: the glyph opens details like the row.
    case openDetails
    /// A `>` or `<` tombstone: open the newest live copy's details.
    case openLiveCopy
    /// Mirrored Apple items are shown, not owned.
    case none
}

/// The state-changing actions an entry can offer. Details and Delete are
/// always available on an editable entry and aren't part of this set.
enum EntryAction: String, CaseIterable, Identifiable {
    case done, reopen, restore, migrate, strike

    var id: String { rawValue }

    var title: String {
        switch self {
        case .done:    return "done"
        case .reopen:  return "reopen"
        case .restore: return "restore"
        case .migrate: return "migrate"
        case .strike:  return "strike"
        }
    }

    /// SF Symbols for the BuJo marks: ✕, ↺, », –.
    var symbolName: String {
        switch self {
        case .done:              return "xmark"
        case .reopen, .restore:  return "arrow.uturn.backward"
        case .migrate:           return "chevron.right.2"
        case .strike:            return "minus"
        }
    }

    /// Only one-tap actions get the undo bar (spec 5.7, D3). Reopen and
    /// Restore are their own undo; a migration is a rewrite, not a tap.
    var offersUndo: Bool { self == .done || self == .strike }
}

struct EntryActionOption: Equatable, Identifiable {
    let action: EntryAction
    /// nil when the action can be used; otherwise the reason it can't.
    var unavailableReason: String? = nil

    var id: String { action.rawValue }
    var isEnabled: Bool { unavailableReason == nil }

    /// The long-press menu says the rule out loud for a refused Done.
    var menuTitle: String {
        isEnabled ? action.title : "\(action.title) — \(EntryActions.migrateFirst)"
    }
}

enum EntryActions {
    static let migrateFirst = "migrate it first"
    /// Replaces a row's second line for a moment after a refused glyph tap.
    static let overdueHint = "overdue · migrate it first"
    /// Under the action chips in details for an overdue task.
    static let overdueDetailLine = "overdue · migrate it first, then mark it done"

    /// A `>` (migrated) or `<` (scheduled) mark: the live copy is elsewhere.
    static func isTombstone(_ entry: Entry) -> Bool {
        entry.state == .migrated || entry.state == .scheduled
    }

    static func glyphAction(for entry: Entry, canComplete: Bool) -> GlyphAction {
        if entry.isExternal { return .none }
        if isTombstone(entry) { return .openLiveCopy }
        guard entry.kind == .task else { return .openDetails }
        switch entry.state {
        case .open:       return canComplete ? .complete : .refuseOverdue
        // Reopening a done task on a past page makes it overdue, and then it
        // can't be ticked again there: a stray tap would cost its completion
        // date. That reopen stays a deliberate step (chip, swipe, menu).
        case .done:       return canComplete ? .reopen : .openDetails
        // A struck entry comes back through a deliberate step (D10).
        default:          return .openDetails
        }
    }

    /// The ordered actions for an entry: Done (or Reopen / Restore), then
    /// Migrate, then Strike. An overdue task keeps Done in the list, disabled,
    /// so the rule is visible rather than the item silently missing.
    static func actions(for entry: Entry, canComplete: Bool) -> [EntryActionOption] {
        guard !entry.isExternal, !isTombstone(entry) else { return [] }
        switch entry.state {
        case .done:
            // Only a task can be done; anything else in this state is legacy
            // data, and reopening it is still the honest way back.
            return [EntryActionOption(action: .reopen)]
        case .irrelevant:
            return [EntryActionOption(action: .restore)]
        case .open:
            var result: [EntryActionOption] = []
            if entry.kind == .task {
                result.append(EntryActionOption(action: .done,
                                                unavailableReason: canComplete ? nil : migrateFirst))
            }
            result.append(EntryActionOption(action: .migrate))
            result.append(EntryActionOption(action: .strike))
            return result
        default:
            return []
        }
    }

    /// What a swipe right does, if anything: the leading Done / Reopen /
    /// Restore, only when it is enabled. An overdue task has none.
    static func leadingSwipe(for entry: Entry, canComplete: Bool) -> EntryAction? {
        actions(for: entry, canComplete: canComplete).first {
            $0.isEnabled && [.done, .reopen, .restore].contains($0.action)
        }?.action
    }

    /// What a swipe left does: always the rewrite, when there is one.
    static func trailingSwipe(for entry: Entry, canComplete: Bool) -> EntryAction? {
        actions(for: entry, canComplete: canComplete)
            .contains { $0.action == .migrate } ? .migrate : nil
    }

    /// How late an overdue task is, in the coarsest honest unit.
    static func lateLabel(days: Int) -> String {
        switch days {
        case 0:      return "due today"
        case 1:      return "1 day late"
        case 2...13: return "\(days) days late"
        case 14...59:
            let weeks = days / 7
            return "\(weeks) week\(weeks == 1 ? "" : "s") late"
        default:
            let months = days / 30
            return "\(months) month\(months == 1 ? "" : "s") late"
        }
    }

    /// An overdue row's accent line: "3 days late · from Mon 2 Nov", with
    /// the page named the way the date row names it (`w45`, `November`).
    static func overdueLine(days: Int, from home: PageRef, today: Date = Date()) -> String {
        let page = DatePlacementPeriod(ref: home)
            .map { DateRowRules.pickedLabel($0, today: today) } ?? home.shortTitle
        return "\(lateLabel(days: days)) · from \(page)"
    }
}

/// Writing details' pickers and toggles onto the stored entry. Only the
/// fields the user just changed are carried, so a change that arrived from
/// another device (or the undo bar) while details were open isn't reverted
/// by a stale draft. Text, state and placement never travel this way.
enum EntryEdit {
    static func applyingFieldChanges(from old: Entry, to new: Entry,
                                     onto stored: Entry) -> Entry {
        var result = stored
        carry(\.kind, old, new, &result)
        carry(\.signifiers, old, new, &result)
        carry(\.importance, old, new, &result)
        carry(\.flexibility, old, new, &result)
        carry(\.projectId, old, new, &result)
        carry(\.startMinute, old, new, &result)
        carry(\.durationMinutes, old, new, &result)
        carry(\.notificationLeadMinutes, old, new, &result)
        carry(\.notificationAtTime, old, new, &result)
        carry(\.alarmMinute, old, new, &result)
        // "done on" only means something while it is still done.
        if stored.state == .done { carry(\.completedOn, old, new, &result) }
        return result
    }

    private static func carry<T: Equatable>(_ field: WritableKeyPath<Entry, T>,
                                            _ old: Entry, _ new: Entry,
                                            _ target: inout Entry) {
        if old[keyPath: field] != new[keyPath: field] {
            target[keyPath: field] = new[keyPath: field]
        }
    }
}

/// What it takes to put back a one-tap strike or done (spec 5.7). Undo
/// applies only while the stored entry is still exactly as the action left
/// it; a later migration, deletion or edit makes it "already changed".
struct EntryUndo: Equatable, Identifiable {
    enum Action: Equatable {
        case struck, done

        var state: EntryState { self == .struck ? .irrelevant : .done }
        var pastTense: String { self == .struck ? "struck" : "done" }
    }

    let id = UUID()
    let action: Action
    let entryId: String
    let home: PageRef
    /// The stored entry right after the action.
    let after: Entry

    var title: String { after.title }

    /// Compared without the creation stamp, which a sync reparse of the same
    /// page may round to the second without anything having changed.
    static func sameEntry(_ a: Entry, _ b: Entry) -> Bool {
        var a = a, b = b
        a.created = nil
        b.created = nil
        return a == b
    }
}
