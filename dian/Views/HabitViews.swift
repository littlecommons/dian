//
//  HabitViews.swift
//  dian
//
//  Habits at three cadences. A daily habit is something you do every day; a
//  weekly one is something you do every week but not daily; a monthly one every
//  month but not weekly. Each is tracked either by how many times you did it or
//  by how long you spent — five hours with your family in a week counts the
//  same whether it was one sitting or five.
//

import SwiftUI

// MARK: - Tracking row

/// One habit's progress on one page. Tap to add an occurrence, or a chunk of
/// time; long-press to knock one back off.
struct HabitTrackRow: View {
    let habit: Habit
    let ref: PageRef

    @Environment(VaultStore.self) private var vault
    @State private var showTimeEntry = false

    private var value: Int { vault.habitValue(habit, on: ref) }
    private var isMet: Bool { value >= habit.target }
    private var fraction: Double {
        habit.target <= 0 ? 0 : min(Double(value) / Double(habit.target), 1)
    }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                Haptics.tap()
                if habit.metric == .time {
                    showTimeEntry = true
                } else {
                    vault.setHabitValue(value + 1, for: habit, on: ref)
                    if value + 1 >= habit.target { Haptics.success() }
                }
            } label: {
                ZStack {
                    Circle()
                        .stroke(Theme.hairline, lineWidth: 2)
                        .frame(width: 26, height: 26)
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(isMet ? Theme.accent : Theme.ink.opacity(0.5),
                                style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 26, height: 26)
                    if isMet {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(habit.name)
                    .font(.system(.subheadline, design: .serif))
                    .foregroundStyle(isMet ? Theme.faintInk : Theme.ink)
                Text(habit.progressLabel(value))
                    .font(Theme.label(.caption2))
                    .foregroundStyle(isMet ? Theme.accent : Theme.faintInk)
            }

            Spacer()

            if value > 0 {
                Button {
                    Haptics.soft()
                    let step = habit.metric == .time ? min(value, 15) : 1
                    vault.setHabitValue(value - step, for: habit, on: ref)
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.faintInk)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $showTimeEntry) {
            HabitTimeSheet(habit: habit, current: value) { added in
                vault.setHabitValue(value + added, for: habit, on: ref)
                if value + added >= habit.target { Haptics.success() }
            }
            .presentationDetents([.height(280)])
        }
    }
}

/// Log a stretch of time against a habit. It needn't be contiguous — this just
/// adds to the running total for the period.
struct HabitTimeSheet: View {
    let habit: Habit
    let current: Int
    var onAdd: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var minutes: Int = 30

    private let presets = [10, 15, 30, 45, 60, 90]

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.paper.ignoresSafeArea()
                VStack(spacing: 20) {
                    Text(habit.progressLabel(current))
                        .font(.system(.title3, design: .monospaced))
                        .foregroundStyle(Theme.faintInk)

                    Text(Habit.durationLabel(minutes: minutes))
                        .font(Theme.serifLarge)
                        .foregroundStyle(Theme.ink)

                    Stepper("", value: $minutes, in: 5...480, step: 5)
                        .labelsHidden()

                    HStack(spacing: 8) {
                        ForEach(presets, id: \.self) { preset in
                            Button {
                                Haptics.tap()
                                minutes = preset
                            } label: {
                                Text(Habit.durationLabel(minutes: preset))
                                    .font(Theme.label(.caption2))
                                    .foregroundStyle(minutes == preset ? Theme.paper : Theme.ink)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(minutes == preset
                                                               ? Theme.ink : Theme.ink.opacity(0.06)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(24)
            }
            .navigationTitle(habit.name)
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("add") { onAdd(minutes); dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .tint(Theme.accent)
        .keyboardDone()
    }
}

// MARK: - Habits screen

struct HabitsView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @State private var editing: Habit?
    @State private var showNew = false

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if vault.habits.filter({ !$0.isArchived }).isEmpty {
                        EmptyNote(text: "no habits yet.\nsomething you want to be true of your weeks.")
                    }

                    ForEach(HabitCadence.selectable) { cadence in
                        cadenceSection(cadence)
                    }
                    legacySection
                }
                .padding(20)
            }
        }
        .navigationTitle("habits")
        .dianInlineTitle()
        .toolbar {
            ToolbarItem(placement: .dianTrailing) {
                Button { Haptics.tap(); showNew = true } label: { Image(systemName: "plus") }
                    .tint(Theme.accent)
            }
        }
        .sheet(isPresented: $showNew) { HabitEditorSheet(habit: nil).dianMacSheetFrame() }
        .sheet(item: $editing) { habit in HabitEditorSheet(habit: habit).dianMacSheetFrame() }
    }

    /// Monthly habits from before habits were restricted to daily/weekly.
    /// Left alone rather than silently rewritten — the user decides.
    /// Target, plus how much of it is planned onto the clock.
    private func subtitle(for habit: Habit) -> String {
        var parts = ["\(habit.targetLabel()) per \(habit.cadence.periodWord)"]
        if !habit.slots.isEmpty {
            let times = habit.slots
                .compactMap(\.timeLabel)
                .prefix(3)
                .joined(separator: ", ")
            parts.append(times.isEmpty ? "\(habit.slots.count) planned" : times)
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var legacySection: some View {
        let legacy = vault.habits.filter { !$0.isArchived && $0.cadence.isLegacy }
        if !legacy.isEmpty {
            SectionBlock(title: "monthly (no longer offered)", count: legacy.count) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("monthly rhythms are recurring tasks now. these still work, but they're the old shape — edit one to move it to daily or weekly, or replace it with a recurring task.")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)

                    ForEach(legacy) { habit in
                        Button {
                            Haptics.tap()
                            editing = habit
                        } label: {
                            DisclosureRow(title: habit.name,
                                          detail: "\(habit.targetLabel()) per month",
                                          symbol: "exclamationmark.triangle")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cadenceSection(_ cadence: HabitCadence) -> some View {
        let habits = vault.habits.filter { !$0.isArchived && $0.cadence == cadence }
        if !habits.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(cadence.label.lowercased())
                        .font(Theme.label())
                        .foregroundStyle(Theme.faintInk)
                    Text(cadence.blurb)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk.opacity(0.7))
                }

                VStack(spacing: 0) {
                    ForEach(habits) { habit in
                        Button {
                            Haptics.tap()
                            navigator.push(.habitHistory(habit.id))
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: habit.metric == .time ? "clock" : "number")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.accent)
                                    .frame(width: 18)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(habit.name)
                                        .font(.system(.body, design: .serif))
                                        .foregroundStyle(Theme.ink)
                                    Text(subtitle(for: habit))
                                        .font(Theme.label(.caption2))
                                        .foregroundStyle(Theme.faintInk)
                                }

                                Spacer()

                                // How it's going right now.
                                let ref = vault.logPage(for: habit, containing: Date())
                                Text(habit.progressLabel(vault.habitValue(habit, on: ref)))
                                    .font(Theme.label(.caption2))
                                    .foregroundStyle(Theme.faintInk)
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                editing = habit
                            } label: { Label("edit habit", systemImage: "pencil") }
                            Button {
                                navigator.push(.habitHistory(habit.id))
                            } label: { Label("history", systemImage: "chart.bar") }
                        }

                        if habit.id != habits.last?.id {
                            Rectangle().fill(Theme.hairline).frame(height: 1)
                        }
                    }
                }
                .padding(16)
                .paperCard()
            }
        }
    }
}

// MARK: - Habit editor

struct HabitEditorSheet: View {
    let habit: Habit?

    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var cadence: HabitCadence = .daily
    @State private var metric: HabitMetric = .count
    @State private var countTarget = 1
    @State private var minuteTarget = 30
    @State private var slots: [HabitSlot] = []
    @State private var areaId: String?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section("what") {
                    TextField("read", text: $name)
                        .font(.system(.body, design: .serif))
                }

                Section {
                    Picker("cadence", selection: $cadence) {
                        ForEach(HabitCadence.selectable) { c in Text(c.label).tag(c) }
                    }
                    .pickerStyle(.segmented)
                    if cadence.isLegacy {
                        Text("this is a monthly habit from an older version. monthly rhythms are recurring tasks now — pick daily or weekly, or delete it and make a recurring task.")
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.accent)
                    }
                } header: {
                    Text("how often")
                } footer: {
                    Text(cadence.blurb + ". tracked on the \(cadence.periodWord) page. anything slower than weekly is a recurring task.")
                }

                Section {
                    Picker("measured by", selection: $metric) {
                        ForEach(HabitMetric.allCases) { m in Text(m.label).tag(m) }
                    }
                    .pickerStyle(.segmented)

                    if metric == .count {
                        Stepper("\(countTarget)× per \(periodWord)", value: $countTarget, in: 1...50)
                    } else {
                        Stepper("\(Habit.durationLabel(minutes: minuteTarget)) per \(periodWord)",
                                value: $minuteTarget, in: 5...1440, step: 5)
                    }
                } header: {
                    Text("target")
                } footer: {
                    Text(metric == .time
                         ? "time needn't be in one sitting — five hours with your family is five hours, however it adds up."
                         : "counts occurrences, whenever they happen in the period.")
                }

                slotSection

                if !vault.areas.isEmpty {
                    Section("area") {
                        Picker("area", selection: $areaId) {
                            Text("none").tag(String?.none)
                            ForEach(vault.areas) { area in
                                Text(area.name).tag(String?.some(area.id))
                            }
                        }
                    }
                }

                if let habit {
                    Section {
                        Button(role: .destructive) {
                            vault.delete(habit)
                            dismiss()
                        } label: { Label("delete", systemImage: "trash") }
                    }
                }
            }
            .navigationTitle(habit == nil ? "new habit" : "edit habit")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .fontWeight(.semibold)
                }
            }
        }
        .tint(Theme.accent)
        .keyboardDone()
        .onAppear {
            guard !loaded, let habit else { loaded = true; return }
            loaded = true
            name = habit.name
            cadence = habit.cadence
            metric = habit.metric
            if habit.metric == .count { countTarget = habit.target } else { minuteTarget = habit.target }
            areaId = habit.areaId
        }
    }

    private var periodWord: String { cadence.periodWord }

    /// Planning a habit onto the clock.
    ///
    /// An occurrence habit plans each occurrence. A time habit divides its
    /// total into chunks — twenty minutes of the hour here, forty there — so an
    /// hour of reading doesn't have to pretend to be one sitting. Either way
    /// it's optional: a habit with no slots is pure volume and stays off the
    /// calendar, which suits most habits.
    @ViewBuilder
    private var slotSection: some View {
        Section {
            if slots.isEmpty {
                Text(metric == .count
                     ? "not planned — tick it off whenever it happens."
                     : "not planned — log the time whenever you spend it.")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
            }

            ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                slotRow(index: index, slot: slot)
            }
            .onDelete { offsets in slots.remove(atOffsets: offsets) }

            if canAddSlot {
                Button {
                    Haptics.tap()
                    addSlot()
                } label: {
                    Label(metric == .count ? "plan an occurrence" : "carve out a chunk",
                          systemImage: "clock.badge.plus")
                }
            }
        } header: {
            Text("on the calendar")
        } footer: {
            Text(slotFooter)
        }
    }

    private var canAddSlot: Bool {
        switch metric {
        case .count: return slots.count < countTarget
        case .time:  return plannedMinutes < minuteTarget
        }
    }

    private var plannedMinutes: Int { slots.reduce(0) { $0 + ($1.minutes ?? 0) } }

    private var slotFooter: String {
        switch metric {
        case .count:
            let left = max(0, countTarget - slots.count)
            return left == 0
                ? "every occurrence is planned."
                : "\(slots.count) of \(countTarget) planned — \(left) left to happen whenever."
        case .time:
            let left = max(0, minuteTarget - plannedMinutes)
            return left == 0
                ? "the whole \(Habit.durationLabel(minutes: minuteTarget)) is planned."
                : "\(Habit.durationLabel(minutes: plannedMinutes)) planned, \(Habit.durationLabel(minutes: left)) loose."
        }
    }

    private func slotRow(index: Int, slot: HabitSlot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if cadence == .weekly {
                Picker("day", selection: Binding(
                    get: { slots[index].weekday ?? 2 },
                    set: { slots[index].weekday = $0 }
                )) {
                    ForEach(1...7, id: \.self) { day in
                        Text(Recurrence.weekdayName(day) ?? "").tag(day)
                    }
                }
            }

            DatePicker("at", selection: Binding(
                get: {
                    let minute = slots[index].startMinute ?? 9 * 60
                    return Calendar.current.date(bySettingHour: minute / 60,
                                                 minute: minute % 60,
                                                 second: 0, of: Date()) ?? Date()
                },
                set: { newValue in
                    let comps = Calendar.current.dateComponents([.hour, .minute], from: newValue)
                    slots[index].startMinute = (comps.hour ?? 9) * 60 + (comps.minute ?? 0)
                }
            ), displayedComponents: .hourAndMinute)

            if metric == .time {
                Stepper("worth \(Habit.durationLabel(minutes: slots[index].minutes ?? 0))",
                        value: Binding(
                            get: { slots[index].minutes ?? 0 },
                            set: { slots[index].minutes = $0 }
                        ), in: 5...max(5, minuteTarget), step: 5)
            }
        }
        .padding(.vertical, 2)
    }

    private func addSlot() {
        var slot = HabitSlot()
        slot.startMinute = 9 * 60
        if cadence == .weekly { slot.weekday = 2 }
        if metric == .time {
            slot.minutes = min(30, max(5, minuteTarget - plannedMinutes))
        }
        slots.append(slot)
    }

    private func save() {
        var stored = habit ?? Habit()
        stored.name = name.trimmingCharacters(in: .whitespaces)
        stored.cadence = cadence
        stored.metric = metric
        stored.target = metric == .count ? countTarget : minuteTarget
        // Planning more than the habit asks for makes no sense; trim the tail.
        stored.slots = metric == .count ? Array(slots.prefix(countTarget)) : slots
        stored.areaId = areaId
        vault.save(stored)
        Haptics.success()
        dismiss()
    }
}
