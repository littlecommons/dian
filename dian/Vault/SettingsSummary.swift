//
//  SettingsSummary.swift
//  dian
//
//  Settings as seven groups.
//  One `SettingsGroup` drives the iPhone list and the Mac's toolbar tabs; the
//  one-line summary under each row comes from here. A value shows in its
//  summary and on its page, nowhere else, with one exception: a pending
//  conflict leads Sync & data's summary, so it's never hidden a level down.
//  Pure: the view passes plain values in.
//

import Foundation

enum SettingsGroup: String, CaseIterable, Identifiable, Hashable {
    case capture
    case rituals
    case calendar
    case notifications
    case notesLock
    case syncData
    case look

    var id: String { rawValue }

    var title: String {
        switch self {
        case .capture:       return "capture"
        case .rituals:       return "rituals"
        case .calendar:      return "calendar & apple"
        case .notifications: return "notifications"
        case .notesLock:     return "notes lock"
        case .syncData:      return "sync & data"
        case .look:          return "look"
        }
    }

    /// For the Mac's toolbar tabs only; the iPhone list has no icon column.
    var symbol: String {
        switch self {
        case .capture:       return "square.and.pencil"
        case .rituals:       return "sun.and.horizon"
        case .calendar:      return "calendar"
        case .notifications: return "bell"
        case .notesLock:     return "lock"
        case .syncData:      return "icloud"
        case .look:          return "paintpalette"
        }
    }
}

enum SettingsSummary {
    /// "new entries are tasks · quick catch after 5s away". The return
    /// settings exist only on the iPhone, so the Mac passes nil.
    static func capture(defaultKind: EntryKind, opensOnReturn: Bool?,
                        repromptSeconds: Double) -> String {
        let kind = "new entries are \(defaultKind.rawValue)s"
        guard let opensOnReturn else { return kind }
        guard opensOnReturn else { return kind + " · opens to the journal" }
        let seconds = Int(repromptSeconds)
        guard seconds >= 1 else { return kind + " · quick catch on every return" }
        return kind + " · quick catch after \(duration(seconds)) away"
    }

    /// "morning brief on · evening review on · rewrite to migrate". An
    /// evening review with every weekday off prompts nobody, so it reads off.
    static func rituals(morningBrief: Bool, eveningReview: Bool,
                        eveningReviewDays: Int = 7,
                        rewriteToMigrate: Bool) -> String {
        [
            "morning brief " + onOff(morningBrief),
            "evening review " + onOff(eveningReview && eveningReviewDays > 0),
            rewriteToMigrate ? "rewrite to migrate" : "migrate with a tap"
        ].joined(separator: " · ")
    }

    /// "apple calendar on · reminders off".
    static func calendar(appleCalendar: Bool, reminders: Bool) -> String {
        "apple calendar \(onOff(appleCalendar)) · reminders \(onOff(reminders))"
    }

    /// "daily summary 07:30 · timed tasks 10 min before".
    static func notifications(dailySummary: Bool, dailySummaryMinute: Int,
                              timed: Bool, leadMinutes: Int) -> String {
        let daily = dailySummary ? "daily summary \(DateKey.time(dailySummaryMinute))" : "daily summary off"
        let timedPart: String
        if !timed {
            timedPart = "timed tasks off"
        } else if leadMinutes <= 0 {
            timedPart = "timed tasks at the start"
        } else {
            timedPart = "timed tasks \(leadMinutes) min before"
        }
        return daily + " · " + timedPart
    }

    /// "off", or "biometrics · 2 folders locked", "dian passcode · everything
    /// locked".
    static func notesLock(method: NoteLockMethod, wholeTab: Bool,
                          lockedFolders: Int, lockedNotes: Int) -> String {
        let what: String
        if wholeTab {
            what = "everything"
        } else {
            var parts: [String] = []
            if lockedFolders > 0 { parts.append(count(lockedFolders, "folder")) }
            if lockedNotes > 0 { parts.append(count(lockedNotes, "note")) }
            guard !parts.isEmpty else { return "off" }
            what = parts.joined(separator: ", ")
        }
        return "\(methodName(method)) · \(what) locked"
    }

    /// Sync & data's line, in two parts so the view can draw a conflict in
    /// the accent: ("1 conflict", "synced 2 min ago"). `problem` is the sync
    /// status's own words when it isn't simply up to date ("not signed in",
    /// "syncing…"); otherwise the last sync time speaks.
    static func syncData(conflicts: Int, problem: String?, lastSyncedAt: Date?,
                         now: Date = Date()) -> (conflict: String?, status: String) {
        let conflict = conflicts > 0 ? count(conflicts, "conflict") : nil
        if let problem { return (conflict, problem) }
        guard let lastSyncedAt else { return (conflict, "not synced yet") }
        return (conflict, "synced " + relative(lastSyncedAt, now: now))
    }

    /// The accent's name, lowercase like every summary.
    static func look(accentName: String) -> String { accentName.lowercased() }

    // MARK: Pieces

    static func relative(_ date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60) min ago" }
        if seconds < 86_400 { return "\(seconds / 3600) h ago" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "d MMM"
        return "on " + formatter.string(from: date).lowercased()
    }

    static func methodName(_ method: NoteLockMethod) -> String {
        switch method {
        case .device:            return "biometrics"
        case .passcode:          return "dian passcode"
        case .biometricPasscode: return "biometrics + dian passcode"
        }
    }

    private static func duration(_ seconds: Int) -> String {
        seconds >= 60 && seconds % 60 == 0 ? "\(seconds / 60) min" : "\(seconds)s"
    }

    private static func onOff(_ on: Bool) -> String { on ? "on" : "off" }

    private static func count(_ n: Int, _ noun: String) -> String {
        "\(n) \(noun)\(n == 1 ? "" : "s")"
    }
}
