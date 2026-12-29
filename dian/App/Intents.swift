//
//  Intents.swift
//  dian
//
//  Getting in from outside the app.
//
//  iOS never says "the Action Button did this". What it gives you is *which of
//  your entry points fired*, and you infer the rest — so this file is the entry
//  point, and the Action Button is simply where the user chose to wire it.
//  Assign the same shortcut to Control Centre and the signal means "one of the
//  two", which is worth remembering before anything important hangs off it.
//
//  `openAppWhenRun` means the system launches dian and then runs `perform()`
//  in-process, so the intent can't hand a value to the app directly — it leaves
//  one here, and `RootView` picks it up. Hence a shared route rather than
//  something injected: the intent has no view hierarchy to be injected into.
//

import Foundation
import Observation
import AppIntents

// MARK: - Where an outside entry point leaves its mark

/// A request to open somewhere specific, set before the interface exists and
/// consumed once it does.
@Observable
@MainActor
final class LaunchRoute {
    static let shared = LaunchRoute()
    private init() {}

    /// Set by `OpenQuickCatchIntent`. Cleared by whoever acts on it — it's a
    /// one-shot instruction, not a mode.
    var wantsQuickCatch = false
    private(set) var quickCatchDestination: PageRef?

    /// Someone went straight to Quick Catch (the Action Button, a Shortcut,
    /// the Catch widget or control, Raycast), so the opening screen stays out
    /// of the way. Every other way in plays it. Never cleared: it only matters
    /// while dian is launching.
    private(set) var openedToQuickCatch = false

    /// Voice capture is still owned by dian. Raycast can ask for the launch
    /// capture card with its recorder already running, but never writes an
    /// audio file into the app container itself.
    private(set) var voiceRecordingRequestID: UUID?

    /// URL commands are queued because several captures can arrive while the
    /// app is launching. The revision is the observable edge RootView watches;
    /// the queue itself is deliberately private.
    private(set) var externalCommandRevision = 0
    private var externalCommands: [ExternalLaunchCommand] = []

    /// Details asked for by Raycast, waiting for the journal surface (which
    /// owns the entry sheets) to open them.
    private(set) var detailsRequest: RaycastEntryRequest?
    /// Answers for Raycast. A cold launch can act before `RaycastBridge` has
    /// started, so they wait here until something is listening.
    @ObservationIgnored private var unreportedResults: [RaycastEntryResult] = []
    @ObservationIgnored var entryResultHandler: ((RaycastEntryResult) -> Void)? {
        didSet {
            guard let entryResultHandler else { return }
            let waiting = unreportedResults
            unreportedResults = []
            waiting.forEach(entryResultHandler)
        }
    }

    func report(_ outcome: RaycastEntryOutcome, for request: RaycastEntryRequest) {
        let result = RaycastEntryResult(request, outcome)
        if let entryResultHandler {
            entryResultHandler(result)
        } else {
            unreportedResults.append(result)
        }
    }

    func requestDetails(_ request: RaycastEntryRequest) { detailsRequest = request }

    func consumeDetailsRequest() -> RaycastEntryRequest? {
        defer { detailsRequest = nil }
        return detailsRequest
    }

    /// Take the request, if there is one. Reading it clears it, so a later
    /// return from the background doesn't re-open Quick Catch on its own.
    func consumeQuickCatch() -> Bool {
        guard wantsQuickCatch else { return false }
        wantsQuickCatch = false
        return true
    }

    func requestQuickCatch(recording: Bool = false, destination: PageRef? = nil) {
        openedToQuickCatch = true
        if recording { voiceRecordingRequestID = UUID() }
        quickCatchDestination = destination
        wantsQuickCatch = true
    }

    func consumeQuickCatchDestination() -> PageRef? {
        defer { quickCatchDestination = nil }
        return quickCatchDestination
    }

    func consumeVoiceRecordingRequest(_ id: UUID?) -> Bool {
        guard let id, voiceRecordingRequestID == id else { return false }
        voiceRecordingRequestID = nil
        return true
    }

    /// Accept the intentionally small URL surface used by the private Raycast
    /// extension. Unknown commands and malformed captures are ignored.
    @discardableResult
    func accept(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "dian" || url.scheme?.lowercased() == "dian-dev",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let command = components.host?.lowercased()
        else { return false }

        switch command {
        case "today":
            enqueue(.today)
        case "overdue":
            // The widgets' overdue line and Lock Screen circle.
            enqueue(.overdue)
        case "week":
            enqueue(.week)
        case "open":
            guard let raw = components.queryItems?.first(where: { $0.name == "ref" })?.value,
                  let ref = PageRef(raw: raw)
            else { return false }
            enqueue(.open(ref))
        case "quick-catch":
            let records = components.queryItems?.first(where: { $0.name == "record" })?.value == "1"
            requestQuickCatch(recording: records)
        case "capture":
            guard let capture = ExternalCaptureRequest(components: components) else { return false }
            enqueue(.capture(capture))
        #if os(macOS)
        // Raycast's one-entry actions. Mac only: nothing on the iPhone sends
        // them, and a link there shouldn't be able to change an entry.
        case "complete", "strike", "details":
            guard let request = RaycastEntryRequest(command: command, components: components)
            else { return false }
            enqueue(.entry(request))
        #endif
        default:
            return false
        }
        return true
    }

    func consumeExternalCommand() -> ExternalLaunchCommand? {
        guard !externalCommands.isEmpty else { return nil }
        return externalCommands.removeFirst()
    }

    private func enqueue(_ command: ExternalLaunchCommand) {
        externalCommands.append(command)
        externalCommandRevision &+= 1
    }
}

enum ExternalLaunchCommand: Equatable {
    case today
    /// Today, with the Overdue screen pushed on it.
    case overdue
    case week
    case open(PageRef)
    case capture(ExternalCaptureRequest)
    /// Complete, strike or open one entry (Raycast, Mac only).
    case entry(RaycastEntryRequest)
}

/// A validated, non-destructive command from Raycast. Placement remains the
/// deadline: the request names a page, never an independent due-date field.
struct ExternalCaptureRequest: Equatable {
    var id: String
    var title: String
    var detail: String
    var kind: EntryKind
    var destination: PageRef
    var startMinute: Int?
    var durationMinutes: Int?

    init?(components: URLComponents) {
        var values: [String: String] = [:]
        for item in components.queryItems ?? [] where values[item.name] == nil {
            values[item.name] = item.value ?? ""
        }

        let title = (values["title"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let rawID = values["id"] ?? UUID().uuidString
        let safeID = rawID.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        id = "ray_" + String(safeID.prefix(96))
        self.title = String(title.prefix(1_000))
        detail = String((values["detail"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(20_000))
        kind = values["kind"].flatMap(EntryKind.init(rawValue:)) ?? .task

        let scope = values["scope"] ?? "inbox"
        if scope == "inbox" {
            destination = .inbox
        } else {
            guard let dateKey = values["date"],
                  let date = DateKey.date(fromDay: dateKey)
            else { return nil }
            switch scope {
            case "day": destination = .day(date)
            case "week": destination = .week(date)
            case "month": destination = .month(date)
            default: return nil
            }
        }

        if destination.kind == .day,
           let rawTime = values["time"],
           let minute = DateKey.minutes(fromTime: rawTime),
           (0..<(24 * 60)).contains(minute) {
            startMinute = minute
            durationMinutes = min(max(Int(values["duration"] ?? "") ?? 60, 1), 24 * 60)
        }
    }
}

// MARK: - The intent

// `OpenQuickCatchIntent` lives in OpenQuickCatchIntent.swift: the widget
// extension compiles it too, for the Catch control.

/// Puts the intent in front of the user without them building a shortcut —
/// it turns up in the Action Button's picker, in Shortcuts, and in Spotlight.
struct DianAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenQuickCatchIntent(),
            phrases: [
                "catch something in \(.applicationName)",
                "quick catch in \(.applicationName)"
            ],
            shortTitle: "quick catch",
            systemImageName: "tray"
        )
    }
}
