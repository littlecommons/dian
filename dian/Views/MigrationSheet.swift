//
//  MigrationSheet.swift
//  dian
//
//  Migration, the way the book means it.
//
//  You don't drag a task to a new day. You look at it, decide whether it's
//  still worth your time, and if it is, you write it out again by hand. The
//  writing is the filter — anything not worth writing again wasn't worth doing.
//
//  It does *not* have to match. The original is shown as a reminder of what you
//  meant, not as a dictation exercise: "Dentist on the 9th" can land on the 9th
//  as just "Dentist", because the page it lands on is what says when it's owed.
//

import SwiftUI

/// How the rewrite is shown. A row's own swipe, `»` or menu opens it as its
/// own sheet; details push it inside theirs, so sheets never stack (5.5).
enum MigrationPresentation {
    case sheet
    /// Pushed onto details' navigation stack. Back discards the rewrite;
    /// Move it and Strike call `onFinish`, which closes the whole sheet.
    case pushed(onFinish: () -> Void)
    /// Embedded in the one-at-a-time overdue review. Answering advances the
    /// review instead of dismissing, and drafts survive a strike undo.
    case review(drafts: MigrationDraftStore, undoSurface: UUID,
                dayTurnMessage: String?, onAnswered: (OverdueReviewOutcome) -> Void)
}

struct MigrationDraftSnapshot {
    var choice: DatePlacementPeriod
    var typedKind: EntryKind
    var typedTitle: String
    var typedDetail: String
    var hasTime: Bool
    var targetTime: Date
    var durationMinutes: Int
    var taskMode: CaptureTaskMode
    var hasNotBefore: Bool
    var notBefore: Date
    var migrateAlarm: Bool
    var showsMore: Bool
}

/// Drafts are deliberately session-only. They protect words typed on the next
/// card when Undo returns to a strike; nothing half-written enters the vault.
final class MigrationDraftStore {
    private var values: [String: MigrationDraftSnapshot] = [:]

    func draft(for entryID: String) -> MigrationDraftSnapshot? { values[entryID] }
    func save(_ draft: MigrationDraftSnapshot, for entryID: String) { values[entryID] = draft }
}

struct MigrationOriginalBlock: View {
    let entry: Entry
    var lateLine: String?
    var projectTitle: String?
    var extraLine: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                BulletGlyph(kind: entry.kind, state: .open, signifiers: entry.signifiers)
                Text(entry.title)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.faintInk)
            }
            if !entry.detail.isEmpty {
                Text(entry.detail)
                    .font(Theme.label(.caption))
                    .foregroundStyle(Theme.faintInk)
                    .padding(.leading, 26)
            }
            if let lateLine {
                Text(lateLine)
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.accent)
                    .padding(.leading, 26)
            }
            if let projectTitle {
                Text("project · \(projectTitle)")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
                    .padding(.leading, 26)
            }
            if let extraLine {
                Text(extraLine)
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.accent)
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
    }
}

struct MigrationSheet: View {
    let entry: Entry
    var presentation: MigrationPresentation = .sheet

    @Environment(VaultStore.self) private var vault
    @Environment(UndoCenter.self) private var undoCenter: UndoCenter?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // Destination: always dated. The date row has no undated chip here.
    @State private var choice: DatePlacementPeriod = .day(Calendar.current.startOfDay(for: Date()))

    // The rewrite
    @State private var typedKind: EntryKind = .task
    @State private var typedTitle: String = ""
    @State private var typedDetail: String = ""
    @State private var hasTime: Bool = false
    @State private var targetTime: Date = .now
    @State private var durationMinutes: Int = 60
    @State private var taskMode: CaptureTaskMode = .normal
    @State private var hasNotBefore = false
    @State private var notBefore = Date()
    @State private var migrateAlarm = true
    @State private var showsMore = false
    @State private var errorMessage: String?
    /// A review card that has been answered stays on screen while the next
    /// card slides in; it must not take a second answer during that slide.
    @State private var hasAnswered = false
    /// Set once the form has its starting values, so coming back to it (a tab
    /// switch, a cover) never wipes what was typed.
    @State private var configured = false

    @FocusState private var titleFocused: Bool

    var body: some View {
        switch presentation {
        case .sheet:
            NavigationStack {
                standardScreen
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("cancel") { dismiss() }
                        }
                    }
            }
            .tint(Theme.accent)
            .keyboardDone()
        case .pushed:
            // The sheet it's pushed into already has the keyboard's Done;
            // a second one would stack.
            standardScreen
        case .review(_, let undoSurface, _, _):
            reviewScreen(undoSurface: undoSurface)
        }
    }

    /// Leave after Move it or Strike: dismiss this sheet, or close the
    /// details sheet this was pushed into.
    private func finish(_ outcome: OverdueReviewOutcome? = nil) {
        saveReviewDraft()
        switch presentation {
        case .sheet: dismiss()
        case .pushed(let onFinish): onFinish()
        case .review(_, _, _, let onAnswered):
            guard let outcome else { return }
            hasAnswered = true
            onAnswered(outcome)
        }
    }

    private var standardScreen: some View {
        screen
            .navigationTitle("migrate")
            .dianInlineTitle()
            .safeAreaInset(edge: .bottom) { confirmBar }
    }

    private func reviewScreen(undoSurface: UUID) -> some View {
        // Modifier order matches PromptFlow: the undo overlay is laid out in
        // the content region above the bottom answers inset. The review
        // registers the surface once; each card only draws it, because the
        // outgoing card's disappearance would otherwise unregister it while
        // the incoming card is already up.
        screen
            .undoBar(on: .sheet(undoSurface))
            .safeAreaInset(edge: .bottom) {
                confirmBar
                    .disabled(hasAnswered)
            }
    }

    private var screen: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if isReview {
                        original
                        question
                    } else {
                        question
                        original
                    }
                    rewritePanel
                    whenPanel
                    alarmMigrationQuestion
                    if typedKind == .task { morePanel }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(Theme.label(.footnote))
                            .foregroundStyle(Theme.accent)
                    }
                }
                .frame(maxWidth: isReview ? 560 : .infinity)
                .frame(maxWidth: .infinity)
                .padding(20)
                .padding(.bottom, 90)
            }
        }
        .onAppear { configureDraft() }
        .onDisappear { saveReviewDraft() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            choice = DateRowRules.repointedAfterDayTurn(choice, today: Date())
        }
    }

    private var isReview: Bool {
        if case .review = presentation { return true }
        return false
    }

    private func configureDraft() {
        defer { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { titleFocused = true } }
        guard !configured else {
            // Back on screen: keep what's typed, but a day chosen before
            // midnight may now be in the past (D7).
            choice = DateRowRules.repointedAfterDayTurn(choice, today: Date())
            return
        }
        configured = true

        // Pulling something out of the inbox almost always means "do it now".
        choice = DateRowRules.defaultMigrationSelection(today: Date(), home: entry.home)
        typedKind = entry.kind
        hasTime = entry.startMinute != nil
        durationMinutes = entry.durationMinutes ?? 60
        taskMode = entry.isOpenTask || entry.notBefore != nil ? .open : .normal
        showsMore = taskMode == .open
        hasNotBefore = entry.notBefore != nil
        notBefore = entry.notBefore ?? Date()
        if let minute = entry.startMinute {
            targetTime = Calendar.current.date(bySettingHour: minute / 60,
                                               minute: minute % 60,
                                               second: 0,
                                               of: Date()) ?? Date()
        }

        if case .review(let drafts, _, _, _) = presentation,
           let saved = drafts.draft(for: entry.id) {
            // A draft kept across an undo or a torn-down screen may predate
            // midnight; its date is re-pointed like a live one (D7).
            choice = DateRowRules.repointedAfterDayTurn(saved.choice, today: Date())
            typedKind = saved.typedKind
            typedTitle = saved.typedTitle
            typedDetail = saved.typedDetail
            hasTime = saved.hasTime
            targetTime = saved.targetTime
            durationMinutes = saved.durationMinutes
            taskMode = saved.taskMode
            hasNotBefore = saved.hasNotBefore
            notBefore = saved.notBefore
            migrateAlarm = saved.migrateAlarm
            showsMore = saved.showsMore
        }
    }

    private func saveReviewDraft() {
        guard case .review(let drafts, _, _, _) = presentation else { return }
        drafts.save(MigrationDraftSnapshot(
            choice: choice,
            typedKind: typedKind,
            typedTitle: typedTitle,
            typedDetail: typedDetail,
            hasTime: hasTime,
            targetTime: targetTime,
            durationMinutes: durationMinutes,
            taskMode: taskMode,
            hasNotBefore: hasNotBefore,
            notBefore: notBefore,
            migrateAlarm: migrateAlarm,
            showsMore: showsMore
        ), for: entry.id)
    }

    // MARK: The question, asked first

    private var question: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("still worth your time?")
                .font(.system(.title3, design: .serif))
                .foregroundStyle(Theme.ink)
            Text("if it isn't, strike it. if it is, write it out again.")
                .font(Theme.label(.footnote))
                .foregroundStyle(Theme.faintInk)
        }
        .accessibilityElement(children: .combine)
    }

    /// The original, shown as if on the page above. Not selectable: it's
    /// there to remind you what you meant, not to be copied off.
    private var original: some View {
        MigrationOriginalBlock(
            entry: entry,
            lateLine: entry.isOverdue
                ? EntryActions.overdueLine(days: vault.daysOverdue(entry), from: entry.home)
                : nil,
            projectTitle: entry.projectId.flatMap { vault.longTask(id: $0)?.title },
            extraLine: reviewDayTurnMessage
        )
    }

    private var reviewDayTurnMessage: String? {
        guard case .review(_, _, let message, _) = presentation else { return nil }
        return message
    }

    // MARK: The rewrite

    private var rewritePanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionLabel("write it out")

            // Where you write it out again — in whatever words you like.
            VStack(alignment: .leading, spacing: 8) {
                Picker("type", selection: $typedKind) {
                    ForEach(EntryKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .pickerStyle(.segmented)

                TextField("", text: $typedTitle,
                          prompt: Text("write it out…").foregroundColor(Theme.faintInk),
                          axis: .vertical)
                    .font(.system(.body, design: .serif))
                    .focused($titleFocused)
                    .padding(.vertical, 6)
                    // Return only ends editing; moving stays a deliberate tap.
                    .onSubmit { titleFocused = false }
                    .onChange(of: typedTitle) { old, new in
                        switch OneLineTitleEdit.interpret(old: old, new: new) {
                        case .unchanged: break
                        case .returnKey(let typed):
                            typedTitle = typed
                            titleFocused = false
                        case .flattened(let flat):
                            typedTitle = flat
                        }
                    }

                Rectangle().fill(titleWritten ? Theme.accent : Theme.hairline).frame(height: 1)

                writingIndicator
            }

            Divider().background(Theme.hairline)

            TextField("", text: $typedDetail,
                      prompt: Text("add a description (optional)…").foregroundColor(Theme.faintInk),
                      axis: .vertical)
                .font(.system(.body, design: .monospaced))
                .lineLimit(2...6)
        }
        .padding(16)
        .paperCard()
    }

    /// The words are yours; only the act of writing them is required. So this
    /// says "go on" rather than marking you against the original.
    @ViewBuilder
    private var writingIndicator: some View {
        if typedTitle.tidiedWhitespace.isEmpty {
            Text(placementHint)
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
        } else {
            Label("that'll do", systemImage: "checkmark.circle.fill")
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.accent)
        }
    }

    /// Why the rewrite can be shorter than the original: the page carries the
    /// date now, so the title doesn't have to.
    private var placementHint: String {
        switch choice {
        case .day:   return "your own words. the day it lands on is its deadline — the title needn't say so."
        case .week:  return "your own words. it'll be owed by the end of that week."
        case .month: return "your own words. it'll be owed by the end of that month."
        case .year:  return "your own words. it'll be owed by the end of that year."
        }
    }

    // MARK: When

    private var whenPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionLabel("when")
            DateRow(selection: Binding(
                get: { choice },
                set: { next in
                    guard let next else { return }
                    choice = next
                    if case .day = next {} else { hasTime = false }
                }
            ), undatedLabel: nil,
               latestDate: projectCeiling,
               excludedHome: convertsToProject ? nil : entry.home,
               onInteract: { titleFocused = false })

            if showsTimeChip, case .day(let day) = choice {
                SmartDayTimeControls(
                    day: day,
                    hasTime: $hasTime,
                    time: $targetTime,
                    durationMinutes: $durationMinutes,
                    onInteract: { titleFocused = false }
                )
            }
        }
        .padding(16)
        .paperCard()
    }

    private var showsTimeChip: Bool {
        typedKind != .note && !convertsToProject
    }

    /// Project conversion only runs for a task; switching the type away
    /// leaves `taskMode` set but hidden, and an ordinary migration runs.
    private var convertsToProject: Bool { typedKind == .task && taskMode == .project }

    @ViewBuilder
    private var alarmMigrationQuestion: some View {
        if let alarmMinute = entry.alarmMinute {
            VStack(alignment: .leading, spacing: 10) {
                Label("move the phone alarm too?", systemImage: "alarm.fill")
                    .font(Theme.label())
                    .foregroundStyle(Theme.ink)

                if canMigrateAlarm {
                    Toggle(isOn: $migrateAlarm) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("alarm at \(DateKey.time(alarmMinute))")
                                .font(Theme.label(.subheadline))
                            Text("it will ring at the same clock time on the new day.")
                                .font(Theme.label(.caption2))
                                .foregroundStyle(Theme.faintInk)
                        }
                    }
                    .tint(Theme.accent)
                } else {
                    Text("alarms belong only to tasks on a specific day. changing this into a note/event or moving it to a week/month will cancel the old alarm.")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }
            }
            .padding(16)
            .paperCard()
        }
    }

    private var canMigrateAlarm: Bool {
        typedKind == .task && landing.kind == .day && !convertsToProject
    }

    // MARK: More

    private var morePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                Haptics.tap()
                titleFocused = false
                withAnimation(.easeInOut(duration: 0.2)) { showsMore.toggle() }
            } label: {
                HStack {
                    sectionLabel(showsMore ? "less" : "more")
                    Spacer()
                    Image(systemName: showsMore ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.faintInk)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showsMore ? "hide more options" : "show more options")

            if showsMore {
                TaskModePicker(selection: $taskMode, onInteract: { titleFocused = false })
                if taskMode != .normal, let finalDueDate {
                    ProgressiveStartDateControls(startDate: rangeStartBinding, dueDate: finalDueDate)
                        .font(Theme.label(.subheadline))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .paperCard()
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(Theme.label())
            .foregroundStyle(Theme.faintInk)
    }

    // MARK: Placement

    /// A project conversion becomes its own project, so its old project's end
    /// doesn't bind it. Anything else can't land after its project ends.
    private var projectCeiling: Date? {
        guard !convertsToProject, let id = entry.projectId else { return nil }
        return vault.longTask(id: id)?.due
    }

    private var destination: PageRef { choice.pageRef }

    /// Where it will actually land, after any project pull-back: the same
    /// rule `VaultStore.migrate` applies.
    private var landing: PageRef { DateRowRules.landing(choice, ceiling: projectCeiling) }

    private var finalDueDate: Date? { landing.deadline }

    private var rangeStartBinding: Binding<Date?> {
        Binding(
            get: { hasNotBefore ? notBefore : nil },
            set: { value in
                hasNotBefore = value != nil
                if let value { notBefore = value }
            }
        )
    }

    private var titleWritten: Bool {
        guard vault.settings.requiresRewriteToMigrate else { return true }
        return !typedTitle.tidiedWhitespace.isEmpty
    }

    private var canMigrate: Bool {
        (landing != entry.home || convertsToProject) && titleWritten
    }

    // MARK: The two answers

    /// Strike and Move it side by side: the BuJo question's two answers,
    /// neither made easier than the other (spec D3). At accessibility text
    /// sizes they stack, Move it on top.
    @ViewBuilder
    private var confirmBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 10) {
                    moveButton
                    strikeButton.frame(maxWidth: .infinity)
                }
            } else {
                HStack(spacing: 10) {
                    strikeButton
                    moveButton
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 20)
        .background(.ultraThinMaterial)
    }

    private var strikeButton: some View {
        Button {
            guard !hasAnswered else { return }
            // The bar shows on the surface underneath once this closes.
            if let record = vault.performUndoable(.struck, on: entry) {
                Haptics.soft()
                undoCenter?.offer(record)
                finish(.struck)
            } else {
                errorMessage = "this task has already changed."
                Haptics.soft()
            }
        } label: {
            Label("strike", systemImage: "minus")
                .font(.system(.headline, design: .monospaced))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
                .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.hairline, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
        .accessibilityLabel("strike it")
        .accessibilityHint("it isn't worth your time")
    }

    private var moveButton: some View {
        Button(action: performMigration) {
            HStack(spacing: 8) {
                Text("move it")
                Image(systemName: "chevron.right.2")
            }
            .font(.system(.headline, design: .monospaced))
            .foregroundStyle(Theme.paper)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(canMigrate ? Theme.ink : Theme.faintInk)
            )
        }
        .buttonStyle(.plain)
        .disabled(!canMigrate)
    }

    private func performMigration() {
        guard !hasAnswered else { return }
        do {
            let minute: Int?
            if hasTime, showsTimeChip, case .day = choice {
                minute = Calendar.current.component(.hour, from: targetTime) * 60
                    + Calendar.current.component(.minute, from: targetTime)
            } else {
                minute = nil
            }
            if convertsToProject {
                var draft = entry
                draft.detail = typedDetail
                let project = try vault.convertToProject(draft, title: typedTitle,
                                                         start: hasNotBefore ? notBefore : nil,
                                                         due: destination.deadline)
                Haptics.success()
                finish(.moved(project.ref))
            } else {
                let moved = try vault.migrate(entry,
                                              to: destination,
                                              copiedTitle: typedTitle,
                                              copiedDetail: typedDetail,
                                              migratedKind: typedKind,
                                              startMinute: minute,
                                              durationMinutes: minute == nil ? nil : durationMinutes,
                                              notBefore: taskMode == .open && hasNotBefore ? notBefore : nil,
                                              isOpenTask: taskMode == .open,
                                              migrateAlarm: migrateAlarm && canMigrateAlarm)
                Haptics.success()
                finish(.moved(moved.home))
            }
        } catch {
            withAnimation { errorMessage = error.localizedDescription }
            Haptics.soft()
        }
    }
}
