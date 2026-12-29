//
//  DayTimelineView.swift
//  dian
//
//  The day calendar: one column, hour by hour, with everything that has a
//  time on it — tasks as well as events.
//
//  Giving a task an hour is *scheduling*, not migrating. It stays on the same
//  day either way, so dragging a block up and down costs nothing and needs no
//  ritual. Moving it to a different day is still a migration, because that
//  changes when it's owed.
//
//  Unscheduled work sits underneath in a tray; tap one to drop it into the
//  next free slot, or pick a time by hand.
//
//  Habits share the timeline on the same terms as everything else: if one has
//  a time it gets a block you can drag; if it doesn't, it waits in the tray
//  until you give it one. Moving a habit only changes *this* day — the hour in
//  the habit's own settings is what it usually means, and dragging tonight's
//  run later shouldn't rewrite that.
//
//  Planned habit occurrences share the timeline. A habit that says "read an
//  hour a day" can carve that hour into chunks and put them somewhere; ticking
//  a chunk here moves the habit's total for the day. Habits with no planned
//  slots stay off the calendar entirely — that's still the right shape for most
//  of them.
//

import SwiftUI
import Combine

struct DayTimelineView: View {
    let date: Date
    /// True on its own screen, where it can afford the full 24 hours.
    var expanded: Bool = false

    @Environment(VaultStore.self) private var vault

    /// Points per hour. Enough that a 30-minute block is comfortably tappable.
    private let hourHeight: CGFloat = 56
    private let axisWidth: CGFloat = 44
    /// Dragging snaps to this, so blocks land on sensible times.
    private let snapMinutes = 5

    @State private var draggingId: String?
    @State private var dragOffset: CGFloat = 0
    @State private var scheduling: Entry?
    @State private var addingAtMinute: Int?
    @State private var schedulingHabit: Habit?
    /// Ticks the now-line and the running block's progress.
    @State private var now: Date = Date()

    private let clock = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var ref: PageRef { .day(date) }
    private var isToday: Bool { date.isSameDay(as: Date()) }

    private var allEntries: [Entry] {
        vault.entries(on: ref).filter { $0.state != .irrelevant }
    }

    private var timed: [Entry] {
        allEntries.filter { $0.isTimed }.sorted { ($0.startMinute ?? 0) < ($1.startMinute ?? 0) }
    }

    private var unscheduled: [Entry] {
        allEntries.filter { !$0.isTimed && $0.state.isOutstanding }
            .sorted { $0.sortWeight < $1.sortWeight }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            timeline
            if !unscheduled.isEmpty || !unscheduledHabits.isEmpty { tray }
        }
        .onReceive(clock) { now = $0 }
        .sheet(item: $scheduling) { entry in
            TimePickerSheet(entry: entry)
                .presentationDetents([.height(320)])
        }
        .sheet(item: Binding(
            get: { addingAtMinute.map { MinuteSlot(minute: $0) } },
            set: { addingAtMinute = $0?.minute }
        )) { slot in
            QuickCatchView(fixedDestination: ref, presetStartMinute: slot.minute)
        }
        .sheet(item: $schedulingHabit) { habit in
            HabitTimePickerSheet(habit: habit, date: date)
                .presentationDetents([.height(340)])
        }
    }

    private var nowMinutes: Int {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: now)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    // MARK: Timeline

    private var timeline: some View {
        SectionBlock(title: "day calendar", count: timed.count) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    ZStack(alignment: .topLeading) {
                        hourGrid
                        emptySpaceTapTarget
                        ForEach(layout, id: \.entry.id) { placement in
                            block(placement)
                        }
                        ForEach(habitSlots, id: \.slot.id) { planned in
                            habitBlock(planned)
                        }
                        if isToday { nowLine }
                    }
                    .frame(height: hourHeight * 24)
                    .clipped()
                    .coordinateSpace(name: "timeline")
                }
                .frame(height: hourHeight * (expanded ? 11 : 7))
                .onAppear {
                    // Open on the first thing of the day, or a civilised hour.
                    let hour = (timed.first?.startMinute).map { max(0, $0 / 60 - 1) } ?? 7
                    proxy.scrollTo("hour-\(hour)", anchor: .top)
                }
            }
        }
    }

    private var hourGrid: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                HStack(alignment: .top, spacing: 0) {
                    Text(String(format: "%02d:00", hour))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Theme.faintInk)
                        .frame(width: axisWidth, alignment: .trailing)
                        .padding(.trailing, 6)
                        .offset(y: -5)

                    VStack(spacing: 0) {
                        Rectangle().fill(Theme.hairline).frame(height: 0.5)
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: hourHeight, alignment: .top)
                .id("hour-\(hour)")
            }
        }
    }

    /// Tap a blank stretch of the day to put something there.
    private var emptySpaceTapTarget: some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { location in
                    let minute = Int((location.y / hourHeight) * 60)
                    let snapped = (minute / 30) * 30
                    let occupied = timed.compactMap(\.timeSpan)
                        .contains { snapped >= $0.start && snapped < $0.end }
                    guard !occupied else { return }
                    Haptics.tap()
                    addingAtMinute = min(max(snapped, 0), 23 * 60 + 30)
                }
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// The current time, with the hour written on it.
    private var nowLine: some View {
        HStack(spacing: 0) {
            Text(DateKey.time(nowMinutes))
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.paper)
                .padding(.horizontal, 4)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Theme.accent))
                .frame(width: axisWidth, alignment: .trailing)
                .padding(.trailing, 4)
            Rectangle()
                .fill(Theme.accent)
                .frame(height: 1)
        }
        .offset(y: CGFloat(nowMinutes) / 60 * hourHeight - 7)
        .allowsHitTesting(false)
        .zIndex(20)
    }

    // MARK: Planned habits

    private struct PlannedHabit {
        let habit: Habit
        let slot: HabitSlot
    }

    private var habitSlots: [PlannedHabit] {
        vault.scheduledHabits(on: date).flatMap { pair in
            pair.slots.map { PlannedHabit(habit: pair.habit, slot: $0) }
        }
    }

    /// Dragging a habit block rewrites this day's plan, never the habit's.
    private func habitDragGesture(_ planned: PlannedHabit) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if draggingId != planned.slot.id {
                    draggingId = planned.slot.id
                    Haptics.soft()
                }
                dragOffset = value.translation.height
            }
            .onEnded { value in
                defer {
                    draggingId = nil
                    dragOffset = 0
                }
                guard let start = planned.slot.startMinute else { return }
                let delta = Int((value.translation.height / hourHeight) * 60)
                let snapped = ((start + delta) / snapMinutes) * snapMinutes
                guard snapped != start else { return }
                vault.moveSlot(planned.slot, of: planned.habit, on: date, toStartMinute: snapped)
                Haptics.tap()
            }
    }

    /// Habit blocks sit in their own narrow lane down the right-hand edge, so
    /// they read as rhythm rather than competing with the day's actual work.
    private func habitBlock(_ planned: PlannedHabit) -> some View {
        let start = planned.slot.startMinute ?? 0
        let minutes = planned.habit.metric == .time ? (planned.slot.minutes ?? 30) : 25
        let done = vault.isSlotDone(planned.slot, of: planned.habit, on: date)
        let isDragging = draggingId == planned.slot.id

        return GeometryReader { geo in
            let usable = geo.size.width - axisWidth - 4
            let laneWidth = max(usable * 0.34, 92)

            Button {
                Haptics.tap()
                vault.toggleSlot(planned.slot, of: planned.habit, on: date)
                if !done { Haptics.success() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 10))
                        .foregroundStyle(done ? Theme.accent : Theme.faintInk)

                    VStack(alignment: .leading, spacing: 0) {
                        Text(planned.habit.name)
                            .font(.system(size: 10, weight: .medium, design: .serif))
                            .foregroundStyle(done ? Theme.faintInk : Theme.ink)
                            .strikethrough(done, color: Theme.faintInk)
                            .lineLimit(1)
                        if planned.habit.metric == .time {
                            Text(Habit.durationLabel(minutes: minutes))
                                .font(.system(size: 8, design: .monospaced))
                                .foregroundStyle(Theme.faintInk)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 5)
                .frame(width: laneWidth,
                       height: max(CGFloat(minutes) / 60 * hourHeight, 22),
                       alignment: .topLeading)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(done ? Theme.accent.opacity(0.4) : Theme.hairline,
                                      style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                )
            }
            .buttonStyle(.plain)
            .offset(x: axisWidth + 4 + usable - laneWidth,
                    y: CGFloat(start) / 60 * hourHeight + (isDragging ? dragOffset : 0))
            .zIndex(isDragging ? 10 : 2)
            .scaleEffect(isDragging ? 1.02 : 1)
            .animation(.smooth(duration: 0.15), value: isDragging)
            .gesture(habitDragGesture(planned))
            .contextMenu {
                Button {
                    vault.unscheduleSlot(planned.slot, of: planned.habit, on: date)
                    Haptics.soft()
                } label: { Label("take off today's calendar", systemImage: "clock.badge.xmark") }

                if vault.hasOwnPlan(for: planned.habit, on: date) {
                    Button {
                        vault.resetPlan(for: planned.habit, on: date)
                        Haptics.tap()
                    } label: {
                        Label("back to the usual times", systemImage: "arrow.uturn.backward")
                    }
                }
            }
        }
    }

    // MARK: Blocks

    /// Overlapping blocks share the width instead of hiding each other.
    private struct Placement {
        let entry: Entry
        let column: Int
        let columns: Int
    }

    private var layout: [Placement] {
        var result: [Placement] = []
        var active: [(end: Int, column: Int)] = []
        var cluster: [(entry: Entry, column: Int)] = []
        var clusterColumnCount = 0

        func finishCluster() {
            guard !cluster.isEmpty else { return }
            let columns = max(clusterColumnCount, 1)
            result.append(contentsOf: cluster.map {
                Placement(entry: $0.entry, column: $0.column, columns: columns)
            })
            cluster.removeAll(keepingCapacity: true)
            clusterColumnCount = 0
        }

        for entry in timed {
            guard let span = entry.timeSpan else { continue }
            active.removeAll { $0.end <= span.start }
            if active.isEmpty { finishCluster() }

            var column = 0
            let taken = Set(active.map(\.column))
            while taken.contains(column) { column += 1 }
            active.append((end: span.end, column: column))
            cluster.append((entry, column))
            clusterColumnCount = max(clusterColumnCount, column + 1)
        }
        finishCluster()

        return result
    }

    private func block(_ placement: Placement) -> some View {
        let entry = placement.entry
        let span = entry.timeSpan ?? (0, 30)
        let height = max(CGFloat(span.end - span.start) / 60 * hourHeight, 26)
        let isDragging = draggingId == entry.id

        return GeometryReader { geo in
            let usable = geo.size.width - axisWidth - 4
            // Never squeeze a calendar card below a readable lane. When the
            // window is too narrow for every simultaneous item, extra lanes
            // cascade over the first set instead of spilling off-screen.
            let readableColumns = max(1, Int(usable / 150))
            let visibleColumns = min(max(placement.columns, 1), readableColumns)
            let visibleColumn = placement.column % visibleColumns
            let cascadeLevel = placement.column / visibleColumns
            let cascade = CGFloat(cascadeLevel) * 6
            let columnWidth = usable / CGFloat(visibleColumns)
            let compact = height < 38 || columnWidth < 150

            TimelineBlock(entry: entry,
                          isDragging: isDragging,
                          status: status(of: entry),
                          isCompact: compact)
                .frame(width: max(columnWidth - 4 - cascade, 80),
                       height: height,
                       alignment: .topLeading)
                .offset(
                    x: axisWidth + 4 + columnWidth * CGFloat(visibleColumn) + cascade,
                    y: CGFloat(span.start) / 60 * hourHeight + (isDragging ? dragOffset : 0)
                )
                .zIndex(isDragging ? 10 : Double(cascadeLevel + 1))
                .gesture(dragGesture(for: entry))
                .onTapGesture { scheduling = entry }
        }
    }

    /// Past, running, or still ahead — drives the dimming and the progress fill.
    private func status(of entry: Entry) -> TimelineBlock.Status {
        guard isToday, let span = entry.timeSpan else { return .ahead }
        if span.end <= nowMinutes { return .past }
        if span.start <= nowMinutes {
            let fraction = Double(nowMinutes - span.start) / Double(max(span.end - span.start, 1))
            return .running(min(max(fraction, 0), 1))
        }
        return .ahead
    }

    /// Vertical drag = a new hour. No confirmation, no ritual — the entry
    /// hasn't moved pages, only within the day.
    private func dragGesture(for entry: Entry) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if draggingId != entry.id {
                    draggingId = entry.id
                    Haptics.soft()
                }
                dragOffset = value.translation.height
            }
            .onEnded { value in
                defer {
                    draggingId = nil
                    dragOffset = 0
                }
                guard let start = entry.startMinute else { return }
                let deltaMinutes = Int((value.translation.height / hourHeight) * 60)
                let duration = entry.durationMinutes ?? 30
                let raw = start + deltaMinutes
                let snapped = (raw / snapMinutes) * snapMinutes
                let bounded = min(max(snapped, 0), 24 * 60 - duration)
                guard bounded != start else { return }

                var updated = entry
                updated.moveAlarmWithTaskTime(from: start, to: bounded)
                updated.startMinute = bounded
                vault.save(updated)
                Haptics.tap()
            }
    }

    // MARK: Unscheduled tray

    private var unscheduledHabits: [Habit] { vault.unscheduledHabits(on: date) }

    private var tray: some View {
        SectionBlock(title: "unscheduled",
                     count: unscheduled.count + unscheduledHabits.count) {
            VStack(alignment: .leading, spacing: 0) {
                Text("tap to drop into the next free slot, or hold to pick a time")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
                    .padding(.bottom, 8)

                ForEach(Array(unscheduled.enumerated()), id: \.element.id) { index, entry in
                    Button {
                        Haptics.tap()
                        scheduleInNextFreeSlot(entry)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            BulletGlyph(kind: entry.kind, state: entry.state,
                                        signifiers: entry.signifiers, size: 13)
                            Text(entry.title)
                                .font(.system(.subheadline, design: .serif))
                                .foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 6)
                            Image(systemName: "clock.badge.plus")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.accent)
                        }
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button { scheduling = entry } label: {
                            Label("pick a time", systemImage: "clock")
                        }
                    }
                    if index < unscheduled.count - 1 { RowDivider() }
                }

                if !unscheduled.isEmpty && !unscheduledHabits.isEmpty { RowDivider() }

                // Habits with no time yet. Giving one an hour here applies to
                // today only; the habit's own settings stay as they are.
                ForEach(Array(unscheduledHabits.enumerated()), id: \.element.id) { index, habit in
                    Button {
                        Haptics.tap()
                        scheduleHabitInNextFreeSlot(habit)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: "repeat")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 17)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(habit.name)
                                    .font(.system(.subheadline, design: .serif))
                                    .foregroundStyle(Theme.ink)
                                    .multilineTextAlignment(.leading)
                                Text(habitTrayDetail(habit))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(Theme.faintInk)
                            }
                            Spacer(minLength: 6)
                            Image(systemName: "clock.badge.plus")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.accent)
                        }
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button { schedulingHabit = habit } label: {
                            Label("pick a time", systemImage: "clock")
                        }
                    }
                    if index < unscheduledHabits.count - 1 { RowDivider() }
                }
            }
        }
    }

    private func habitTrayDetail(_ habit: Habit) -> String {
        let ref = vault.logPage(for: habit, containing: date)
        let progress = habit.progressLabel(vault.habitValue(habit, on: ref))
        return "\(habit.cadence.rawValue) habit · \(progress)"
    }

    /// Drop a habit into the first genuinely free stretch of the day.
    private func scheduleHabitInNextFreeSlot(_ habit: Habit) {
        let length = habit.metric == .time
            ? max(5, min(habit.unplannedMinutes, habit.target))
            : 25
        var candidate: Int
        if isToday {
            candidate = ((nowMinutes / 30) + 1) * 30
        } else {
            candidate = 9 * 60
        }

        var busy = timed.compactMap(\.timeSpan)
        busy += habitSlots.compactMap { planned -> (start: Int, end: Int)? in
            guard let start = planned.slot.startMinute else { return nil }
            let span = planned.habit.metric == .time ? (planned.slot.minutes ?? 30) : 25
            return (start, start + span)
        }

        while candidate + length <= 24 * 60 {
            let clashes = busy.contains { candidate < $0.end && $0.start < candidate + length }
            if !clashes { break }
            candidate += 30
        }
        guard candidate + length <= 24 * 60 else {
            schedulingHabit = habit
            return
        }
        vault.scheduleHabit(habit, on: date, at: candidate,
                            minutes: habit.metric == .time ? length : nil)
        Haptics.success()
    }

    /// The first half-hour from now (or 9am on another day) that nothing occupies.
    private func scheduleInNextFreeSlot(_ entry: Entry) {
        let duration = entry.durationMinutes ?? 30
        var candidate: Int
        if isToday {
            let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
            candidate = (comps.hour ?? 9) * 60 + (comps.minute ?? 0)
            candidate = ((candidate / 30) + 1) * 30
        } else {
            candidate = 9 * 60
        }

        let busy = timed.compactMap(\.timeSpan)
        while candidate + duration <= 24 * 60 {
            let clashes = busy.contains { candidate < $0.end && $0.start < candidate + duration }
            if !clashes { break }
            candidate += 30
        }
        guard candidate + duration <= 24 * 60 else {
            scheduling = entry
            return
        }

        var updated = entry
        updated.moveAlarmWithTaskTime(from: updated.startMinute, to: candidate)
        updated.startMinute = candidate
        updated.durationMinutes = duration
        if updated.kind == .event, updated.date == nil { updated.date = date }
        vault.save(updated)
        Haptics.success()
    }
}

// MARK: - A block on the timeline

private struct TimelineBlock: View {
    enum Status {
        case past
        case running(Double)
        case ahead

        var isRunning: Bool { if case .running = self { return true }; return false }
        var isPast: Bool { if case .past = self { return true }; return false }
    }

    let entry: Entry
    let isDragging: Bool
    var status: Status = .ahead
    var isCompact: Bool = false

    private var tint: Color {
        entry.kind == .event ? Theme.accent : Theme.ink
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(status.isRunning ? Theme.accent : tint)
                .frame(width: status.isRunning ? 3.5 : 2.5)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.system(size: 11, weight: status.isRunning ? .semibold : .medium,
                                  design: .serif))
                    .foregroundStyle(entry.state == .done ? Theme.faintInk : Theme.ink)
                    .strikethrough(entry.state == .done, color: Theme.faintInk)
                    .lineLimit(isCompact ? 1 : 2)
                    .multilineTextAlignment(.leading)

                if !isCompact {
                    HStack(spacing: 5) {
                        if let label = entry.timeLabel {
                            Text(label)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(Theme.faintInk)
                        }
                        if case .running(let fraction) = status {
                            Text("· \(Int(fraction * 100))%")
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
            }
            .padding(.vertical, isCompact ? 3 : 4)

            Spacer(minLength: 0)
        }
        .padding(.trailing, 4)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(background)
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .stroke(isDragging ? tint.opacity(0.6)
                        : (status.isRunning ? Theme.accent.opacity(0.45) : .clear),
                        lineWidth: 1)
        )
        .shadow(color: .black.opacity(isDragging ? 0.18 : 0), radius: isDragging ? 8 : 0, y: 4)
        .scaleEffect(isDragging ? 1.02 : 1)
        // Behind you, it fades; happening now, it's lit.
        .opacity(status.isPast ? 0.45 : 1)
        .animation(.smooth(duration: 0.15), value: isDragging)
    }

    /// A running block fills up as it goes.
    @ViewBuilder
    private var background: some View {
        let base = tint.opacity(entry.kind == .event ? 0.14 : 0.07)
        if case .running(let fraction) = status {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(base)
                    Rectangle()
                        .fill(Theme.accent.opacity(0.16))
                        .frame(width: geo.size.width * fraction)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(base)
        }
    }
}

/// Wraps a minute so it can drive a `sheet(item:)`.
private struct MinuteSlot: Identifiable {
    let minute: Int
    var id: Int { minute }
}

// MARK: - Picking a time by hand

struct TimePickerSheet: View {
    let entry: Entry

    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss

    @State private var start = Date()
    @State private var duration = 30
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.paper.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        BulletGlyph(kind: entry.kind, state: entry.state)
                        Text(entry.title)
                            .font(.system(.body, design: .serif))
                            .foregroundStyle(Theme.ink)
                    }

                    DatePicker("starts", selection: $start, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.compact)

                    DurationField(minutes: $duration)

                    if entry.isTimed {
                        Button(role: .destructive) {
                            var updated = entry
                            updated.startMinute = nil
                            updated.durationMinutes = nil
                            vault.save(updated)
                            Haptics.soft()
                            dismiss()
                        } label: {
                            Label("take it off the timeline", systemImage: "clock.badge.xmark")
                                .font(Theme.label(.footnote))
                        }
                    }

                    Spacer()
                }
                .padding(20)
            }
            .navigationTitle("time")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("set") { save() }.fontWeight(.semibold)
                }
            }
        }
        .tint(Theme.accent)
        .keyboardDone()
        .onAppear {
            guard !loaded else { return }
            loaded = true
            duration = entry.durationMinutes ?? 30
            if let minute = entry.startMinute {
                start = Calendar.current.date(bySettingHour: minute / 60,
                                              minute: minute % 60,
                                              second: 0, of: Date()) ?? Date()
            }
        }
    }

    private func save() {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: start)
        var updated = entry
        let newMinute = (comps.hour ?? 9) * 60 + (comps.minute ?? 0)
        updated.moveAlarmWithTaskTime(from: updated.startMinute, to: newMinute)
        updated.startMinute = newMinute
        updated.durationMinutes = duration
        vault.save(updated)
        Haptics.success()
        dismiss()
    }
}

// MARK: - Giving a habit a time, for one day only

/// Places a habit on this day's calendar without touching the hour recorded in
/// the habit's own settings. That general time is what the habit *usually*
/// means; this is just where it's going today.
struct HabitTimePickerSheet: View {
    let habit: Habit
    let date: Date

    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss

    @State private var start = Date()
    @State private var minutes = 30
    @State private var loaded = false

    private var isTimeHabit: Bool { habit.metric == .time }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.paper.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 8) {
                        Image(systemName: "repeat")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.accent)
                        Text(habit.name)
                            .font(.system(.body, design: .serif))
                            .foregroundStyle(Theme.ink)
                    }

                    DatePicker("starts", selection: $start, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.compact)

                    if isTimeHabit {
                        Stepper("this chunk: \(Habit.durationLabel(minutes: minutes))",
                                value: $minutes, in: 5...max(5, habit.target), step: 5)
                        Text("\(Habit.durationLabel(minutes: habit.unplannedMinutes)) of this habit isn't planned yet.")
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk)
                    }

                    Text("only for \(date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)).lowercased()). the habit's usual time doesn't change.")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)

                    Spacer()
                }
                .padding(20)
            }
            .navigationTitle("put it on today")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("set") { save() }.fontWeight(.semibold)
                }
            }
        }
        .tint(Theme.accent)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if isTimeHabit { minutes = max(5, min(habit.unplannedMinutes, habit.target)) }
            let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
            let rounded = (((comps.hour ?? 9) * 60 + (comps.minute ?? 0)) / 30 + 1) * 30
            start = Calendar.current.date(bySettingHour: min(23, rounded / 60),
                                          minute: rounded % 60,
                                          second: 0, of: Date()) ?? Date()
        }
    }

    private func save() {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: start)
        vault.scheduleHabit(habit, on: date,
                            at: (comps.hour ?? 9) * 60 + (comps.minute ?? 0),
                            minutes: isTimeHabit ? minutes : nil)
        Haptics.success()
        dismiss()
    }
}
