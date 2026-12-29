//
//  RaycastEntryCommands.swift
//  dian
//
//  What the private Raycast extension may ask of one entry: complete it,
//  strike it, or open its details. One entry per request, by id; there is
//  no bulk form, on purpose.
//
//  The rules are the store's own. An overdue task is refused exactly as its
//  glyph refuses it, and every refusal has a name, because a URL has no reply:
//  the bridge writes the outcome beside the snapshot and Raycast shows that
//  instead of assuming it worked.
//

import Foundation

enum RaycastEntryCommand: String, Codable, CaseIterable {
    case complete, strike, details

    /// Published in the Raycast snapshots, so the extension only offers what
    /// the installed app understands (older builds ignore unknown links).
    static var supported: [String] { allCases.map(\.rawValue) }
}

enum RaycastEntryOutcome: String, Codable, Equatable {
    case completed, struck, opened
    /// Completing an overdue task: it has to be migrated first.
    case overdue
    /// Only tasks can be completed.
    case notATask
    /// Already done or struck.
    case alreadyClosed
    /// A `>` or `<` mark: the live copy is somewhere else.
    case moved
    /// Mirrored from Apple; shown, not owned.
    case external
    case missing
    /// Details can't open over a ritual, a draft or another entry's sheet.
    case busy
}

/// A validated `dian://complete|strike|details?id=…&request=…`.
struct RaycastEntryRequest: Equatable {
    let command: RaycastEntryCommand
    let entryID: String
    /// Echoed in the result, so Raycast can match its own request.
    let requestID: String

    init?(command name: String, components: URLComponents) {
        guard let command = RaycastEntryCommand(rawValue: name) else { return nil }
        func value(_ key: String) -> String {
            components.queryItems?.first { $0.name == key }?.value ?? ""
        }
        let id = value("id")
        guard !id.isEmpty, id.count <= 200 else { return nil }
        self.command = command
        entryID = id
        requestID = String(value("request")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            .prefix(96))
    }
}

struct RaycastEntryResult: Codable, Equatable {
    var request: String
    var entry: String
    var command: RaycastEntryCommand
    var outcome: RaycastEntryOutcome

    init(_ request: RaycastEntryRequest, _ outcome: RaycastEntryOutcome) {
        self.request = request.requestID
        entry = request.entryID
        command = request.command
        self.outcome = outcome
    }
}

/// The newest answers only; Raycast reads its own within seconds.
struct RaycastResultLog: Codable, Equatable {
    static let limit = 20

    var schema = 1
    var results: [RaycastEntryResult] = []

    mutating func append(_ result: RaycastEntryResult) {
        results.append(result)
        if results.count > Self.limit { results.removeFirst(results.count - Self.limit) }
    }
}

/// `today.json`: the Watch's package with the supported commands beside its
/// own keys. Additive, so the package keeps its own schema number.
struct RaycastTodaySnapshot: Encodable {
    let package: WatchTodayPackage
    var commands = RaycastEntryCommand.supported

    private enum CodingKeys: String, CodingKey { case commands }

    func encode(to encoder: Encoder) throws {
        try package.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(commands, forKey: .commands)
    }
}

extension VaultStore {
    /// Why an entry can't be completed or struck now; nil when it can.
    func raycastRefusal(of command: RaycastEntryCommand, for entry: Entry?,
                        asOf date: Date = Date()) -> RaycastEntryOutcome? {
        guard let entry else { return .missing }
        if entry.isExternal { return .external }
        if EntryActions.isTombstone(entry) { return .moved }
        if command == .details { return nil }
        if command == .complete, entry.kind != .task { return .notATask }
        guard entry.state == .open else { return .alreadyClosed }
        if command == .complete, !canComplete(entry, asOf: date) { return .overdue }
        return nil
    }

    /// Complete or strike one entry through the same undoable step as a tap.
    /// `undo` is set only when something changed.
    func performRaycast(_ request: RaycastEntryRequest,
                        asOf date: Date = Date()) -> (outcome: RaycastEntryOutcome, undo: EntryUndo?) {
        let stored = entry(id: request.entryID)
        if let refusal = raycastRefusal(of: request.command, for: stored, asOf: date) {
            return (refusal, nil)
        }
        guard let stored else { return (.missing, nil) }
        switch request.command {
        case .complete:
            let undo = performUndoable(.done, on: stored, asOf: date)
            return (undo == nil ? .alreadyClosed : .completed, undo)
        case .strike:
            let undo = performUndoable(.struck, on: stored, asOf: date)
            return (undo == nil ? .alreadyClosed : .struck, undo)
        case .details:
            // Opening is the interface's job; nothing changes here.
            return (.opened, nil)
        }
    }

    /// The entry whose details a request opens: itself, or for a `>` / `<`
    /// mark its newest live copy, as tapping the mark does.
    func raycastDetailsTarget(_ request: RaycastEntryRequest) -> Result<Entry, RaycastDetailsRefusal> {
        guard let stored = entry(id: request.entryID) else { return .failure(.init(outcome: .missing)) }
        let target = EntryActions.isTombstone(stored) ? liveEntry(following: stored) : stored
        guard let target else { return .failure(.init(outcome: .moved)) }
        if let refusal = raycastRefusal(of: .details, for: target) {
            return .failure(.init(outcome: refusal))
        }
        return .success(target)
    }
}

struct RaycastDetailsRefusal: Error, Equatable {
    let outcome: RaycastEntryOutcome
}
