//
//  DateRow.swift
//  dian
//
//  The one place to say when something is owed, shared by Quick Catch,
//  migration and "Add subtask": an optional undated chip, today, tomorrow,
//  the next three days, and `pick…` pinned at the trailing edge. Picking
//  swaps the chips for the precision controls in place; there is never a
//  second date picker on screen. The rules live in `DateRowRules`.
//

import Combine
import SwiftUI

struct DateRow: View {
    @Binding var selection: DatePlacementPeriod?
    /// The undated chip: `caught`, an area's name, or nil where a dated
    /// destination is required (migration).
    var undatedLabel: String?
    /// A project's end: later days are dimmed and the pick control stops there.
    var latestDate: Date? = nil
    /// Migration: the page the entry already lives on.
    var excludedHome: PageRef? = nil
    /// Called on any tap, so the caller can put the keyboard away.
    var onInteract: (() -> Void)? = nil

    @State private var picking = false
    /// The last value pick mode published, to tell its own writes from a
    /// caller resetting the row after a save.
    @State private var pickedWrite: DatePlacementPeriod?
    @State private var today = Calendar.current.startOfDay(for: Date())
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var chips: [DateRowChip] {
        DateRowRules.chips(today: today, ceiling: latestDate, excludedHome: excludedHome)
    }
    private var literalDay: Date? { DateRowRules.literalDay(for: selection, today: today) }
    private var showsPickedValue: Bool { selection != nil && literalDay == nil }
    private var meaning: DateRowMeaning? {
        DateRowRules.meaning(for: selection, ceiling: latestDate, excludedHome: excludedHome)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if picking {
                    DatePlacementControls(selection: Binding(
                        get: { selection },
                        set: { pickedWrite = $0; selection = $0 }
                    ), label: "when",
                                          latestDate: latestDate, allowsNone: false,
                                          style: .inline,
                                          onBack: { setPicking(false) })
                } else {
                    chipsRow
                }
            }
            .transition(.opacity)

            if let meaning {
                Text(meaning.text)
                    .font(Theme.label(.caption2))
                    .foregroundStyle(meaning.isWarning ? Theme.accent : Theme.faintInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("when")
        .onChange(of: selection) { _, next in
            // A save resets the row to its caller's start (D8): show chips.
            if picking, next != pickedWrite { picking = false }
        }
        // Chips are relative to today; a sheet left open across midnight
        // re-reads the same chosen date against the new day.
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .receive(on: RunLoop.main)) { _ in
            today = Calendar.current.startOfDay(for: Date())
        }
    }

    private var chipsRow: some View {
        HStack(spacing: 7) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        if let undatedLabel {
                            ChoiceChip(title: undatedLabel, selected: selection == nil) {
                                choose(nil)
                            }
                            .id("undated")
                        }
                        ForEach(chips) { chip in
                            ChoiceChip(title: chip.label,
                                       selected: literalDay == chip.day,
                                       unavailableReason: chip.unavailable?.spoken,
                                       spokenLabel: chip.spokenDate) {
                                choose(.day(chip.day))
                            }
                            .id(chip.day)
                        }
                    }
                    .padding(.trailing, 14)
                }
                .mask(
                    LinearGradient(stops: [.init(color: .black, location: 0),
                                           .init(color: .black, location: 0.9),
                                           .init(color: .black.opacity(0), location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                )
                .onAppear {
                    if let literalDay { proxy.scrollTo(literalDay, anchor: .center) }
                }
            }

            ChoiceChip(title: DateRowRules.trailingLabel(for: selection, today: today),
                       selected: showsPickedValue,
                       spokenLabel: DateRowRules.trailingSpokenLabel(for: selection, today: today)) {
                onInteract?()
                setPicking(true)
            }
            .fixedSize()
        }
    }

    private func choose(_ next: DatePlacementPeriod?) {
        onInteract?()
        selection = next
    }

    private func setPicking(_ value: Bool) {
        onInteract?()
        pickedWrite = selection
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { picking = value }
    }
}
