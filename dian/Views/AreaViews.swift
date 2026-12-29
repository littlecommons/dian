//
//  AreaViews.swift
//  dian
//
//  Areas are sub-sections of the journal — School, Work, the band — each with
//  its own calendar, quick tasks, long tasks and notes.
//
//  Each of those four is independently either part of the main journal or kept
//  inside the area. You can have School's deadlines show up on your calendar
//  while its notes stay in School.
//

import SwiftUI

// MARK: - Areas list

struct AreasView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    @State private var showNew = false

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if vault.areas.isEmpty {
                        EmptyNote(text: "no areas yet.\na corner of your life that deserves its own pages.")
                    }

                    ForEach(vault.areas) { area in
                        Button {
                            Haptics.tap()
                            navigator.push(.area(area.slug))
                        } label: {
                            AreaCard(area: area)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
        }
        .navigationTitle("areas")
        .dianInlineTitle()
        .toolbar {
            ToolbarItem(placement: .dianTrailing) {
                Button { Haptics.tap(); showNew = true } label: { Image(systemName: "plus") }
                    .tint(Theme.accent)
            }
        }
        .sheet(isPresented: $showNew) { AreaEditorSheet(area: nil).dianMacSheetFrame() }
    }
}

private struct AreaCard: View {
    let area: Area
    @Environment(VaultStore.self) private var vault

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: area.symbolName)
                .font(.system(size: 17))
                .foregroundStyle(area.accentColor.color)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 4) {
                Text(area.name)
                    .font(.system(.title3, design: .serif))
                    .foregroundStyle(Theme.ink)

                HStack(spacing: 5) {
                    sharedBadge("calendar", on: area.showsCalendar)
                    sharedBadge("tasks", on: area.showsQuickTasks)
                    sharedBadge("long", on: area.showsLongTasks)
                    sharedBadge("notes", on: area.showsNotes)
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.faintInk)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
    }

    /// Filled = surfaces in the main journal; outlined = stays in the area.
    private func sharedBadge(_ label: String, on: Bool) -> some View {
        Text(label)
            .font(Theme.label(.caption2))
            .foregroundStyle(on ? Theme.paper : Theme.faintInk)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(on ? Theme.ink.opacity(0.65) : .clear)
            )
            .overlay(Capsule().stroke(Theme.hairline, lineWidth: on ? 0 : 1))
    }
}

// MARK: - Area detail

struct AreaDetailView: View {
    let slug: String

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    @State private var tab: AreaTab = .tasks
    @State private var showEdit = false
    @State private var showAdd = false
    @State private var showNewLongTask = false
    @State private var noteSelection = NoteSelection()
    @State private var calendarDay = Date()
    @State private var monthOpen = true
    @State private var isWide = false

    enum AreaTab: String, CaseIterable, Identifiable {
        case calendar, tasks, long, notes
        var id: String { rawValue }
        var label: String {
            switch self {
            case .calendar: return "calendar"
            case .tasks:    return "tasks"
            case .long:     return "projects"
            case .notes:    return "notes"
            }
        }
    }

    private var area: Area? { vault.area(slug: slug) }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            if let area {
                VStack(spacing: 0) {
                    tabStrip
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            switch tab {
                            case .calendar:
                                CalendarSection(day: $calendarDay, monthOpen: $monthOpen,
                                                isWide: isWide, areaScope: area.id)
                            case .tasks:
                                PageTaskSection(ref: area.ref)
                            case .long:
                                longTasksSection(area)
                            case .notes:
                                notesSection(area)
                            }
                        }
                        .padding(20)
                        .padding(.bottom, 40)
                    }
                    .onGeometryChange(for: Bool.self) { $0.size.width >= CalendarLayout.wideWidth } action: {
                        isWide = $0
                    }
                    .noteSelectionBar($noteSelection)
                }
                .onChange(of: tab) { _, _ in noteSelection.end() }
            } else {
                EmptyNote(text: "this area is gone.")
            }
        }
        .navigationTitle(area?.name ?? "area")
        .dianInlineTitle()
        .toolbar {
            ToolbarItem(placement: .dianTrailing) {
                Menu {
                    Button { showAdd = true } label: { Label("add task", systemImage: "plus") }
                    Button { showNewLongTask = true } label: { Label("add project", systemImage: "flag") }
                    Button { showEdit = true } label: { Label("area settings", systemImage: "slider.horizontal.3") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .tint(Theme.accent)
            }
        }
        .sheet(isPresented: $showEdit) {
            if let area { AreaEditorSheet(area: area).dianMacSheetFrame() }
        }
        .sheet(isPresented: $showAdd) {
            if let area {
                QuickCatchView(fixedDestination: area.ref)
            }
        }
        .sheet(isPresented: $showNewLongTask) {
            if let area { LongTaskEditorSheet(task: nil, presetAreaId: area.id).dianMacSheetFrame() }
        }
    }

    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(AreaTab.allCases) { candidate in
                    let selected = candidate == tab
                    Button {
                        Haptics.tap()
                        withAnimation(.smooth(duration: 0.22)) { tab = candidate }
                    } label: {
                        Text(candidate.label)
                            .font(Theme.label(.subheadline))
                            .foregroundStyle(selected ? Theme.paper : Theme.faintInk)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(selected ? Theme.ink : Theme.ink.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private func longTasksSection(_ area: Area) -> some View {
        let tasks = vault.longTasks.filter {
            $0.areaId == area.id && !$0.isArchived && vault.isRootLongTask($0)
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("projects")
                    .font(Theme.label())
                    .foregroundStyle(Theme.faintInk)
                Spacer()
                Button { Haptics.tap(); showNewLongTask = true } label: {
                    Image(systemName: "plus").font(.system(size: 12)).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }

            if tasks.isEmpty {
                Text("nothing long-running here.")
                    .font(Theme.label(.footnote))
                    .foregroundStyle(Theme.faintInk)
                    .padding(.vertical, 8)
            } else {
                ForEach(tasks) { task in
                    LongTaskRow(task: task)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
    }

    private func notesSection(_ area: Area) -> some View {
        NoteListPanel(
            folder: area.notesFolder,
            title: "\(area.name.lowercased()) notes",
            showsSubfolders: false,
            selection: $noteSelection
        )
    }
}

// MARK: - Area editor

struct AreaEditorSheet: View {
    let area: Area?

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var accent = AccentChoice.crimson.rawValue
    @State private var symbolName = "square.grid.2x2"
    @State private var showsCalendar = true
    @State private var showsQuickTasks = true
    @State private var showsLongTasks = true
    @State private var showsNotes = false
    @State private var loaded = false

    private let symbols = ["square.grid.2x2", "book", "briefcase", "heart", "music.note",
                           "figure.run", "leaf", "house", "graduationcap", "paintbrush"]

    var body: some View {
        NavigationStack {
            Form {
                Section("name") {
                    TextField("school", text: $name)
                        .font(.system(.body, design: .serif))
                }

                Section("look") {
                    Picker("accent", selection: $accent) {
                        ForEach(AccentChoice.allCases) { choice in
                            Text(choice.label).tag(choice.rawValue)
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(symbols, id: \.self) { symbol in
                                Button {
                                    Haptics.tap()
                                    symbolName = symbol
                                } label: {
                                    Image(systemName: symbol)
                                        .font(.system(size: 16))
                                        .foregroundStyle(symbolName == symbol ? Theme.paper : Theme.ink)
                                        .frame(width: 36, height: 36)
                                        .background(Circle().fill(symbolName == symbol
                                                                  ? Theme.ink : Theme.ink.opacity(0.06)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section {
                    Toggle("calendar", isOn: $showsCalendar).tint(Theme.accent)
                    Toggle("quick tasks", isOn: $showsQuickTasks).tint(Theme.accent)
                    Toggle("projects", isOn: $showsLongTasks).tint(Theme.accent)
                    Toggle("notes", isOn: $showsNotes).tint(Theme.accent)
                } header: {
                    Text("shows in the main journal")
                } footer: {
                    Text("each of these is separate. turn one off and that part of the area stays inside the area — everything else still surfaces.")
                }

                if let area {
                    Section {
                        Button(role: .destructive) {
                            vault.delete(area)
                            dismiss()
                            navigator.pop()
                        } label: {
                            Label("delete area and everything in it", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle(area == nil ? "new area" : "area settings")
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
            guard !loaded, let area else { loaded = true; return }
            loaded = true
            name = area.name
            accent = area.accent
            symbolName = area.symbolName
            showsCalendar = area.showsCalendar
            showsQuickTasks = area.showsQuickTasks
            showsLongTasks = area.showsLongTasks
            showsNotes = area.showsNotes
        }
    }

    private func save() {
        var stored = area ?? Area(name: name)
        stored.name = name.trimmingCharacters(in: .whitespaces)
        if area == nil { stored.slug = Area.makeSlug(stored.name) }
        stored.accent = accent
        stored.symbolName = symbolName
        stored.showsCalendar = showsCalendar
        stored.showsQuickTasks = showsQuickTasks
        stored.showsLongTasks = showsLongTasks
        stored.showsNotes = showsNotes
        vault.save(stored)
        vault.createFolder(stored.notesFolder)
        Haptics.success()
        dismiss()
    }
}
