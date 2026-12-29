//
//  RecurringViews.swift
//  dian
//
//  Recurring things announce themselves; they never write themselves.
//
//  A page's "waiting for you" strip says "3 recurring tasks", and each one has
//  to be written
//  out by hand to land — the same friction as migration, for the same reason.
//  A repeating task nobody will write out is a repeating task nobody does.
//  As with migration, the words are yours; the template is only a reminder.
//

import SwiftUI

// MARK: - Adding them

/// One template at a time, each written out by hand.
struct RecurringAddSheet: View {
    let ref: PageRef

    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss

    @State private var typed: String = ""
    @State private var errorMessage: String?
    @FocusState private var focused: Bool

    private var pending: [RecurringTemplate] { vault.pendingRecurring(for: ref) }
    private var current: RecurringTemplate? { pending.first }

    private var written: Bool {
        guard current != nil else { return false }
        guard vault.settings.requiresRewriteToMigrate else { return true }
        return !typed.tidiedWhitespace.isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.paper.ignoresSafeArea()

                if let current {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            progressLine
                            explanation
                            copyPanel(current)
                            if let errorMessage {
                                Label(errorMessage, systemImage: "exclamationmark.triangle")
                                    .font(Theme.label(.footnote))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .padding(20)
                        .padding(.bottom, 100)
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.accent)
                        Text("all of them are down.")
                            .font(.system(.body, design: .serif))
                            .foregroundStyle(Theme.faintInk)
                    }
                }
            }
            .navigationTitle("recurring")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(current == nil ? "done" : "later") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if current != nil { actionBar }
            }
        }
        .tint(Theme.accent)
        .keyboardDone()
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focused = true }
        }
    }

    private var progressLine: some View {
        Text("\(pending.count) left for \(ref.kind == .day ? "today" : ref.kind == .week ? "this week" : "this month")")
            .font(Theme.label(.caption))
            .foregroundStyle(Theme.faintInk)
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("write it out to add it")
                .font(.system(.title3, design: .serif))
                .foregroundStyle(Theme.ink)
            Text("recurring things don't put themselves on your page. if it's worth doing again, it's worth writing again.")
                .font(Theme.label(.footnote))
                .foregroundStyle(Theme.faintInk)
        }
    }

    private func copyPanel(_ template: RecurringTemplate) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // The template, as written on the page above.
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    BulletGlyph(kind: template.kind, state: .open)
                    Text(template.title)
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Theme.ink)
                }
                HStack(spacing: 8) {
                    Label(template.rule.summary, systemImage: "repeat")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                    if let importance = template.importance {
                        Text("i\(importance)")
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk)
                    }
                }
                .padding(.leading, 26)

                if !template.detail.isEmpty {
                    Text(template.detail)
                        .font(Theme.label(.caption))
                        .foregroundStyle(Theme.faintInk)
                        .padding(.leading, 26)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.ink.opacity(0.04)))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Theme.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            )

            VStack(alignment: .leading, spacing: 8) {
                TextField("", text: $typed,
                          prompt: Text("write it out…").foregroundColor(Theme.faintInk),
                          axis: .vertical)
                    .font(.system(.body, design: .serif))
                    .focused($focused)
                    .padding(.vertical, 6)

                Rectangle().fill(written ? Theme.accent : Theme.hairline).frame(height: 1)

                if typed.tidiedWhitespace.isEmpty {
                    Text("your own words are fine.")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                } else {
                    Label("that'll do", systemImage: "checkmark.circle.fill")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.accent)
                }
            }
        }
        .padding(16)
        .paperCard()
    }

    private var actionBar: some View {
        VStack(spacing: 10) {
            Button(action: add) {
                Text("add it")
                    .font(.system(.headline, design: .monospaced))
                    .foregroundStyle(Theme.paper)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(written ? Theme.ink : Theme.faintInk)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!written)

            Button {
                guard let current else { return }
                Haptics.soft()
                vault.skipRecurring(current, on: ref)
                typed = ""
                errorMessage = nil
            } label: {
                Text("skip this one")
                    .font(Theme.label(.caption))
                    .foregroundStyle(Theme.faintInk)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .background(.ultraThinMaterial)
    }

    private func add() {
        guard let current else { return }
        do {
            try vault.materialize(current, on: ref, copiedTitle: typed)
            Haptics.success()
            typed = ""
            errorMessage = nil
            if pending.isEmpty { dismiss() }
        } catch {
            withAnimation { errorMessage = error.localizedDescription }
            Haptics.soft()
        }
    }
}

// MARK: - Managing templates

struct RecurringListView: View {
    @Environment(VaultStore.self) private var vault
    @State private var editing: RecurringTemplate?
    @State private var showNew = false

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if vault.recurring.isEmpty {
                        EmptyNote(text: "nothing repeats yet.\nthings that come back — bins out, rent, sunday call.")
                    }

                    ForEach(RecurringTemplate.Scope.allCases) { scope in
                        scopeSection(scope)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
        }
        .navigationTitle("recurring")
        .dianInlineTitle()
        .toolbar {
            ToolbarItem(placement: .dianTrailing) {
                Button { Haptics.tap(); showNew = true } label: { Image(systemName: "plus") }
                    .tint(Theme.accent)
            }
        }
        .sheet(isPresented: $showNew) { RecurringEditorSheet(template: nil).dianMacSheetFrame() }
        .sheet(item: $editing) { template in RecurringEditorSheet(template: template).dianMacSheetFrame() }
    }

    @ViewBuilder
    private func scopeSection(_ scope: RecurringTemplate.Scope) -> some View {
        let templates = vault.recurring.filter { $0.scope == scope }
        if !templates.isEmpty {
            SectionBlock(title: "on the \(scope.rawValue) page", count: templates.count) {
                VStack(spacing: 0) {
                    ForEach(Array(templates.enumerated()), id: \.element.id) { index, template in
                        Button {
                            Haptics.tap()
                            editing = template
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                BulletGlyph(kind: template.kind, state: .open, size: 12)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(template.title)
                                        .font(.system(.body, design: .serif))
                                        .foregroundStyle(template.isPaused ? Theme.faintInk : Theme.ink)
                                    Text(template.rule.summary)
                                        .font(Theme.label(.caption2))
                                        .foregroundStyle(Theme.faintInk)
                                }
                                Spacer()
                                if template.isPaused {
                                    Text("paused")
                                        .font(Theme.label(.caption2))
                                        .foregroundStyle(Theme.faintInk)
                                }
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if index < templates.count - 1 { RowDivider() }
                    }
                }
            }
        }
    }
}

// MARK: - Editor

struct RecurringEditorSheet: View {
    let template: RecurringTemplate?

    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var detail = ""
    @State private var kind: EntryKind = .task
    @State private var scope: RecurringTemplate.Scope = .day
    @State private var frequency: Recurrence.Frequency = .weekly
    @State private var interval = 1
    @State private var weekdays: Set<Int> = []
    @State private var monthDays: Set<Int> = []
    @State private var monthlyMode: MonthlyMode = .dayOfMonth
    @State private var ordinal = 1
    @State private var ordinalWeekday = 2
    @State private var startDate = Date()
    @State private var hasEnd = false
    @State private var endDate = Date().adding(1, .year)
    @State private var importance: Int?
    @State private var flexibility: Int?
    @State private var isPaused = false
    @State private var loaded = false

    enum MonthlyMode: String, CaseIterable, Identifiable {
        case dayOfMonth, weekdayOfMonth
        var id: String { rawValue }
        var label: String { self == .dayOfMonth ? "on a date" : "on a weekday" }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("what") {
                    TextField("take the bins out", text: $title, axis: .vertical)
                        .font(.system(.body, design: .serif))
                    TextField("description (optional)", text: $detail, axis: .vertical)
                        .lineLimit(1...4)
                        .font(.system(.body, design: .monospaced))
                    Picker("type", selection: $kind) {
                        ForEach(EntryKind.allCases) { k in Text(k.label).tag(k) }
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    Picker("lands on the", selection: $scope) {
                        ForEach(RecurringTemplate.Scope.allCases) { s in Text(s.label).tag(s) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("where it goes")
                } footer: {
                    Text("the page that will offer it to you — a day, a week, or a month.")
                }

                Section("how often") {
                    Picker("repeats", selection: $frequency) {
                        ForEach(Recurrence.Frequency.selectable) { f in Text(f.label).tag(f) }
                    }
                    Stepper("every \(interval) \(frequency.unit)\(interval == 1 ? "" : "s")",
                            value: $interval, in: 1...30)
                }

                if frequency == .weekly {
                    Section("on which days") {
                        weekdayPicker
                    }
                }

                if frequency == .monthly {
                    Section("which day of the month") {
                        Picker("mode", selection: $monthlyMode) {
                            ForEach(MonthlyMode.allCases) { m in Text(m.label).tag(m) }
                        }
                        .pickerStyle(.segmented)

                        if monthlyMode == .dayOfMonth {
                            monthDayPicker
                        } else {
                            Picker("which", selection: $ordinal) {
                                Text("first").tag(1)
                                Text("second").tag(2)
                                Text("third").tag(3)
                                Text("fourth").tag(4)
                                Text("last").tag(-1)
                            }
                            Picker("weekday", selection: $ordinalWeekday) {
                                ForEach(1...7, id: \.self) { day in
                                    Text(Recurrence.weekdayName(day) ?? "").tag(day)
                                }
                            }
                        }
                    }
                }

                Section {
                    DatePicker("starts", selection: $startDate, displayedComponents: .date)
                    Toggle("has an end", isOn: $hasEnd.animation()).tint(Theme.accent)
                    if hasEnd {
                        DatePicker("ends", selection: $endDate, displayedComponents: .date)
                    }
                } header: {
                    Text("when")
                } footer: {
                    Text(previewRule.summary + ".")
                }

                if kind == .task {
                    Section("weight") {
                        RatingPips(label: "importance", value: $importance)
                        RatingPips(label: "flexibility", value: $flexibility, tint: Theme.ink)
                    }
                }

                // The habit/recurring boundary, stated where it's felt.
                if let problem = draft().validationProblem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(Theme.label(.footnote))
                            .foregroundStyle(Theme.accent)
                    }
                }

                Section {
                    Toggle("paused", isOn: $isPaused).tint(Theme.accent)
                    if let template {
                        Button(role: .destructive) {
                            vault.delete(template)
                            dismiss()
                        } label: { Label("delete", systemImage: "trash") }
                    }
                } footer: {
                    Text("a paused recurrence stops being offered, but keeps its rule.")
                }
            }
            .navigationTitle(template == nil ? "new recurring" : "edit recurring")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("save") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty
                                  || draft().validationProblem != nil)
                        .fontWeight(.semibold)
                }
            }
        }
        .tint(Theme.accent)
        .keyboardDone()
        .onAppear(perform: load)
    }

    private var weekdayPicker: some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { day in
                let on = weekdays.contains(day)
                Button {
                    Haptics.tap()
                    if on { weekdays.remove(day) } else { weekdays.insert(day) }
                } label: {
                    Text(Recurrence.shortWeekdayName(day))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(on ? Theme.paper : Theme.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 7).fill(on ? Theme.ink : Theme.ink.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var monthDayPicker: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)
        return LazyVGrid(columns: columns, spacing: 5) {
            ForEach(1...31, id: \.self) { day in
                let on = monthDays.contains(day)
                Button {
                    Haptics.tap()
                    if on { monthDays.remove(day) } else { monthDays.insert(day) }
                } label: {
                    Text("\(day)")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(on ? Theme.paper : Theme.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 6).fill(on ? Theme.ink : Theme.ink.opacity(0.06))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private var previewRule: Recurrence {
        var rule = Recurrence()
        rule.frequency = frequency
        rule.interval = interval
        rule.weekdays = weekdays
        if frequency == .monthly, monthlyMode == .weekdayOfMonth {
            rule.ordinal = ordinal
            rule.ordinalWeekday = ordinalWeekday
        } else {
            rule.monthDays = monthDays
        }
        rule.startDate = startDate
        rule.endDate = hasEnd ? endDate : nil
        return rule
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let template else {
            // Start valid: a weekly recurring task needs two days, or it's a
            // weekly habit's job instead.
            let today = Calendar.current.component(.weekday, from: Date())
            weekdays = [today, today % 7 + 1]
            return
        }
        title = template.title
        detail = template.detail
        kind = template.kind
        scope = template.scope
        frequency = template.rule.frequency
        interval = template.rule.interval
        weekdays = template.rule.weekdays
        monthDays = template.rule.monthDays
        if let o = template.rule.ordinal, let w = template.rule.ordinalWeekday {
            monthlyMode = .weekdayOfMonth
            ordinal = o
            ordinalWeekday = w
        }
        startDate = template.rule.startDate
        hasEnd = template.rule.endDate != nil
        endDate = template.rule.endDate ?? Date().adding(1, .year)
        importance = template.importance
        flexibility = template.flexibility
        isPaused = template.isPaused
    }

    /// The template as the form currently describes it, for validation.
    private func draft() -> RecurringTemplate {
        var candidate = template ?? RecurringTemplate()
        candidate.kind = kind
        candidate.scope = scope
        candidate.rule = previewRule
        return candidate
    }

    private func save() {
        var stored = template ?? RecurringTemplate()
        stored.title = title.trimmingCharacters(in: .whitespaces)
        stored.detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        stored.kind = kind
        stored.scope = scope
        stored.rule = previewRule
        stored.importance = importance
        stored.flexibility = flexibility
        stored.isPaused = isPaused
        vault.save(stored)
        Haptics.success()
        dismiss()
    }
}
