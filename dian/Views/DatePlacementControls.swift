import SwiftUI

enum CaptureTaskMode: String, CaseIterable, Identifiable {
    case normal, open, project
    var id: String { rawValue }
    var label: String {
        switch self {
        case .normal: return "task"
        case .open: return "open task"
        case .project: return "project"
        }
    }
    var detail: String {
        switch self {
        case .normal: return "appears on its due page."
        case .open: return "appears in today’s open tasks until its due day."
        case .project: return "a project with its own notes and subtasks."
        }
    }
}

/// "a task can also be:" `open task` · `project`. Neither chosen is a plain
/// task, so "Task" is said once, by the type picker above. Tapping the chosen
/// variant again returns to a plain task.
struct TaskModePicker: View {
    @Binding var selection: CaptureTaskMode
    var onInteract: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("a task can also be:")
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
            HStack(spacing: 7) {
                ForEach([CaptureTaskMode.open, .project]) { mode in
                    ChoiceChip(title: mode.label.lowercased(), selected: selection == mode) {
                        onInteract?()
                        selection = selection == mode ? .normal : mode
                    }
                }
            }
            if selection != .normal {
                Text(selection.detail)
                    .font(Theme.label(.caption))
                    .foregroundStyle(Theme.faintInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("a task can also be")
    }
}

/// Explicit precision, followed by a calendar or named month/year. Opening the
/// editor never assigns a deadline. A year still uses December's page on disk.
///
/// `.form` is the project editor's labelled menu with a summary. `.inline` is
/// the date row's "pick…" mode: `‹` and a segmented day · week · month · year,
/// then the native control. Inline never pulls a period back to a project's
/// end itself; the date row's meaning line says where it lands instead.
struct DatePlacementControls: View {
    enum Style { case form, inline }

    @Binding var selection: DatePlacementPeriod?
    let label: String
    var latestDate: Date? = nil
    var allowsNone = true
    var style: Style = .form
    /// Inline only: leave pick mode for the literal chips.
    var onBack: (() -> Void)? = nil

    private enum Precision: String, CaseIterable, Identifiable {
        case none, day, week, month, year
        var id: String { rawValue }
        var title: String { self == .none ? "no date" : rawValue.lowercased() }
    }
    @State private var precision: Precision = .none
    @State private var anchor = Date()
    @State private var lastPublished: DatePlacementPeriod?

    private var calendar: Calendar { .current }
    private var year: Int { calendar.component(.year, from: anchor) }
    private var month: Int { calendar.component(.month, from: anchor) }
    private var years: [Int] {
        let now = calendar.component(.year, from: Date())
        return Array(min(now - 1, year)...max(now + 10, year))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch style {
            case .form:
                Picker(label, selection: Binding(get: { precision }, set: choose)) {
                    ForEach(Precision.allCases.filter { allowsNone || $0 != .none }) {
                        Text($0.title).tag($0)
                    }
                }
                .pickerStyle(.menu)
                .font(Theme.label(.subheadline))
            case .inline:
                HStack(spacing: 6) {
                    Button {
                        Haptics.tap()
                        onBack?()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("back to quick dates")
                    Picker(label, selection: Binding(get: { precision }, set: choose)) {
                        ForEach(Precision.allCases.filter { $0 != .none }) {
                            Text($0.rawValue).tag($0)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }

            switch precision {
            case .none:
                Text(style == .inline ? "choose a day, week, month or year"
                     : "choose a date when you need one.")
                    .font(Theme.label(.caption)).foregroundStyle(Theme.faintInk)
                    .frame(minHeight: style == .inline ? 34 : nil)
            case .day, .week:
                DatePicker(precision == .week ? "week containing" : "date", selection: Binding(
                    get: { anchor },
                    set: { anchor = $0; publish() }
                ), in: ...(latestDate.map { calendar.startOfDay(for: $0) } ?? .distantFuture),
                displayedComponents: .date)
                .datePickerStyle(.compact)
                .font(Theme.label(.subheadline))
            case .month:
                HStack {
                    Picker("month", selection: Binding(get: { month }, set: { setComponents(month: $0) })) {
                        ForEach(1...12, id: \.self) { Text(calendar.monthSymbols[$0 - 1].lowercased()).tag($0) }
                    }.pickerStyle(.menu)
                    yearPicker
                }
            case .year:
                yearPicker
            }
            if style == .form, let selection, precision != .none {
                Label(summary(selection.pageRef), systemImage: selection.pageRef.symbolName)
                    .font(Theme.label(.caption))
                    .foregroundStyle(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { sync() }
        .onChange(of: selection) { _, next in
            // Compare pages, not periods: a year and December's month are
            // the same page, and the year precision should survive the trip.
            if next?.pageRef != lastPublished?.pageRef { sync() }
        }
    }

    private var yearPicker: some View {
        Picker("year", selection: Binding(get: { year }, set: { setComponents(year: $0) })) {
            ForEach(years, id: \.self) { Text(String($0)).tag($0) }
        }.pickerStyle(.menu)
    }

    private func choose(_ next: Precision) {
        precision = next
        if let latestDate { anchor = min(anchor, latestDate) }
        publish()
    }

    private func setComponents(year: Int? = nil, month: Int? = nil) {
        anchor = calendar.date(from: DateComponents(year: year ?? self.year,
                                                    month: month ?? self.month, day: 1)) ?? anchor
        publish()
    }

    private func publish() {
        let proposed: DatePlacementPeriod?
        switch precision {
        case .none: proposed = nil
        case .day: proposed = .day(anchor)
        case .week: proposed = .week(anchor)
        case .month: proposed = .month(anchor)
        case .year: proposed = .year(year)
        }
        guard style == .form else {
            lastPublished = proposed
            selection = proposed
            return
        }
        let clamped = DatePlacementCalendar.clamped(proposed?.pageRef, latestDate: latestDate)
        let result: DatePlacementPeriod?
        if clamped == proposed?.pageRef { result = proposed }
        else if let clamped { result = DatePlacementPeriod(ref: clamped) }
        else { result = nil }
        lastPublished = result
        selection = result
        if result != proposed { sync() }
    }

    private func sync() {
        lastPublished = selection
        guard let selection else {
            precision = .none
            return
        }
        switch selection {
        case .day(let date): precision = .day; anchor = date
        case .week(let date): precision = .week; anchor = date
        case .month(let date): precision = .month; anchor = date
        case .year(let year):
            precision = .year
            anchor = calendar.date(from: DateComponents(year: year, month: 12, day: 1)) ?? anchor
        }
    }

    private func summary(_ ref: PageRef) -> String {
        if precision == .year { return "by the end of \(year)" }
        if ref.kind == .week { return "week of \(ref.title)" }
        return ref.title
    }
}

/// Starts are optional actual dates, capped by the deadline. No implicit
/// January 1 start is created just by revealing the control.
struct ProgressiveStartDateControls: View {
    @Binding var startDate: Date?
    let dueDate: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("start showing on a date", isOn: Binding(
                get: { startDate != nil },
                set: { enabled in
                    startDate = enabled ? min(Calendar.current.startOfDay(for: Date()), dueDate) : nil
                }
            )).tint(Theme.accent)
            if let startDate {
                DatePicker("start showing on", selection: Binding(
                    get: { startDate },
                    set: { self.startDate = Calendar.current.startOfDay(for: min($0, dueDate)) }
                ), in: ...dueDate, displayedComponents: .date)
                .datePickerStyle(.compact)
            } else {
                Text("shows immediately.")
                    .font(Theme.label(.caption)).foregroundStyle(Theme.faintInk)
            }
        }
        .onChange(of: dueDate) { _, due in
            if let startDate, startDate > due { self.startDate = Calendar.current.startOfDay(for: due) }
        }
    }
}
