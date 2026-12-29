import Foundation

/// When to say that changes haven't reached iCloud yet, and how.
///
/// You can't always stop to check the other device after writing down
/// something important, so the device that holds the change has to say it
/// is still holding it. It must not flicker while sync is keeping up: while
/// you type, changes queue and leave every few seconds. So it speaks once
/// changes have waited `patience` seconds with nothing sent, or at once when
/// sync can't send at all (signed out, failing, blocked on a newer format).
/// No line means everything written here is in iCloud.
enum SyncBacklog {
    /// Seconds of waiting with no successful send before the line appears.
    static let patience: TimeInterval = 20

    enum Blocker: Equatable {
        case none
        case notSignedIn
        case failing
        case updateRequired
    }

    /// `waitingSince` is when the queue last went from empty to not, or
    /// when something was last sent while it stayed non-empty.
    static func shows(pending: Int, waitingSince: Date?, blocker: Blocker,
                      now: Date) -> Bool {
        guard pending > 0 else { return false }
        if blocker != .none { return true }
        guard let waitingSince else { return true }
        return now.timeIntervalSince(waitingSince) >= patience
    }

    /// "1 change isn't in iCloud yet" / "3 changes aren't in iCloud yet".
    static func headline(pending: Int) -> String {
        pending == 1 ? "1 change isn't in iCloud yet"
                     : "\(pending) changes aren't in iCloud yet"
    }

    /// What's holding them, and what to do. Tapping the line syncs now.
    static func detail(_ blocker: Blocker) -> String {
        switch blocker {
        case .none:           return "kept safe here · tap to send now"
        case .notSignedIn:    return "sign in to iCloud to send them"
        case .failing:        return "sync needs attention · see settings"
        case .updateRequired: return "update dian to send them"
        }
    }
}
