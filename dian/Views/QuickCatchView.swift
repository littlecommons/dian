//
//  QuickCatchView.swift
//  dian
//
//  Rapid logging, in the book's sense: get the thought out of your head in one
//  line before it costs you anything.
//
//  Quick Catch defaults to asking nothing about *where* something goes. It
//  lands in the caught pile unless the expanded drawer is used to choose a due
//  page, or a "+" on a specific page passes a fixed destination.
//

import SwiftUI

// MARK: - The capture card

/// Bullet, title field, and an optional drawer of everything you *could* say.
/// Self-contained, so it can be a whole screen or one block on a page.
struct QuickCatchCard: View {
    /// When set, capture lands here instead of the caught pile.
    var fixedDestination: PageRef?
    /// Optional initial date for callers opening an already-dated capture.
    var presetDue: Date?
    /// A semantic caller such as "Add subtask" can override the general
    /// Quick Catch preference without changing it.
    var presetKind: EntryKind?
    /// Carries a draft from an inline page capture into the expanded editor.
    var presetTitle: String?
    /// Optional project relationship. This never controls where the entry
    /// lives; its day/week/month choice remains its actual deadline.
    var presetProjectId: String?
    /// Drop it straight onto the day calendar at this minute.
    var presetStartMinute: Int?
    /// Detailed creation flows can reveal the controls immediately.
    var startsExpanded: Bool = false
    /// Only the temporary app-level capture cover accepts an external request
    /// to begin recording. Cards alive underneath it must not race for the mic.
    var acceptsVoiceLaunchRequest: Bool = false
    /// Called after each successful capture.
    var onFiled: ((PageRef) -> Void)?
    var onOpenSearchResult: (() -> Void)?
    var onDraftChanged: ((Bool) -> Void)?
    var onEditingChanged: ((Bool) -> Void)?

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(WatchAudioInboxStore.self) private var voiceAudioInbox
    @Environment(LaunchRoute.self) private var launchRoute

    @State private var title: String = ""
    @State private var kind: EntryKind = .task
    @State private var detail: String = ""
    @State private var signifiers: Set<Signifier> = []
    @State private var importance: Int?
    @State private var flexibility: Int?
    /// The date row's choice. nil is the undated chip (caught, or the area).
    @State private var datePick: DatePlacementPeriod?
    @State private var hasEventTime: Bool = false
    @State private var eventTime: Date = .now
    @State private var eventDuration: Int = 60
    @State private var alarmMinute: Int?
    @State private var hasNotBefore = false
    @State private var notBefore = Date()
    @State private var taskMode: CaptureTaskMode = .normal
    @State private var selectedProjectId: String?

    @State private var expanded: Bool = false
    @State private var justFiled: String?
    @State private var voiceRecorder = VoiceCaptureRecorder()
    @State private var didLoad = false
    @State private var showsSearch = false
    @State private var searchUndoSurface = UUID()
    @State private var searchPageLeaveID = UUID()
    /// A page link from Search's details, waiting on "Discard this capture?".
    @State private var pendingPageLink: PageRef?
    @FocusState private var titleFocused: Bool

    private var isProjectCapture: Bool { fixedDestination?.kind == .project }

    /// Where the undated chip files: an area capture's own page, otherwise
    /// the caught pile.
    private var undatedDestination: PageRef {
        fixedDestination?.kind == .area ? fixedDestination! : .inbox
    }

    private var undatedLabel: String {
        guard let fixedDestination, fixedDestination.kind == .area else { return "caught" }
        return vault.area(slug: fixedDestination.key)?.name ?? fixedDestination.title
    }

    /// For a project capture, choosing a dated page changes where the new
    /// entry is born while its `projectId` keeps the backlink. That is creation,
    /// not migration, so no tombstone or rewrite is needed. A child cannot be
    /// owed after its project ends, so a period past it lands on the final
    /// day; the date row says so before you file.
    private var destination: PageRef {
        guard let datePick else { return undatedDestination }
        return DateRowRules.landing(datePick, ceiling: kind == .task ? projectCeiling : nil)
    }

    /// The date row's starting point, and where it returns after each save
    /// (spec D8): a caller's preset day, the page's own date, or undated.
    private var initialDatePick: DatePlacementPeriod? {
        if let fixedDestination {
            if fixedDestination.kind == .project { return .day(projectCeiling ?? Date()) }
            if let period = DatePlacementPeriod(ref: fixedDestination) { return period }
        }
        return presetDue.map { .day(Calendar.current.startOfDay(for: $0)) }
    }
    private var canFile: Bool { !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var hasDraft: Bool { canFile || !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || voiceRecorder.isRecording }
    private var isEditing: Bool { expanded || hasDraft || showsSearch }
    private var needsOpenDeadline: Bool { kind == .task && taskMode == .open && destination.deadline == nil }
    private var canSubmit: Bool { canFile && !needsOpenDeadline && !voiceRecorder.isRecording }

    var body: some View {
        VStack(spacing: 14) {
            card
            fileButton
            if let justFiled { confirmation(justFiled) }
        }
        .onAppear(perform: load)
        .task(id: launchRoute.voiceRecordingRequestID) {
            let requestID = launchRoute.voiceRecordingRequestID
            guard acceptsVoiceLaunchRequest,
                  launchRoute.consumeVoiceRecordingRequest(requestID),
                  !voiceRecorder.isRecording
            else { return }
            await voiceRecorder.toggle(in: voiceAudioInbox)
        }
        .onChange(of: hasDraft) { _, value in onDraftChanged?(value) }
        .onChange(of: isEditing) { _, value in onEditingChanged?(value) }
        .onDisappear {
            voiceRecorder.finish(in: voiceAudioInbox)
            onEditingChanged?(false)
        }
        .sheet(isPresented: $showsSearch) {
            NavigationStack {
                GlobalSearchView(entryDetails: .push, onOpenResult: {
                    showsSearch = false
                    onOpenSearchResult?()
                })
                    // On the results only: over pushed details or the pushed
                    // migration it would cover Strike · Move it.
                    .undoBarHost(searchUndoSurface)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("close") { showsSearch = false }
                        }
                    }
            }
            .keyboardDone()
            .environment(\.entryPageLeave, EntryPageLeave(id: searchPageLeaveID, open: leaveSearch))
            .confirmationDialog("discard this capture?", isPresented: Binding(
                get: { pendingPageLink != nil },
                set: { if !$0 { pendingPageLink = nil } }
            ), titleVisibility: .visible) {
                Button("discard capture", role: .destructive) {
                    if let ref = pendingPageLink {
                        pendingPageLink = nil
                        openPage(ref)
                    }
                }
                Button("keep editing", role: .cancel) { pendingPageLink = nil }
            } message: {
                Text("your capture has not been saved yet.")
            }
            .dianMacSheetFrame()
        }
    }

    /// A page link in Search's details leaves Search, and capture with it
    /// when capture is a sheet or cover, before opening the page. An unsaved
    /// capture asks first, the same question as capture's own Close.
    private func leaveSearch(_ ref: PageRef) {
        if hasDraft, onOpenSearchResult != nil {
            pendingPageLink = ref
        } else {
            openPage(ref)
        }
    }

    private func openPage(_ ref: PageRef) {
        showsSearch = false
        onOpenSearchResult?()
        navigator.open(ref)
    }

    /// Focus the title from outside (the launch screen wants this).
    func focusOnAppear() -> some View {
        onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { titleFocused = true }
        }
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        title = presetTitle ?? ""
        kind = presetKind ?? vault.settings.quickCatchDefaultKind
        selectedProjectId = presetProjectId ?? (isProjectCapture ? fixedDestination?.key : nil)
        if startsExpanded || isProjectCapture { expanded = true }
        datePick = initialDatePick
        if let presetStartMinute {
            hasEventTime = true
            eventTime = Calendar.current.date(bySettingHour: presetStartMinute / 60,
                                              minute: presetStartMinute % 60,
                                              second: 0, of: Date()) ?? Date()
        }
        onDraftChanged?(hasDraft)
        onEditingChanged?(isEditing)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { titleFocused = true }
    }

    // MARK: Card

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                toggleBullet
                TextField("", text: $title,
                          prompt: Text("what’s on your mind?").foregroundColor(Theme.faintInk),
                          axis: .vertical)
                    .lineLimit(1...5)
                    .font(.system(.title3, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .focused($titleFocused)
                    .padding(.vertical, 8)
                    .accessibilityLabel("capture title")
                    // Return files the capture (spec 5.5). macOS submits;
                    // iOS types a newline into a vertical field, caught below.
                    .onSubmit(fileFromReturn)
                    .onChange(of: title) { old, new in
                        switch OneLineTitleEdit.interpret(old: old, new: new) {
                        case .unchanged: break
                        case .returnKey(let typed):
                            title = typed
                            fileFromReturn()
                        case .flattened(let flat):
                            title = flat
                        }
                    }
            }

            Picker("type", selection: $kind) {
                ForEach(EntryKind.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.top, 6)

            if let error = voiceRecorder.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 6)
            } else if voiceRecorder.isRecording {
                Text("recording… tap the microphone again to save")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 6)
            }

            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.top, 10)

            DateRow(selection: datePickBinding,
                    undatedLabel: undatedLabel,
                    latestDate: kind == .task ? projectCeiling : nil,
                    onInteract: { titleFocused = false })
                .padding(.top, 12)

            if showsTimeChip {
                SmartDayTimeControls(
                    day: destination.anchorDate ?? Date(),
                    hasTime: $hasEventTime,
                    time: $eventTime,
                    durationMinutes: $eventDuration,
                    onInteract: { titleFocused = false }
                )
                .padding(.top, 8)
            }

            HStack(spacing: 12) {
                voiceButton
                Button { titleFocused = false; showsSearch = true } label: {
                    Label("search", systemImage: "magnifyingglass")
                        .font(Theme.label(.caption))
                        .frame(minHeight: 44)
                }.buttonStyle(.plain)
                Spacer(minLength: 0)
                expansionArrow
            }
            .foregroundStyle(Theme.accent)
            .padding(.top, 10)

            if expanded { drawer }
        }
        .padding(20)
        .paperCard()
        .shadow(color: .black.opacity(0.06), radius: 10, x: 0, y: 6)
    }

    /// A time only means something for a task or event on a chosen day; a
    /// week pulled back to a project's last day is still a week (spec 5.2).
    private var showsTimeChip: Bool {
        guard case .day? = datePick else { return false }
        return kind != .note && !(kind == .task && taskMode == .project)
    }

    /// Open explicit capture settings without changing the draft type.
    private var toggleBullet: some View {
        Button {
            titleFocused = false
            expanded = true
            Haptics.tap()
        } label: {
            BulletGlyph(kind: kind, state: .open, signifiers: signifiers, size: 22)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("open capture settings. type: \(kind.label).")
        .accessibilityValue(kind.label)
    }

    private var expansionArrow: some View {
        Button {
            titleFocused = false
            Haptics.tap()
            withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
        } label: {
            Label(expanded ? "less" : "more", systemImage: expanded ? "chevron.up" : "slider.horizontal.3")
                .font(Theme.label(.caption))
                .frame(minWidth: 76, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "hide capture details" : "show capture details")
        .accessibilityValue(expanded ? "expanded" : "collapsed")
    }

    private var voiceButton: some View {
        Button {
            Haptics.tap()
            Task { await voiceRecorder.toggle(in: voiceAudioInbox) }
        } label: {
            Image(systemName: voiceRecorder.isRecording ? "stop.fill" : "mic.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(voiceRecorder.isRecording ? Theme.paper : Theme.accent)
                .frame(width: 44, height: 44)
                .background(Circle().fill(
                    voiceRecorder.isRecording ? Theme.accent : Theme.accent.opacity(0.12)
                ))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(voiceRecorder.isRecording
                            ? "stop and save voice catch"
                            : "record a voice catch")
    }

    // MARK: Drawer

    /// One level of "more" (spec D5). The date row is the whole date UI, so
    /// nothing about *when* lives here.
    private var drawer: some View {
        VStack(alignment: .leading, spacing: 16) {
            if kind == .task {
                TaskModePicker(selection: $taskMode, onInteract: { titleFocused = false })
                if taskMode != .normal, !needsOpenDeadline {
                    ProgressiveStartDateControls(startDate: rangeStartBinding,
                        dueDate: finalDueDate ?? .distantFuture)
                        .font(Theme.label(.subheadline))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("description")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
                TextField("", text: $detail,
                          prompt: Text("a little more detail…").foregroundColor(Theme.faintInk),
                          axis: .vertical)
                    .lineLimit(1...4)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(Theme.ink)
            }

            if kind == .task {
                ProjectSelectionField(
                    label: taskMode == .project ? "parent project" : "belongs to a project",
                    selection: $selectedProjectId,
                    projects: vault.longTasks
                )
            }

            if kind != .task || taskMode != .project {
                VStack(alignment: .leading, spacing: 6) {
                    Text("signifiers")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Signifier.allCases) { sig in
                                let on = signifiers.contains(sig)
                                Button {
                                    Haptics.tap()
                                    if on { signifiers.remove(sig) } else { signifiers.insert(sig) }
                                } label: {
                                    Label(sig.label, systemImage: sig.symbolName)
                                        .font(Theme.label(.caption2))
                                        .foregroundStyle(on ? Theme.paper : Theme.ink)
                                        .padding(.horizontal, 10)
                                        .frame(minHeight: 44)
                                        .background(Capsule().fill(on ? Theme.accent : Theme.ink.opacity(0.06)))
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                }
            }

            if kind == .task, taskMode != .project, destination.kind == .day,
               let day = destination.anchorDate {
                TaskAlarmControls(day: day, alarmMinute: $alarmMinute,
                                  suggestedMinute: selectedCalendarMinute)
                    .font(Theme.label(.subheadline))
            }
            if kind == .task {
                RatingPips(label: "importance", value: $importance)
                RatingPips(label: "flexibility", value: $flexibility, tint: Theme.ink)
            }
        }
        .padding(.top, 16)
        .onChange(of: eventTime) { oldValue, newValue in
            guard kind == .task, let alarmMinute else { return }
            let old = Calendar.current.dateComponents([.hour, .minute], from: oldValue)
            let new = Calendar.current.dateComponents([.hour, .minute], from: newValue)
            let oldMinute = (old.hour ?? 0) * 60 + (old.minute ?? 0)
            let newMinute = (new.hour ?? 0) * 60 + (new.minute ?? 0)
            self.alarmMinute = min(max(alarmMinute + newMinute - oldMinute, 0), 24 * 60 - 1)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var projectCeiling: Date? {
        guard let id = selectedProjectId ?? (isProjectCapture ? fixedDestination?.key : nil) else { return nil }
        return vault.longTask(id: id)?.due
    }

    private var finalDueDate: Date? {
        destination.deadline ?? projectCeiling
    }

    private var datePickBinding: Binding<DatePlacementPeriod?> {
        Binding(
            get: { datePick },
            set: { next in
                datePick = next
                // A broader period has no day clock to configure. Repeatedly
                // choosing a day keeps its time.
                if case .day? = next {} else { hasEventTime = false }
            }
        )
    }

    private var rangeStartBinding: Binding<Date?> {
        Binding(
            get: { hasNotBefore ? notBefore : nil },
            set: { value in
                hasNotBefore = value != nil
                if let value { notBefore = value }
            }
        )
    }

    private var selectedCalendarMinute: Int? {
        guard hasEventTime else { return nil }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: eventTime)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    // MARK: Filing

    private var fileButton: some View {
        Button(action: commit) {
            VStack(spacing: 5) {
                Text(kind == .task && taskMode == .project ? "create project"
                     : kind == .task && taskMode == .open ? "add open task" : "add \(kind.label.lowercased())")
                // The destination is said once, in the date row (spec D7).
                if needsOpenDeadline {
                    Text("choose a date for an open task")
                        .font(Theme.label(.caption2))
                        .lineLimit(2)
                }
            }
                .font(.system(.headline, design: .monospaced))
                .foregroundStyle(Theme.paper)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(canSubmit ? Theme.ink : Theme.faintInk)
                )
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit)
    }

    private func confirmation(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
            Text(text)
                .font(Theme.label(.footnote))
                .foregroundStyle(Theme.faintInk)
        }
        .transition(.opacity)
    }

    /// Return files when the Add button could; otherwise it does nothing,
    /// and the button already says why (empty, open task with no date,
    /// recording). Focus stays in the title for the next one.
    private func fileFromReturn() {
        guard canSubmit else { return }
        commit()
    }

    private func commit() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isNewline).joined(separator: " ")
        guard canSubmit, !trimmed.isEmpty else { return }

        var entry = Entry(kind: kind, title: trimmed)
        entry.detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.signifiers = signifiers
        entry.importance = importance
        entry.flexibility = flexibility
        if destination.kind == .day {
            entry.date = destination.anchorDate
            if hasEventTime && showsTimeChip {
                let comps = Calendar.current.dateComponents([.hour, .minute], from: eventTime)
                entry.startMinute = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                entry.durationMinutes = eventDuration
            }
            if kind == .task { entry.alarmMinute = alarmMinute }
        }
        if kind == .task {
            entry.projectId = selectedProjectId
            entry.isOpenTask = taskMode == .open
            entry.notBefore = taskMode == .open && hasNotBefore ? notBefore : nil
        }

        var target = destination
        if kind == .task, taskMode == .project {
            var project = LongTask(title: trimmed)
            project.notes = entry.detail
            project.due = finalDueDate
            project.start = hasNotBefore ? min(notBefore, finalDueDate ?? .distantFuture) : nil
            project.importance = importance
            project.flexibility = flexibility
            project.parentId = selectedProjectId
            if let fixedDestination, fixedDestination.kind == .area {
                project.areaId = vault.area(slug: fixedDestination.key)?.id
            }
            vault.save(project)
            target = project.ref
        } else {
            if let fixedDestination, fixedDestination.kind == .area {
                entry.areaId = vault.area(slug: fixedDestination.key)?.id
            }
            vault.add(entry, to: target)
        }
        Haptics.success()

        withAnimation(.smooth) {
            title = ""
            kind = presetKind ?? vault.settings.quickCatchDefaultKind
            detail = ""
            signifiers = []
            importance = nil
            flexibility = nil
            hasEventTime = false
            eventDuration = 60
            alarmMinute = nil
            hasNotBefore = false
            notBefore = Date()
            selectedProjectId = presetProjectId ?? (isProjectCapture ? fixedDestination?.key : nil)
            datePick = initialDatePick
            taskMode = .normal
            expanded = startsExpanded || isProjectCapture
            justFiled = target == .inbox ? "caught" : "filed to \(target.shortTitle)"
        }
        titleFocused = true
        onDraftChanged?(false)
        onFiled?(target)

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            withAnimation { justFiled = nil }
        }
    }
}

// MARK: - Full-screen Quick Catch (launch, and the "+" sheets)

struct QuickCatchView: View {
    @Environment(\.dismiss) private var dismiss
    /// Called when the user is done capturing and wants to move on.
    var onContinue: (() -> Void)?
    var fixedDestination: PageRef?
    var presetDue: Date?
    var presetKind: EntryKind?
    var presetTitle: String?
    var presetProjectId: String?
    var presetStartMinute: Int?
    var startsExpanded: Bool = false
    var onFiled: ((PageRef) -> Void)?
    var onEditingChanged: ((Bool) -> Void)?
    @State private var hasDraft = false
    @State private var confirmsDiscard = false

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            VStack(spacing: 0) {
                header
                ScrollView {
                    QuickCatchCard(fixedDestination: fixedDestination,
                                   presetDue: presetDue,
                                   presetKind: presetKind,
                                   presetTitle: presetTitle,
                                   presetProjectId: presetProjectId,
                                   presetStartMinute: presetStartMinute,
                                   startsExpanded: startsExpanded,
                                   acceptsVoiceLaunchRequest: onContinue != nil,
                                   onFiled: onFiled,
                                   onOpenSearchResult: {
                                       if let onContinue { onContinue() } else { dismiss() }
                                   },
                                   onDraftChanged: { hasDraft = $0 },
                                   onEditingChanged: onEditingChanged)
                        .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .keyboardDone()
        .interactiveDismissDisabled()
        .confirmationDialog("discard this capture?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("discard capture", role: .destructive) { leave() }
            Button("keep editing", role: .cancel) {}
        } message: {
            Text("your capture has not been saved yet.")
        }
    }

    private func leave() {
        if let onContinue { onContinue() } else { dismiss() }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("quick catch")
                    .font(Theme.label())
                    .foregroundStyle(Theme.faintInk)
                Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)).lowercased())
                    .font(Theme.serif)
                    .foregroundStyle(Theme.ink)
            }
            Spacer()
            Button {
                Haptics.tap()
                if hasDraft { confirmsDiscard = true } else { leave() }
            } label: {
                Label(onContinue == nil ? "close" : "today", systemImage: onContinue == nil ? "xmark" : "arrow.right")
                    .font(Theme.label(.subheadline))
                    .foregroundStyle(Theme.accent)
                    .frame(minWidth: 64, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }
}

// MARK: - The Inbox tab

/// Opening the tab puts you straight on the capture card, cursor blinking.
/// The pile of everything already caught sits below — scroll down to triage.
struct QuickCatchTabView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(WatchAudioInboxStore.self) private var watchAudioInbox

    private var caught: [Entry] {
        vault.entries(on: .inbox)
            .filter { $0.state.isOutstanding }
            .sorted { $0.sortWeight < $1.sortWeight }
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    QuickCatchCard()

                    if !watchAudioInbox.captures.isEmpty {
                        SectionBlock(title: "voice catches", count: watchAudioInbox.captures.count) {
                            VStack(spacing: 0) {
                                ForEach(Array(watchAudioInbox.captures.enumerated()), id: \.element.id) { index, capture in
                                    WatchAudioCatchRow(capture: capture)
                                    if index < watchAudioInbox.captures.count - 1 { RowDivider() }
                                }
                            }
                        }
                    }

                    if caught.isEmpty && watchAudioInbox.captures.isEmpty {
                        VStack(spacing: 6) {
                            Text("nothing waiting")
                                .font(.system(.subheadline, design: .serif))
                                .foregroundStyle(Theme.faintInk)
                            Text("an empty pile is the goal")
                                .font(Theme.label(.caption2))
                                .foregroundStyle(Theme.faintInk.opacity(0.7))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    } else {
                        SectionBlock(title: "caught", count: caught.count) {
                            VStack(spacing: 0) {
                                ForEach(Array(caught.enumerated()), id: \.element.id) { index, entry in
                                    EntryRow(entry: entry, showsDate: true)
                                    if index < caught.count - 1 { RowDivider() }
                                }
                            }
                        }

                        Text("to migrate a line onto a day, a week, or a month, \(EntryHint.migrateGesture).")
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("quick catch")
        .dianInlineTitle(false)
        .keyboardDone()
    }
}

// MARK: - The inbox, as a pushed page

struct InboxView: View {
    var body: some View { QuickCatchTabView() }
}

// MARK: - Watch voice catches

private struct WatchAudioCatchRow: View {
    let capture: WatchAudioCapture

    @Environment(WatchAudioInboxStore.self) private var inbox
    @State private var playback = WatchAudioPlayback.shared
    @State private var isConverting = false
    @State private var confirmsDeletion = false

    var body: some View {
        HStack(spacing: 11) {
            Button { playback.toggle(capture) } label: {
                Image(systemName: playback.playingID == capture.id ? "stop.fill" : "play.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.paper)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Theme.accent))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playback.playingID == capture.id ? "stop recording" : "play recording")

            VStack(alignment: .leading, spacing: 2) {
                Text("voice catch")
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.ink)
                Text(capture.createdAt.formatted(.dateTime.day().month(.abbreviated).hour().minute()).lowercased())
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
            }

            Spacer(minLength: 6)

            Button("write & place") { isConverting = true }
                .font(Theme.label(.caption))
                .foregroundStyle(Theme.accent)
                .buttonStyle(.plain)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .contextMenu {
            Button(role: .destructive) { confirmsDeletion = true } label: {
                Label("delete recording", systemImage: "trash")
            }
        }
        .sheet(isPresented: $isConverting) {
            VoiceCatchMigrationSheet(capture: capture)
        }
        .alert("delete this voice catch?", isPresented: $confirmsDeletion) {
            Button("delete", role: .destructive) { inbox.delete(capture) }
            Button("cancel", role: .cancel) {}
        } message: {
            Text("the recording has not been written into your journal yet. this cannot be undone.")
        }
    }
}

private struct VoiceCatchMigrationSheet: View {
    let capture: WatchAudioCapture
    @Environment(VaultStore.self) private var vault
    @Environment(WatchAudioInboxStore.self) private var inbox
    @Environment(\.dismiss) private var dismiss
    @State private var playback = WatchAudioPlayback.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Button {
                        playback.toggle(capture)
                    } label: {
                        Label(playback.playingID == capture.id ? "stop voice catch" : "play voice catch",
                              systemImage: playback.playingID == capture.id ? "stop.fill" : "play.fill")
                    }
                    .buttonStyle(.plain)
                    .tint(Theme.accent)
                    Text("listen, then write what you meant.")
                        .font(Theme.label(.caption)).foregroundStyle(Theme.faintInk)
                    QuickCatchCard(presetDue: Date(), startsExpanded: true, onFiled: { _ in
                        // The same capture form handles text, dates, and project
                        // creation. Persist it before removing the source audio.
                        vault.flush()
                        inbox.delete(capture)
                        dismiss()
                    }, onOpenSearchResult: { dismiss() })
                }
                .padding(20)
            }
            .background(Theme.paper)
            .navigationTitle("voice catch")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("cancel") { dismiss() }
                }
            }
        }
        .keyboardDone()
        .onDisappear { playback.stop() }
    }
}
