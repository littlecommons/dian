//
//  FutureHistoryViews.swift
//  dian
//
//  Two views in opposite directions.
//
//  The Future Log is the birds-eye: the months ahead, and what's already
//  waiting in them. The book uses it as the parking lot for anything that
//  isn't this month's problem yet.
//
//  History runs the other way: one sentence per day, all the way back.
//

import SwiftUI

// MARK: - Future log

struct FutureLogView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    @State private var horizon = 6

    private var months: [Date] {
        let start = Date().startOfMonth
        return (0..<horizon).compactMap { start.adding($0, .month) }
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(months, id: \.self) { month in
                        FutureMonthCard(month: month)
                    }

                    Button {
                        Haptics.tap()
                        withAnimation { horizon += 6 }
                    } label: {
                        Label("further out", systemImage: "chevron.down")
                            .font(Theme.label(.footnote))
                            .foregroundStyle(Theme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                }
                .padding(20)
            }
        }
        .navigationTitle("future log")
        .dianInlineTitle()
    }
}

private struct FutureMonthCard: View {
    let month: Date

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    private var ref: PageRef { .month(month) }
    private var interval: DateInterval {
        ref.interval ?? DateInterval(start: month, duration: 2_592_000)
    }

    /// Tasks parked on the month itself.
    private var monthTasks: [Entry] {
        vault.openEntries(on: ref)
    }

    /// Anything dated inside the month, wherever it lives.
    private var dated: [Entry] {
        var result: [Entry] = []
        for page in vault.pages.values where page.ref != ref {
            for entry in page.entries where entry.state.isOutstanding {
                guard let anchor = entry.date ?? entry.due, interval.contains(anchor) else { continue }
                result.append(entry)
            }
        }
        return result.sorted { ($0.date ?? $0.due ?? .distantFuture) < ($1.date ?? $1.due ?? .distantFuture) }
    }

    private var longTasks: [LongTask] { vault.longTasks(in: interval) }

    private var isCurrent: Bool { month.startOfMonth == Date().startOfMonth }

    var body: some View {
        Button {
            Haptics.tap()
            navigator.push(.page(ref))
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(month.formatted(.dateTime.month(.wide).year()).lowercased())
                        .font(.system(.title3, design: .serif))
                        .foregroundStyle(isCurrent ? Theme.accent : Theme.ink)
                    if isCurrent {
                        Text("now")
                            .font(Theme.label(.caption2).weight(.semibold))
                            .foregroundStyle(Theme.paper)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Capsule().fill(Theme.accent))
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.faintInk)
                }

                if monthTasks.isEmpty && dated.isEmpty && longTasks.isEmpty {
                    Text("empty")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(longTasks.prefix(3)) { task in
                            lineItem(symbol: "flag", text: task.title,
                                     trailing: task.spanLabel, emphasised: true)
                        }
                        ForEach(dated.prefix(4)) { entry in
                            lineItem(symbol: entry.kind == .event ? "circle" : "circle.fill",
                                     text: entry.title,
                                     trailing: (entry.date ?? entry.due)?
                                        .formatted(.dateTime.day().month(.abbreviated)).lowercased() ?? "")
                        }
                        ForEach(monthTasks.prefix(4)) { entry in
                            lineItem(symbol: "circle.fill", text: entry.title, trailing: "")
                        }

                        let overflow = max(0, monthTasks.count - 4)
                            + max(0, dated.count - 4)
                            + max(0, longTasks.count - 3)
                        if overflow > 0 {
                            Text("+\(overflow) more")
                                .font(Theme.label(.caption2))
                                .foregroundStyle(Theme.faintInk)
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperCard()
        }
        .buttonStyle(.plain)
    }

    private func lineItem(symbol: String, text: String, trailing: String,
                          emphasised: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 7))
                .foregroundStyle(emphasised ? Theme.accent : Theme.faintInk)
            Text(text)
                .font(.system(.subheadline, design: .serif))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            Spacer(minLength: 6)
            if !trailing.isEmpty {
                Text(trailing)
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
            }
        }
    }
}

// MARK: - History

/// One sentence a day, in reverse. Tapping a line opens that day.
struct HistoryView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    @State private var search = ""

    private var grouped: [(month: Date, days: [(ref: PageRef, summary: String)])] {
        let all = vault.historyEntries().filter {
            search.isEmpty || $0.summary.localizedCaseInsensitiveContains(search)
        }
        var buckets: [String: [(ref: PageRef, summary: String)]] = [:]
        for item in all {
            guard let date = item.ref.anchorDate else { continue }
            buckets[DateKey.month(date), default: []].append(item)
        }
        return buckets
            .compactMap { key, value -> (Date, [(ref: PageRef, summary: String)])? in
                guard let month = DateKey.date(fromMonth: key) else { return nil }
                return (month, value)
            }
            .sorted { $0.0 > $1.0 }
            .map { (month: $0.0, days: $0.1) }
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            if vault.historyEntries().isEmpty {
                EmptyNote(text: "no history yet.\nsummarise a day and it starts here.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(grouped, id: \.month) { group in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(group.month.formatted(.dateTime.month(.wide).year()).lowercased())
                                    .font(Theme.label())
                                    .foregroundStyle(Theme.faintInk)

                                VStack(spacing: 0) {
                                    ForEach(group.days, id: \.ref) { day in
                                        historyRow(day)
                                        if day.ref != group.days.last?.ref {
                                            Rectangle().fill(Theme.hairline).frame(height: 1)
                                        }
                                    }
                                }
                                .padding(16)
                                .paperCard()
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .navigationTitle("history")
        .dianInlineTitle()
        .searchable(text: $search, prompt: "search your days")
    }

    private func historyRow(_ day: (ref: PageRef, summary: String)) -> some View {
        Button {
            Haptics.tap()
            // Straight into the day itself, not another stacked page.
            navigator.openDay(day.ref.anchorDate ?? Date(), returningTo: .history)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 1) {
                    Text(day.ref.anchorDate?.formatted(.dateTime.day()) ?? "")
                        .font(.system(.headline, design: .serif))
                        .foregroundStyle(Theme.ink)
                    Text(day.ref.anchorDate?.formatted(.dateTime.weekday(.narrow)).lowercased() ?? "")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }
                .frame(width: 28)

                Text(day.summary)
                    .font(.system(.subheadline, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.faintInk)
                    .padding(.top, 4)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
