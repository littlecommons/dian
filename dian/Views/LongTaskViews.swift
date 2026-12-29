//
//  LongTaskViews.swift
//  dian
//
//  Long tasks and temp projects: work that's too big for one bullet and has a
//  start and an end. Their subtasks are ordinary bullets, which means a subtask
//  can be placed onto a Tuesday — and when it is, it *moves* there. The project
//  still shows it, because a subtask keeps a link home wherever it lives.
//

import SwiftUI

// MARK: - Row

struct LongTaskRow: View {
    let task: LongTask
    var compact: Bool = false

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    private var state: LongTaskState { vault.longTaskState(of: task) }

    var body: some View {
        Button {
            Haptics.tap()
            navigator.push(.longTask(task.id))
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "flag")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 18)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(task.title)
                            .font(.system(.body, design: .serif))
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                            .layoutPriority(1)

                        Spacer(minLength: 4)

                        Text(state.label)
                            .font(Theme.label(.caption2).weight(.semibold))
                            .foregroundStyle(state == .done ? Theme.faintInk : Theme.ink)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Theme.ink.opacity(0.06)))
                    }

                    HStack(spacing: 8) {
                        Text(task.spanLabel)
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk)
                        if let importance = task.importance {
                            Text("i\(importance)")
                                .font(Theme.label(.caption2))
                                .foregroundStyle(importance >= 8 ? Theme.accent : Theme.faintInk)
                        }
                        if let flexibility = task.flexibility {
                            Text("f\(flexibility)")
                                .font(Theme.label(.caption2))
                                .foregroundStyle(Theme.faintInk)
                        }
                    }

                    if !compact {
                        ProgressTrack(completion: vault.completion(of: task),
                                      elapsed: task.elapsedFraction)
                    }
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.faintInk)
                    .padding(.top, 3)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Progress against the clock: how much is done vs how much of the span is gone.
struct ProgressTrack: View {
    let completion: Double
    let elapsed: Double

    private var isBehind: Bool { completion + 0.1 < elapsed }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.ink.opacity(0.08))
                    Capsule()
                        .fill(isBehind ? Theme.accent : Theme.ink.opacity(0.55))
                        .frame(width: geo.size.width * completion)
                    // The "you are here" mark on the schedule.
                    Rectangle()
                        .fill(Theme.faintInk)
                        .frame(width: 1.5, height: 10)
                        .offset(x: geo.size.width * elapsed - 0.75)
                }
            }
            .frame(height: 6)

            if isBehind {
                Text("behind the schedule")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.accent)
            }
        }
    }
}

// MARK: - List

struct LongTasksView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    @State private var showNew = false
    @State private var showArchived = false
    @State private var query = ""
    @State private var onlyDoing = false
    @AppStorage("projectSortOrder") private var projectSort = "due"

    private func matches(_ task: LongTask) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return needle.isEmpty || task.title.localizedCaseInsensitiveContains(needle) || task.notes.localizedCaseInsensitiveContains(needle)
    }
    private func ordered(_ lhs: LongTask, _ rhs: LongTask) -> Bool {
        if projectSort == "name" { return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending }
        if projectSort == "importance", lhs.importance != rhs.importance { return (lhs.importance ?? 0) > (rhs.importance ?? 0) }
        if lhs.due != rhs.due { return (lhs.due ?? .distantFuture) < (rhs.due ?? .distantFuture) }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }

    private var active: [LongTask] {
        vault.longTasks
            .filter(vault.isRootLongTask)
            .filter { !$0.isArchived && !vault.isComplete($0) }
            .filter { matches($0) && (!onlyDoing || vault.longTaskState(of: $0) == .doing) }
            .sorted(by: ordered)
    }

    private var finished: [LongTask] {
        vault.longTasks
            .filter(vault.isRootLongTask)
            .filter { ($0.isArchived || vault.isComplete($0)) && matches($0) }
            .sorted(by: ordered)
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("\(active.count) active projects").font(Theme.label(.caption))
                        Spacer()
                        Menu {
                            Picker("sort projects", selection: $projectSort) {
                                Text("due date").tag("due")
                                Text("name").tag("name")
                                Text("importance").tag("importance")
                            }
                            Toggle("in progress only", isOn: $onlyDoing)
                        } label: {
                            Label("sort & filter", systemImage: "line.3.horizontal.decrease")
                                .font(Theme.label(.caption))
                                .frame(minHeight: 44)
                        }
                    }
                    if active.isEmpty && finished.isEmpty {
                        EmptyNote(text: query.isEmpty && !onlyDoing ? "no projects yet. create one for work with several steps." : "no projects match these filters.")
                    }

                    if !active.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(active) { task in
                                LongTaskRow(task: task)
                                if task.id != active.last?.id {
                                    Rectangle().fill(Theme.hairline).frame(height: 1)
                                }
                            }
                        }
                        .padding(16)
                        .paperCard()
                    }

                    if !finished.isEmpty {
                        DisclosureGroup(isExpanded: $showArchived) {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(finished) { task in
                                    LongTaskRow(task: task, compact: true)
                                }
                            }
                        } label: {
                            Text("\(finished.count) done or shelved")
                                .font(Theme.label(.caption))
                                .foregroundStyle(Theme.faintInk)
                        }
                        .tint(Theme.faintInk)
                        .padding(16)
                        .paperCard()
                    }
                }
                .padding(20)
            }
        }
        .navigationTitle("projects")
        .searchable(text: $query, prompt: "search projects")
        .dianInlineTitle()
        .toolbar {
            ToolbarItem(placement: .dianTrailing) {
                Button { Haptics.tap(); showNew = true } label: { Image(systemName: "plus") }
                    .tint(Theme.accent)
            }
        }
        .sheet(isPresented: $showNew) { LongTaskEditorSheet(task: nil).dianMacSheetFrame() }
    }
}

// MARK: - Detail

struct LongTaskDetailView: View {
    let taskId: String

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss

    @State private var showEdit = false
    @State private var showAddSubtask = false
    @State private var showAddSubproject = false
    @State private var showDeleteConfirmation = false

    private var task: LongTask? { vault.longTask(id: taskId) }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            if let task {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        summaryCard(task)

                        MarkdownSection(
                            title: "notes",
                            text: Binding(
                                get: { vault.longTask(id: taskId)?.notes ?? "" },
                                set: { newValue in
                                    guard var current = vault.longTask(id: taskId) else { return }
                                    current.notes = newValue
                                    vault.save(current)
                                }
                            ),
                            placeholder: "what is this, and what does done look like?",
                            onWikiLink: { target in
                                if let note = vault.resolveLink(target) { navigator.push(.note(note.path)) }
                            }
                        )

                        subprojectsCard(task)
                        subtasksCard(task)
                    }
                    .padding(20)
                }
            } else {
                EmptyNote(text: "this project is gone.")
            }
        }
        .navigationTitle(task?.title ?? "project")
        .dianInlineTitle()
        .toolbar {
            ToolbarItem(placement: .dianTrailing) {
                Menu {
                    Button { showAddSubtask = true } label: { Label("add subtask", systemImage: "plus") }
                    Button { showAddSubproject = true } label: {
                        Label("add subproject", systemImage: "flag.badge.plus")
                    }
                    Button { showEdit = true } label: { Label("edit", systemImage: "pencil") }
                    if let task {
                        Button {
                            var updated = task
                            updated.isArchived.toggle()
                            vault.save(updated)
                        } label: {
                            Label(task.isArchived ? "unshelve" : "shelve",
                                  systemImage: task.isArchived ? "tray.and.arrow.up" : "archivebox")
                        }
                        Button(role: .destructive) {
                            showDeleteConfirmation = true
                        } label: { Label("delete", systemImage: "trash") }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .tint(Theme.accent)
            }
        }
        .sheet(isPresented: $showEdit) {
            if let task { LongTaskEditorSheet(task: task).dianMacSheetFrame() }
        }
        .sheet(isPresented: $showAddSubtask) {
            if let task {
                // A subtask belongs to this project, but still lives on a
                // normal time page. Today is the useful default and the full
                // due controls are available before it is created.
                QuickCatchView(presetDue: Date(),
                               presetKind: .task,
                               presetProjectId: task.id,
                               startsExpanded: true)
                    .dianMacSheetFrame()
            }
        }
        .sheet(isPresented: $showAddSubproject) {
            if let task {
                LongTaskEditorSheet(task: nil,
                                    presetAreaId: task.areaId,
                                    presetParentId: task.id)
                    .dianMacSheetFrame()
            }
        }
        .alert("delete this project?", isPresented: $showDeleteConfirmation) {
            Button("cancel", role: .cancel) {}
            Button("delete", role: .destructive) {
                guard let task else { return }
                vault.delete(task)
                navigator.pop()
            }
        } message: {
            Text("its ordinary subtasks will remain without a project. its direct subprojects will become top-level projects.")
        }
    }

    private func summaryCard(_ task: LongTask) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(task.spanLabel)
                    .font(Theme.label(.caption))
                    .foregroundStyle(Theme.faintInk)
                Spacer()
                if task.isArchived {
                    Text("shelved")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }
            }

            ProgressTrack(completion: vault.completion(of: task), elapsed: task.elapsedFraction)

            LongTaskStateControl(state: vault.longTaskState(of: task)) { state in
                Haptics.tap()
                vault.setLongTaskState(state, for: task)
            }

            if let parent = vault.parentLongTask(of: task) {
                Button {
                    Haptics.tap()
                    navigator.push(.longTask(parent.id))
                } label: {
                    Label("part of \(parent.title)", systemImage: "arrow.turn.up.left")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 20) {
                metric("done", value: "\(Int(vault.completion(of: task) * 100))%")
                if let importance = task.importance { metric("importance", value: "\(importance)/10") }
                if let flexibility = task.flexibility { metric("flexibility", value: "\(flexibility)/10") }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
    }

    private func metric(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(.subheadline, design: .monospaced))
                .foregroundStyle(Theme.ink)
            Text(label)
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
        }
    }

    private func subprojectsCard(_ task: LongTask) -> some View {
        let children = vault.childLongTasks(of: task)

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("subprojects")
                    .font(Theme.label())
                    .foregroundStyle(Theme.faintInk)
                if !children.isEmpty {
                    Text("\(children.count)")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }
                Spacer()
                Button {
                    Haptics.tap()
                    showAddSubproject = true
                } label: {
                    Image(systemName: "plus").font(.system(size: 12)).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }

            if children.isEmpty {
                Text("no smaller projects inside this one.")
                    .font(Theme.label(.footnote))
                    .foregroundStyle(Theme.faintInk)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                        LongTaskRow(task: child, compact: true)
                        if index < children.count - 1 { RowDivider() }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
    }

    private func subtasksCard(_ task: LongTask) -> some View {
        let subtasks = vault.subtasks(of: task)
        let legacyUnplaced = subtasks.filter { $0.home == task.ref }
        let placed = subtasks.filter { $0.home != task.ref }

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("subtasks")
                    .font(Theme.label())
                    .foregroundStyle(Theme.faintInk)
                Spacer()
                Button {
                    Haptics.tap()
                    showAddSubtask = true
                } label: {
                    Image(systemName: "plus").font(.system(size: 12)).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }

            if subtasks.isEmpty {
                Text("no steps yet. break it down.")
                    .font(Theme.label(.footnote))
                    .foregroundStyle(Theme.faintInk)
                    .padding(.vertical, 8)
            }

            if !legacyUnplaced.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("legacy, not dated")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                    ForEach(legacyUnplaced) { entry in
                        EntryRow(entry: entry)
                    }
                }
            }

            if !placed.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("dated tasks")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                    ForEach(placed) { entry in
                        EntryRow(entry: entry, isVisiting: true)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
    }
}

private struct LongTaskStateControl: View {
    let state: LongTaskState
    let select: (LongTaskState) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(LongTaskState.allCases) { candidate in
                let selected = candidate == state
                Button {
                    select(candidate)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: candidate.symbolName)
                            .font(.system(size: 11, weight: .medium))
                        Text(candidate.label)
                            .font(Theme.label(.caption2))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(selected ? Theme.paper : Theme.faintInk)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selected ? Theme.ink : Theme.ink.opacity(0.05))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

// MARK: - Editor

struct LongTaskEditorSheet: View {
    /// nil creates a new one.
    let task: LongTask?
    /// Pre-select an area when the sheet is opened from inside one.
    var presetAreaId: String?
    /// Set when creating a real nested project from a project's detail page.
    var presetParentId: String?

    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var hasStart = true
    @State private var start = Date()
    @State private var hasDue = true
    @State private var due = Date().adding(14, .day)
    @State private var projectDueSelection: PageRef? = .day(Date().adding(14, .day))
    @State private var importance: Int?
    @State private var flexibility: Int?
    @State private var state: LongTaskState = .pending
    @State private var areaId: String?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Group {
                #if os(macOS)
                macEditor
                #else
                Form {
                Section("what") {
                    TextField("rebuild the deck", text: $title, axis: .vertical)
                        .font(.system(.body, design: .serif))
                }

                Section("when") {
                    projectDateControls
                }

                Section("status") {
                    Picker("status", selection: $state) {
                        ForEach(LongTaskState.allCases) { state in
                            Text(state.label).tag(state)
                        }
                    }
                    .pickerStyle(.segmented)

                    if let parentId = task?.parentId ?? presetParentId,
                       let parent = vault.longTask(id: parentId) {
                        LabeledContent("part of", value: parent.title)
                    }
                }

                Section {
                    RatingPips(label: "importance", value: $importance)
                    RatingPips(label: "flexibility", value: $flexibility, tint: Theme.ink)
                } header: {
                    Text("weight")
                } footer: {
                    Text("a project shows up on every month it runs through, until it's done.")
                }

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
                }
                #endif
            }
            .navigationTitle(task == nil ? "new project" : "edit")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("save") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                        .fontWeight(.semibold)
                }
            }
        }
        .tint(Theme.accent)
        .keyboardDone()
        .onAppear {
            guard !loaded else { return }
            guard let task else {
                areaId = presetAreaId
                loaded = true
                return
            }
            title = task.title
            hasStart = task.start != nil
            start = task.start ?? Date()
            hasDue = task.due != nil
            due = task.due ?? Date().adding(14, .day)
            projectDueSelection = task.due.map { PageRef.day($0) }
            importance = task.importance
            flexibility = task.flexibility
            state = vault.longTaskState(of: task)
            areaId = task.areaId
            loaded = true
        }
    }

    #if os(macOS)
    private var macEditor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task == nil ? "new project" : "edit project")
                        .font(.system(.title2, design: .serif).weight(.semibold))
                        .foregroundStyle(Theme.ink)
                    Text("a project keeps its span and status; its tagged tasks keep their own dates.")
                        .font(Theme.label(.caption))
                        .foregroundStyle(Theme.faintInk)
                }

                SectionCard(title: "what", systemImage: "flag") {
                    TextField("rebuild the deck", text: $title, axis: .vertical)
                        .font(.system(.title3, design: .serif))
                        .textFieldStyle(.plain)
                        .padding(11)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.paper))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.hairline))
                }

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        macTimingCard
                        macDetailsCard
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        macTimingCard
                        macDetailsCard
                    }
                }
            }
            .frame(maxWidth: 840)
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
        .background(Theme.paper)
    }

    private var macTimingCard: some View {
        SectionCard(title: "when", systemImage: "calendar") {
            projectDateControls

            Text("it remains visible after its deadline until you mark it done.")
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
        }
        .frame(minWidth: 320, maxWidth: .infinity, alignment: .topLeading)
    }

    private var macDetailsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionCard(title: "status", systemImage: "checkmark.circle") {
                Picker("status", selection: $state) {
                    ForEach(LongTaskState.allCases) { state in
                        Text(state.label).tag(state)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                if let parentId = task?.parentId ?? presetParentId,
                   let parent = vault.longTask(id: parentId) {
                    LabeledContent("part of", value: parent.title)
                }
            }

            SectionCard(title: "weight", systemImage: "slider.horizontal.3") {
                RatingPips(label: "importance", value: $importance)
                RatingPips(label: "flexibility", value: $flexibility, tint: Theme.ink)
            }

            if !vault.areas.isEmpty {
                SectionCard(title: "area", systemImage: "square.grid.2x2") {
                    Picker("area", selection: $areaId) {
                        Text("none").tag(String?.none)
                        ForEach(vault.areas) { area in
                            Text(area.name).tag(String?.some(area.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(minWidth: 320, maxWidth: .infinity, alignment: .topLeading)
    }
    #endif

    private var projectDateControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            DatePlacementControls(selection: Binding(
                get: { if let ref = projectDueSelection { DatePlacementPeriod(ref: ref) } else { nil } },
                set: { projectDueSelection = $0?.pageRef }
            ), label: "due")
                .onChange(of: projectDueSelection) { _, ref in
                    hasDue = ref != nil
                    if let deadline = ref?.deadline {
                        due = deadline
                        if hasStart { start = min(start, deadline) }
                    }
                }
            ProgressiveStartDateControls(startDate: Binding(
                get: { hasStart ? start : nil },
                set: { date in
                    hasStart = date != nil
                    if let date { start = min(date, hasDue ? due : .distantFuture) }
                }
            ), dueDate: hasDue ? due : .distantFuture)
        }
    }

    private func save() {
        var stored = task ?? LongTask()
        stored.title = title.trimmingCharacters(in: .whitespaces)
        stored.start = hasStart ? min(start, hasDue ? due : .distantFuture) : nil
        stored.due = hasDue ? due : nil
        stored.importance = importance
        stored.flexibility = flexibility
        let previousState = task.map { vault.longTaskState(of: $0) }
        if task == nil || task?.usesLegacyCompletion == false || state != previousState {
            stored.state = state
            stored.usesLegacyCompletion = false
        }
        stored.areaId = areaId
        stored.parentId = task?.parentId ?? presetParentId
        vault.save(stored)
        Haptics.success()
        dismiss()
    }
}
