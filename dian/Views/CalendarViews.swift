//
//  CalendarViews.swift
//  dian
//
//  One calendar: a strip of days that unfolds
//  into its month, over the chosen day drawn as a line. The line is the list,
//  the open strip is the month, so there are no modes to choose between.
//
//  Events show by default; tasks don't. The dentist belongs on a calendar,
//  "do homework" doesn't — but the toggle is right there when you want it.
//

import SwiftUI

/// Wide enough for the month and the day side by side: an open iPhone Duo,
/// an iPad, the Mac. Always the width there is, never the device.
enum CalendarLayout {
    static let wideWidth: CGFloat = 700
    static let pageMaxWidth: CGFloat = 1040
    static let pageMargin: CGFloat = 18
}

// MARK: - The calendar on a page

/// Goes straight inside a page's `LazyVStack`: narrow, it's a `Section` whose
/// header (the strip) the page can pin; it never brings a vertical scroll
/// view of its own.
struct CalendarSection: View {
    /// The day the line starts on. The line runs on to the end of its week.
    @Binding var day: Date
    @Binding var monthOpen: Bool
    let isWide: Bool
    /// When set, the calendar shows only this area's items.
    var areaScope: String?
    /// Back to the top of the page, after picking another day.
    var onJump: () -> Void = {}

    @Environment(VaultStore.self) private var vault

    @State private var showEvents = true
    @State private var showTasks = false
    @State private var didConfigure = false
    /// Days whose heading has scrolled up past the strip.
    @State private var passed: Set<String> = []
    @State private var headerHeight: CGFloat = 0
    @State private var adding: AddSlot?

    private struct AddSlot: Identifiable {
        let day: Date
        let minute: Int?
        var id: String { "\(day.dayKey)-\(minute ?? -1)" }
    }

    private var kinds: Set<EntryKind> {
        var set: Set<EntryKind> = []
        if showEvents { set.insert(.event) }
        if showTasks { set.insert(.task) }
        return set
    }

    private var lineDays: [Date] { CalendarWeeks.restOfWeek(from: day) }

    /// The day you're reading, which the strip marks as you scroll.
    private var reading: Date {
        lineDays.last { passed.contains($0.dayKey) } ?? day
    }

    var body: some View {
        let weeks = CalendarWeeks.month(of: day)
        let entries = entriesByDay(in: weeks)

        Group {
            if isWide {
                HStack(alignment: .top, spacing: 32) {
                    StickyColumn { header(weeks: weeks, entries: entries) }
                        .frame(width: 320)
                    line(entries)
                        .frame(maxWidth: 620, alignment: .leading)
                    Spacer(minLength: 0)
                }
            } else {
                Section {
                    line(entries)
                } header: {
                    header(weeks: weeks, entries: entries)
                        .padding(.horizontal, CalendarLayout.pageMargin)
                        // Up past the strip too: pinned, the line would show
                        // in the band between it and the top of the screen.
                        .background(Theme.paper.padding(.top, -160))
                        .padding(.horizontal, -CalendarLayout.pageMargin)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            headerHeight = $0
                        }
                }
            }
        }
        .onAppear {
            guard !didConfigure else { return }
            didConfigure = true
            showEvents = vault.settings.calendarShowsEvents
            showTasks = vault.settings.calendarShowsTasks
        }
        .sheet(item: $adding) { slot in
            // An event, because that's what the calendar shows: a task filed
            // from here would vanish as you added it.
            QuickCatchView(fixedDestination: .day(slot.day),
                           presetKind: .event,
                           presetStartMinute: slot.minute)
        }
    }

    /// One pass over the vault for every cell and row on show.
    private func entriesByDay(in weeks: [[Date]]) -> [String: [Entry]] {
        guard let first = weeks.first?.first, let last = weeks.last?.last else { return [:] }
        return vault.calendarEntriesByDay(in: DateInterval(start: first, end: last.adding(1, .day)),
                                          kinds: kinds,
                                          scopedToArea: areaScope)
            .mapValues { $0.filter { $0.state != .irrelevant } }
    }

    private func header(weeks: [[Date]], entries: [String: [Entry]]) -> some View {
        CalendarHeader(day: day, reading: reading, weeks: weeks, entries: entries,
                       monthOpen: isWide ? .constant(true) : $monthOpen,
                       canFold: !isWide,
                       showEvents: $showEvents, showTasks: $showTasks,
                       pick: pick)
    }

    private func pick(_ picked: Date) {
        day = picked
        onJump()
    }

    private func line(_ entries: [String: [Entry]]) -> some View {
        VStack(alignment: .leading, spacing: 30) {
            ForEach(lineDays, id: \.self) { lineDay in
                DayLineView(day: lineDay,
                            entries: entries[lineDay.dayKey] ?? [],
                            // Capture files on the day, not in the area.
                            add: areaScope == nil ? { adding = AddSlot(day: lineDay, minute: $0) } : nil)
                    .onGeometryChange(for: Bool.self) { [threshold = isWide ? 60 : headerHeight + 60] proxy in
                        proxy.frame(in: .scrollView).minY < threshold
                    } action: { isPast in
                        if isPast { passed.insert(lineDay.dayKey) } else { passed.remove(lineDay.dayKey) }
                    }
            }
        }
        .padding(.top, isWide ? 0 : -8)
    }
}

/// Keeps the month beside the line while the line scrolls, inside the page's
/// one scroll view.
private struct StickyColumn<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var room: CGFloat = 0
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            .visualEffect { [limit = max(0, room - contentHeight)] view, proxy in
                view.offset(y: min(max(0, 12 - proxy.frame(in: .scrollView).minY), limit))
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
    }
}

// MARK: - The strip, and the month it unfolds into

private struct CalendarHeader: View {
    let day: Date
    let reading: Date
    let weeks: [[Date]]
    let entries: [String: [Entry]]
    @Binding var monthOpen: Bool
    let canFold: Bool
    @Binding var showEvents: Bool
    @Binding var showTasks: Bool
    let pick: (Date) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 50
    /// 0 a week, 1 the month, while the handle is being pulled.
    @State private var pull: Double?

    private var unfolded: Double { pull ?? (monthOpen ? 1 : 0) }
    private var readingWeek: Int {
        weeks.firstIndex { $0.contains { $0.isSameDay(as: reading) } } ?? 0
    }

    var body: some View {
        VStack(spacing: 2) {
            titleRow
            weekdayRow
            grid
            ZStack(alignment: .leading) {
                if canFold { handle }
                Text(PageRef.week(reading).shortTitle)
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
                    .frame(minHeight: 28)
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Seven columns can only grow so far; the line below takes any size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    // MARK: Title

    private var titleRow: some View {
        HStack(spacing: 0) {
            if canFold {
                Button { setOpen(!monthOpen) } label: {
                    HStack(spacing: 6) {
                        monthName
                        Image(systemName: "chevron.down")
                            .font(.system(.caption2, weight: .semibold))
                            .foregroundStyle(Theme.faintInk)
                            .rotationEffect(.degrees(unfolded * 180))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(monthOpen ? "folds to the week" : "opens the month")
            } else {
                monthName.frame(minHeight: 44)
            }

            Spacer(minLength: 8)

            if !reading.isSameDay(as: Date()) {
                Button {
                    Haptics.tap()
                    move { pick(Date().startOfDay) }
                } label: {
                    Text("today")
                        .font(Theme.label())
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            pageButton("chevron.left", label: monthOpen ? "previous month" : "previous week") { page(-1) }
            pageButton("chevron.right", label: monthOpen ? "next month" : "next week") { page(1) }
            filterMenu
        }
    }

    private var monthName: some View {
        HStack(spacing: 6) {
            Text(day.formatted(.dateTime.month(.wide)).lowercased())
                .foregroundStyle(Theme.ink)
            Text(day.formatted(.dateTime.year()))
                .foregroundStyle(Theme.faintInk)
        }
        .font(.system(.title3, design: .serif))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.formatted(.dateTime.month(.wide).year()).lowercased())
        .accessibilityAddTraits(.isHeader)
    }

    private func pageButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(Theme.faintInk)
                .frame(width: 38, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var filterMenu: some View {
        Menu {
            Toggle("events", isOn: $showEvents)
            Toggle("tasks", isOn: $showTasks)
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(.footnote, weight: .semibold))
                .foregroundStyle(Theme.faintInk)
                .frame(width: 38, height: 44)
                .contentShape(Rectangle())
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        #endif
        .tint(Theme.faintInk)
        .accessibilityLabel("what the calendar shows")
    }

    // MARK: Days

    private var weekdayRow: some View {
        HStack(spacing: 0) {
            ForEach(weeks.first ?? [], id: \.self) { weekday in
                Text(weekday.formatted(.dateTime.weekday(.narrow)).lowercased())
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    /// Always the whole month; folded, it's a window onto the week being
    /// read. That's what lets it follow the finger.
    private var grid: some View {
        VStack(spacing: 0) {
            ForEach(Array(weeks.enumerated()), id: \.element) { index, week in
                HStack(spacing: 0) {
                    ForEach(week, id: \.self) { cell($0) }
                }
                .frame(height: rowHeight)
                .opacity(index == readingWeek ? 1 : unfolded)
                .accessibilityHidden(index != readingWeek && unfolded == 0)
            }
        }
        .offset(y: -CGFloat(readingWeek) * rowHeight * (1 - unfolded))
        .frame(height: rowHeight * (1 + CGFloat(max(weeks.count - 1, 0)) * unfolded), alignment: .top)
        .clipped()
        .contentShape(Rectangle())
        #if os(iOS)
        // Simultaneous, so a vertical drag that starts here still scrolls
        // the page. The Mac pages with the arrows: a parent drag recognizer
        // there can win over the day buttons.
        .simultaneousGesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    page(value.translation.width < 0 ? 1 : -1)
                }
        )
        #endif
    }

    private func cell(_ date: Date) -> some View {
        let isReading = date.isSameDay(as: reading)
        let isToday = date.isSameDay(as: Date())
        let items = entries[date.dayKey] ?? []
        let outside = !CalendarWeeks.isInMonth(date, of: day)

        return Button {
            Haptics.tap()
            move { pick(date) }
        } label: {
            VStack(spacing: 5) {
                Text(date.formatted(.dateTime.day()))
                    .font(.system(.callout, design: .serif, weight: isToday ? .bold : .regular))
                    .foregroundStyle(isReading ? Theme.paper : (isToday ? Theme.accent : Theme.ink))
                HStack(spacing: 2.5) {
                    ForEach(items.prefix(3)) { mark($0, on: isReading) }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isReading ? Theme.ink : .clear)
                    .padding(.horizontal, 3)
                    .padding(.vertical, 2)
            )
            .opacity(outside && !isReading ? 1 - 0.6 * unfolded : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken(date, items: items, isToday: isToday))
        .accessibilityAddTraits(isReading ? .isSelected : [])
    }

    /// The journal's own bullets, small: ○ an event, • a task.
    @ViewBuilder
    private func mark(_ entry: Entry, on selected: Bool) -> some View {
        let tint = selected ? Theme.paper.opacity(0.8) : Theme.ink.opacity(0.6)
        if entry.kind == .event {
            Circle().strokeBorder(tint, lineWidth: 1).frame(width: 5, height: 5)
        } else {
            Circle().fill(tint).frame(width: 4, height: 4)
        }
    }

    private func spoken(_ date: Date, items: [Entry], isToday: Bool) -> String {
        var parts = [date.formatted(.dateTime.weekday(.wide).day().month(.wide)).lowercased()]
        if isToday { parts.append("today") }
        parts.append(items.isEmpty ? "nothing written" : "\(items.count) written")
        return parts.joined(separator: ", ")
    }

    // MARK: Folding and paging

    private var handle: some View {
        Capsule()
            .fill(Theme.ink.opacity(0.2))
            .frame(width: 34, height: 3)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .contentShape(Rectangle())
            .onTapGesture { setOpen(!monthOpen) }
            // Global, because the handle moves with what it's pulling.
            .highPriorityGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .onChanged { value in
                        pull = progress(value.translation.height)
                    }
                    .onEnded { value in
                        setOpen(progress(value.predictedEndTranslation.height) > 0.5)
                    }
            )
            // The month's name does the same, and says so.
            .accessibilityHidden(true)
    }

    private func progress(_ distance: CGFloat) -> Double {
        let travel = rowHeight * CGFloat(max(weeks.count - 1, 1))
        return min(max((monthOpen ? 1 : 0) + Double(distance / travel), 0), 1)
    }

    private func setOpen(_ open: Bool) {
        Haptics.soft()
        move {
            pull = nil
            if monthOpen != open {
                monthOpen = open
                // An open month isn't pinned, so go to where it is.
                if open { pick(reading) }
            }
        }
    }

    private func page(_ direction: Int) {
        Haptics.soft()
        let days: [Date] = monthOpen
            ? CalendarWeeks.month(of: day.startOfMonth.adding(direction, .month))
                .flatMap { $0 }
                .filter { CalendarWeeks.isInMonth($0, of: day.startOfMonth.adding(direction, .month)) }
            : CalendarWeeks.week(of: reading.adding(direction * 7, .day))
        move { pick(CalendarWeeks.landing(in: days, from: day)) }
    }

    private func move(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.28), change)
    }
}

// MARK: - A day, as a line

struct DayLineView: View {
    let day: Date
    let entries: [Entry]
    /// Starts a new entry at a minute, or with no time. nil where it can't.
    var add: ((Int?) -> Void)?

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(UndoCenter.self) private var undoCenter: UndoCenter?
    @Environment(\.entrySheets) private var entrySheets
    @Environment(\.dayJumpOrigin) private var dayJumpOrigin
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var timeWidth: CGFloat = 42

    private let railWidth: CGFloat = 28

    private var isToday: Bool { day.isSameDay(as: Date()) }
    /// At the largest sizes the time sits over the title instead of beside it.
    private var stacksTime: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading
            if isToday {
                TimelineView(.everyMinute) { context in
                    content(now: minutes(of: context.date))
                }
            } else {
                content(now: nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func minutes(of date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    private var heading: some View {
        Button {
            Haptics.tap()
            navigator.openDay(day, returningTo: dayJumpOrigin)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                DayName(day: day,
                        weekday: .system(.title2, design: .serif, weight: .semibold),
                        date: .system(.body, design: .serif))
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(.caption2, weight: .semibold))
                    .foregroundStyle(Theme.faintInk)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityHint("opens the day")
    }

    // MARK: Rows

    @ViewBuilder
    private func content(now: Int?) -> some View {
        let untimed = entries.filter { !$0.isTimed }
        let timed = entries.filter(\.isTimed)
        let byID = Dictionary(timed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = DayLine.rows(for: byID.values.sorted(by: inOrder).compactMap { entry in
            entry.timeSpan.map { DayLine.Span(id: entry.id, start: $0.start, end: $0.end) }
        }, now: now)

        if entries.isEmpty {
            emptyRow
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(untimed.enumerated()), id: \.element.id) { index, entry in
                    untimedRow(entry, isFirst: index == 0)
                }
                if !untimed.isEmpty && !timed.isEmpty { Color.clear.frame(height: 10) }
                if !timed.isEmpty {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        lineRow(row, follows: index > 0 ? rows[index - 1] : nil, byID: byID)
                    }
                }
            }
        }
    }

    private func inOrder(_ a: Entry, _ b: Entry) -> Bool {
        (a.startMinute ?? 0, a.sortWeight, a.id) < (b.startMinute ?? 0, b.sortWeight, b.id)
    }

    @ViewBuilder
    private var emptyRow: some View {
        let words = Text("nothing written for this day.")
            .font(Theme.label(.footnote))
            .foregroundStyle(Theme.faintInk)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        if let add {
            Button {
                Haptics.tap()
                add(nil)
            } label: { words.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityHint("adds something to it")
        } else {
            words
        }
    }

    @ViewBuilder
    private func lineRow(_ row: DayLine.Row, follows previous: DayLine.Row?,
                         byID: [String: Entry]) -> some View {
        switch row {
        case .block(let id, let join, let moment):
            if let entry = byID[id] {
                joint(join, follows: previous)
                blockRow(entry, moment: moment)
            }
        case .gap(let from, let to):
            openRow(at: from) {
                rail { dashes }
            } label: {
                Text("\(Habit.durationLabel(minutes: to - from)) open")
                    .font(Theme.label())
                    .foregroundStyle(Theme.faintInk)
            }
        case .now(let minute, let untilNext):
            openRow(at: DayLine.addMinute(fromNow: minute), time: DateKey.time(minute)) {
                rail {
                    ZStack {
                        dashes
                        Circle().fill(Theme.accent).frame(width: 9, height: 9)
                    }
                }
            } label: {
                Text(untilNext.map { "now · \(Habit.durationLabel(minutes: $0)) until the next" } ?? "now")
                    .font(Theme.label())
                    .foregroundStyle(Theme.accent)
            }
        }
    }

    private func columns<Rail: View, Label: View>(time: String?, tint: Color = Theme.faintInk,
                                                  centred: Bool = false,
                                                  @ViewBuilder rail: () -> Rail,
                                                  @ViewBuilder label: () -> Label) -> some View {
        HStack(alignment: centred ? .center : .top, spacing: 10) {
            if !stacksTime {
                Text(time ?? "")
                    .font(Theme.label())
                    .foregroundStyle(tint)
                    .multilineTextAlignment(.trailing)
                    .frame(width: timeWidth, alignment: .trailing)
                    .padding(.top, centred ? 0 : 4)
            }
            rail()
            VStack(alignment: .leading, spacing: 2) {
                if stacksTime, let time {
                    Text(time).font(Theme.label()).foregroundStyle(tint)
                }
                label()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func rail<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().frame(width: railWidth).frame(maxHeight: .infinity)
    }

    private var dashes: some View {
        DashedRail()
            .stroke(Theme.ink.opacity(0.25), style: StrokeStyle(lineWidth: 1.2, dash: [2, 4]))
            .frame(width: 1.2)
    }

    /// Open time: a tap writes something into it.
    @ViewBuilder
    private func openRow<Rail: View, Label: View>(at minute: Int, time: String? = nil,
                                                  @ViewBuilder rail: () -> Rail,
                                                  @ViewBuilder label: () -> Label) -> some View {
        let row = columns(time: time, tint: Theme.accent, centred: true, rail: rail) {
            label().frame(minHeight: 44, alignment: .leading)
        }
        if let add {
            Button {
                Haptics.tap()
                add(minute)
            } label: { row.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityHint("adds an event at \(DateKey.time(minute))")
        } else {
            // Not a disabled button: that fades "now" too.
            row.accessibilityElement(children: .combine)
        }
    }

    /// What joins a block to the one above: nothing after open time, a short
    /// stroke when it follows straight on, the accent when they overlap.
    @ViewBuilder
    private func joint(_ join: DayLine.Join, follows previous: DayLine.Row?) -> some View {
        switch join {
        case .overlapNamed:
            columns(time: nil) {
                rail { Rectangle().fill(Theme.accent).frame(width: 1.4) }
            } label: {
                Text("at the same time")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.accent)
                    .padding(.vertical, 5)
            }
        case .overlap:
            columns(time: nil) {
                rail { Rectangle().fill(Theme.accent).frame(width: 1.4) }
            } label: { Color.clear.frame(height: 10) }
                .accessibilityHidden(true)
        case .none:
            if case .block = previous {
                columns(time: nil) {
                    rail { Rectangle().fill(Theme.ink.opacity(0.25)).frame(width: 1.2) }
                } label: { Color.clear.frame(height: 10) }
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: Entries

    private func blockRow(_ entry: Entry, moment: DayLine.Moment) -> some View {
        let span = entry.timeSpan ?? (0, 30)
        var minutesLeft: Int?
        if case .running(let left) = moment { minutesLeft = left }
        let height = DayLine.blockHeight(minutes: entry.durationMinutes ?? (span.end - span.start))

        return entryRow(entry, time: DateKey.time(span.start),
                        timeTint: minutesLeft == nil ? Theme.faintInk : Theme.accent) {
            BulletGlyph(kind: entry.kind, state: entry.state, size: 13)
                .padding(.top, 9)
                .frame(width: railWidth, alignment: .top)
                .frame(minHeight: height, maxHeight: .infinity, alignment: .top)
                .background(Capsule().fill(Theme.surface))
                .overlay(Capsule().strokeBorder(minutesLeft == nil ? Theme.ink.opacity(0.7) : Theme.accent,
                                                lineWidth: 1.2))
        } detail: {
            if let duration = entry.durationMinutes {
                Text("\(DayLine.rangeLabel(start: span.start, duration: duration)) · \(Habit.durationLabel(minutes: duration))")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
            }
            if let minutesLeft {
                Text("now · \(Habit.durationLabel(minutes: minutesLeft)) left")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.accent)
            }
        }
        // Past means over, and an open task isn't: it stays in full ink.
        .opacity(moment == .past && !(entry.kind == .task && entry.state == .open) ? 0.7 : 1)
    }

    private func untimedRow(_ entry: Entry, isFirst: Bool) -> some View {
        entryRow(entry, time: isFirst ? "any time" : nil) {
            BulletGlyph(kind: entry.kind, state: entry.state, size: 13)
                .padding(.top, 5)
                .frame(width: railWidth, height: 44, alignment: .top)
        } detail: { EmptyView() }
            .padding(.bottom, 6)
    }

    /// The bullet and the words are two buttons, as on every entry row.
    private func entryRow<Bullet: View, Detail: View>(_ entry: Entry, time: String?,
                                                      timeTint: Color = Theme.faintInk,
                                                      @ViewBuilder bullet: () -> Bullet,
                                                      @ViewBuilder detail: () -> Detail) -> some View {
        let action = EntryActions.glyphAction(for: entry, canComplete: vault.canComplete(entry))
        let isStruck = entry.state == .done

        return columns(time: time, tint: timeTint) {
            Button { glyphTapped(entry, action: action) } label: {
                bullet().contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .disabled(action == .none)
            .accessibilityLabel(glyphLabel(entry, action: action))
            // Where it only opens details, the words already do.
            .accessibilityHidden(![.complete, .reopen, .refuseOverdue].contains(action))
        } label: {
            Button { openDetails(entry) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(isStruck ? Theme.faintInk : Theme.ink)
                        .strikethrough(isStruck, color: Theme.faintInk)
                        .multilineTextAlignment(.leading)
                    detail()
                    if action == .refuseOverdue {
                        Text("overdue · migrate it first")
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.accent)
                    }
                }
                // Room under a title that wraps; a short one has it already.
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Mirrored Apple items are read-only here.
            .disabled(entry.isExternal)
            .accessibilityHint(entry.isExternal ? "" : "opens details")
        }
    }

    private func glyphLabel(_ entry: Entry, action: GlyphAction) -> String {
        switch action {
        case .complete:      return "mark done"
        case .reopen:        return "reopen"
        case .refuseOverdue: return "overdue, migrate it first"
        default:             return "\(entry.kind.label) details"
        }
    }

    private func glyphTapped(_ entry: Entry, action: GlyphAction) {
        switch action {
        case .complete:
            guard let record = vault.performUndoable(.done, on: entry) else { return openDetails(entry) }
            Haptics.success()
            undoCenter?.offer(record)
        case .reopen:
            vault.setState(.open, for: entry)
            Haptics.tap()
        case .refuseOverdue, .openDetails, .openLiveCopy:
            openDetails(entry)
        case .none:
            break
        }
    }

    private func openDetails(_ entry: Entry) {
        guard !entry.isExternal else { return }
        Haptics.tap()
        entrySheets?.details = EntryActions.isTombstone(entry)
            ? (vault.liveEntry(following: entry) ?? entry)
            : entry
    }
}

/// "Monday December 28", or the date under the name when both don't fit:
/// large text used to break the weekday itself ("Mon-day").
struct DayName: View {
    let day: Date
    let weekday: Font
    let date: Font

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) { words }
            VStack(alignment: .leading, spacing: 0) { words }
        }
    }

    @ViewBuilder
    private var words: some View {
        Text(day.formatted(.dateTime.weekday(.wide)).lowercased())
            .font(weekday)
            .foregroundStyle(day.isSameDay(as: Date()) ? Theme.accent : Theme.ink)
            .lineLimit(1)
        Text(day.formatted(.dateTime.day().month(.wide)).lowercased())
            .font(date)
            .foregroundStyle(Theme.faintInk)
            .lineLimit(1)
    }
}

private struct DashedRail: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
    }
}
