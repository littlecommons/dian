//
//  PromptFlow.swift
//  dian
//
//  Opening and closing rituals, at three scales.
//
//  A month's opening belongs to the month, not to the 1st. Miss the 1st and it
//  waits for you — otherwise skipping a day would silently cancel a ritual, and
//  the whole point is that nothing quietly disappears. Same for weeks. Days are
//  the exception: yesterday's opening means nothing today, so missed days
//  surface as overdue tasks instead.
//
//  When several land together you're walked through them in one flow, closing
//  before opening and widest scope first: close July, open August, open this
//  week, open today. You finish before you start, and zoom out before you zoom
//  in.
//

import SwiftUI

// MARK: - The flow

/// Presents a queue of rituals one after another in a single sheet, so a busy
/// morning is one flow rather than three sheets fighting each other.
struct PromptFlowView: View {
    let prompts: [JournalPrompt]

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var path: [PromptRoute] = []
    /// The ritual shows its own undo bar while it's up.
    @State private var undoSurface = UUID()

    private var current: JournalPrompt? { prompts[safe: index] }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Theme.paper.ignoresSafeArea()

                if let current {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            header(current)

                            switch current.phase {
                            case .opening:
                                OpeningBrief(ref: current.ref) {
                                    path.append(.overdueReview)
                                }
                            case .closing: ClosingReview(ref: current.ref)
                            }
                        }
                        .padding(20)
                        .padding(.bottom, 90)
                    }
                }
            }
            // Inside the advance bar's inset, so the undo bar sits above it.
            .undoBarHost(undoSurface)
            .entrySheetHost()
            .navigationTitle(current?.title ?? "")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("skip") { finish() }
                }
            }
            .safeAreaInset(edge: .bottom) { advanceBar }
            .navigationDestination(for: PromptRoute.self) { route in
                switch route {
                case .overdueReview: OverdueReviewView(origin: .ritual)
                }
            }
        }
        .tint(Theme.accent)
        .keyboardDone()
        // The ritual is something you finish or skip; nothing in it may move
        // the journal underneath, so entry details show no page links.
        .environment(\.entryPageLinksAllowed, false)
        .interactiveDismissDisabled(!path.isEmpty
                                    || (prompts.count > 1 && index < prompts.count - 1))
        .onAppear(perform: resumeOverdueReview)
    }

    /// A Quick Catch cover closes the ritual sheet and brings it back later.
    /// A review that was open in it comes back on the same card with its
    /// draft (spec §6), as long as it's still the same day.
    private func resumeOverdueReview() {
        guard path.isEmpty, let session = navigator.overdueReview(for: .ritual) else { return }
        guard session.day == Calendar.current.startOfDay(for: Date()),
              let opening = prompts.firstIndex(where: { $0.phase == .opening && $0.ref.kind == .day })
        else {
            navigator.setOverdueReview(nil, for: .ritual)
            return
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            index = opening
            path = [.overdueReview]
        }
    }

    private func header(_ prompt: JournalPrompt) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(prompt.ref.title)
                .font(Theme.serifLarge)
                .foregroundStyle(Theme.ink)

            if prompts.count > 1 {
                HStack(spacing: 6) {
                    ForEach(Array(prompts.enumerated()), id: \.element.id) { position, _ in
                        Capsule()
                            .fill(position <= index ? Theme.accent : Theme.ink.opacity(0.12))
                            .frame(height: 3)
                    }
                }
                Text("step \(index + 1) of \(prompts.count) — widest first")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
            }
        }
    }

    private var advanceBar: some View {
        Button {
            Haptics.tap()
            if index < prompts.count - 1 {
                withAnimation(.smooth(duration: 0.25)) { index += 1 }
            } else {
                finish()
            }
        } label: {
            HStack(spacing: 8) {
                Text(index < prompts.count - 1 ? "next" : "done")
                Image(systemName: index < prompts.count - 1 ? "arrow.right" : "checkmark")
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

    private func finish() {
        // Raising the sheet is not completion. In particular, an Action Button
        // capture may temporarily suspend this flow and must not consume it.
        vault.markJournalPromptsSeen(prompts)
        vault.flush()
        Haptics.success()
        dismiss()
    }
}

private enum PromptRoute: Hashable {
    case overdueReview
}

// MARK: - Opening: what's ahead

/// What's due, what's still open, what's looming, what's running — scaled to
/// whichever span is being opened.
struct OpeningBrief: View {
    let ref: PageRef
    var onStartOverdueReview: (() -> Void)?

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @State private var waitingRequest: WaitingSheetRequest?

    private var span: DateInterval {
        ref.interval ?? DateInterval(start: Date().startOfDay, duration: 86_400)
    }

    /// How far past the span counts as "coming up".
    private var horizonDays: Int {
        switch ref.kind {
        case .month: return 90
        case .week:  return 30
        default:     return 14
        }
    }

    private var spanNoun: String {
        switch ref.kind {
        case .month: return "this month"
        case .week:  return "this week"
        default:     return "today"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if ref.kind == .day { OverdueSection(onStartReview: onStartOverdueReview) }

            if isClear {
                clearNote
            } else {
                dueBlock
                loomingBlock
                projectsBlock
            }
            WaitingStrip(ref: ref, request: $waitingRequest)
            InboxCheck(ref: ref, phase: .opening)
        }
        // Hosted by the brief, not the strip, so the last item written out
        // leaves the sheet on its end state.
        .waitingSheets($waitingRequest)
    }

    private var isClear: Bool {
        dueNow.isEmpty && looming.isEmpty && runningProjects.isEmpty
            && (ref.kind != .day || vault.overdueEntries().isEmpty)
    }

    private var clearNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("a clear page.")
                .font(.system(.title3, design: .serif))
                .foregroundStyle(Theme.ink)
            Text("nothing is due, nothing is looming.")
                .font(Theme.label(.footnote))
                .foregroundStyle(Theme.faintInk)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
    }

    // MARK: Due inside the span

    private var dueNow: [Entry] {
        // Use one date-aware query for both local and visiting entries. Starting
        // with every entry physically stored on `ref` made a rescheduled event
        // appear in today's block even when its event date was tomorrow, then
        // appear a second time under Coming up.
        vault.entries(in: span)
            .filter { $0.state.isOutstanding }
            .sorted { lhs, rhs in
                let lhsDay = lhs.date ?? lhs.due ?? lhs.home.anchorDate ?? span.start
                let rhsDay = rhs.date ?? rhs.due ?? rhs.home.anchorDate ?? span.start
                if !Calendar.current.isDate(lhsDay, inSameDayAs: rhsDay) {
                    return lhsDay < rhsDay
                }
                return (lhs.startMinute ?? 1440, lhs.sortWeight)
                    < (rhs.startMinute ?? 1440, rhs.sortWeight)
            }
    }

    /// A week/month preview needs the date even when the entry also has a
    /// clock time. Showing only "10:30–10:50" in a month made the event's day
    /// impossible to tell.
    private func dueTrailing(for entry: Entry) -> String {
        guard ref.kind != .day else {
            return entry.timeLabel ?? entry.home.shortTitle
        }

        guard let date = entry.date ?? entry.due ?? entry.home.anchorDate else {
            return entry.timeLabel ?? entry.home.shortTitle
        }

        let day: String
        if ref.kind == .week {
            day = date.formatted(.dateTime.weekday(.abbreviated).day()).lowercased()
        } else {
            day = date.formatted(.dateTime.month(.abbreviated).day()).lowercased()
        }
        if let time = entry.timeLabel { return "\(day) · \(time)" }
        return day
    }

    @ViewBuilder
    private var dueBlock: some View {
        if !dueNow.isEmpty {
            SectionBlock(title: "due \(spanNoun)", count: dueNow.count) {
                VStack(spacing: 0) {
                    let shown = Array(dueNow.prefix(8))
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                        briefRow(entry, trailing: dueTrailing(for: entry))
                        if index < shown.count - 1 { RowDivider() }
                    }
                    if dueNow.count > shown.count { moreLine(dueNow.count - shown.count) }
                }
            }
        }
    }

    // MARK: Looming

    private var looming: [Entry] {
        let start = span.end
        let end = start.adding(horizonDays, .day)
        let window = DateInterval(start: start, end: end)

        var result: [Entry] = []
        for page in vault.pages.values {
            for entry in page.entries where entry.state.isOutstanding {
                guard let anchor = entry.due ?? entry.date, window.contains(anchor) else { continue }
                result.append(entry)
            }
        }
        return result.sorted { ($0.due ?? $0.date ?? .distantFuture) < ($1.due ?? $1.date ?? .distantFuture) }
    }

    @ViewBuilder
    private var loomingBlock: some View {
        if !looming.isEmpty {
            SectionBlock(title: "coming up", count: looming.count) {
                VStack(spacing: 0) {
                    let shown = Array(looming.prefix(6))
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                        briefRow(entry, trailing: countdown(to: entry.due ?? entry.date))
                        if index < shown.count - 1 { RowDivider() }
                    }
                    if looming.count > shown.count { moreLine(looming.count - shown.count) }
                }
            }
        }
    }

    private func countdown(to target: Date?) -> String {
        guard let target else { return "" }
        let cal = Calendar.current
        let days = cal.dateComponents([.day],
                                      from: cal.startOfDay(for: Date()),
                                      to: cal.startOfDay(for: target)).day ?? 0
        switch days {
        case 0:  return "today"
        case 1:  return "tomorrow"
        default: return "in \(days)d"
        }
    }

    // MARK: Projects

    private var runningProjects: [LongTask] {
        vault.longTasks
            .filter(vault.isRootLongTask)
            .filter { !$0.isArchived && !vault.isComplete($0) }
            .filter { task in
                guard let start = task.start else { return true }
                return start <= span.end.adding(horizonDays, .day)
            }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }

    @ViewBuilder
    private var projectsBlock: some View {
        if !runningProjects.isEmpty {
            SectionBlock(title: "open projects", count: runningProjects.count) {
                VStack(spacing: 0) {
                    let shown = Array(runningProjects.prefix(4))
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, task in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Image(systemName: "flag")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.accent)
                                Text(task.title)
                                    .font(.system(.subheadline, design: .serif))
                                    .foregroundStyle(Theme.ink)
                                Spacer(minLength: 6)
                                Text(task.due.map { countdown(to: $0) } ?? "no deadline")
                                    .font(Theme.label(.caption2))
                                    .foregroundStyle(Theme.faintInk)
                            }
                            ProgressTrack(completion: vault.completion(of: task),
                                          elapsed: task.elapsedFraction)
                        }
                        .padding(.vertical, 9)
                        if index < shown.count - 1 { RowDivider() }
                    }
                    if runningProjects.count > shown.count {
                        moreLine(runningProjects.count - shown.count)
                    }
                }
            }
        }
    }

    // MARK: Bits

    private func briefRow(_ entry: Entry, trailing: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            BulletGlyph(kind: entry.kind, state: entry.state,
                        signifiers: entry.signifiers, size: 12)
            Text(entry.title)
                .font(.system(.subheadline, design: .serif))
                .foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 6)
            if !trailing.isEmpty {
                Text(trailing)
                    .font(Theme.label(.caption2))
                    .foregroundStyle(entry.isOverdue ? Theme.accent : Theme.faintInk)
            }
        }
        .padding(.vertical, 9)
    }

    private func moreLine(_ count: Int) -> some View {
        Text("+\(count) more")
            .font(Theme.label(.caption2))
            .foregroundStyle(Theme.faintInk)
            .padding(.top, 8)
    }
}

// MARK: - Closing: what happened

/// Reflection, the sentence (days only), and the habits for that span.
struct ClosingReview: View {
    let ref: PageRef

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    private var cadence: HabitCadence {
        switch ref.kind {
        case .month: return .monthly
        case .week:  return .weekly
        default:     return .daily
        }
    }

    private var reflectionPrompt: String {
        switch ref.kind {
        case .month: return "what did this month amount to?"
        case .week:  return "how did the week go?"
        default:     return "what was today actually like?"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            MarkdownSection(
                title: "reflection",
                text: Binding(
                    get: { vault.page(ref).doc.body(of: "Reflection") },
                    set: { newValue in vault.update(ref) { $0.doc.setBody(newValue, of: "Reflection") } }
                ),
                placeholder: reflectionPrompt,
                minHeight: 180,
                onWikiLink: { target in
                    if let note = vault.resolveLink(target) { navigator.push(.note(note.path)) }
                }
            )

            if ref.kind == .day {
                VStack(alignment: .leading, spacing: 8) {
                    Text("the day in a sentence")
                        .font(Theme.label())
                        .foregroundStyle(Theme.faintInk)
                    DaySummaryCard(ref: ref)
                }
            }

            habitsBlock
            InboxCheck(ref: ref, phase: .closing)
        }
    }

    @ViewBuilder
    private var habitsBlock: some View {
        let habits = vault.habits.filter { !$0.isArchived && $0.cadence == cadence }
        if !habits.isEmpty {
            SectionBlock(title: "\(cadence.rawValue) habits") {
                VStack(spacing: 0) {
                    ForEach(Array(habits.enumerated()), id: \.element.id) { index, habit in
                        HabitTrackRow(habit: habit, ref: ref)
                        if index < habits.count - 1 { RowDivider() }
                    }
                }
            }
        }
    }
}

// MARK: - Inbox check

/// Part of both daily rituals: look at what you caught and didn't place.
///
/// Opening the day, it's the pile you're carrying in. Closing it, it's the
/// pile you'd be carrying into tomorrow. Either way you can migrate straight
/// from here (see `EntryHint.migrateGesture`).
struct InboxCheck: View {
    let ref: PageRef
    let phase: JournalPrompt.Phase

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    /// False in the ritual, where nothing may move the journal underneath.
    @Environment(\.entryPageLinksAllowed) private var pageLinksAllowed

    private var caught: [Entry] {
        vault.entries(on: .inbox)
            .filter { $0.state.isOutstanding }
            .sorted { $0.sortWeight < $1.sortWeight }
    }

    private var prompt: String {
        phase == .opening
            ? "caught since you last looked — place what belongs in today"
            : "still unplaced — don't carry it into tomorrow"
    }

    var body: some View {
        // The check belongs to the day; a month opening shouldn't nag about it.
        if ref.kind == .day {
            SectionBlock(title: "caught",
                         count: caught.count,
                         opens: .caughtPile,
                         destination: headerDestination) {
                if caught.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.accent)
                        Text("nothing waiting — the pile is clear.")
                            .font(Theme.label(.footnote))
                            .foregroundStyle(Theme.faintInk)
                    }
                    .padding(.vertical, 8)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(prompt)
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk)
                            .padding(.bottom, 6)

                        ForEach(Array(caught.enumerated()), id: \.element.id) { index, entry in
                            EntryRow(entry: entry, showsDate: true)
                            if index < caught.count - 1 { RowDivider() }
                        }

                        Text("to migrate a line, \(EntryHint.migrateGesture)")
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk.opacity(0.8))
                            .padding(.top, 10)
                    }
                }
            }
        }
    }

    /// Hidden where page links are (the ritual), like every header `›`.
    private var headerDestination: (() -> Void)? {
        guard HeaderDestination.shown(.caughtPile, pageLinksAllowed: pageLinksAllowed) != nil else { return nil }
        return { openInbox() }
    }

    private func openInbox() {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            navigator.open(.inbox)
        }
    }
}
