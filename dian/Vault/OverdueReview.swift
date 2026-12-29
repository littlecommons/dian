import Foundation

/// The result of answering one card in an overdue review. The review itself
/// is transient; these outcomes describe writes the vault already completed.
enum OverdueReviewOutcome: Equatable {
    case moved(PageRef)
    case struck
    case settledElsewhere
}

/// Why the current card can no longer be answered with its draft.
enum OverdueSettlementReason: Equatable {
    case struck
    case moved(PageRef)
    case deleted
    case settled

    func line(today: Date) -> String {
        switch self {
        case .struck:
            return "struck on another device"
        case .moved(let destination):
            let place = DatePlacementPeriod(ref: destination)
                .map { DateRowRules.pickedLabel($0, today: today) }
                ?? destination.shortTitle
            return "moved to \(place) on another device"
        case .deleted:
            return "deleted on another device"
        case .settled:
            return "settled on another device"
        }
    }
}

struct OverdueReviewReconciliation: Equatable {
    let appendedCount: Int
    let restoredStrikeID: String?
}

/// One in-memory pass through the overdue pile. It stores ids rather than
/// entry snapshots so every card can render the live vault value.
struct OverdueReview: Equatable {
    struct Answer: Equatable {
        let entryID: String
        let outcome: OverdueReviewOutcome
    }

    private(set) var queue: [String]
    private(set) var answered: [Answer] = []
    private(set) var currentSettlement: OverdueSettlementReason?

    init(overdue: [Entry], positions: [String: Int] = [:]) {
        queue = Self.order(overdue, positions: positions).map(\.id)
    }

    var currentID: String? { queue.first }
    var position: Int? { currentID == nil ? nil : answered.count + 1 }
    var total: Int { answered.count + queue.count }
    var counter: String? { position.map { "\($0) of \(total)" } }
    var isFinished: Bool { queue.isEmpty }

    var summary: String {
        let moved = answered.filter {
            if case .moved = $0.outcome { return true }
            return false
        }.count
        let struck = answered.filter { $0.outcome == .struck }.count
        let settled = answered.filter { $0.outcome == .settledElsewhere }.count
        var parts = ["\(answered.count) reviewed"]
        if moved > 0 { parts.append("\(moved) moved") }
        if struck > 0 { parts.append("\(struck) struck") }
        if settled > 0 { parts.append("\(settled) settled on another device") }
        return parts.joined(separator: " · ")
    }

    /// Oldest deadline first; ties are stable by page and then physical line.
    /// The id is the final fallback for callers without a page position map.
    static func order(_ entries: [Entry], positions: [String: Int] = [:]) -> [Entry] {
        entries.sorted { lhs, rhs in
            let leftDue = lhs.due ?? lhs.home.deadline ?? .distantPast
            let rightDue = rhs.due ?? rhs.home.deadline ?? .distantPast
            if leftDue != rightDue { return leftDue < rightDue }
            if lhs.home.raw != rhs.home.raw { return lhs.home.raw < rhs.home.raw }
            let leftPosition = positions[lhs.id] ?? .max
            let rightPosition = positions[rhs.id] ?? .max
            if leftPosition != rightPosition { return leftPosition < rightPosition }
            return lhs.id < rhs.id
        }
    }

    mutating func record(_ outcome: OverdueReviewOutcome, for entryID: String) {
        guard currentID == entryID else { return }
        answered.append(Answer(entryID: entryID, outcome: outcome))
        queue.removeFirst()
        currentSettlement = nil
    }

    /// Reconcile the queue after sync, a local write, undo, or a day change.
    /// Waiting tasks that are no longer overdue disappear; new debts append.
    /// The current card stays visible but inert when another device settles it.
    @discardableResult
    mutating func reconcile(overdue: [Entry], stored: [String: Entry],
                            positions: [String: Int] = [:]) -> OverdueReviewReconciliation {
        let ordered = Self.order(overdue, positions: positions)
        let overdueIDs = Set(ordered.map(\.id))

        // Only strikes are one-tap/undoable. If the last struck task is open
        // and overdue again, go back to it without throwing away the next card.
        var restoredStrikeID: String?
        if let index = answered.lastIndex(where: {
            $0.outcome == .struck && overdueIDs.contains($0.entryID)
        }) {
            // An inert current card (settled elsewhere) is counted before the
            // struck card returns in front of it; otherwise it would drop out
            // of the queue unseen and missing from the end card's tally.
            if let current = queue.first, !overdueIDs.contains(current) {
                answered.append(Answer(entryID: current, outcome: .settledElsewhere))
                queue.removeFirst()
            }
            let restored = answered.remove(at: index).entryID
            queue.removeAll { $0 == restored }
            queue.insert(restored, at: 0)
            restoredStrikeID = restored
        }

        let current = queue.first
        if let current, !overdueIDs.contains(current) {
            currentSettlement = Self.settledReason(stored: stored[current])
        } else {
            currentSettlement = nil
        }

        // Preserve the current inert card until the person acknowledges it.
        let waiting = queue.dropFirst().filter { overdueIDs.contains($0) }
        queue = current.map { [$0] } ?? []
        queue.append(contentsOf: waiting)

        var known = Set(answered.map(\.entryID))
        known.formUnion(queue)
        let additions = ordered.map(\.id).filter { !known.contains($0) }
        queue.append(contentsOf: additions)

        return OverdueReviewReconciliation(appendedCount: additions.count,
                                            restoredStrikeID: restoredStrikeID)
    }

    /// Entries keyed by id. Hand-edited Markdown can hold duplicate ids
    /// (`VaultSync` tolerates them), so the last one wins instead of trapping.
    static func byID(_ entries: [Entry]) -> [String: Entry] {
        Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    static func settledReason(stored: Entry?) -> OverdueSettlementReason {
        guard let stored else { return .deleted }
        if stored.state == .irrelevant { return .struck }
        if (stored.state == .migrated || stored.state == .scheduled),
           let destination = stored.migratedTo {
            return .moved(destination)
        }
        return .settled
    }
}
