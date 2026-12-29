//
//  HabitHistoryView.swift
//  dian
//
//  A habit over its whole life.
//
//  Habits are the one part of dian where the interesting information is the
//  shape over time rather than the state right now — a 40% month reads very
//  differently from a 40% year. So: a grid of periods, densest recent, plus the
//  two numbers people actually check (current and best streak) and an honest
//  completion rate.
//
//  The rate counts only periods with any record at all. A vault three weeks old
//  shouldn't report 2% because the year is mostly empty.
//

import SwiftUI

struct HabitHistoryView: View {
    let habitId: String

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @State private var span: Span = .halfYear

    enum Span: String, CaseIterable, Identifiable {
        case month, halfYear, year, all
        var id: String { rawValue }

        var label: String {
            switch self {
            case .month:    return "30"
            case .halfYear: return "6mo"
            case .year:     return "1yr"
            case .all:      return "all"
            }
        }

        /// Periods to look back, scaled to the habit's cadence.
        func periods(for cadence: HabitCadence) -> Int {
            switch (self, cadence) {
            case (.month, .daily):     return 30
            case (.month, _):          return 5
            case (.halfYear, .daily):  return 182
            case (.halfYear, _):       return 26
            case (.year, .daily):      return 364
            case (.year, _):           return 52
            case (.all, .daily):       return 364 * 3
            case (.all, _):            return 52 * 3
            }
        }
    }

    private var habit: Habit? { vault.habits.first { $0.id == habitId } }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            if let habit {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        heading(habit)
                        statsBlock(habit)
                        gridBlock(habit)
                        recentBlock(habit)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 40)
                }
            } else {
                EmptyNote(text: "this habit is gone.")
            }
        }
        .navigationTitle(habit?.name ?? "habit")
        .dianInlineTitle()
    }

    // MARK: Heading

    private func heading(_ habit: Habit) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(habit.name)
                .font(Theme.serifLarge)
                .foregroundStyle(Theme.ink)
            Text("\(habit.targetLabel()) per \(habit.cadence.periodWord)")
                .font(Theme.label(.caption))
                .foregroundStyle(Theme.faintInk)
        }
    }

    // MARK: Numbers

    private func statsBlock(_ habit: Habit) -> some View {
        let current = vault.currentStreak(habit)
        let best = vault.bestStreak(habit)
        let rate = vault.completionRate(habit)

        return SectionBlock(title: "how it's going") {
            HStack(alignment: .top, spacing: 0) {
                stat("\(current)", caption: streakCaption(habit, current), emphasised: current > 0)
                Divider().frame(height: 34)
                stat("\(best)", caption: "best run")
                Divider().frame(height: 34)
                stat(rate.map { "\(Int($0 * 100))%" } ?? "—", caption: "kept")
            }
        }
    }

    private func streakCaption(_ habit: Habit, _ count: Int) -> String {
        let unit = habit.cadence == .daily ? "day" : "week"
        return count == 1 ? "\(unit) running" : "\(unit)s running"
    }

    private func stat(_ value: String, caption: String, emphasised: Bool = false) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(.title2, design: .serif))
                .foregroundStyle(emphasised ? Theme.accent : Theme.ink)
            Text(caption)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(Theme.faintInk)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: The grid

    private func gridBlock(_ habit: Habit) -> some View {
        let history = vault.habitHistory(habit, periods: span.periods(for: habit.cadence))
        let columns = habit.cadence == .daily ? 7 : 13

        return SectionBlock(title: "every \(habit.cadence.periodWord)") {
            VStack(alignment: .leading, spacing: 12) {
                Picker("span", selection: $span) {
                    ForEach(Span.allCases) { option in Text(option.label).tag(option) }
                }
                .pickerStyle(.segmented)

                // Oldest top-left, most recent bottom-right.
                let rows = stride(from: 0, to: history.count, by: columns).map {
                    Array(history[$0..<min($0 + columns, history.count)])
                }
                VStack(spacing: 3) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 3) {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, period in
                                cell(period, habit: habit)
                            }
                            // Keep the last row aligned with the others.
                            if row.count < columns {
                                ForEach(0..<(columns - row.count), id: \.self) { _ in
                                    Color.clear.frame(height: 16)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                }

                legend
            }
        }
    }

    private func cell(_ period: (ref: PageRef, value: Int), habit: Habit) -> some View {
        let fraction = habit.target <= 0 ? 0 : min(Double(period.value) / Double(habit.target), 1)
        let isFuture = (period.ref.anchorDate ?? Date()) > Date()

        return Button {
            Haptics.tap()
            navigator.open(period.ref, returningTo: .habit(habit.name))
        } label: {
            RoundedRectangle(cornerRadius: 3)
                .fill(fill(fraction))
                .frame(height: 16)
                .frame(maxWidth: .infinity)
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(Theme.hairline, lineWidth: fraction == 0 ? 1 : 0)
                )
                .opacity(isFuture ? 0.25 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .accessibilityLabel("\(period.ref.shortTitle): \(habit.progressLabel(period.value))")
    }

    /// Nothing reads as paper; met reads as full accent; partial in between.
    private func fill(_ fraction: Double) -> Color {
        if fraction <= 0 { return Theme.ink.opacity(0.04) }
        if fraction >= 1 { return Theme.accent }
        return Theme.accent.opacity(0.2 + 0.55 * fraction)
    }

    private var legend: some View {
        HStack(spacing: 6) {
            Text("none")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(Theme.faintInk)
            ForEach([0.0, 0.35, 0.7, 1.0], id: \.self) { step in
                RoundedRectangle(cornerRadius: 2)
                    .fill(fill(step))
                    .frame(width: 12, height: 12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 2)
                            .stroke(Theme.hairline, lineWidth: step == 0 ? 1 : 0)
                    )
            }
            Text("met")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(Theme.faintInk)
            Spacer()
        }
    }

    // MARK: Recent detail

    private func recentBlock(_ habit: Habit) -> some View {
        let recent = vault.habitHistory(habit, periods: habit.cadence == .daily ? 14 : 8)
            .reversed()
            .filter { ($0.ref.anchorDate ?? Date()) <= Date() }

        return SectionBlock(title: "lately") {
            VStack(spacing: 0) {
                ForEach(Array(recent.enumerated()), id: \.offset) { index, period in
                    Button {
                        Haptics.tap()
                        navigator.open(period.ref, returningTo: .habit(habit.name))
                    } label: {
                        HStack(spacing: 10) {
                            Text(period.ref.shortTitle)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Theme.faintInk)
                                .frame(width: 76, alignment: .leading)

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Theme.ink.opacity(0.06))
                                    Capsule()
                                        .fill(period.value >= habit.target ? Theme.accent : Theme.accent.opacity(0.45))
                                        .frame(width: geo.size.width * min(Double(period.value) / Double(max(habit.target, 1)), 1))
                                }
                            }
                            .frame(height: 6)

                            Text(habit.progressLabel(period.value))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(period.value >= habit.target ? Theme.accent : Theme.faintInk)
                                .frame(width: 84, alignment: .trailing)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if index < recent.count - 1 { RowDivider() }
                }
            }
        }
    }
}
