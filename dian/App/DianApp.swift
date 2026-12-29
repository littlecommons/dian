//
//  DianApp.swift
//  dian — a minimalist "pencil-on-paper" bullet journal.
//
//  The app's state lives in a folder of markdown files that the app owns
//  (see VaultStore). There is no database: the vault *is* the data.
//
//  Navigation: five tabs, Today first. Every tab keeps its own back-stack, so
//  wandering into August from the Log tab doesn't disturb where you were.
//  Tapping the active tab again pops it to root — so Today is never more than
//  two taps away from anywhere in the app.
//

import SwiftUI
import Combine
import Observation

// MARK: - Tabs

enum AppTab: String, CaseIterable, Identifiable {
    /// Quick Catch sits in the middle, where your thumb already is.
    case today, log, inbox, notes, index

    var id: String { rawValue }

    var label: String {
        switch self {
        case .today: return "today"
        case .log:   return "log"
        case .inbox: return "quick catch"
        case .notes: return "notes"
        case .index: return "index"
        }
    }

    var symbolName: String {
        switch self {
        case .today: return "sun.max"
        case .log:   return "calendar"
        case .inbox: return "tray"
        case .notes: return "doc.text"
        case .index: return "list.bullet.indent"
        }
    }
}

// MARK: - Routes

enum Route: Hashable {
    case monthlyLog
    case futureLog
    case projects
    case quickCatch
    case areas
    case notes(String)          // folder path ("" is the notes root)
    case note(String)           // note path
    case history
    case habits
    case recurring
    case search
    case writing(PageRef, String)   // a prelude/reflection on a page
    case dayCalendar(PageRef)
    case overdue
    case overdueReview
    case habitHistory(String)
    case page(PageRef)          // a month, week, or day page
    case longTask(String)
    case area(String)           // area slug
}

// MARK: - Navigator

/// One back-stack per tab, plus the shortcuts that make "go to today" cheap.
@Observable
final class Navigator {
    /// The selected tab. Leaving Today drops the back chip (spec §5.6).
    var tab: AppTab {
        get { selectedTab }
        set {
            dayJump.tabChanged(to: newValue)
            selectedTab = newValue
        }
    }
    private var selectedTab: AppTab = .today

    /// The one remembered way back after a day jump (the `‹ week 45` chip).
    /// In memory only; never a stack.
    private(set) var dayJump = DayJumpTrail<AppTab, [Route]>(home: .today)

    var todayPath: [Route] = []
    var logPath: [Route] = []
    var inboxPath: [Route] = []
    var notesPath: [Route] = []
    /// "Move to…" from a note whose title had just changed: naming it moved
    /// its file, so the editor came back on the new path, and it opens the
    /// move sheet from there.
    var pendingNoteMove: String?
    var indexPath: [Route] = []

    /// The day the Today tab is showing. Lives here so anything, anywhere, can
    /// send you to a specific day in one call.
    var focusedDay: Date = Date()

    // MARK: The overdue review in progress

    /// The one-at-a-time overdue review, one per place it runs. Held here
    /// rather than in the screen, because the Mac's detail column and the
    /// ritual sheet can tear the screen down while the review is still open.
    private var journalReview: OverdueReviewSession?
    private var ritualReview: OverdueReviewSession?

    func overdueReview(for origin: OverdueReviewOrigin) -> OverdueReviewSession? {
        origin == .today ? journalReview : ritualReview
    }

    func setOverdueReview(_ session: OverdueReviewSession?, for origin: OverdueReviewOrigin) {
        switch origin {
        case .today:  journalReview = session
        case .ritual: ritualReview = session
        }
    }

    /// Whether any journal stack still has the review pushed. When none does,
    /// the stack was cleared (a day opened, Today retargeted): that's Stop here.
    var stacksHoldOverdueReview: Bool {
        [todayPath, logPath, inboxPath, notesPath, indexPath]
            .contains { $0.contains(.overdueReview) }
    }

    // MARK: Pushing

    func push(_ route: Route) {
        switch tab {
        case .today: todayPath.append(route)
        case .log:   logPath.append(route)
        case .inbox: inboxPath.append(route)
        case .notes: notesPath.append(route)
        case .index: indexPath.append(route)
        }
    }

    func pop() {
        switch tab {
        case .today: if !todayPath.isEmpty { todayPath.removeLast() }
        case .log:   if !logPath.isEmpty { logPath.removeLast() }
        case .inbox: if !inboxPath.isEmpty { inboxPath.removeLast() }
        case .notes: if !notesPath.isEmpty { notesPath.removeLast() }
        case .index: if !indexPath.isEmpty { indexPath.removeLast() }
        }
    }

    func popToRoot(_ which: AppTab) {
        switch which {
        case .today:
            todayPath.removeAll()
            dayJump.homeReset()
        case .log:   logPath.removeAll()
        case .inbox: inboxPath.removeAll()
        case .notes: notesPath.removeAll()
        case .index: indexPath.removeAll()
        }
    }

    // MARK: Shortcuts

    /// The one that matters: straight to today, from anywhere, clean stack.
    func goToToday() {
        focusedDay = Date()
        todayPath.removeAll()
        dayJump.homeReset()
        tab = .today
    }

    func goToQuickCatch() {
        inboxPath.removeAll()
        tab = .inbox
    }

    func goToWeeklyLog() {
        // Use an explicit page so the shortcut always means this week, even if
        // the persistent Log root was last left on a different week.
        logPath = [.page(.week(Date()))]
        tab = .log
    }

    func goToMonthlyLog() {
        logPath = [.monthlyLog]
        tab = .log
    }

    func goToFutureLog() {
        logPath = [.futureLog]
        tab = .log
    }

    func goToProject(_ id: String) {
        indexPath = [.longTask(id)]
        tab = .index
    }

    func goToNote(_ path: String) {
        notesPath = [.note(path)]
        tab = .notes
    }

    /// An untitled note took its first line as its name: every stack that
    /// shows it follows it to its new path, so going back never lands on
    /// "this note is gone".
    func retargetNote(from oldPath: String, to newPath: String) {
        guard oldPath != newPath else { return }
        func follow(_ routes: inout [Route]) {
            for index in routes.indices where routes[index] == .note(oldPath) {
                routes[index] = .note(newPath)
            }
        }
        follow(&todayPath); follow(&logPath); follow(&inboxPath)
        follow(&notesPath); follow(&indexPath)
    }

    /// Mac "New Note" ⌥⌘N (spec §5.5): the Notes section, an untitled note in
    /// the folder you're browsing there, open at once. The note you're leaving
    /// settles itself as its editor goes (it holds the title you may still be
    /// typing, so it isn't settled from here: an empty "untitled" would be
    /// deleted before that title was written).
    func createNoteInNotes(_ vault: VaultStore) {
        vault.flush()
        let folder = MacLibraryRules.newNoteFolder(stack: notesPath.map { route in
            switch route {
            case .notes(let folder): return folder
            case .note(let path): return vault.note(path: path)?.folder
            default: return nil
            }
        })
        let note = vault.createUntitledNote(in: folder)
        notesPath.append(.note(note.path))
        tab = .notes
    }

    /// An empty untitled note was deleted on leave: no stack keeps it.
    func forgetNote(_ path: String) {
        todayPath.removeAll { $0 == .note(path) }
        logPath.removeAll { $0 == .note(path) }
        inboxPath.removeAll { $0 == .note(path) }
        notesPath.removeAll { $0 == .note(path) }
        indexPath.removeAll { $0 == .note(path) }
    }

    /// Open a specific day in the Today tab, so days never stack up as pushes.
    /// From a page you were browsing, pass where you were: Today's toolbar
    /// then offers `‹ week 45` back. Search and page links pass nothing.
    func openDay(_ date: Date, returningTo origin: DayJumpOrigin? = nil) {
        dayJump.dayOpened(from: tab, path: path(for: tab), origin: origin)
        focusedDay = date
        todayPath.removeAll()
        tab = .today
    }

    /// The back chip: the tab you jumped from, its stack as it was at the
    /// jump. Today keeps the day it's showing.
    func returnFromDayJump() {
        guard let back = dayJump.take() else { return }
        let restored = DayJumpRestore.path(back.path, origin: back.origin,
                                           pageOf: { if case .page(let ref) = $0 { ref } else { nil } },
                                           route: { .page($0) })
        switch back.tab {
        case .today: todayPath = restored.path
        case .log:   logPath = restored.path
        case .inbox: inboxPath = restored.path
        case .notes: notesPath = restored.path
        case .index: indexPath = restored.path
        }
        // The Log root is a week page that steps in place; the Mac rebuilds it
        // on a section change, so it's told which week to show.
        if back.tab == .log, let page = restored.rootPage, page.kind == .week {
            pendingLogRootWeek = page.anchorDate
        }
        tab = back.tab
    }

    /// The week the Log root should show after a chip brought you back to it.
    private(set) var pendingLogRootWeek: Date?

    func takeLogRootWeek() -> Date? {
        defer { pendingLogRootWeek = nil }
        return pendingLogRootWeek
    }

    private func path(for tab: AppTab) -> [Route] {
        switch tab {
        case .today: return todayPath
        case .log:   return logPath
        case .inbox: return inboxPath
        case .notes: return notesPath
        case .index: return indexPath
        }
    }

    /// Open any page, choosing the sensible tab for it.
    func open(_ ref: PageRef, returningTo origin: DayJumpOrigin? = nil) {
        switch ref.kind {
        case .day:
            openDay(ref.anchorDate ?? Date(), returningTo: origin)
        case .week, .month:
            tab = .log
            logPath.append(.page(ref))
        case .project:
            tab = .index
            indexPath.append(.longTask(ref.key))
        case .area:
            tab = .index
            indexPath.append(.area(ref.key))
        case .note:
            tab = .notes
            notesPath.append(.note(ref.key))
        case .inbox:
            tab = .inbox
            inboxPath.removeAll()
        }
    }
}

// MARK: - App entry

@main
struct DianApp: App {
    init() {
        #if os(iOS)
        // Page titles in the journal's serif, not the system's sans.
        func serif(_ style: UIFont.TextStyle, _ size: CGFloat) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: .semibold)
            let font = base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
            return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
        }
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: serif(.largeTitle, 34)]
        UINavigationBar.appearance().titleTextAttributes = [.font: serif(.headline, 17)]
        #endif
    }

    @State private var vault = DianApp.makeVault()

    // An isolated local vault for UI review. Release builds always use their
    // normal sandbox; preview launches never start sync or external services.
    private static func makeVault() -> VaultStore {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["DIAN_PREVIEW_VAULT"] {
            return VaultStore(root: URL(fileURLWithPath: path, isDirectory: true))
        }
        #endif
        return VaultStore()
    }
    @State private var navigator = Navigator()
    /// The one pending undo after a one-tap strike or done.
    @State private var undoCenter = UndoCenter()
    @State private var noteLock = NoteLockService()
    @State private var syncStatus = CloudSyncStatus()
    @State private var localBackups = LocalBackupService()
    @State private var watchAudioInbox = WatchAudioInboxStore.shared
    @State private var notificationService = DianNotificationService.shared
    @State private var cloudSync: VaultCloudSync?
    #if os(macOS)
    @State private var raycastBridge = RaycastBridge()
    #endif
    #if os(iOS)
    @State private var watchBridge = DianWatchBridge()
    @State private var alarmService = DianAlarmService.shared
    #endif

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            appRoot
        }
        .defaultSize(width: 1120, height: 760)
        .commands {
            JournalCommands(navigator: navigator, vault: vault)
        }

        Settings {
            SettingsView()
                .environment(vault)
                .environment(navigator)
                .environment(noteLock)
                .environment(syncStatus)
                .environment(localBackups)
                .environment(watchAudioInbox)
                .environment(LaunchRoute.shared)
                // Fixed-width tab pages, as macOS Settings windows are.
                .frame(width: 620)
                .frame(minHeight: 420, idealHeight: 560)
        }
        #else
        WindowGroup {
            appRoot
        }
        // An iPad with a keyboard.
        .commands {
            JournalCommands(navigator: navigator, vault: vault)
        }
        #endif
    }

    private var appRoot: some View {
        RootView()
            .environment(vault)
            .environment(navigator)
            .environment(undoCenter)
            .environment(noteLock)
            .environment(syncStatus)
            .environment(localBackups)
            .environment(watchAudioInbox)
            // Shared rather than owned here: an App Intent runs outside any
            // view and has to be able to reach it.
            .environment(LaunchRoute.shared)
            .onOpenURL { LaunchRoute.shared.accept($0) }
            #if os(macOS)
            // Without this every link (each Raycast capture or action) opens
            // another window, with its own sheets. The open one takes it; a
            // new window appears only when there is none.
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            #endif
            .task { await startServices() }
    }

    @MainActor
    private func startServices() async {
        vault.bootstrapIfNeeded()
        #if DEBUG
        if ProcessInfo.processInfo.environment["DIAN_PREVIEW_VAULT"] != nil { return }
        #endif
        notificationService.start(vault: vault)
        #if os(macOS)
        raycastBridge.start(vault: vault)
        #endif
        #if os(iOS)
        watchBridge.start(vault: vault)
        alarmService.start(vault: vault)
        WidgetBridge.shared.start(vault: vault)
        #endif
        guard cloudSync == nil else { return }
        let service = VaultCloudSync(vault: vault,
                                     status: syncStatus,
                                     voiceAudioInbox: watchAudioInbox)
        cloudSync = service
        await service.start()
    }
}

// MARK: - Root

struct RootView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(UndoCenter.self) private var undoCenter
    @Environment(NoteLockService.self) private var noteLock
    @Environment(CloudSyncStatus.self) private var syncStatus
    @Environment(LocalBackupService.self) private var localBackups
    @Environment(\.scenePhase) private var scenePhase

    // Re-read Theme.accent when the accent changes.
    @Environment(LaunchRoute.self) private var route

    @AppStorage("accentChoice") private var accentChoice: String = AccentChoice.crimson.rawValue
    /// Seconds away before returning reopens Quick Catch.
    @AppStorage("catchRepromptSeconds") private var repromptSeconds: Double = 5
    /// This only governs ordinary app returns. App Intents (including an
    /// Action Button shortcut) always remain able to open Quick Catch.
    @AppStorage("quickCatchOnReturnEnabled") private var quickCatchOnReturnEnabled = true
    @AppStorage("localBackupCadence") private var localBackupCadence = LocalBackupCadence.off.rawValue
    #if os(macOS)
    @State private var phase: Phase = .journal
    #else
    @State private var phase: Phase = .deciding
    #endif
    @State private var leftForegroundAt: Date?
    /// The queue of rituals waiting to be walked through, widest scope first.
    @State private var promptQueue: [JournalPrompt] = []
    /// A ritual that was already visible when an App Intent opened Quick Catch.
    /// It is restored afterwards; capture never counts as dismissing it.
    @State private var suspendedPromptQueue: [JournalPrompt] = []
    @State private var catchReturn: CatchReturn = .freshLaunch
    @State private var catchDestination: PageRef?
    @State private var catchIsEditing = false

    /// How long to sit on blank paper waiting to hear from an App Intent.
    ///
    /// An intent that opens the app runs *after* the launch, so there's no way
    /// to know at first render whether one is coming. Holding briefly is what
    /// stops an Action Button press from flashing today's page on its way to
    /// Quick Catch. The launch screen's own colour is what's there anyway, so
    /// the wait reads as the app still opening rather than as a stall.
    private let intentGrace: Duration = .milliseconds(300)
    /// Rituals wait for this: a sheet would rise over the opening screen.
    @State private var introIsOver = false

    enum Phase: Equatable { case deciding, catchScreen, journal }
    enum CatchReturn: Equatable { case freshLaunch, resumeJournal }
    enum CatchSwipeEdge { case top, bottom, left, right }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            if phase == .deciding {
                // One colour, and nothing else — indistinguishable from launching.
                Color("LaunchBackground").ignoresSafeArea()
            }

            // Keep the entire journal hierarchy alive under an intent-opened
            // capture. This preserves view-local editor drafts as well as the
            // Navigator's paths; opening Quick Catch is genuinely an overlay.
            if phase == .journal || (phase == .catchScreen && catchReturn == .resumeJournal) {
                journalSurface
                    .allowsHitTesting(phase == .journal)
                    .accessibilityHidden(phase != .journal)
                    .transition(.opacity)
            }

            if phase == .catchScreen {
                // The capture screen. One tap on "today →" and you're in the
                // day — no Index detour.
                #if os(iOS)
                GeometryReader { proxy in
                    QuickCatchView(onContinue: { leaveQuickCatch() },
                                   fixedDestination: catchDestination,
                                   onEditingChanged: { catchIsEditing = $0 })
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .simultaneousGesture(catchEdgeGesture(in: proxy))
                }
                .transition(.opacity)
                .zIndex(1)
                #else
                QuickCatchView(onContinue: { leaveQuickCatch() },
                               fixedDestination: catchDestination,
                               onEditingChanged: { catchIsEditing = $0 })
                    .transition(.opacity)
                    .zIndex(1)
                #endif
            }
        }
        .tint(Theme.accent)
        .overlay {
            // Plain until it's known whether this launch is for Quick Catch.
            // The journal loads and syncs underneath.
            Color.clear
                .allowsHitTesting(false)
                .littleCommonsIntro(isEnabled: phase == .deciding ? nil : !route.openedToQuickCatch) {
                    introIsOver = true
                    if phase == .journal { checkPrompts() }
                }
        }
        .sheet(isPresented: showingPrompts) {
            PromptFlowView(prompts: promptQueue)
                // A TestFlight iOS build can run through UIKit-on-Mac even
                // though the same target also has a native macOS branch. That
                // presentation bridge does not reliably carry Observation's
                // typed environments into its separate sheet host. Make the
                // ritual's dependencies explicit instead of trusting the
                // presentation boundary; a missing vault is a SwiftUI trap,
                // not a recoverable empty state.
                .environment(vault)
                .environment(navigator)
                .environment(undoCenter)
                .environment(noteLock)
                .environment(localBackups)
                .environment(route)
                .dianMacSheetFrame(minWidth: 680, idealWidth: 780,
                                   minHeight: 620, idealHeight: 760)
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                localBackups.activate(vault: vault, cadenceRaw: localBackupCadence)
                syncStatus.requestResume()
                #if os(iOS)
                if quickCatchOnReturnEnabled,
                   phase == .journal,
                   let leftAt = leftForegroundAt,
                   Date().timeIntervalSince(leftAt) >= repromptSeconds {
                    catchReturn = .resumeJournal
                    suspendPromptsForQuickCatch()
                    withAnimation(.smooth(duration: 0.3)) { phase = .catchScreen }
                }
                leftForegroundAt = nil
                #endif
                AppleCalendarBridge.shared.refresh(settings: vault.settings)
                #if os(iOS)
                // Corrects a stale widget after a long gap, and one that
                // couldn't read the file before the first unlock.
                WidgetBridge.shared.refreshOnActivation()
                #endif
                // Coming back on a new day without a relaunch still opens it.
                if phase == .journal { checkPrompts() }
            case .inactive, .background:
                localBackups.deactivate()
                vault.flush()
                // Proving it's you isn't leaving: without this, a slow Face ID
                // check opens Quick Catch over the note it just unlocked.
                if newPhase == .inactive, noteLock.isCheckingIdentity { break }
                #if os(iOS)
                if leftForegroundAt == nil { leftForegroundAt = Date() }
                #endif
                // Locked notes are open for one visit. Leaving shuts them —
                // no timeout to remember, and nothing left open behind you.
                noteLock.lock()
            @unknown default:
                break
            }
        }
        .onAppear {
            AppleCalendarBridge.shared.refresh(settings: vault.settings)
            if scenePhase == .active {
                localBackups.activate(vault: vault, cadenceRaw: localBackupCadence)
            }
            #if os(macOS)
            if route.consumeQuickCatch() {
                catchDestination = route.consumeQuickCatchDestination()
                catchReturn = .resumeJournal
                phase = .catchScreen
            } else {
                checkPrompts()
            }
            #endif
            consumeExternalCommands()
        }
        // A press while dian is already running, or while it's still deciding.
        .onChange(of: route.wantsQuickCatch) { _, wants in
            guard wants else { return }
            openQuickCatchFromIntent()
        }
        .onChange(of: route.externalCommandRevision) { _, _ in
            consumeExternalCommands()
        }
        #if os(iOS)
        // The accent is a defaults write, not a vault write, so the widgets
        // hear about it here (Settings › Look).
        .onChange(of: accentChoice) { _, _ in WidgetBridge.shared.refresh() }
        #endif
        .onChange(of: localBackupCadence) { _, cadence in
            if scenePhase == .active {
                localBackups.activate(vault: vault, cadenceRaw: cadence)
            }
        }
        .onChange(of: vault.seenJournalPromptIDs) { _, seenIDs in
            // A completion may arrive from another device while this device is
            // already showing (or about to show) the same ritual.
            promptQueue.removeAll { seenIDs.contains($0.id) }
            suspendedPromptQueue.removeAll { seenIDs.contains($0.id) }
        }
        .onChange(of: syncStatus.phase) { _, _ in
            guard phase == .journal, syncIsReadyForPrompts else { return }
            checkPrompts()
        }
        .modifier(RitualDayTurn { if phase == .journal { checkPrompts() } })
        .task {
            guard phase == .deciding else { return }
            try? await Task.sleep(for: intentGrace)
            // Still nothing from an intent — this was an ordinary launch.
            guard phase == .deciding else { return }
            if route.consumeQuickCatch() {
                catchDestination = route.consumeQuickCatchDestination()
                catchReturn = .freshLaunch
                phase = .catchScreen
            } else {
                enterFreshJournal()
            }
        }
    }

    @ViewBuilder
    private var journalSurface: some View {
        #if os(macOS)
        MacJournalShell(toolbarColor: introIsOver ? Theme.paper : Color("LaunchBackground"))
            .undoBar(on: .journal)
            .modifier(RaycastDetailsOpener(isCovered: phase != .journal || !promptQueue.isEmpty))
            .entrySheetHost()
        #else
        JournalTabs()
        #endif
    }

    /// The Action Button beats whatever the app would have chosen: it lands on
    /// Quick Catch from a cold launch, from the journal, or from mid-ritual.
    private func openQuickCatchFromIntent() {
        guard route.consumeQuickCatch() else { return }
        guard phase != .catchScreen else { return }
        catchDestination = route.consumeQuickCatchDestination()
        catchReturn = phase == .journal ? .resumeJournal : .freshLaunch
        // A prompt sheet on top of the capture screen would swallow the press.
        // Suspend rather than discard it so Quick Catch is lifecycle-neutral.
        suspendPromptsForQuickCatch()
        withAnimation(.smooth(duration: 0.25)) { phase = .catchScreen }
    }

    /// Apply Raycast writes through the same VaultStore boundary as the UI.
    /// A stable command id makes a retried URL harmless.
    private func consumeExternalCommands() {
        while let command = route.consumeExternalCommand() {
            switch command {
            case .today:
                navigator.goToToday()
                enterJournalForExternalCommand()
            case .overdue:
                // The whole pile with its "start the review", never the review
                // itself: starting it stays one more deliberate tap (D5).
                navigator.goToToday()
                navigator.push(.overdue)
                enterJournalForExternalCommand()
            case .week:
                navigator.goToWeeklyLog()
                enterJournalForExternalCommand()
            case .open(let ref):
                navigator.open(ref)
                enterJournalForExternalCommand()
            case .capture(let request):
                guard vault.entry(id: request.id) == nil else { continue }
                var entry = Entry(id: request.id, kind: request.kind, title: request.title)
                entry.detail = request.detail
                if request.destination.kind == .day {
                    entry.date = request.destination.anchorDate
                    entry.startMinute = request.startMinute
                    entry.durationMinutes = request.durationMinutes
                }
                vault.add(entry, to: request.destination)
                // Raycast has no in-process acknowledgement channel. Make the
                // write durable before its success HUD has time to disappear.
                vault.flush()
            case .entry(let request):
                if request.command == .details {
                    enterJournalForExternalCommand()
                    route.requestDetails(request)
                } else {
                    let (outcome, undo) = vault.performRaycast(request)
                    undoCenter.offer(undo)
                    if undo != nil { vault.flush() }
                    route.report(outcome, for: request)
                }
            }
        }
    }

    /// A widget or Raycast link lands in the journal (the navigation has
    /// already happened on the navigator).
    ///
    /// - A link is where the user asked to go, so it beats the away-timer:
    ///   the foreground return that follows it must not raise the Quick
    ///   Catch cover over it.
    /// - Over an idle capture cover, leaving it shows the destination. Over a
    ///   capture with a draft, the cover stays (a draft is never dropped
    ///   without asking) and closing it shows the destination.
    /// - On a cold launch it arrives while the app is still deciding and
    ///   pre-empts `enterFreshJournal()`, the call that asks for the opening
    ///   ritual, so ask here too: a deep link never skips a ritual that's
    ///   owed. `checkPrompts` is a no-op while one is queued or sync hasn't
    ///   settled (the sync-settled `onChange` asks again then).
    private func enterJournalForExternalCommand() {
        #if os(iOS)
        leftForegroundAt = nil
        #endif
        switch phase {
        case .journal:
            return
        case .catchScreen:
            if catchIsEditing {
                catchReturn = .resumeJournal
            } else {
                leaveQuickCatch(preservingNavigation: true)
            }
        case .deciding:
            phase = .journal
            checkPrompts()
        }
    }

    private func suspendPromptsForQuickCatch() {
        guard !promptQueue.isEmpty else { return }
        suspendedPromptQueue = promptQueue
        promptQueue = []
    }

    private var showingPrompts: Binding<Bool> {
        Binding(
            get: { !promptQueue.isEmpty },
            set: { showing in if !showing { promptQueue = [] } }
        )
    }

    /// An ordinary cold launch starts on today. This is deliberately separate
    /// from leaving Quick Catch, which may need to restore a live screen.
    private func enterFreshJournal() {
        navigator.goToToday()
        // No fade: the opening screen covers the change.
        phase = .journal
        checkPrompts()
    }

    /// Quick Catch behaves like a temporary cover over the app. If the journal
    /// was already alive, every tab and navigation path remains untouched.
    private func leaveQuickCatch(preservingNavigation: Bool = false) {
        if catchReturn == .freshLaunch && !preservingNavigation { navigator.goToToday() }
        withAnimation(.smooth(duration: 0.4)) { phase = .journal }
        catchDestination = nil
        catchIsEditing = false

        if !suspendedPromptQueue.isEmpty {
            let suspended = suspendedPromptQueue
            suspendedPromptQueue = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                if promptQueue.isEmpty { promptQueue = suspended }
            }
        } else {
            checkPrompts()
        }
    }

    #if os(iOS)
    /// Observe only deliberate inward drags beginning at an edge. A whole-view
    /// vertical recognizer would turn ordinary scrolling in the expanded card
    /// into accidental navigation—the exact kind of UI friction dian avoids.
    private func catchEdgeGesture(in proxy: GeometryProxy) -> some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .local)
            .onEnded { value in
                guard !catchIsEditing else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                let threshold: CGFloat = 58
                let edgeBand: CGFloat = 44
                let horizontal = abs(dx) > abs(dy) * 1.2
                let vertical = abs(dy) > abs(dx) * 1.2
                let start = value.startLocation
                let size = proxy.size
                let safe = proxy.safeAreaInsets

                if start.x <= edgeBand, dx > threshold, horizontal {
                    performCatchSwipe(from: .left)
                } else if start.x >= size.width - edgeBand, dx < -threshold, horizontal {
                    performCatchSwipe(from: .right)
                } else if start.y <= safe.top + edgeBand, dy > threshold, vertical {
                    performCatchSwipe(from: .top)
                } else if start.y >= size.height - safe.bottom - edgeBand,
                          dy < -threshold, vertical {
                    performCatchSwipe(from: .bottom)
                }
            }
    }

    private func performCatchSwipe(from edge: CatchSwipeEdge) {
        let shortcut: LaunchQuickCatchShortcut = switch edge {
        case .top: vault.settings.quickCatchSwipeTop
        case .bottom: vault.settings.quickCatchSwipeBottom
        case .left: vault.settings.quickCatchSwipeLeft
        case .right: vault.settings.quickCatchSwipeRight
        }

        switch shortcut.kind {
        case .none:
            return
        case .today:
            navigator.goToToday()
        case .quickCatch:
            navigator.goToQuickCatch()
        case .search:
            navigator.goToToday()
            navigator.push(.search)
        case .weeklyLog:
            navigator.goToWeeklyLog()
        case .monthlyLog:
            navigator.goToMonthlyLog()
        case .futureLog:
            navigator.goToFutureLog()
        case .project:
            guard let id = shortcut.target, vault.longTask(id: id) != nil else {
                Haptics.soft()
                return
            }
            navigator.goToProject(id)
        case .note:
            guard let path = shortcut.target, vault.note(path: path) != nil else {
                Haptics.soft()
                return
            }
            navigator.goToNote(path)
        }

        Haptics.tap()
        leaveQuickCatch(preservingNavigation: true)
    }
    #endif

    /// Gather every ritual owed right now — the day always, plus the week and
    /// month when today is their first or last day — and queue them widest
    /// first, so you zoom out before you zoom in.
    private func checkPrompts() {
        // On launch, let the first CloudKit fetch bring in another device's
        // ritual ledger before deciding what is owed. Offline/error states are
        // settled states and continue from the durable local ledger.
        guard introIsOver, syncIsReadyForPrompts, promptQueue.isEmpty else { return }
        let now = Date()
        let due = PromptSchedule.due(on: now,
                                     settings: vault.settings,
                                     seenIDs: vault.seenJournalPromptIDs)
        guard !due.isEmpty else { return }

        // Give the tab transition a beat before the sheet rises.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            // An intent may arrive during this beat. Quick Catch must not even
            // load a first-visit ritual behind itself; leaving capture will
            // ask again and raise it normally.
            let stillOwed = due.filter { !vault.seenJournalPromptIDs.contains($0.id) }
            if phase == .journal, promptQueue.isEmpty, !stillOwed.isEmpty {
                promptQueue = stillOwed
            }
        }
    }

    private var syncIsReadyForPrompts: Bool {
        switch syncStatus.phase {
        case .starting, .syncing: return false
        case .upToDate, .waiting, .notSignedIn, .updateRequired, .failed: return true
        }
    }
}

/// Asks for the rituals at 4 am in an app that's already open. The wait is
/// worked out again when the clock or the time zone changes.
private struct RitualDayTurn: ViewModifier {
    let onTurn: () -> Void
    @State private var clockChanges = 0

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)
                .merge(with: NotificationCenter.default.publisher(for: .NSSystemClockDidChange))
                .receive(on: DispatchQueue.main)) { _ in clockChanges += 1 }
            .task(id: clockChanges) {
                // The change itself may have crossed 4 am.
                if clockChanges > 0 { onTurn() }
                while let next = PromptSchedule.nextDayStart(after: Date()) {
                    do { try await Task.sleep(for: .seconds(max(next.timeIntervalSinceNow, 0) + 1)) }
                    catch { return }
                    onTurn()
                }
            }
    }
}

#if os(macOS)
/// Opens the details Raycast asked for. It sits inside `entrySheetHost`,
/// which owns the sheets. It never replaces a sheet that's already up (its
/// text may not be saved yet) and never opens over a ritual or a capture
/// draft; Raycast is told dian is busy instead.
private struct RaycastDetailsOpener: ViewModifier {
    let isCovered: Bool
    @Environment(LaunchRoute.self) private var route
    @Environment(VaultStore.self) private var vault
    @Environment(\.entrySheets) private var entrySheets

    func body(content: Content) -> some View {
        content.onChange(of: route.detailsRequest, initial: true) { _, _ in open() }
    }

    private func open() {
        guard let request = route.consumeDetailsRequest() else { return }
        switch vault.raycastDetailsTarget(request) {
        case .failure(let refusal):
            route.report(refusal.outcome, for: request)
        case .success(let entry):
            guard let entrySheets, !isCovered,
                  entrySheets.migrating == nil,
                  entrySheets.details == nil || entrySheets.details?.id == entry.id else {
                route.report(.busy, for: request)
                return
            }
            if entrySheets.details == nil { entrySheets.details = entry }
            route.report(.opened, for: request)
        }
    }
}
#endif

// MARK: - Tabs

struct JournalTabs: View {
    @Environment(Navigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator

        TabView(selection: tabSelection) {
            NavigationStack(path: $navigator.todayPath) {
                DayView(isRoot: true)
                    .readingWidth()
                    .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
            }
            .undoBar(on: .journal)
            .tabItem { Label(AppTab.today.label, systemImage: AppTab.today.symbolName) }
            .tag(AppTab.today)

            NavigationStack(path: $navigator.logPath) {
                WeekPageView(isRoot: true)
                    .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
            }
            .undoBar(on: .journal)
            .tabItem { Label(AppTab.log.label, systemImage: AppTab.log.symbolName) }
            .tag(AppTab.log)

            NavigationStack(path: $navigator.inboxPath) {
                QuickCatchTabView()
                    .readingWidth()
                    .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
            }
            .undoBar(on: .journal)
            .tabItem { Label(AppTab.inbox.label, systemImage: AppTab.inbox.symbolName) }
            .tag(AppTab.inbox)

            NavigationStack(path: $navigator.notesPath) {
                NotesFolderView(folder: "")
                    .readingWidth(1000)
                    .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
            }
            .undoBar(on: .journal)
            .tabItem { Label(AppTab.notes.label, systemImage: AppTab.notes.symbolName) }
            .tag(AppTab.notes)

            NavigationStack(path: $navigator.indexPath) {
                IndexView()
                    .readingWidth()
                    .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
            }
            .undoBar(on: .journal)
            .tabItem { Label(AppTab.index.label, systemImage: AppTab.index.symbolName) }
            .tag(AppTab.index)
        }
        .padSidebar()
        .tint(Theme.accent)
        // Entry details and migration for every row in every tab: above the
        // lists, so details stay open when Done moves a row between them.
        .entrySheetHost()
        // The one place the passcode pad is raised from — see `passcodePrompt`.
        .passcodePrompt()
    }

    /// Tapping the tab you're already on pops it to root — the standard iOS
    /// gesture, and the second half of "today is always two taps away".
    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { navigator.tab },
            set: { newValue in
                if newValue == navigator.tab {
                    Haptics.soft()
                    navigator.popToRoot(newValue)
                    if newValue == .today { navigator.focusedDay = Date() }
                } else {
                    navigator.tab = newValue
                }
            }
        )
    }
}

// MARK: - Route → view

struct RouteDestination: View {
    let route: Route

    var body: some View {
        switch route {
        case .monthlyLog:       MonthlyLogView()
        case .futureLog:        FutureLogView().readingWidth()
        case .projects:         LongTasksView().readingWidth()
        case .quickCatch:       InboxView().readingWidth()
        case .areas:            AreasView().readingWidth()
        case .notes(let path):  NotesFolderView(folder: path)
        case .note(let path):   NoteEditorView(path: path)
        case .history:          HistoryView().readingWidth()
        case .habits:           HabitsView().readingWidth()
        case .recurring:        RecurringListView().readingWidth()
        case .search:           GlobalSearchView().readingWidth()
        case .writing(let ref, let heading): WritingScreen(ref: ref, heading: heading)
        case .dayCalendar(let ref): DayCalendarScreen(ref: ref)
        case .overdue:          OverdueScreen().readingWidth()
        case .overdueReview:    OverdueReviewView(origin: .today)
        case .habitHistory(let id): HabitHistoryView(habitId: id).readingWidth()
        case .page(let ref):    PageDestination(ref: ref)
        case .longTask(let id): LongTaskDetailView(taskId: id).readingWidth()
        case .area(let slug):   AreaDetailView(slug: slug)
        }
    }
}

struct PageDestination: View {
    let ref: PageRef

    var body: some View {
        switch ref.kind {
        case .month: MonthPageView(month: ref.anchorDate ?? Date())
        case .week:  WeekPageView(week: ref.anchorDate ?? Date())
        case .day:   DayView(date: ref.anchorDate ?? Date()).readingWidth()
        default:     EmptyNote(text: "nothing here.")
        }
    }
}

// MARK: - iPad

extension View {
    /// Keeps a page at a comfortable reading width on an iPad, with the whole
    /// width still scrolling. Pages with their own limit (the calendar, a
    /// note, writing) don't use it.
    @ViewBuilder
    func readingWidth(_ limit: CGFloat = 860) -> some View {
        #if os(iOS)
        modifier(ReadingWidth(limit: limit))
        #else
        self
        #endif
    }

    /// The iPad's tab bar can open into a sidebar holding the library too. The
    /// tabs stay the same views either way, so turning the iPad or resizing the
    /// window never loses what's being written. iPhone keeps its bottom bar.
    @ViewBuilder
    fileprivate func padSidebar() -> some View {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad {
            modifier(PadSidebar())
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct ReadingWidth: ViewModifier {
    let limit: CGFloat
    @State private var width: CGFloat = 0

    /// Only on an iPad: a wide iPhone (sideways, or an open Duo) keeps its page.
    private var margin: CGFloat {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return 0 }
        return max(0, (width - limit) / 2)
    }

    func body(content: Content) -> some View {
        content
            .environment(\.pageHasMargin, margin > 0)
            .safeAreaPadding(.horizontal, margin)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

private struct PadSidebar: ViewModifier {
    @State private var showSettings = false
    @State private var reach = SidebarReach()

    func body(content: Content) -> some View {
        content
            .tabViewStyle(.sidebarAdaptable)
            .defaultAdaptableTabBarPlacement(.sidebar)
            .tabViewSidebarHeader {
                SidebarHeader().padding(.bottom, 8)
            }
            .tabViewSidebarFooter {
                VStack(alignment: .leading, spacing: 18) {
                    LibrarySidebarSection(onOpen: reach.closeIfCovering)
                    VStack(alignment: .leading, spacing: 3) {
                        SidebarRow(title: "settings", symbol: "gearshape", isSelected: false) {
                            showSettings = true
                        }
                        SyncBacklogLine(insets: EdgeInsets(top: 4, leading: 10, bottom: 0, trailing: 8))
                    }
                }
                .padding(.top, 18)
                .background(SidebarProbe(reach: reach))
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
    }
}

/// Upright, the sidebar slides over the page. The system closes it after one of
/// its own tabs, not after the library's rows, and SwiftUI has no way to ask.
@MainActor
private final class SidebarReach {
    weak var view: UIView?

    func closeIfCovering() {
        guard let tabs = Self.tabs(under: view?.window?.rootViewController),
              let page = tabs.selectedViewController?.view else { return }
        // Beside the page, it takes room from it; over the page, it doesn't.
        let room = page.bounds.width - page.safeAreaInsets.left
        guard room > tabs.view.bounds.width - 100 else { return }
        UIView.animate(withDuration: 0.25) { tabs.sidebar.isHidden = true }
    }

    private static func tabs(under controller: UIViewController?) -> UITabBarController? {
        guard let controller else { return nil }
        if let tabs = controller as? UITabBarController { return tabs }
        return controller.children.lazy.compactMap { Self.tabs(under: $0) }.first
    }
}

private struct SidebarProbe: UIViewRepresentable {
    let reach: SidebarReach

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        reach.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { reach.view = view }
}
#endif

// MARK: - Small helpers

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
