//
//  DayCalendarPreview.swift
//  dian
//
//  The day calendar, compressed to a glance.
//
//  Sitting inside the day page it can't scroll — a scroll view inside a scroll
//  view is a trap. So it shows the shape of what's left: what's running now,
//  what's next, and how much room there is between things. The whole timeline
//  is one tap away.
//

import SwiftUI

struct DayCalendarPreview: View {
    let date: Date

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    /// How many rows fit before it stops being a glance.
    private let rowLimit = 4

    private var ref: PageRef { .day(date) }
    private var isToday: Bool { date.isSameDay(as: Date()) }

    private var timed: [Entry] {
        vault.entries(on: ref)
            .filter { $0.isTimed && $0.state != .irrelevant }
            .sorted { ($0.startMinute ?? 0) < ($1.startMinute ?? 0) }
    }

    private var unscheduledCount: Int {
        vault.entries(on: ref).filter { !$0.isTimed && $0.state.isOutstanding }.count
    }

    private var nowMinutes: Int {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    /// What's happening right now, if anything.
    private var current: Entry? {
        guard isToday else { return nil }
        return timed.first { entry in
            guard let span = entry.timeSpan else { return false }
            return span.start <= nowMinutes && nowMinutes < span.end
        }
    }

    /// The rows worth showing: from whatever is happening now onwards.
    private var visible: [Entry] {
        guard isToday else { return Array(timed.prefix(rowLimit)) }
        let ahead = timed.filter { ($0.timeSpan?.end ?? 0) > nowMinutes }
        return Array((ahead.isEmpty ? timed.suffix(rowLimit) : ArraySlice(ahead)).prefix(rowLimit))
    }

    var body: some View {
        SectionBlock(title: "day calendar",
                     opens: .dayCalendar,
                     destination: open) {
            if timed.isEmpty {
                emptyState
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    headline
                        .padding(.bottom, 10)

                    ForEach(Array(visible.enumerated()), id: \.element.id) { index, entry in
                        row(entry, isLast: index == visible.count - 1)
                        if index < visible.count - 1, let gap = gapAfter(index) {
                            gapRow(gap)
                        }
                    }

                    footer
                }
            }
        }
    }

    // MARK: Headline

    @ViewBuilder
    private var headline: some View {
        if let current, let span = current.timeSpan {
            let elapsed = Double(nowMinutes - span.start) / Double(max(span.end - span.start, 1))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Circle().fill(Theme.accent).frame(width: 5, height: 5)
                    Text("now")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                    Text(current.title)
                        .font(.system(.subheadline, design: .serif))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(max(0, span.end - nowMinutes))m left")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Theme.faintInk)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.ink.opacity(0.08))
                        Capsule().fill(Theme.accent)
                            .frame(width: geo.size.width * min(max(elapsed, 0), 1))
                    }
                }
                .frame(height: 3)
            }
        } else if isToday, let next = visible.first, let span = next.timeSpan {
            HStack(spacing: 6) {
                Image(systemName: "arrow.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Theme.faintInk)
                Text("next in \(Habit.durationLabel(minutes: max(0, span.start - nowMinutes)))")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Theme.faintInk)
                Spacer()
            }
        }
    }

    // MARK: Rows

    private func row(_ entry: Entry, isLast: Bool) -> some View {
        let span = entry.timeSpan ?? (0, 30)
        let isPast = isToday && span.end <= nowMinutes
        let isNow = entry.id == current?.id

        return HStack(alignment: .top, spacing: 10) {
            Text(DateKey.time(span.start))
                .font(.system(size: 10, weight: isNow ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(isNow ? Theme.accent : Theme.faintInk)
                .frame(width: 38, alignment: .trailing)

            // A rail, so the rows read as one continuous day.
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(isNow ? Theme.accent : (entry.kind == .event ? Theme.ink.opacity(0.4) : Theme.hairline))
                    .frame(width: 2)
            }
            .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title)
                    .font(.system(.subheadline, design: .serif))
                    .foregroundStyle(isPast || entry.state == .done ? Theme.faintInk : Theme.ink)
                    .strikethrough(entry.state == .done, color: Theme.faintInk)
                    .lineLimit(1)
                Text(Habit.durationLabel(minutes: span.end - span.start))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Theme.faintInk.opacity(0.8))
            }

            Spacer(minLength: 0)

            BulletGlyph(kind: entry.kind, state: entry.state, size: 11)
        }
        .padding(.vertical, 7)
        .opacity(isPast ? 0.5 : 1)
    }

    /// Minutes of nothing between one row and the next.
    private func gapAfter(_ index: Int) -> Int? {
        guard let end = visible[safe: index]?.timeSpan?.end,
              let nextStart = visible[safe: index + 1]?.timeSpan?.start,
              nextStart - end >= 30
        else { return nil }
        return nextStart - end
    }

    private func gapRow(_ minutes: Int) -> some View {
        HStack(spacing: 10) {
            Color.clear.frame(width: 38)
            VStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(Theme.hairline).frame(width: 2, height: 2)
                }
            }
            .frame(width: 2)
            Text("\(Habit.durationLabel(minutes: minutes)) free")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(Theme.faintInk.opacity(0.7))
            Spacer()
        }
        .padding(.vertical, 3)
    }

    // MARK: Ends

    private var emptyState: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: "clock")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.faintInk)
                Text(unscheduledCount > 0
                     ? "nothing scheduled — \(unscheduledCount) waiting to be placed"
                     : "nothing scheduled today")
                    .font(Theme.label(.footnote))
                    .foregroundStyle(Theme.faintInk)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.faintInk)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        let hidden = max(0, timed.count - visible.count)
        return Button(action: open) {
            HStack(spacing: 6) {
                if hidden > 0 {
                    Text("+\(hidden) more")
                }
                if unscheduledCount > 0 {
                    Text("· \(unscheduledCount) unscheduled")
                }
                Spacer()
                Text("open the day calendar")
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
            }
            .font(Theme.label(.caption2))
            .foregroundStyle(Theme.accent)
            .padding(.top, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func open() {
        Haptics.tap()
        navigator.push(.dayCalendar(ref))
    }
}

// MARK: - The full screen

struct DayCalendarScreen: View {
    let ref: PageRef

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    @State private var current: Date = Date()
    @State private var didLoad = false
    @State private var exportMessage: String?

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    DateStepper(
                        title: current.formatted(.dateTime.weekday(.wide).day().month(.wide)).lowercased(),
                        subtitle: subtitle,
                        isCurrent: current.isSameDay(as: Date()),
                        onPrevious: { step(-1) },
                        onNext: { step(1) },
                        onToday: { withAnimation(.smooth(duration: 0.25)) { current = Date() } }
                    )
                    .padding(.bottom, current.isSameDay(as: Date()) ? 0 : 18)

                    DayTimelineView(date: current, expanded: true)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
        }
        .navigationTitle("day calendar")
        .dianInlineTitle()
        .toolbar {
            ToolbarItem(placement: .dianTrailing) {
                Button(action: exportToApple) {
                    Label("export day calendar", systemImage: "calendar.badge.plus")
                }
                .tint(Theme.accent)
            }
        }
        .alert("apple calendar", isPresented: Binding(
            get: { exportMessage != nil },
            set: { if !$0 { exportMessage = nil } }
        )) {
            Button("ok", role: .cancel) {}
        } message: {
            Text(exportMessage ?? "")
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            current = ref.anchorDate ?? Date()
        }
    }

    private var subtitle: String {
        let entries = vault.entries(on: .day(current))
        let scheduled = entries.filter { $0.isTimed && $0.state != .irrelevant }.count
        let waiting = entries.filter { !$0.isTimed && $0.state.isOutstanding }.count
        if scheduled == 0 && waiting == 0 { return "an empty day" }
        var parts: [String] = []
        if scheduled > 0 { parts.append("\(scheduled) scheduled") }
        if waiting > 0 { parts.append("\(waiting) waiting") }
        return parts.joined(separator: " · ")
    }

    private func step(_ delta: Int) {
        withAnimation(.smooth(duration: 0.22)) { current = current.adding(delta, .day) }
    }

    private func exportToApple() {
        do {
            let result = try AppleCalendarBridge.shared.exportDayCalendar(
                vault.entries(on: .day(current)), on: current
            )
            Haptics.success()
            if result.exported == 0, result.skippedAppleItems == 0 {
                exportMessage = "nothing is scheduled on this day."
            } else if result.exported == 0 {
                exportMessage = "everything scheduled here already came from apple calendar. nothing was duplicated."
            } else {
                let skipped = result.skippedAppleItems > 0
                    ? " \(result.skippedAppleItems) apple item\(result.skippedAppleItems == 1 ? " was" : "s were") skipped to avoid duplicates."
                    : ""
                exportMessage = "copied \(result.exported) scheduled item\(result.exported == 1 ? "" : "s") to apple calendar.\(skipped)"
            }
        } catch {
            Haptics.soft()
            exportMessage = error.localizedDescription
        }
    }
}
