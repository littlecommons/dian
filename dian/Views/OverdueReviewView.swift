import SwiftUI

enum OverdueReviewOrigin {
    case today
    case ritual

    var returnTitle: String { self == .ritual ? "back to the ritual" : "back to today" }
}

/// One review in progress. It lives on the `Navigator`, not in the view, so a
/// tab switch, a Mac section change or a Quick Catch cover over the ritual
/// never loses the current card, its draft or the tally (spec §6). Nothing
/// here is stored in the vault: every answer was already written.
@Observable
final class OverdueReviewSession {
    var review: OverdueReview
    var snapshots: [String: Entry]
    var dayTurnMessage: String?
    /// The day the queue was last reconciled on, so a day turn is noticed
    /// even when a vault change reconciles before `NSCalendarDayChanged`.
    var day: Date
    let drafts = MigrationDraftStore()
    let undoSurface = UUID()

    init(overdue: [Entry], today: Date = Date()) {
        review = OverdueReview(overdue: overdue)
        snapshots = OverdueReview.byID(overdue)
        day = Calendar.current.startOfDay(for: today)
    }
}

struct OverdueReviewView: View {
    let origin: OverdueReviewOrigin

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(UndoCenter.self) private var undoCenter: UndoCenter?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var session: OverdueReviewSession?
    @State private var transitionEdge: Edge = .trailing

    var body: some View {
        Group {
            if origin == .today {
                content.keyboardDone()
            } else {
                content
            }
        }
    }

    private var review: OverdueReview? { session?.review }

    private var content: some View {
        Group {
            if let session {
                card(in: session)
            } else {
                ZStack { Theme.paper.ignoresSafeArea() }
            }
        }
        .navigationTitle(review?.counter ?? "")
        .dianInlineTitle()
        .navigationBarBackButtonHidden(true)
        .toolbar {
            if let review, !review.isFinished {
                // Leading, and deliberately not `.cancellationAction`: Esc on
                // the Mac must not throw a half-written rewrite away (§5.2).
                ToolbarItem(placement: .navigation) {
                    Button("stop here") { leave() }
                        .accessibilityHint("leaves the rest where they are")
                }
            }
        }
        .onAppear { attach() }
        .onDisappear { detach() }
        .onChange(of: entryRevision) { _, _ in reconcile() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            reconcile()
        }
        .onChange(of: review?.isFinished ?? false) { wasFinished, isFinished in
            if !wasFinished && isFinished, let review {
                Haptics.success()
                AccessibilityNotification.Announcement("that's all of them. \(review.summary).").post()
            }
        }
    }

    @ViewBuilder
    private func card(in session: OverdueReviewSession) -> some View {
        let review = session.review
        if review.isFinished {
            endCard(review)
        } else if let id = review.currentID,
                  let entry = vault.entry(id: id) ?? session.snapshots[id] {
            if let reason = review.currentSettlement {
                settledCard(entry: entry, reason: reason)
            } else {
                MigrationSheet(
                    entry: entry,
                    presentation: .review(
                        drafts: session.drafts,
                        undoSurface: session.undoSurface,
                        dayTurnMessage: session.dayTurnMessage,
                        // The card says which task it answered, so a late tap
                        // from a card sliding out can't answer the next one.
                        onAnswered: { outcome in answer(outcome, for: entry.id) }
                    )
                )
                .id(entry.id)
                .transition(cardTransition)
            }
        } else {
            // Reconciliation normally turns this into an inert deleted
            // card. This is only the single frame before that happens.
            ZStack { Theme.paper.ignoresSafeArea() }
        }
    }

    /// A small observable signature that includes both the overdue pile and
    /// tombstones/strikes for ids already in this review.
    private var entryRevision: [Entry] {
        guard let review else { return [] }
        let relevant = Set(review.queue + review.answered.map(\.entryID))
        return vault.pages.values.flatMap(\.entries)
            .filter { relevant.contains($0.id) || $0.isOverdue }
            .sorted { $0.id < $1.id }
    }

    /// Forward, the next card comes in from the trailing edge and the answered
    /// one leaves by the leading edge; an undo runs it the other way round.
    private var cardTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let away: Edge = transitionEdge == .trailing ? .leading : .trailing
        return .asymmetric(insertion: .move(edge: transitionEdge).combined(with: .opacity),
                           removal: .move(edge: away).combined(with: .opacity))
    }

    private var cardAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.25)
    }

    // MARK: Session lifecycle

    /// Resume the session this origin already has, or start one. One
    /// registration of the undo surface for the whole review; cards only draw.
    private func attach() {
        let resumed = navigator.overdueReview(for: origin)
        let current = resumed ?? OverdueReviewSession(overdue: vault.overdueReviewEntries())
        if resumed == nil { navigator.setOverdueReview(current, for: origin) }
        session = current
        undoCenter?.enter(.sheet(current.undoSurface))
        if resumed != nil { reconcile() } else { announceCurrent() }
    }

    /// Leaving the screen without Stop here keeps the session, unless the
    /// stack that held it was cleared (Today retargeted), which is Stop here.
    private func detach() {
        if let session { undoCenter?.leave(.sheet(session.undoSurface)) }
        if origin == .today, !navigator.stacksHoldOverdueReview {
            navigator.setOverdueReview(nil, for: origin)
        }
    }

    /// Stop here, or the end card's way back. The current draft goes with it.
    private func leave() {
        navigator.setOverdueReview(nil, for: origin)
        dismiss()
    }

    private func answer(_ outcome: OverdueReviewOutcome, for id: String) {
        guard let session, session.review.currentID == id else { return }
        transitionEdge = .trailing
        session.dayTurnMessage = nil
        withAnimation(cardAnimation) {
            session.review.record(outcome, for: id)
        }
        announceCurrent(after: outcome)
    }

    private func reconcile() {
        guard let session else { return }
        let today = Calendar.current.startOfDay(for: Date())
        let dayTurned = today != session.day
        session.day = today

        let overdue = vault.overdueReviewEntries()
        let stored = OverdueReview.byID(vault.pages.values.flatMap(\.entries))
        for entry in overdue { session.snapshots[entry.id] = entry }
        if let id = session.review.currentID, let live = stored[id] { session.snapshots[id] = live }

        let before = session.review.currentID
        var candidate = session.review
        let result = candidate.reconcile(overdue: overdue, stored: stored)
        if result.restoredStrikeID != nil {
            // Undo reads as going back: the card returns from the leading
            // edge, and the day-turn line belonged to the card it replaced.
            transitionEdge = .leading
            session.dayTurnMessage = nil
            withAnimation(cardAnimation) { session.review = candidate }
        } else if candidate != session.review {
            session.review = candidate
        }
        if dayTurned, result.appendedCount > 0 {
            session.dayTurnMessage = "the day turned · \(result.appendedCount) more at the end"
        }
        if before != session.review.currentID { announceCurrent() }
    }

    private func announceCurrent(after outcome: OverdueReviewOutcome? = nil) {
        guard let session, let id = session.review.currentID,
              let entry = vault.entry(id: id) ?? session.snapshots[id],
              let counter = session.review.counter else { return }
        let late = EntryActions.overdueLine(days: vault.daysOverdue(entry), from: entry.home)
        let prefix: String
        if case .moved(let destination)? = outcome {
            let place = DatePlacementPeriod(ref: destination)
                .map { DateRowRules.spokenDay($0.pageRef.deadline ?? Date()) }
                ?? destination.title
            prefix = "moved to \(place). "
        } else {
            prefix = ""
        }
        AccessibilityNotification.Announcement(
            "\(prefix)\(counter). \(entry.title). \(late). still worth your time?"
        ).post()
    }

    private func settledCard(entry: Entry, reason: OverdueSettlementReason) -> some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    MigrationOriginalBlock(
                        entry: entry,
                        lateLine: EntryActions.overdueLine(
                            days: vault.daysOverdue(entry), from: entry.home),
                        projectTitle: entry.projectId.flatMap { vault.longTask(id: $0)?.title },
                        extraLine: reason.line(today: Date())
                    )
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .padding(20)
                .padding(.bottom, 90)
            }
        }
        .undoBar(on: .sheet(session?.undoSurface ?? UUID()))
        .safeAreaInset(edge: .bottom) {
            bottomButton("next", symbol: "chevron.right") {
                answer(.settledElsewhere, for: entry.id)
            }
        }
    }

    private func endCard(_ review: OverdueReview) -> some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 8) {
                Text(review.answered.isEmpty ? "nothing overdue.\nyou're square with yourself." : "that's all of them.")
                    .font(.system(.title3, design: .serif))
                    .foregroundStyle(Theme.ink)
                if !review.answered.isEmpty {
                    Text(review.summary)
                        .font(Theme.label(.footnote))
                        .foregroundStyle(Theme.faintInk)
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .undoBar(on: .sheet(session?.undoSurface ?? UUID()))
        .safeAreaInset(edge: .bottom) {
            bottomButton(origin.returnTitle, symbol: "arrow.left") { leave() }
        }
        .transition(.opacity)
    }

    private func bottomButton(_ title: String, symbol: String,
                              action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 8) {
                Text(title)
                Image(systemName: symbol)
            }
            .font(.system(.headline, design: .monospaced))
            .foregroundStyle(Theme.paper)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.ink))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .background(.ultraThinMaterial)
    }
}
