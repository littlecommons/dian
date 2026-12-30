//
//  DayView.swift
//  dian
//
//  The daily log — where the journal actually gets used.
//
//  Switching days never navigates: the week strip changes the date in place,
//  and swiping the strip moves a week. So you can move through a fortnight
//  without ever touching a back button, and "today" is always right there.
//

import SwiftUI

struct DayView: View {
    /// When true this is the Today tab's root: it follows `navigator.focusedDay`
    /// so anything in the app can steer it. When pushed, it holds its own date.
    var isRoot: Bool = false
    var date: Date = Date()

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    @State private var localDate: Date = Date()
    @State private var didLoad = false
    @State private var appleExportMessage: String?
    @State private var waitingRequest: WaitingSheetRequest?
    /// iPhone: Settings as a sheet, the same one Index's gear presents.
    @State private var showSettings = false
    /// Whether the name fits beside the bird, top left.
    @State private var signatureHasRoom = true
    @Environment(\.horizontalSizeClass) private var widthClass
    /// The one day whose Open tasks were hidden; any other day shows them.
    @AppStorage("openTasksHiddenOnDay") private var openTasksHiddenOnDay = ""

    private var showsPeriodTasks: Bool { openTasksHiddenOnDay != ref.id }

    /// The day being shown — the navigator's when we're the tab root.
    private var day: Date {
        isRoot ? navigator.focusedDay : localDate
    }

    private var dayBinding: Binding<Date> {
        Binding(
            get: { day },
            set: { newValue in
                if isRoot { navigator.focusedDay = newValue } else { localDate = newValue }
            }
        )
    }

    private var ref: PageRef { .day(day) }
    private var isToday: Bool { day.isSameDay(as: Date()) }

    /// Match WeekStrip's locale-aware visible dates exactly. Journal week
    /// pages remain ISO weeks, but the compact day picker follows the user's
    /// calendar; using the ISO page interval here can omit a visible Sunday in
    /// locales whose week starts on Sunday.
    private var stripInterval: DateInterval {
        let calendar = Calendar.current
        guard let start = calendar.dateInterval(of: .weekOfYear, for: day)?.start,
              let end = calendar.date(byAdding: .day, value: 7, to: start)
        else { return DateInterval(start: day.startOfDay, duration: 7 * 86_400) }
        return DateInterval(start: start, end: end)
    }

    var body: some View {
        let weekEntries = vault.calendarEntriesByDay(in: stripInterval)

        ZStack {
            Theme.paper.ignoresSafeArea()

            VStack(spacing: 0) {
                WeekStrip(selected: dayBinding) { candidate in
                    weekEntries[DateKey.day(candidate)]?
                        .filter { $0.state.isOutstanding }.count ?? 0
                }
                .background(Theme.paper)
                .overlay(alignment: .bottom) { RowDivider() }

                #if os(iOS)
                // Something written here hasn't reached iCloud yet.
                SyncBacklogLine(insets: EdgeInsets(top: 8, leading: 18, bottom: 8, trailing: 18))
                #endif

                ScrollView {
                    // In job order (`TodaySection.order`): what's waiting,
                    // what's owed, what today holds, then reflection. Only
                    // today carries the debt; past days are history.
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(TodaySection.order(isToday: isToday), id: \.self) { section in
                            block(section)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 16)
                    // Room for the last block to scroll clear of the `+`.
                    .padding(.bottom, ThumbAdd.pageBottomPadding)
                }
                .id(ref.raw)
            }
        }
        .onGeometryChange(for: Bool.self) { [widthClass] page in
            ByLittleCommons.nameFits(page.size.width + page.safeAreaInsets.leading + page.safeAreaInsets.trailing,
                                     isCompact: widthClass == .compact)
        } action: { signatureHasRoom = $0 }
        .thumbAdd(ref)
        .navigationTitle(isRoot ? "" : ref.shortTitle)
        .dianInlineTitle()
        .keyboardDone()
        .toolbar { toolbarContent }
        .alert("apple calendar", isPresented: Binding(
            get: { appleExportMessage != nil },
            set: { if !$0 { appleExportMessage = nil } }
        )) {
            Button("ok", role: .cancel) {}
        } message: {
            Text(appleExportMessage ?? "")
        }
        // Hosted here, not by the strip, so the last item written out leaves
        // the sheet up on its own end state.
        .waitingSheets($waitingRequest)
        #if os(iOS)
        .sheet(isPresented: $showSettings) { SettingsView() }
        #endif
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            if !isRoot { localDate = date }
        }
    }

    @ViewBuilder
    private func block(_ section: TodaySection) -> some View {
        switch section {
        case .heading:     heading
        case .waiting:     WaitingStrip(ref: ref, request: $waitingRequest)
        case .overdue:     OverdueSection()
        case .log:         logBlock
        case .openTasks:   openPeriodTasksBlock
        case .projects:    applicableProjectsBlock
        case .dayCalendar: DayCalendarPreview(date: day)
        case .habits:      habitsBlock
        case .dayMark:     dayMarkBlock
        case .writing:     writingBlocks
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .dianTrailing) {
            Button {
                Haptics.tap()
                navigator.push(.search)
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel("search")
            .tint(Theme.accent)
        }

        // The way back after a day jump leads; `today` follows it (D8).
        if isRoot, let origin = navigator.dayJump.pending?.origin {
            ToolbarItem(placement: .dianLeading) {
                BackChip(origin: origin) { navigator.returnFromDayJump() }
            }
        }
        if !isToday {
            ToolbarItem(placement: .dianLeading) {
                Button {
                    Haptics.tap()
                    withAnimation(.smooth(duration: 0.25)) { dayBinding.wrappedValue = Date() }
                } label: {
                    Label("today", systemImage: "sun.max")
                        .font(Theme.label(.subheadline))
                }
                .tint(Theme.accent)
            }
        }
        // The corner belongs to those two; the signature only fills it when free.
        if isRoot, isToday, navigator.dayJump.pending == nil {
            ByLittleCommons(showsName: signatureHasRoom)
        }
        ToolbarItem(placement: .dianTrailing) {
            // The week and month are the heading's breadcrumb chips, always
            // visible; Settings is one tap from where you spend your time (D9).
            Menu {
                Button {
                    navigator.push(.history)
                } label: { Label("history", systemImage: "clock.arrow.circlepath") }

                Button(action: exportDayCalendar) {
                    Label("export day calendar", systemImage: "calendar.badge.plus")
                }

                Divider()

                #if os(macOS)
                SettingsLink {
                    Label("settings", systemImage: "gearshape")
                }
                #else
                Button {
                    showSettings = true
                } label: { Label("settings", systemImage: "gearshape") }
                #endif
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .tint(Theme.accent)
        }
    }

    private func exportDayCalendar() {
        do {
            let result = try AppleCalendarBridge.shared.exportDayCalendar(
                vault.entries(on: ref), on: day
            )
            Haptics.success()
            if result.exported == 0, result.skippedAppleItems == 0 {
                appleExportMessage = "nothing is scheduled on this day."
            } else if result.exported == 0 {
                appleExportMessage = "everything scheduled here already came from apple calendar. nothing was duplicated."
            } else {
                let skipped = result.skippedAppleItems > 0
                    ? " \(result.skippedAppleItems) apple item\(result.skippedAppleItems == 1 ? " was" : "s were") skipped to avoid duplicates."
                    : ""
                appleExportMessage = "copied \(result.exported) scheduled item\(result.exported == 1 ? "" : "s") to apple calendar.\(skipped)"
            }
        } catch {
            Haptics.soft()
            appleExportMessage = error.localizedDescription
        }
    }

    // MARK: Heading

    private var heading: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                DayName(day: day, weekday: Theme.serifLarge,
                        date: .system(.title3, design: .serif))

                if !vault.page(ref).dayEmoji.isEmpty {
                    Text(vault.page(ref).dayEmoji)
                        .font(.title2)
                }

                Spacer()
            }

            if !vault.page(ref).summary.isEmpty {
                Text(vault.page(ref).summary)
                    .font(.system(.subheadline, design: .serif).italic())
                    .foregroundStyle(Theme.faintInk)
            }

            BreadcrumbBar(refs: [.week(day), .month(day)])
                .padding(.top, 2)
        }
    }

    private var dayMarkBlock: some View {
        SectionBlock(title: "day mark") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("emoji")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                    TextField("🙂", text: Binding(
                        get: { vault.page(ref).dayEmoji },
                        set: { value in vault.update(ref) { $0.dayEmoji = value } }
                    ))
                    .font(.title2)
                    .frame(width: 54)
                    .multilineTextAlignment(.center)
                    .textFieldStyle(.roundedBorder)
                    Spacer(minLength: 0)
                }

                RatingPips(label: "rating", value: Binding(
                    get: { vault.page(ref).dayRating },
                    set: { value in vault.update(ref) { $0.dayRating = value } }
                ))
            }
        }
    }

    // MARK: The log

    private var logBlock: some View {
        let entries = vault.entries(on: ref)
        // The widgets show the same order (`liveLogOrder`).
        let live = VaultStore.liveLogOrder(entries.filter { $0.state.isOutstanding })
        let closed = entries.filter { !$0.state.isOutstanding }

        return SectionBlock(title: "log", count: live.count) {
            VStack(alignment: .leading, spacing: 0) {
                if live.isEmpty && closed.isEmpty {
                    EmptyHint(text: "a clear page. write the first thing below.")
                }

                ForEach(Array(live.enumerated()), id: \.element.id) { index, entry in
                    EntryRow(entry: entry)
                    if index < live.count - 1 { RowDivider() }
                }

                if !closed.isEmpty {
                    if !live.isEmpty { RowDivider().padding(.vertical, 4) }
                    ForEach(closed) { entry in
                        EntryRow(entry: entry)
                    }
                }

                QuickAddBar(destination: ref, placeholder: "add to this day…")
                    .padding(.top, live.isEmpty && closed.isEmpty ? 4 : 12)
            }
        }
    }

    // MARK: Projects active on this day

    @ViewBuilder
    private var openPeriodTasksBlock: some View {
        let tasks = vault.openPeriodTasks(asOf: day)
        if !tasks.isEmpty {
            if showsPeriodTasks {
                // The one action a header used to carry lives in its
                // section, in words (D6).
                SectionBlock(title: "open tasks", count: tasks.count) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(tasks.enumerated()), id: \.element.id) { index, entry in
                            EntryRow(entry: entry, isVisiting: true, showsDate: true)
                            if index < tasks.count - 1 { RowDivider() }
                        }
                        Button(action: hideOpenTasks) {
                            Text("hide for today")
                                .font(Theme.label(.caption2))
                                .foregroundStyle(Theme.faintInk)
                                .frame(minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 2)
                    }
                }
                .accessibilityAction(named: "hide for today", hideOpenTasks)
            } else {
                Button {
                    withAnimation(.smooth) { openTasksHiddenOnDay = "" }
                } label: {
                    Label("show \(tasks.count) open task\(tasks.count == 1 ? "" : "s")",
                          systemImage: "chevron.down")
                        .font(Theme.label(.caption))
                        .foregroundStyle(Theme.faintInk)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func hideOpenTasks() {
        Haptics.tap()
        withAnimation(.smooth) { openTasksHiddenOnDay = ref.id }
    }

    private var applicableProjects: [LongTask] {
        guard let interval = ref.interval else { return [] }
        return vault.longTasks(in: interval)
            .filter { !vault.isComplete($0) }
    }

    @ViewBuilder
    private var applicableProjectsBlock: some View {
        let projects = applicableProjects
        if !projects.isEmpty {
            SectionBlock(
                title: "projects active this day",
                count: projects.count,
                opens: .projects,
                destination: { navigator.push(.projects) }
            ) {
                VStack(spacing: 0) {
                    ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                        LongTaskRow(task: project, compact: true)
                        if index < projects.count - 1 { RowDivider() }
                    }
                }
            }
        }
    }

    // MARK: Habits

    @ViewBuilder
    private var habitsBlock: some View {
        let habits = vault.habits.filter { !$0.isArchived && $0.cadence == .daily }
        if !habits.isEmpty {
            SectionBlock(title: "habits",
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

    // MARK: Writing

    private var writingBlocks: some View {
        SectionBlock(title: "writing") {
            VStack(spacing: 0) {
                WritingRow(ref: ref, heading: "Prelude")
                RowDivider()
                WritingRow(ref: ref, heading: "Reflection")
                RowDivider()
                // Shown once, in the heading; here it says only whether
                // it's written.
                CollapsibleBlock(title: "the day in a sentence",
                                 preview: DaySentenceRules.writingPreview(summary: vault.page(ref).summary)) {
                    DaySummaryCard(ref: ref)
                        // DayView changes its ref in place. A fresh identity
                        // keeps an active draft attached to the day it began on.
                        .id(ref.raw)
                }
                .padding(.vertical, 10)
            }
        }
    }

    private func previewOf(_ heading: String) -> String {
        vault.page(ref).doc.body(of: heading)
            .components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
    }
}
