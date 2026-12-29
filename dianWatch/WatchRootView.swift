import SwiftUI

enum WatchTheme {
    static let paper = Color(red: 0.055, green: 0.052, blue: 0.050)
    static let surface = Color(red: 0.105, green: 0.098, blue: 0.094)
    static let ink = Color(red: 0.94, green: 0.89, blue: 0.81)
    static let faintInk = ink.opacity(0.58)
    static let hairline = ink.opacity(0.14)
    static let accent = Color(red: 0.82, green: 0.31, blue: 0.34)
}

struct WatchRootView: View {
    @Environment(WatchStore.self) private var store

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                WatchTodayView(now: context.date)
            }
            .navigationTitle("dian")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        WatchPlanningView()
                    } label: {
                        Image(systemName: "calendar")
                    }
                    .accessibilityLabel("week and month")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        WatchQuickCatchView()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("quick catch")
                }
            }
        }
        .tint(WatchTheme.accent)
        .onAppear { store.requestFreshPackage() }
    }
}

private enum WatchPlanningPeriod: String, CaseIterable, Identifiable {
    case week, month

    var id: String { rawValue }
    var label: String { rawValue.lowercased() }
}

/// Read-only agenda lists for the current week or month. Events are visible
/// first, while tasks can be added independently when the user wants them.
private struct WatchPlanningView: View {
    @Environment(WatchStore.self) private var store

    @State private var period: WatchPlanningPeriod = .week
    @State private var showEvents = true
    @State private var showTasks = false

    private func selectedPeriod(on date: Date) -> WatchPeriodSnapshot? {
        store.package?.period(kind: period.rawValue, on: date)
    }

    private func visibleDays(for selectedPeriod: WatchPeriodSnapshot?) -> [WatchPeriodDaySnapshot] {
        guard let selectedPeriod else { return [] }
        return selectedPeriod.days.compactMap { day in
            var filtered = day
            filtered.entries = day.entries.filter { entry in
                switch entry.kind {
                case "event": return showEvents
                case "task": return showTasks
                default: return false
                }
            }
            return filtered.entries.isEmpty ? nil : filtered
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let selectedPeriod = selectedPeriod(on: context.date)
            let visibleDays = visibleDays(for: selectedPeriod)

            List {
                if let package = store.package {
                    Section {
                        Picker("period", selection: $period) {
                            ForEach(WatchPlanningPeriod.allCases) { candidate in
                                Text(candidate.label).tag(candidate)
                            }
                        }
                    }

                    Section("show") {
                        Toggle(isOn: $showEvents) {
                            Label("events", systemImage: "circle")
                        }
                        .tint(WatchTheme.accent)
                        Toggle(isOn: $showTasks) {
                            Label("tasks", systemImage: "circle.fill")
                        }
                        .tint(WatchTheme.accent)
                    }

                    if package.isOutsideHorizon(on: context.date) {
                        Section {
                            Label {
                                Text("saved \(package.generatedAt.formatted(.relative(presentation: .named)).lowercased())")
                                    .font(.system(size: 10, design: .monospaced))
                            } icon: {
                                Image(systemName: "clock.badge.exclamationmark")
                            }
                            .foregroundStyle(WatchTheme.accent)
                        } footer: {
                            Text("reconnect to the iPhone before treating this as current.")
                                .foregroundStyle(WatchTheme.faintInk)
                        }
                    }

                    if visibleDays.isEmpty {
                        Section {
                            WatchEmptyRow(text: selectedPeriod == nil
                                          ? "update from iPhone once to bring this list here."
                                          : showEvents || showTasks
                                          ? "nothing in this period"
                                          : "turn on events or tasks to see the list")
                        }
                    } else {
                        ForEach(visibleDays) { day in
                            Section(periodDayTitle(day.day, relativeTo: context.date)) {
                                ForEach(day.entries) { entry in
                                    WatchEntryRow(entry: entry)
                                }
                            }
                        }
                    }
                } else {
                    Section {
                        WatchEmptyRow(text: "open dian on your iPhone once to bring this list here.")
                    }
                }
            }
            .listStyle(.carousel)
            .containerBackground(WatchTheme.paper.gradient, for: .navigation)
            .scrollContentBackground(.hidden)
            .navigationTitle(period.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        WatchFutureView()
                    } label: {
                        Image(systemName: "calendar.badge.clock")
                    }
                    .accessibilityLabel("future")
                }
            }
        }
    }

    private func periodDayTitle(_ key: String, relativeTo now: Date) -> String {
        guard let day = WatchDateKey.date(fromDay: key) else { return key }
        if Calendar.current.isDate(day, inSameDayAs: now) { return "today" }
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)).lowercased()
    }
}

/// The saved Watch package already carries two weeks so Today can advance
/// offline. Future simply makes that useful horizon visible.
private struct WatchFutureView: View {
    @Environment(WatchStore.self) private var store

    private var futureDays: [WatchDaySnapshot] {
        let today = WatchDateKey.day(Date())
        return (store.package?.days ?? [])
            .filter { $0.day > today }
            .map { day in
                var day = day
                day.entries = day.entries.filter {
                    $0.isOutstanding && ($0.kind == "task" || $0.kind == "event")
                }
                return day
            }
            .filter { !$0.entries.isEmpty }
    }

    var body: some View {
        List {
            if futureDays.isEmpty {
                WatchEmptyRow(text: store.package == nil
                              ? "open dian on iPhone once to bring the future here."
                              : "nothing upcoming in the saved horizon")
            } else {
                ForEach(futureDays) { day in
                    Section(dayTitle(day.day)) {
                        ForEach(day.entries) { entry in
                            WatchEntryRow(entry: entry)
                        }
                    }
                }
            }
        }
        .listStyle(.carousel)
        .containerBackground(WatchTheme.paper.gradient, for: .navigation)
        .scrollContentBackground(.hidden)
        .navigationTitle("future")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func dayTitle(_ key: String) -> String {
        guard let date = WatchDateKey.date(fromDay: key) else { return key }
        if Calendar.current.isDateInTomorrow(date) { return "tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)).lowercased()
    }
}

private struct WatchTodayView: View {
    let now: Date

    @Environment(WatchStore.self) private var store

    private var today: WatchDaySnapshot? { store.package?.day(on: now) }

    private var timed: [WatchEntrySnapshot] {
        (today?.entries ?? [])
            .filter { $0.isTimed && $0.state != "irrelevant" }
            .sorted { ($0.startMinute ?? 0) < ($1.startMinute ?? 0) }
    }

    var body: some View {
        List {
            header

            if let package = store.package {
                if package.isOutsideHorizon(on: now) {
                    stalePackage(package)
                }

                if !package.overdue.isEmpty {
                    Section("overdue · \(package.overdue.count)") {
                        ForEach(package.overdue) { entry in
                            WatchEntryRow(entry: entry, showsHome: true)
                        }
                    }
                }

                Section("today · \(today?.entries.count ?? 0)") {
                    if let entries = today?.entries, !entries.isEmpty {
                        ForEach(entries) { entry in WatchEntryRow(entry: entry) }
                    } else {
                        WatchEmptyRow(text: package.isOutsideHorizon(on: now)
                                      ? "today is outside the saved horizon"
                                      : "a clear day")
                    }
                }

                if let openTasks = today?.openTasks, !openTasks.isEmpty {
                    Section("open tasks · \(openTasks.count)") {
                        ForEach(openTasks) { entry in
                            WatchEntryRow(entry: entry, showsDue: true)
                        }
                    }
                }

                Section("day calendar · \(timed.count)") {
                    if timed.isEmpty {
                        WatchEmptyRow(text: "nothing has a time")
                    } else {
                        ForEach(timed) { entry in WatchCalendarRow(entry: entry) }
                    }
                }

                Section("open projects · \(today?.projects.count ?? 0)") {
                    if let projects = today?.projects, !projects.isEmpty {
                        ForEach(projects) { project in WatchProjectRow(project: project) }
                    } else {
                        WatchEmptyRow(text: "none active today")
                    }
                }
            } else {
                Section {
                    WatchEmptyRow(text: "open dian on your iPhone once to bring today here.")
                }
            }
        }
        .listStyle(.carousel)
        .containerBackground(WatchTheme.paper.gradient, for: .navigation)
        .scrollContentBackground(.hidden)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(now.formatted(.dateTime.weekday(.wide)).lowercased())
                .font(.system(.headline, design: .serif))
                .foregroundStyle(WatchTheme.ink)
            Text(now.formatted(.dateTime.day().month(.wide)).lowercased())
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(WatchTheme.faintInk)
            HStack(spacing: 5) {
                Circle()
                    .fill(store.connectionLabel == "updated" ? WatchTheme.accent : WatchTheme.faintInk)
                    .frame(width: 5, height: 5)
                Text(store.pendingCount == 0
                     ? store.connectionLabel
                     : "\(store.pendingCount) waiting to sync")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(WatchTheme.faintInk)
            }
        }
        .listRowBackground(WatchTheme.surface)
    }

    private func stalePackage(_ package: WatchTodayPackage) -> some View {
        Section {
            Label {
                Text("saved \(package.generatedAt.formatted(.relative(presentation: .named)).lowercased())")
                    .font(.system(size: 10, design: .monospaced))
            } icon: {
                Image(systemName: "clock.badge.exclamationmark")
            }
            .foregroundStyle(WatchTheme.accent)
        } footer: {
            Text("reconnect to the iPhone before treating this as current.")
                .foregroundStyle(WatchTheme.faintInk)
        }
    }
}

private struct WatchEntryRow: View {
    let entry: WatchEntrySnapshot
    var showsHome = false
    var showsDue = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: entry.symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(entry.isOutstanding ? WatchTheme.accent : WatchTheme.faintInk)
                .frame(width: 13, height: 17)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(entry.isOutstanding ? WatchTheme.ink : WatchTheme.faintInk)
                    .strikethrough(entry.state == "irrelevant")
                if showsHome {
                    Text(entry.home)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(WatchTheme.faintInk)
                } else if showsDue, let due = entry.due {
                    Text("due \(due.formatted(.dateTime.day().month(.abbreviated)).lowercased())")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(WatchTheme.accent)
                } else if let time = entry.timeLabel {
                    Text(time)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(WatchTheme.faintInk)
                }
            }
        }
        .listRowBackground(WatchTheme.surface)
    }
}

private struct WatchCalendarRow: View {
    let entry: WatchEntrySnapshot

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(entry.timeLabel ?? "")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(WatchTheme.accent)
                .frame(width: 58, alignment: .leading)
            Text(entry.title)
                .font(.system(.body, design: .serif))
                .foregroundStyle(WatchTheme.ink)
        }
        .listRowBackground(WatchTheme.surface)
    }
}

private struct WatchProjectRow: View {
    let project: WatchProjectSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: project.state == "doing" ? "circle.lefthalf.filled" : "circle")
                    .font(.system(size: 9))
                    .foregroundStyle(WatchTheme.accent)
                Text(project.title)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(WatchTheme.ink)
            }
            Text(project.spanLabel)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(WatchTheme.faintInk)
            if project.completion > 0 {
                ProgressView(value: project.completion)
                    .tint(WatchTheme.accent)
            }
        }
        .listRowBackground(WatchTheme.surface)
    }
}

private struct WatchEmptyRow: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(.caption, design: .serif))
            .foregroundStyle(WatchTheme.faintInk)
            .listRowBackground(WatchTheme.surface)
    }
}

struct WatchQuickCatchView: View {
    @Environment(WatchStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var kind: WatchCatchKind = .task
    @State private var recorderError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("quick catch")
                    .font(.system(.headline, design: .monospaced))
                    .foregroundStyle(WatchTheme.ink)

                TextField("what is it?", text: $title, axis: .vertical)
                    .font(.system(.body, design: .serif))

                HStack(spacing: 5) {
                    ForEach(WatchCatchKind.allCases) { candidate in
                        Button {
                            kind = candidate
                        } label: {
                            Image(systemName: candidate.symbol)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(kind == candidate ? WatchTheme.accent : WatchTheme.faintInk)
                        .accessibilityLabel(candidate.label)
                        .accessibilityAddTraits(kind == candidate ? .isSelected : [])
                    }
                }

                Button {
                    store.catchText(title, kind: kind)
                    title = ""
                    dismiss()
                } label: {
                    Label("catch it", systemImage: "arrow.down.to.line")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(WatchTheme.accent)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    recordAudio()
                } label: {
                    Label("record instead", systemImage: "waveform")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(WatchTheme.ink)

                if let recorderError {
                    Text(recorderError)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(WatchTheme.accent)
                }

                if store.pendingCount > 0 {
                    Text("\(store.pendingCount) safe on this watch, waiting for iPhone")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(WatchTheme.faintInk)
                }
            }
            .padding(.horizontal, 4)
        }
        .containerBackground(WatchTheme.paper.gradient, for: .navigation)
        .navigationTitle("catch")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            kind = WatchCatchKind(rawValue: store.package?.defaultCatchKind ?? "task") ?? .task
        }
    }

    private func recordAudio() {
        recorderError = nil
        let output = store.newAudioURL()
        WatchAudioRecorder.present(outputURL: output) { saved, error in
            if saved {
                store.catchAudio(at: output)
                dismiss()
            } else if let error {
                recorderError = error
            }
        }
    }
}
