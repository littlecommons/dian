//
//  PageViews.swift
//  dian
//
//  The month and the week: one scrolling page each, everything visible.
//  Prelude and reflection are the only things that collapse, and they show
//  their first line when closed.
//

import SwiftUI

// MARK: - Month

struct MonthPageView: View {
    var month: Date = Date()

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    @State private var current: Date = Date()
    @State private var didLoad = false
    @State private var waitingRequest: WaitingSheetRequest?
    @State private var monthOpen = true
    @State private var isWide = false
    @State private var position = ScrollPosition()

    private var ref: PageRef { .month(current) }
    private var interval: DateInterval {
        ref.interval ?? DateInterval(start: current, duration: 2_592_000)
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18,
                           pinnedViews: monthOpen || isWide ? [] : [.sectionHeaders]) {
                    CalendarSection(day: $current, monthOpen: $monthOpen, isWide: isWide,
                                    onJump: { position.scrollTo(edge: .top) })

                    WaitingStrip(ref: ref, request: $waitingRequest)

                    PageTaskSection(ref: ref)

                    longTasksBlock
                    weeksBlock

                    SectionBlock(title: "writing") {
                        VStack(spacing: 0) {
                            WritingRow(ref: ref, heading: "Prelude")
                            RowDivider()
                            WritingRow(ref: ref, heading: "Reflection")
                        }
                    }
                }
                .calendarPage(isWide: $isWide)
            }
            .scrollPosition($position)
        }
        .thumbAdd(ref)
        .environment(\.dayJumpOrigin, .page(ref))
        .navigationTitle(current.formatted(.dateTime.month(.abbreviated).year()).lowercased())
        .dianInlineTitle()
        .calendarOwnsTitle()
        .toolbar {
            ToolbarItem(placement: .dianTrailing) {
                Button {
                    Haptics.tap()
                    navigator.goToToday()
                } label: { Label("today", systemImage: "sun.max").labelStyle(.iconOnly) }
                    .tint(Theme.accent)
            }
        }
        .waitingSheets($waitingRequest)
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            let days = CalendarWeeks.month(of: month).flatMap { $0 }
                .filter { CalendarWeeks.isInMonth($0, of: month) }
            current = CalendarWeeks.landing(in: days, from: month == month.startOfMonth ? Date() : month)
        }
    }

    @ViewBuilder
    private var longTasksBlock: some View {
        let tasks = vault.longTasks(in: interval)
        if !tasks.isEmpty {
            SectionBlock(title: "projects running through", count: tasks.count) {
                VStack(spacing: 0) {
                    ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                        LongTaskRow(task: task)
                        if index < tasks.count - 1 { RowDivider() }
                    }
                }
            }
        }
    }

    private var weeksBlock: some View {
        SectionBlock(title: "weeks") {
            VStack(spacing: 0) {
                ForEach(Array(weekStarts.enumerated()), id: \.element) { index, weekStart in
                    let weekRef = PageRef.week(weekStart)
                    Button {
                        Haptics.tap()
                        navigator.push(.page(weekRef))
                    } label: {
                        DisclosureRow(
                            title: weekRef.title,
                            detail: weekDetail(weekRef),
                            symbol: "calendar.day.timeline.left",
                            badge: vault.openEntries(on: weekRef).count,
                            emphasised: weekRef.contains(Date())
                        )
                    }
                    .buttonStyle(.plain)
                    if index < weekStarts.count - 1 { RowDivider() }
                }
            }
        }
    }

    private func weekDetail(_ weekRef: PageRef) -> String {
        weekRef.contains(Date()) ? "this week" : ""
    }

    /// One entry per ISO week touching this month.
    private var weekStarts: [Date] {
        var result: [Date] = []
        var seen: Set<String> = []
        var cursor = interval.start
        while cursor < interval.end {
            let key = DateKey.week(cursor)
            if !seen.contains(key) {
                seen.insert(key)
                result.append(cursor)
            }
            cursor = cursor.adding(1, .day)
        }
        return result
    }

    private func previewOf(_ heading: String) -> String {
        vault.page(ref).doc.body(of: heading)
            .components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
    }
}

// MARK: - Week

struct WeekPageView: View {
    var week: Date = Date()
    /// True when this is the Log tab's root — no back button, and it follows
    /// today rather than a captured date.
    var isRoot: Bool = false

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    @State private var current: Date = Date()
    @State private var didLoad = false
    @State private var waitingRequest: WaitingSheetRequest?
    @State private var monthOpen = false
    @State private var isWide = false
    @State private var position = ScrollPosition()

    private var ref: PageRef { .week(current) }
    private var interval: DateInterval {
        ref.interval ?? DateInterval(start: current, duration: 604_800)
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18,
                           pinnedViews: monthOpen || isWide ? [] : [.sectionHeaders]) {
                    CalendarSection(day: $current, monthOpen: $monthOpen, isWide: isWide,
                                    onJump: { position.scrollTo(edge: .top) })

                    waysOut

                    WaitingStrip(ref: ref, request: $waitingRequest)

                    daysBlock

                    PageTaskSection(ref: ref)

                    PageHabitSection(ref: ref, cadence: .weekly)

                    SectionBlock(title: "writing") {
                        VStack(spacing: 0) {
                            WritingRow(ref: ref, heading: "Prelude")
                            RowDivider()
                            WritingRow(ref: ref, heading: "Reflection")
                        }
                    }
                }
                .calendarPage(isWide: $isWide)
            }
            .scrollPosition($position)
        }
        .thumbAdd(ref)
        .environment(\.dayJumpOrigin, .page(ref))
        .navigationTitle(ref.shortTitle)
        .dianInlineTitle()
        .calendarOwnsTitle()
        .toolbar {
            ToolbarItem(placement: .dianLeading) {
                if isRoot {
                    Button {
                        Haptics.tap()
                        navigator.push(.monthlyLog)
                    } label: {
                        Label("months", systemImage: "calendar")
                            .font(Theme.label(.subheadline))
                    }
                    .tint(Theme.accent)
                }
            }
            ToolbarItem(placement: .dianTrailing) {
                Button {
                    Haptics.tap()
                    navigator.goToToday()
                } label: { Label("today", systemImage: "sun.max").labelStyle(.iconOnly) }
                    .tint(Theme.accent)
            }
        }
        .waitingSheets($waitingRequest)
        .onAppear {
            if adoptRestoredWeek() { return }
            guard !didLoad else { return }
            didLoad = true
            current = week
        }
        .onChange(of: navigator.pendingLogRootWeek) { _, _ in _ = adoptRestoredWeek() }
    }

    /// A back chip returning to the Log root names the week you were on.
    private func adoptRestoredWeek() -> Bool {
        guard isRoot, navigator.pendingLogRootWeek != nil,
              let restored = navigator.takeLogRootWeek() else { return false }
        didLoad = true
        current = CalendarWeeks.landing(in: CalendarWeeks.week(of: restored), from: current)
        return true
    }

    /// The month's own page (its tasks and writing), and what's further off.
    private var waysOut: some View {
        HStack(spacing: 10) {
            jumpButton(PageRef.month(current).shortTitle, symbol: "calendar") {
                navigator.push(.page(.month(current)))
            }
            if isRoot {
                jumpButton("future log", symbol: "calendar.badge.clock") {
                    navigator.push(.futureLog)
                }
            }
        }
    }

    private func jumpButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11))
                Text(title)
            }
            .font(Theme.label(.caption))
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .paperCard(cornerRadius: 10)
        }
        .buttonStyle(.plain)
    }

    /// Days go near the top — on a week page, the days are the point.
    private var daysBlock: some View {
        SectionBlock(title: "days") {
            VStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element) { index, day in
                    let dayRef = PageRef.day(day)
                    Button {
                        Haptics.tap()
                        navigator.openDay(day, returningTo: .page(ref))
                    } label: {
                        DisclosureRow(
                            title: day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)).lowercased(),
                            detail: dayDetail(dayRef),
                            symbol: nil,
                            badge: vault.openEntries(on: dayRef).count,
                            emphasised: day.isSameDay(as: Date())
                        )
                    }
                    .buttonStyle(.plain)
                    if index < days.count - 1 { RowDivider() }
                }
            }
        }
    }

    private func dayDetail(_ dayRef: PageRef) -> String {
        let summary = vault.page(dayRef).summary
        if !summary.isEmpty { return summary }
        return dayRef.contains(Date()) ? "today" : ""
    }

    private var days: [Date] {
        var result: [Date] = []
        var cursor = interval.start
        while cursor < interval.end {
            result.append(cursor)
            cursor = cursor.adding(1, .day)
        }
        return result
    }

    private func previewOf(_ heading: String) -> String {
        vault.page(ref).doc.body(of: heading)
            .components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
    }
}

// MARK: - Writing sections bound to a page

/// A markdown section that reads and writes straight through to the vault.
struct PageWritingSection: View {
    let ref: PageRef
    let heading: String
    let title: String
    var placeholder: String
    var minHeight: CGFloat = 160

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    var body: some View {
        MarkdownSection(
            title: title,
            text: Binding(
                get: { vault.page(ref).doc.body(of: heading) },
                set: { newValue in vault.update(ref) { $0.doc.setBody(newValue, of: heading) } }
            ),
            placeholder: placeholder,
            minHeight: minHeight,
            onWikiLink: { target in
                if let note = vault.resolveLink(target) { navigator.push(.note(note.path)) }
            }
        )
    }
}

// MARK: - Task list for a page

/// Everything you owe this span: what lives here, plus anything due inside it
/// that lives somewhere else (shown, never moved).
struct PageTaskSection: View {
    let ref: PageRef

    @Environment(VaultStore.self) private var vault

    @State private var showClosed = false
    @State private var sort: SortOrder = .importance

    enum SortOrder: String, CaseIterable, Identifiable {
        case importance, flexibility, due
        var id: String { rawValue }
        var label: String {
            switch self {
            case .importance:  return "most important"
            case .flexibility: return "least flexible"
            case .due:         return "soonest due"
            }
        }
    }

    private var live: [Entry] {
        sorted(vault.entries(on: ref).filter { $0.state.isOutstanding })
    }

    private var closed: [Entry] {
        vault.entries(on: ref).filter { !$0.state.isOutstanding }
    }

    private func sorted(_ entries: [Entry]) -> [Entry] {
        switch sort {
        case .importance:
            return entries.sorted { $0.sortWeight < $1.sortWeight }
        case .flexibility:
            // Least flexible first — the things that can't move.
            return entries.sorted { ($0.flexibility ?? 11) < ($1.flexibility ?? 11) }
        case .due:
            return entries.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        }
    }

    var body: some View {
        SectionBlock(title: ref.kind == .day ? "log" : "tasks", count: live.count) {
            VStack(alignment: .leading, spacing: 0) {
                if live.count > 1 {
                    Picker("sort", selection: $sort) {
                        ForEach(SortOrder.allCases) { order in Text(order.label).tag(order) }
                    }
                    .pickerStyle(.menu)
                    .font(Theme.label(.caption2))
                    .tint(Theme.faintInk)
                    .padding(.bottom, 4)
                }

                if live.isEmpty && closed.isEmpty {
                    EmptyHint(text: "nothing owed here yet.")
                }

                ForEach(Array(live.enumerated()), id: \.element.id) { index, entry in
                    EntryRow(entry: entry, showsDate: ref.kind != .day)
                    if index < live.count - 1 { RowDivider() }
                }

                if !closed.isEmpty {
                    RowDivider().padding(.vertical, 4)
                    Button {
                        Haptics.tap()
                        withAnimation(.smooth(duration: 0.2)) { showClosed.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .rotationEffect(.degrees(showClosed ? 90 : 0))
                            Text("\(closed.count) closed out")
                            Spacer()
                        }
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showClosed {
                        ForEach(closed) { entry in
                            EntryRow(entry: entry, showsDate: ref.kind != .day)
                        }
                    }
                }

                QuickAddBar(destination: ref,
                            placeholder: ref.kind == .month ? "add to this month…" : "add to this week…")
                    .padding(.top, 12)
            }
        }
    }
}

// MARK: - Habits on a page

struct PageHabitSection: View {
    let ref: PageRef
    let cadence: HabitCadence

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    private var habits: [Habit] {
        vault.habits.filter { !$0.isArchived && $0.cadence == cadence }
    }

    var body: some View {
        if !habits.isEmpty {
            SectionBlock(title: "\(cadence.rawValue) habits",
                         opens: .habits,
                         destination: { navigator.push(.habits) }) {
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

// MARK: - Day summary (feeds History)

struct DaySummaryCard: View {
    let ref: PageRef

    @Environment(VaultStore.self) private var vault

    private var cap: Int { vault.settings.historyCharacterCap }
    private var text: String { vault.page(ref).summary }
    private var textBinding: Binding<String> {
        Binding(
            get: { vault.page(ref).summary },
            set: { newValue in
                vault.update(ref) { $0.summary = newValue.cappedToCharacters(cap) }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("", text: textBinding,
                      prompt: Text("what will you remember about this day?")
                        .foregroundColor(Theme.faintInk),
                      axis: .vertical)
                .font(.system(.title3, design: .serif))
                .foregroundStyle(Theme.ink)
                .lineLimit(1...4)

            Rectangle().fill(Theme.hairline).frame(height: 1)

            HStack {
                Text("\(text.count)/\(cap)")
                    .font(Theme.label(.caption2))
                    .monospacedDigit()
                    .foregroundStyle(text.count >= cap ? Theme.accent : Theme.faintInk)
                Spacer()
                Text("this is what history remembers")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
    }
}

// MARK: - Monthly log (the Log tab root)

/// This month up top, the months behind you below, the future log one tap away.
struct MonthlyLogView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    thisMonth
                    jumpRow
                    if !pastMonths.isEmpty { behindYou }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
        }
        .navigationTitle("monthly log")
        .toolbar {
            ToolbarItem(placement: .dianTrailing) {
                Button {
                    Haptics.tap()
                    navigator.goToToday()
                } label: { Label("today", systemImage: "sun.max").labelStyle(.iconOnly) }
                    .tint(Theme.accent)
            }
        }
    }

    private var thisMonth: some View {
        let ref = PageRef.month(Date())
        return Button {
            Haptics.tap()
            navigator.push(.page(ref))
        } label: {
            MonthCard(ref: ref, isCurrent: true)
        }
        .buttonStyle(.plain)
    }

    private var jumpRow: some View {
        HStack(spacing: 10) {
            jumpButton("this week", symbol: "calendar.day.timeline.left") {
                navigator.push(.page(.week(Date())))
            }
            jumpButton("future log", symbol: "calendar.badge.clock") {
                navigator.push(.futureLog)
            }
        }
    }

    private func jumpButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11))
                Text(title)
            }
            .font(Theme.label(.caption))
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .paperCard(cornerRadius: 10)
        }
        .buttonStyle(.plain)
    }

    private var behindYou: some View {
        SectionBlock(title: "behind you") {
            VStack(spacing: 0) {
                ForEach(Array(pastMonths.enumerated()), id: \.element) { index, month in
                    let ref = PageRef.month(month)
                    Button {
                        Haptics.tap()
                        navigator.push(.page(ref))
                    } label: {
                        DisclosureRow(
                            title: ref.title,
                            detail: monthDetail(ref),
                            symbol: "calendar",
                            badge: vault.openEntries(on: ref).count
                        )
                    }
                    .buttonStyle(.plain)
                    if index < pastMonths.count - 1 { RowDivider() }
                }
            }
        }
    }

    private func monthDetail(_ ref: PageRef) -> String {
        let summaries = vault.pages.values.filter {
            $0.ref.kind == .day && !$0.summary.isEmpty && (ref.interval?.contains($0.ref.anchorDate ?? .distantPast) ?? false)
        }.count
        return summaries == 0 ? "" : "\(summaries) days written"
    }

    /// Months that actually have something in them, newest first.
    private var pastMonths: [Date] {
        let current = Date().startOfMonth
        var months: Set<String> = []
        for page in vault.pages.values {
            guard let anchor = page.ref.anchorDate else { continue }
            let start = anchor.startOfMonth
            guard start < current, !page.isEmpty else { continue }
            months.insert(DateKey.month(start))
        }
        return months.compactMap(DateKey.date(fromMonth:)).sorted(by: >)
    }
}

private struct MonthCard: View {
    let ref: PageRef
    var isCurrent: Bool = false

    @Environment(VaultStore.self) private var vault

    var body: some View {
        let open = vault.openEntries(on: ref).count
        let longTasks = ref.interval.map { vault.longTasks(in: $0).count } ?? 0

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    if isCurrent {
                        Text("this month")
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk)
                    }
                    Text(ref.title)
                        .font(Theme.serifLarge)
                        .foregroundStyle(isCurrent ? Theme.accent : Theme.ink)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.faintInk)
            }

            HStack(spacing: 14) {
                statLabel("\(open)", caption: "open")
                statLabel("\(longTasks)", caption: "projects")
                statLabel("\(daysWritten)", caption: "days written")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
    }

    private var daysWritten: Int {
        vault.pages.values.filter {
            $0.ref.kind == .day && !$0.summary.isEmpty
                && (ref.interval?.contains($0.ref.anchorDate ?? .distantPast) ?? false)
        }.count
    }

    private func statLabel(_ value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(.headline, design: .monospaced))
                .foregroundStyle(Theme.ink)
            Text(caption)
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
        }
    }
}

// MARK: - Pages built on the calendar

private extension View {
    /// The strip already names the month and week. On an iPhone Duo a bar
    /// title takes a row of its own, comes and goes with scrolling, and hid
    /// the top of the day after a jump. The title stays for the back menu.
    @ViewBuilder
    func calendarOwnsTitle() -> some View {
        #if os(iOS)
        toolbar(removing: .title)
        #else
        self
        #endif
    }

    /// The Log and month pages' margins, and whether there's room for the
    /// month beside the day.
    func calendarPage(isWide: Binding<Bool>) -> some View {
        padding(.horizontal, CalendarLayout.pageMargin)
            .padding(.top, 4)
            .padding(.bottom, ThumbAdd.pageBottomPadding)
            .frame(maxWidth: CalendarLayout.pageMaxWidth)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: Bool.self) { $0.size.width >= CalendarLayout.wideWidth } action: {
                isWide.wrappedValue = $0
            }
    }
}
