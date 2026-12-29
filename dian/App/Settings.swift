//
//  Settings.swift
//  dian
//
//  Settings in seven groups (UX Phase 6): Capture · Rituals · Calendar &
//  Apple · Notifications · Notes lock · Sync & data · Look. The groups and
//  their summary lines are `SettingsGroup`/`SettingsSummary` in Vault/.
//

import SwiftUI
#if os(macOS)
import AppKit
#endif

// MARK: - Accent choices

// The palette itself (`AccentChoice`, its colours) is in ThemeTokens.swift,
// shared with the widget extension. The user's choice is app-only.
extension AccentChoice {
    /// The user's current choice (read from UserDefaults; defaults to crimson).
    static var current: AccentChoice {
        AccentChoice(rawValue: UserDefaults.standard.string(forKey: "accentChoice") ?? "") ?? .crimson
    }
}

// MARK: - Settings screen

/// Seven groups (UX Phase 6, spec §5.6). On the iPhone a short list, each row
/// the group's name and a one-line summary, pushing its own page inside the
/// one sheet. On the Mac the Settings scene shows the same pages as toolbar
/// tabs. Every control keeps its meaning and copy; only where it lives moved.
struct SettingsView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss
    /// Observed so a new swatch re-tints Settings at once.
    @AppStorage("accentChoice") private var accentChoice: String = AccentChoice.crimson.rawValue

    #if os(macOS)
    /// nil is the "about" tab: it holds no settings, so it isn't a group.
    @State private var macTab: SettingsGroup? = .capture
    #endif

    var body: some View {
        root
            .tint(Theme.accent)
            // These outlive any one page: the filters page is pushed above
            // the calendar page, and notifications can change from a sheet.
            .onChange(of: vault.settings.excludedAppleCalendarIDs) { _, _ in
                AppleCalendarBridge.shared.refresh(settings: vault.settings, force: true)
            }
            .onChange(of: vault.settings.appleCalendarShowsRepeatingEvents) { _, _ in
                AppleCalendarBridge.shared.refresh(settings: vault.settings, force: true)
            }
            .onChange(of: notificationSettingsSignature) { _, _ in
                DianNotificationService.shared.settingsChanged()
            }
    }

    @ViewBuilder
    private var root: some View {
        #if os(macOS)
        TabView(selection: $macTab) {
            ForEach(SettingsGroup.allCases) { group in
                NavigationStack {
                    SettingsGroupPage(group: group)
                }
                .tabItem { Label(group.title, systemImage: group.symbol) }
                .tag(SettingsGroup?.some(group))
            }
            Form { LittleCommonsSections() }
                .formStyle(.grouped)
                .tabItem { Label("about", systemImage: "info.circle") }
                .tag(SettingsGroup?.none)
        }
        #else
        NavigationStack {
            SettingsGroupList()
                .navigationTitle("settings")
                .dianInlineTitle()
                .navigationDestination(for: SettingsGroup.self) { group in
                    SettingsGroupPage(group: group)
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("done") { vault.flush(); dismiss() }
                    }
                }
        }
        #endif
    }

    private var notificationSettingsSignature: String {
        [
            vault.settings.dailySummaryNotificationEnabled ? "1" : "0",
            String(vault.settings.dailySummaryNotificationMinute),
            vault.settings.timedNotificationsEnabled ? "1" : "0",
            String(vault.settings.timedNotificationLeadMinutes),
            vault.settings.timedNotificationsAtTime ? "1" : "0"
        ].joined(separator: ":")
    }
}

/// The iPhone's first screen: seven rows, each the whole target.
private struct SettingsGroupList: View {
    @Environment(VaultStore.self) private var vault
    @Environment(CloudSyncStatus.self) private var sync

    @AppStorage("accentChoice") private var accentChoice: String = AccentChoice.crimson.rawValue
    @AppStorage("catchRepromptSeconds") private var repromptSeconds: Double = 5
    @AppStorage("quickCatchOnReturnEnabled") private var quickCatchOnReturnEnabled = true

    var body: some View {
        List {
            Section {
                ForEach(SettingsGroup.allCases) { group in
                    NavigationLink(value: group) { row(group) }
                }
            }
            LittleCommonsSections()
        }
        .scrollContentBackground(.hidden)
        .background(Theme.paper)
    }

    private func row(_ group: SettingsGroup) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(group.title)
                .font(.system(.body, design: .serif))
                .foregroundStyle(Theme.ink)
            summary(group)
                .font(Theme.label(.caption))
                .foregroundStyle(Theme.faintInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func summary(_ group: SettingsGroup) -> some View {
        let settings = vault.settings
        switch group {
        case .capture:
            #if os(iOS)
            Text(SettingsSummary.capture(defaultKind: settings.quickCatchDefaultKind,
                                         opensOnReturn: quickCatchOnReturnEnabled,
                                         repromptSeconds: repromptSeconds))
            #else
            Text(SettingsSummary.capture(defaultKind: settings.quickCatchDefaultKind,
                                         opensOnReturn: nil, repromptSeconds: repromptSeconds))
            #endif
        case .rituals:
            Text(SettingsSummary.rituals(morningBrief: settings.openingEnabled,
                                         eveningReview: settings.reviewEnabled,
                                         eveningReviewDays: settings.reviewMinuteByWeekday.filter { $0 >= 0 }.count,
                                         rewriteToMigrate: settings.requiresRewriteToMigrate))
        case .calendar:
            Text(SettingsSummary.calendar(appleCalendar: settings.appleCalendarEnabled,
                                          reminders: settings.appleRemindersEnabled))
        case .notifications:
            Text(SettingsSummary.notifications(dailySummary: settings.dailySummaryNotificationEnabled,
                                               dailySummaryMinute: settings.dailySummaryNotificationMinute,
                                               timed: settings.timedNotificationsEnabled,
                                               leadMinutes: settings.timedNotificationLeadMinutes))
        case .notesLock:
            Text(SettingsSummary.notesLock(method: settings.notesLockMethod,
                                           wholeTab: settings.notesLockWholeTab,
                                           lockedFolders: settings.lockedFolders.count,
                                           lockedNotes: vault.notes.lazy.filter(\.isLocked).count))
        case .syncData:
            let line = SettingsSummary.syncData(conflicts: vault.conflictCopies.count,
                                                problem: sync.summaryProblem,
                                                lastSyncedAt: sync.lastSyncedAt)
            if let conflict = line.conflict {
                Text(conflict).foregroundStyle(Theme.accent) + Text(" · " + line.status)
            } else {
                Text(line.status)
            }
        case .look:
            let choice = AccentChoice(rawValue: accentChoice) ?? .crimson
            HStack(spacing: 6) {
                Circle().fill(choice.color).frame(width: 10, height: 10)
                Text(SettingsSummary.look(accentName: choice.label))
            }
        }
    }
}

/// Who makes dian, and what else they make: the end of the iPhone and iPad
/// list, and the Mac's "about" tab. Laid out like the other little commons apps.
private struct LittleCommonsSections: View {
    @ScaledMetric(relativeTo: .headline) private var birdHeight = 16.0

    #if os(macOS)
    private static let iconSize: CGFloat = 32
    private static let circleSize: CGFloat = 40
    #else
    private static let iconSize: CGFloat = 48
    private static let circleSize: CGFloat = 60
    #endif

    var body: some View {
        Section {
            ForEach(LittleCommons.others) { appRow($0) }
            Link(destination: LittleCommons.site) {
                HStack(spacing: 6) {
                    Text("little commons website")
                        .font(.system(.body, design: .serif))
                    Image(systemName: "arrow.up.right").imageScale(.small)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .accessibilityHint("opens in your browser")
        } header: {
            HStack(spacing: 8) {
                LittleCommonsBird()
                    .stroke(style: StrokeStyle(lineWidth: birdHeight * LittleCommonsBird.line,
                                               lineCap: .round, lineJoin: .round))
                    .frame(width: birdHeight * LittleCommonsBird.aspect, height: birdHeight)
                    // A logo, so it never flips.
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityHidden(true)
                Text(LittleCommons.othersTitle)
            }
            .textCase(nil)
        } footer: {
            HStack(spacing: 20) {
                iconLink("contact", "envelope", LittleCommons.contact, hint: "writes an email")
                iconLink("source code", "chevron.left.forwardslash.chevron.right", LittleCommons.source,
                         hint: "opens in your browser")
                iconLink("privacy policy", "hand.raised", LittleCommons.privacy, hint: "opens in your browser")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        }
    }

    private func appRow(_ app: LittleCommonsApp) -> some View {
        Link(destination: app.url) {
            HStack(spacing: 14) {
                Image(decorative: app.icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: Self.iconSize, height: Self.iconSize)
                    .clipShape(RoundedRectangle(cornerRadius: app.iconIsRounded ? 0 : Self.iconSize * 0.225,
                                                style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.name)
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Theme.ink)
                    Text(app.line)
                        .font(Theme.label(.caption))
                        .foregroundStyle(Theme.faintInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(app.name), \(app.line)")
        .accessibilityHint("opens in your browser")
    }

    /// Only the icon shows. It doesn't grow with the text size, so holding it
    /// shows it large instead; on the Mac, resting the pointer names it.
    private func iconLink(_ name: String, _ symbol: String, _ url: URL, hint: String) -> some View {
        Link(destination: url) {
            Label(name, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: Self.circleSize * 0.35, weight: .medium))
                .frame(width: Self.circleSize, height: Self.circleSize)
                .background(Theme.ink.opacity(0.06), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.ink)
        .accessibilityLabel(name)
        .accessibilityHint(hint)
        #if os(macOS)
        .help(name)
        #else
        .accessibilityShowsLargeContentViewer()
        #endif
    }
}

private extension CloudSyncStatus {
    /// The status's own words ("starting…", "not signed in") unless it's up
    /// to date; then the last sync time speaks in the summary.
    var summaryProblem: String? {
        phase == .upToDate ? nil : label
    }
}

/// One group's page: the old sections, moved as they were.
private struct SettingsGroupPage: View {
    let group: SettingsGroup

    var body: some View {
        content
            .navigationTitle(group.title)
            .dianInlineTitle()
    }

    @ViewBuilder
    private var content: some View {
        switch group {
        case .capture:       CaptureSettingsPage()
        case .rituals:       RitualsSettingsPage()
        case .calendar:      CalendarSettingsPage()
        case .notifications: NotificationSettingsPage()
        case .notesLock:     NotesLockSettingsView()
        case .syncData:      SyncDataSettingsPage()
        case .look:          LookSettingsPage()
        }
    }
}

private struct CaptureSettingsPage: View {
    @Environment(VaultStore.self) private var vault
    @AppStorage("catchRepromptSeconds") private var repromptSeconds: Double = 5
    @AppStorage("quickCatchOnReturnEnabled") private var quickCatchOnReturnEnabled = true

    var body: some View {
        @Bindable var vault = vault

        Form {
            Section {
                Picker("default entry", selection: $vault.settings.quickCatchDefaultKind) {
                    ForEach(EntryKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .pickerStyle(.segmented)

                #if os(iOS)
                Toggle("open when returning to dian", isOn: $quickCatchOnReturnEnabled)
                    .tint(Theme.accent)
                if quickCatchOnReturnEnabled {
                    HStack {
                        Text("re-prompt after")
                        Spacer()
                        Text(repromptSeconds < 1 ? "always" : "\(Int(repromptSeconds))s")
                            .monospacedDigit()
                            .foregroundStyle(Theme.accent)
                    }
                    Slider(value: $repromptSeconds, in: 0...120, step: 5)
                        .tint(Theme.accent)
                }

                NavigationLink {
                    QuickCatchSwipeSettingsView()
                } label: {
                    LabeledContent("launch screen swipes", value: quickCatchSwipeSummary)
                }
                #endif
            } header: {
                Text("quick catch")
            } footer: {
                #if os(iOS)
                Text("new captures begin as \(vault.settings.quickCatchDefaultKind.rawValue)s. " + (quickCatchOnReturnEnabled
                     ? "if you leave dian for longer than this, quick catch reopens when you return. its edge swipes can jump into the journal. the action button always keeps working."
                     : "normal app opening goes straight back to your journal. the action button still opens quick catch, with the same edge swipes."))
                #else
                Text("every fresh capture starts with this bullet. you can still change it while writing.")
                #endif
            }
        }
        .formStyle(.grouped)
    }

    private var quickCatchSwipeSummary: String {
        let shortcuts = [
            vault.settings.quickCatchSwipeTop,
            vault.settings.quickCatchSwipeBottom,
            vault.settings.quickCatchSwipeLeft,
            vault.settings.quickCatchSwipeRight
        ]
        let count = shortcuts.filter { $0.kind != .none }.count
        return count == 0 ? "off" : "\(count) set"
    }
}

private struct RitualsSettingsPage: View {
    @Environment(VaultStore.self) private var vault

    var body: some View {
        @Bindable var vault = vault

        Form {
            Section {
                Toggle("morning brief", isOn: $vault.settings.openingEnabled)
                    .tint(Theme.accent)
            } header: {
                Text("opening the day")
            } footer: {
                Text("the first time you reach the journal each day, from 4 am: what's due today, what's still open this week, what's coming up, and which projects are running.")
            }

            Section {
                Toggle("evening review", isOn: $vault.settings.reviewEnabled)
                    .tint(Theme.accent)
                if vault.settings.reviewEnabled {
                    NavigationLink {
                        ReviewScheduleView()
                    } label: {
                        LabeledContent("prompt times", value: reviewSummary)
                    }
                }
            } header: {
                Text("closing the day")
            } footer: {
                Text("a prompt to write your reflection, sum the day up in a sentence, and check off habits. you can set a different hour for each day of the week. a day lasts until 4 am here, so 1 am on monday is monday night.")
            }

            Section {
                Toggle("rewrite to migrate", isOn: $vault.settings.requiresRewriteToMigrate)
                    .tint(Theme.accent)
            } header: {
                Text("migration")
            } footer: {
                Text(vault.settings.requiresRewriteToMigrate
                     ? "moving a task means writing it out again by hand — in your own words, not word-for-word. anything not worth writing again wasn't worth doing."
                     : "tasks move with a tap. faster, but the filter is gone.")
            }
        }
        .formStyle(.grouped)
    }

    private var reviewSummary: String {
        let minutes = vault.settings.reviewMinuteByWeekday.filter { $0 >= 0 }
        guard let first = minutes.first else { return "off" }
        return minutes.allSatisfy { $0 == first }
            ? DateKey.time(first)
            : "varies"
    }
}

private struct CalendarSettingsPage: View {
    @Environment(VaultStore.self) private var vault
    @State private var calendarStatus: String?

    var body: some View {
        @Bindable var vault = vault

        Form {
            Section {
                Toggle("show events by default", isOn: $vault.settings.calendarShowsEvents)
                    .tint(Theme.accent)
                Toggle("show tasks by default", isOn: $vault.settings.calendarShowsTasks)
                    .tint(Theme.accent)
                Stepper("day summary: \(vault.settings.historyCharacterCap) characters",
                        value: $vault.settings.historyCharacterCap, in: 100...600, step: 20)
            } header: {
                Text("calendar & history")
            } footer: {
                Text("roughly three sentences. an english word averages about 4.7 characters, so 300 is around 50 words.")
            }

            Section {
                Toggle("apple calendar", isOn: $vault.settings.appleCalendarEnabled)
                    .tint(Theme.accent)
                if vault.settings.appleCalendarEnabled {
                    NavigationLink {
                        AppleCalendarFilterSettingsView()
                    } label: {
                        LabeledContent("calendar filters", value: appleCalendarFilterSummary)
                    }
                }
                Toggle("reminders", isOn: $vault.settings.appleRemindersEnabled)
                    .tint(Theme.accent)
                if let calendarStatus {
                    Text(calendarStatus)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }
            } header: {
                Text("apple apps")
            } footer: {
                Text("reads events and reminders into dian's calendar and task lists. they stay owned by apple's apps. dian adds to them only when you copy something there yourself.")
            }
        }
        .formStyle(.grouped)
        .onChange(of: vault.settings.appleCalendarEnabled) { _, on in
            if on { requestAppleAccess(reminders: false) }
        }
        .onChange(of: vault.settings.appleRemindersEnabled) { _, on in
            if on { requestAppleAccess(reminders: true) }
        }
    }

    private var appleCalendarFilterSummary: String {
        var parts: [String] = []
        let excluded = vault.settings.excludedAppleCalendarIDs.count
        if excluded > 0 { parts.append("\(excluded) hidden") }
        if !vault.settings.appleCalendarShowsRepeatingEvents { parts.append("repeats hidden") }
        return parts.isEmpty ? "all events" : parts.joined(separator: " · ")
    }

    private func requestAppleAccess(reminders: Bool) {
        AppleCalendarBridge.shared.requestAccess(reminders: reminders) { granted in
            if !granted {
                if reminders {
                    vault.settings.appleRemindersEnabled = false
                } else {
                    vault.settings.appleCalendarEnabled = false
                }
                calendarStatus = "access denied. grant it in the settings app to turn this on."
            } else {
                calendarStatus = nil
            }
        }
    }
}

private struct NotificationSettingsPage: View {
    @Environment(VaultStore.self) private var vault

    var body: some View {
        @Bindable var vault = vault

        Form {
            Section {
                Toggle("daily summary", isOn: $vault.settings.dailySummaryNotificationEnabled)
                    .tint(Theme.accent)
                if vault.settings.dailySummaryNotificationEnabled {
                    DatePicker("summary time",
                               selection: dailySummaryTimeBinding,
                               displayedComponents: .hourAndMinute)
                }
                Toggle("timed tasks and events", isOn: $vault.settings.timedNotificationsEnabled)
                    .tint(Theme.accent)
                if vault.settings.timedNotificationsEnabled {
                    Stepper("warn \(vault.settings.timedNotificationLeadMinutes) minutes before",
                            value: $vault.settings.timedNotificationLeadMinutes,
                            in: 0...120, step: 5)
                    Toggle("also notify at the start time",
                           isOn: $vault.settings.timedNotificationsAtTime)
                        .tint(Theme.accent)
                }
            } header: {
                Text("notifications")
            } footer: {
                Text("the daily summary omits zero counts. a timed task or event can override these defaults in its own details.")
            }
        }
        .formStyle(.grouped)
    }

    private var dailySummaryTimeBinding: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: vault.settings.dailySummaryNotificationMinute / 60,
                                      minute: vault.settings.dailySummaryNotificationMinute % 60,
                                      second: 0,
                                      of: Date()) ?? Date()
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                vault.settings.dailySummaryNotificationMinute =
                    (components.hour ?? 0) * 60 + (components.minute ?? 0)
            }
        )
    }
}

private struct SyncDataSettingsPage: View {
    @Environment(VaultStore.self) private var vault
    @Environment(CloudSyncStatus.self) private var sync
    @Environment(LocalBackupService.self) private var localBackups

    @AppStorage("localBackupCadence") private var localBackupCadence = LocalBackupCadence.off.rawValue

    @State private var exportURL: URL?
    @State private var showExporter = false
    @State private var exportStatus: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("iCloud", value: sync.label)
                LabeledContent("database", value: sync.environmentLabel)
                LabeledContent("this build", value: VaultFormat.writerBuild)
                LabeledContent("vault format", value: "\(VaultFormat.current)")
                if sync.pendingChangeCount > 0 {
                    LabeledContent("waiting to upload", value: "\(sync.pendingChangeCount)")
                }
                if let last = sync.lastSyncedAt {
                    LabeledContent("last synced") {
                        Text(last, style: .relative)
                    }
                }
                if !vault.conflictCopies.isEmpty || !vault.resolvedConflictCopies.isEmpty {
                    NavigationLink {
                        ConflictCopiesView()
                    } label: {
                        LabeledContent("conflict review",
                                       value: vault.conflictCopies.isEmpty ? "history" : "\(vault.conflictCopies.count) pending")
                    }
                }
                if let detail = sync.detail {
                    Text(detail)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }
                Button {
                    sync.requestSync()
                } label: {
                    Label("sync now", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(sync.phase == .syncing || sync.phase == .starting)
            } header: {
                Text("sync")
            } footer: {
                Text("your private iCloud database carries the same markdown vault between iPhone and mac. local files remain available offline. sync now checks every file, not only recent changes.")
            }

            Section {
                LabeledContent("markdown files", value: "\(vault.fileCount)")
                Button {
                    exportVault()
                } label: {
                    Label("export a copy", systemImage: "square.and.arrow.up")
                }
                if let exportStatus {
                    Text(exportStatus)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                        .textSelection(.enabled)
                }
            } header: {
                Text("the vault")
            } footer: {
                Text("dian keeps your journal as markdown in a folder it owns, so nothing outside the app can break it. exporting hands you a copy to keep — the original stays here.")
            }

            Section {
                Picker("save a device copy", selection: $localBackupCadence) {
                    ForEach(LocalBackupCadence.allCases) { cadence in
                        Text(cadence.label).tag(cadence.rawValue)
                    }
                }
                if localBackups.isSaving {
                    LabeledContent("last copy") { ProgressView().controlSize(.small) }
                } else if let last = localBackups.lastBackupAt {
                    LabeledContent("last copy") { Text(last, style: .relative) }
                } else if localBackupCadence != LocalBackupCadence.off.rawValue {
                    LabeledContent("last copy", value: "not yet")
                }
                if let error = localBackups.errorMessage {
                    Text("couldn't save a local copy: \(error)")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }
            } header: {
                Text("device backup")
            } footer: {
                Text("keeps up to 12 rolling copies on this device, outside the synced vault. a copy is only made while dian is open and active.")
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showExporter) {
            if let exportURL { ShareSheet(items: [exportURL]) }
        }
    }

    private func exportVault() {
        do {
            let stagedCopy = try vault.exportCopy()
            #if os(macOS)
            guard let destination = try exportOnMac(stagedCopy) else { return }
            exportStatus = "exported to \(destination.path)"
            NSWorkspace.shared.activateFileViewerSelecting([destination])
            #else
            exportURL = stagedCopy
            showExporter = true
            exportStatus = nil
            #endif
            Haptics.success()
        } catch {
            exportStatus = "couldn't export: \(error.localizedDescription)"
        }
    }

    #if os(macOS)
    /// The app sandbox can only write outside its container after the user
    /// chooses a destination. Put a uniquely named vault folder inside it.
    private func exportOnMac(_ stagedCopy: URL) throws -> URL? {
        let panel = NSOpenPanel()
        panel.title = "export a copy of your dian vault"
        panel.message = "choose where dian should place the exported markdown folder."
        panel.prompt = "export"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let parent = panel.url else { return nil }

        let fm = FileManager.default
        let baseName = stagedCopy.lastPathComponent
        var destination = parent.appendingPathComponent(baseName, isDirectory: true)
        var suffix = 2
        while fm.fileExists(atPath: destination.path) {
            destination = parent.appendingPathComponent("\(baseName)-\(suffix)",
                                                        isDirectory: true)
            suffix += 1
        }
        try fm.copyItem(at: stagedCopy, to: destination)
        return destination
    }
    #endif
}

private struct LookSettingsPage: View {
    @AppStorage("accentChoice") private var accentChoice: String = AccentChoice.crimson.rawValue

    private let swatchColumns = [GridItem(.adaptive(minimum: 56), spacing: 16)]

    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: swatchColumns, spacing: 16) {
                    ForEach(AccentChoice.allCases) { choice in
                        swatch(for: choice)
                    }
                }
                .padding(.vertical, 6)
            } header: {
                Text("accent colour")
            } footer: {
                Text("used sparingly for active elements and highlights. default is crimson.")
            }
        }
        .formStyle(.grouped)
    }

    private func swatch(for choice: AccentChoice) -> some View {
        let selected = accentChoice == choice.rawValue
        return Button {
            Haptics.tap()
            accentChoice = choice.rawValue
        } label: {
            VStack(spacing: 6) {
                Circle()
                    .fill(choice.color)
                    .frame(width: 42, height: 42)
                    .overlay(Circle().strokeBorder(Theme.ink, lineWidth: selected ? 3 : 0))
                    .overlay(
                        Image(systemName: "checkmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .opacity(selected ? 1 : 0)
                    )
                Text(choice.label)
                    .font(Theme.label(.caption2))
                    .foregroundStyle(selected ? Theme.ink : Theme.faintInk)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// EventKit filtering stays explicit: a calendar can be hidden wholesale, and
/// recurring schedules can be hidden without dismissing four classes every day.
struct AppleCalendarFilterSettingsView: View {
    @Environment(VaultStore.self) private var vault
    @State private var bridge = AppleCalendarBridge.shared

    var body: some View {
        @Bindable var vault = vault

        List {
            Section {
                Toggle("show repeating events",
                       isOn: $vault.settings.appleCalendarShowsRepeatingEvents)
                    .tint(Theme.accent)
            } footer: {
                Text("turn this off to hide every repeating apple calendar event, including school schedules. one-time events still appear.")
            }

            Section("calendars") {
                if !bridge.hasCalendarAccess {
                    Text("turn on apple calendar access first.")
                        .foregroundStyle(Theme.faintInk)
                } else if bridge.eventCalendars.isEmpty {
                    Text("no calendars are available.")
                        .foregroundStyle(Theme.faintInk)
                } else {
                    ForEach(bridge.eventCalendars) { calendar in
                        Toggle(isOn: calendarBinding(calendar.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(calendar.title)
                                    .foregroundStyle(Theme.ink)
                                Text(calendar.source)
                                    .font(Theme.label(.caption2))
                                    .foregroundStyle(Theme.faintInk)
                            }
                        }
                        .tint(Theme.accent)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.paper)
        .navigationTitle("calendar filters")
        .dianInlineTitle()
        .onChange(of: vault.settings.excludedAppleCalendarIDs) { _, _ in refresh() }
        .onChange(of: vault.settings.appleCalendarShowsRepeatingEvents) { _, _ in refresh() }
    }

    private func calendarBinding(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !vault.settings.excludedAppleCalendarIDs.contains(id) },
            set: { included in
                if included {
                    vault.settings.excludedAppleCalendarIDs.removeAll { $0 == id }
                } else if !vault.settings.excludedAppleCalendarIDs.contains(id) {
                    vault.settings.excludedAppleCalendarIDs.append(id)
                }
            }
        )
    }

    private func refresh() {
        bridge.refresh(settings: vault.settings, force: true)
    }
}

// MARK: - Launch Quick Catch swipes

private extension LaunchQuickCatchShortcut.Kind {
    var label: String {
        switch self {
        case .none: return "nothing"
        case .today: return "today"
        case .quickCatch: return "quick catch tab"
        case .search: return "search"
        case .weeklyLog: return "this week"
        case .monthlyLog: return "monthly log"
        case .futureLog: return "future log"
        case .project: return "a project"
        case .note: return "a note"
        }
    }
}

struct QuickCatchSwipeSettingsView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(NoteLockService.self) private var noteLock

    private enum Edge: CaseIterable, Identifiable {
        case top, bottom, left, right

        var id: String { label }
        var label: String {
            switch self {
            case .top: return "from top edge"
            case .bottom: return "from bottom edge"
            case .left: return "from left edge"
            case .right: return "from right edge"
            }
        }
        var hint: String {
            switch self {
            case .top: return "swipe down from the top edge."
            case .bottom: return "swipe up from the bottom edge."
            case .left: return "swipe right from the left edge."
            case .right: return "swipe left from the right edge."
            }
        }
        var keyPath: WritableKeyPath<VaultSettings, LaunchQuickCatchShortcut> {
            switch self {
            case .top: return \VaultSettings.quickCatchSwipeTop
            case .bottom: return \VaultSettings.quickCatchSwipeBottom
            case .left: return \VaultSettings.quickCatchSwipeLeft
            case .right: return \VaultSettings.quickCatchSwipeRight
            }
        }
    }

    private var projects: [LongTask] {
        vault.longTasks
            .filter { !$0.isArchived }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var notes: [NoteDoc] {
        vault.visibleNotes(vault.notes, unlocked: noteLock.isUnlocked).sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    private var projectOptions: [SearchableSelectionOption] {
        projects.map {
            SearchableSelectionOption(id: $0.id, title: $0.title, subtitle: $0.spanLabel)
        }
    }

    var body: some View {
        Form {
            ForEach(Edge.allCases) { edge in
                Section {
                    Picker("open", selection: kindBinding(for: edge)) {
                        ForEach(LaunchQuickCatchShortcut.Kind.allCases) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }

                    switch shortcut(for: edge).kind {
                    case .project:
                        SearchableSelectionField(
                            label: "project",
                            selection: targetBinding(for: edge),
                            options: projectOptions,
                            emptyLabel: "choose a project…",
                            searchPrompt: "search projects"
                        )
                    case .note:
                        NoteLibrarySelectionField(
                            label: "note",
                            selection: targetBinding(for: edge),
                            notes: notes,
                            unavailableSelectionLabel: shortcut(for: edge).target.map {
                                vault.isLocked(notePath: $0) && !noteLock.isUnlocked
                                    ? "locked note"
                                    : "missing note"
                            } ?? "missing note"
                        )
                    default:
                        EmptyView()
                    }
                } header: {
                    Text(edge.label)
                } footer: {
                    Text(edge.hint)
                }
            }
        }
        .dianSettingsScroll()
        .navigationTitle("quick catch swipes")
        .dianInlineTitle()
    }

    private func shortcut(for edge: Edge) -> LaunchQuickCatchShortcut {
        vault.settings[keyPath: edge.keyPath]
    }

    private func setShortcut(_ shortcut: LaunchQuickCatchShortcut, for edge: Edge) {
        vault.settings[keyPath: edge.keyPath] = shortcut
    }

    private func kindBinding(for edge: Edge) -> Binding<LaunchQuickCatchShortcut.Kind> {
        Binding(
            get: { shortcut(for: edge).kind },
            set: { kind in
                var shortcut = shortcut(for: edge)
                if shortcut.kind != kind { shortcut.target = nil }
                shortcut.kind = kind
                setShortcut(shortcut, for: edge)
            }
        )
    }

    private func targetBinding(for edge: Edge) -> Binding<String?> {
        Binding(
            get: { shortcut(for: edge).target },
            set: { target in
                var shortcut = shortcut(for: edge)
                shortcut.target = target
                setShortcut(shortcut, for: edge)
            }
        )
    }
}

// MARK: - Sync conflicts

struct ConflictCopiesView: View {
    @Environment(VaultStore.self) private var vault

    var body: some View {
        Group {
            if vault.conflictCopies.isEmpty && vault.resolvedConflictCopies.isEmpty {
                ContentUnavailableView {
                    Label("no sync conflicts", systemImage: "checkmark.circle")
                } description: {
                    Text("dian has not needed to preserve an alternate version.")
                }
                    .padding(24)
            } else {
                List {
                    Section {
                        Label {
                            Text("when two devices change the same writing before syncing, dian keeps one version active and saves the other here. review the differences, keep the current version, or recover the alternate as a separate note.")
                                .font(Theme.label(.caption))
                                .foregroundStyle(Theme.faintInk)
                        } icon: {
                            Image(systemName: "arrow.triangle.branch")
                                .foregroundStyle(Theme.accent)
                        }
                    }

                    Section("needs review") {
                        ForEach(vault.conflictCopies) { copy in
                            NavigationLink {
                                ConflictCopyDetailView(copy: copy)
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Image(systemName: "doc.on.doc")
                                        .foregroundStyle(Theme.accent)
                                        .frame(width: 22, height: 22)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(displayName(copy.originalPath))
                                            .font(Theme.label(.subheadline))
                                            .foregroundStyle(Theme.ink)
                                            .lineLimit(2)
                                        Text(copy.originalPath)
                                            .font(Theme.label(.caption2))
                                            .foregroundStyle(Theme.faintInk)
                                            .lineLimit(2)
                                        Text("alternate version preserved \(copy.createdAt.formatted(.relative(presentation: .named)).lowercased())")
                                            .font(Theme.label(.caption2))
                                            .foregroundStyle(Theme.accent)
                                    }
                                }
                                .padding(.vertical, 5)
                            }
                        }
                    }
                    if !vault.resolvedConflictCopies.isEmpty {
                        Section("resolved history · original versions") {
                            ForEach(vault.resolvedConflictCopies) { archived in
                                NavigationLink {
                                    ScrollView {
                                        VStack(alignment: .leading, spacing: 16) {
                                            Text(archived.originalPath).font(Theme.label(.headline))
                                            Text("original version saved before applying a merge. share or copy any writing you want to recover.")
                                            if let text = vault.conflictText(for: archived) {
                                                ShareLink("share saved version", item: text)
                                                Text(text).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                                            }
                                        }.padding(24)
                                    }.navigationTitle("saved original")
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(displayName(archived.originalPath))
                                        Text(URL(fileURLWithPath: archived.path).lastPathComponent.hasPrefix("current-")
                                             ? "current before merge" : "alternate before merge")
                                            .font(Theme.label(.caption))
                                        Text(archived.createdAt.formatted(date: .abbreviated, time: .shortened).lowercased())
                                            .font(Theme.label(.caption2))
                                    }
                                }
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(Theme.paper)
        .navigationTitle("sync conflicts")
        .dianInlineTitle()
    }

    private func displayName(_ path: String) -> String {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }
}

private struct ConflictCopyDetailView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    let copy: VaultConflictCopy

    private enum Version: String, CaseIterable, Identifiable {
        case changes = "differences"
        case current = "current"
        case preserved = "alternate"
        var id: String { rawValue }
    }

    @State private var currentText: String?
    @State private var preservedText: String?
    @State private var selected: Version = .changes
    @State private var confirmsKeep = false
    @State private var error: String?
    @State private var recovered: NoteDoc?
    @State private var showsMerge = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(copy.originalPath)
                    .font(Theme.label(.headline))
                    .textSelection(.enabled)
                Text("alternate saved \(copy.createdAt.formatted(date: .abbreviated, time: .shortened).lowercased())")
                    .font(Theme.label(.caption))
                    .foregroundStyle(Theme.faintInk)

                if let recovered {
                    Label("recovered in notes → recovered", systemImage: "checkmark.circle")
                    Text("the current journal is unchanged. the alternate version is saved as ‘\(recovered.title)’ and this conflict is resolved.")
                    Button("open recovered note") {
                        dismiss()
                        navigator.open(recovered.ref)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Text("merge selected settings or writing into the original file, keep current, or recover the alternate as a separate note.")
                        .font(Theme.label(.caption))
                    if currentText == nil {
                        Label("The original file is missing. Recover the alternate to keep its contents.", systemImage: "doc.badge.exclamationmark")
                    }
                    Picker("show", selection: $selected) {
                        ForEach(Version.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if let preservedText {
                        if selected == .changes {
                            differences(ConflictReview(current: currentText, preserved: preservedText))
                        } else {
                            textCard(selected == .current ? "current journal" : "saved alternate",
                                     text: selected == .current ? currentText ?? "file missing" : preservedText)
                            ShareLink(item: selected == .current ? currentText ?? "" : preservedText) {
                                Label("share this version", systemImage: "square.and.arrow.up")
                            }
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            Button("choose changes to merge…") { showsMerge = true }
                                .buttonStyle(.borderedProminent)
                            Button("recover alternate as a note") { resolve(recover: true) }
                                .buttonStyle(.borderedProminent)
                            Button("keep current · resolve conflict") { confirmsKeep = true }
                                .buttonStyle(.bordered)
                                .disabled(currentText == nil)
                            Text("recovery saves the complete alternate file in notes → recovered before removing this conflict copy. you can then copy any writing you want into the original.")
                                .font(Theme.label(.caption2))
                                .foregroundStyle(Theme.faintInk)
                        }
                    } else {
                        Text("the alternate could not be read. reload to try again; no files have been removed.")
                    }
                    if let error {
                        Text(error).foregroundStyle(Theme.accent)
                    }
                    Button("reload versions") { reload() }
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(24)
        }
        .background(Theme.paper)
        .navigationTitle("review conflict")
        .dianInlineTitle()
        .task(id: copy.id) { reload() }
        .sheet(isPresented: $showsMerge) {
            if let preservedText {
                ConflictMergeEditor(copy: copy, current: currentText, alternate: preservedText) {
                    showsMerge = false
                    dismiss()
                }
            }
        }
        .confirmationDialog("keep the current version?", isPresented: $confirmsKeep,
                            titleVisibility: .visible) {
            Button("keep current and remove alternate", role: .destructive) { resolve(recover: false) }
            Button("cancel", role: .cancel) {}
        } message: {
            Text("the current file stays as it is. the saved alternate is removed from every synced device. recover it as a note first if you want to keep any of its writing.")
        }
    }

    private func differences(_ review: ConflictReview) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if review.identical {
                Label("both versions are identical. keeping current safely clears this duplicate.", systemImage: "equal.circle")
            } else if review.currentOnly.isEmpty && review.preservedOnly.isEmpty {
                Text("both versions contain the same lines in a different order. use the full-version tabs to compare their arrangement.")
            } else {
                Text("lines that differ; unchanged lines are hidden. counts include blank lines and markdown metadata.")
                    .font(Theme.label(.caption))
                    .foregroundStyle(Theme.faintInk)
                textCard("only in current · \(review.currentOnly.count) lines",
                         text: review.currentOnly.isEmpty ? "no unique lines" : review.currentOnly.joined(separator: "\n"))
                textCard("only in alternate · \(review.preservedOnly.count) lines",
                         text: review.preservedOnly.isEmpty ? "no unique lines" : review.preservedOnly.joined(separator: "\n"))
            }
        }
    }

    private func textCard(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(Theme.label(.subheadline))
            Text(text)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func reload() {
        vault.flush()
        currentText = vault.currentText(for: copy)
        preservedText = vault.conflictText(for: copy)
        error = nil
    }

    private func resolve(recover: Bool) {
        guard let preservedText else { return }
        do {
            recovered = try vault.resolveConflict(copy, expectedCurrent: currentText,
                                                   expectedPreserved: preservedText, recover: recover)
            if !recover { dismiss() }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Review schedule

/// The hour the day-closing prompt appears, per weekday.
struct ReviewScheduleView: View {
    @Environment(VaultStore.self) private var vault

    private var weekdayNames: [String] {
        Calendar.current.standaloneWeekdaySymbols
    }

    var body: some View {
        Form {
            ForEach(0..<7, id: \.self) { index in
                let minute = vault.settings.reviewMinuteByWeekday[safe: index] ?? -1
                Section {
                    Toggle("prompt me", isOn: Binding(
                        get: { minute >= 0 },
                        set: { on in setMinute(on ? 21 * 60 : -1, at: index) }
                    ))
                    .tint(Theme.accent)

                    if minute >= 0 {
                        DatePicker("at", selection: Binding(
                            get: {
                                Calendar.current.date(bySettingHour: minute / 60,
                                                      minute: minute % 60,
                                                      second: 0, of: Date()) ?? Date()
                            },
                            set: { newDate in
                                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                                setMinute((comps.hour ?? 21) * 60 + (comps.minute ?? 0), at: index)
                            }
                        ), displayedComponents: .hourAndMinute)
                    }
                } header: {
                    Text(weekdayNames[safe: index] ?? "")
                }
            }
        }
        .dianSettingsScroll()
        .navigationTitle("review times")
        .dianInlineTitle()
    }

    private func setMinute(_ minute: Int, at index: Int) {
        var minutes = vault.settings.reviewMinuteByWeekday
        guard minutes.indices.contains(index) else { return }
        minutes[index] = minute
        vault.settings.reviewMinuteByWeekday = minutes
    }
}

// MARK: - Locked notes

/// Choosing how the lock works, and seeing everything that's behind it in one
/// place — a list of locks you can't review is a list you stop trusting.
struct NotesLockSettingsView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(NoteLockService.self) private var lock

    @State private var showPasscodeSetup = false
    @State private var showTurnOffWarning = false

    var body: some View {
        @Bindable var vault = vault

        Form {
            Section {
                Picker("unlock with", selection: $vault.settings.notesLockMethod) {
                    ForEach(NoteLockMethod.allCases) { method in
                        Text(method.label).tag(method)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("unlock with")
            } footer: {
                Text(methodFooter)
            }

            if vault.settings.notesLockMethod.needsStoredPasscode {
                Section {
                    Button {
                        showPasscodeSetup = true
                    } label: {
                        Label(lock.hasPasscode ? "change the code" : "set a code",
                              systemImage: "key")
                    }
                    if lock.hasPasscode {
                        Button(role: .destructive) {
                            showTurnOffWarning = true
                        } label: {
                            Label("forget the code", systemImage: "trash")
                        }
                    }
                } header: {
                    Text("dian passcode")
                } footer: {
                    Text(lock.hasPasscode
                         ? "stored as a hash on this device only, so it never travels in a backup — and can't be recovered if you forget it."
                         : "set one before locking anything, or you'll have no way back in.")
                }
            }

            Section {
                Toggle("lock the whole notes tab", isOn: $vault.settings.notesLockWholeTab)
                    .tint(Theme.accent)
                    .disabled(!canLock)
            } footer: {
                Text(canLock
                     ? "everything in notes, including anything you add later. individual folder and note locks still apply on top and stay set if you turn this off."
                     : "set a dian passcode first.")
            }

            if !vault.settings.lockedFolders.isEmpty {
                Section("locked folders") {
                    ForEach(vault.settings.lockedFolders, id: \.self) { folder in
                        HStack {
                            Label(folder, systemImage: "folder")
                                .font(Theme.label(.subheadline))
                            Spacer()
                            Button("unlock") { vault.setLocked(false, folder: folder) }
                                .font(Theme.label(.caption))
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
            }

            if !lockedNotes.isEmpty {
                Section {
                    ForEach(lockedNotes) { note in
                        HStack {
                            Label(note.title, systemImage: "doc.text")
                                .font(Theme.label(.subheadline))
                            Spacer()
                            Button("unlock") { vault.setLocked(false, note: note) }
                                .font(Theme.label(.caption))
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.accent)
                        }
                    }
                } header: {
                    Text("locked notes")
                } footer: {
                    Text("lock a note or folder from its own menu in notes.")
                }
            }

            if !vault.strandedFolderLocks.isEmpty {
                Section {
                    ForEach(vault.strandedFolderLocks, id: \.self) { folder in
                        HStack {
                            Text(folder).font(Theme.label(.subheadline))
                            Spacer()
                            Button("forget") { vault.setLocked(false, folder: folder) }
                                .font(Theme.label(.caption))
                                .buttonStyle(.plain)
                                .foregroundStyle(Theme.accent)
                        }
                    }
                } header: {
                    Text("locks with nothing behind them")
                } footer: {
                    Text("these folders are gone. the locks do no harm, but they don't do anything either.")
                }
            }
        }
        .dianSettingsScroll()
        .navigationTitle(SettingsGroup.notesLock.title)
        .dianInlineTitle()
        .sheet(isPresented: $showPasscodeSetup) { PasscodeSetupSheet() }
        .alert("forget the code?", isPresented: $showTurnOffWarning) {
            Button("forget it", role: .destructive) { forgetPasscode() }
            Button("keep it", role: .cancel) {}
        } message: {
            Text("anything locked stays locked, and without a code the only way in is a method that doesn't need one. nothing is deleted.")
        }
    }

    private var lockedNotes: [NoteDoc] {
        vault.notes.filter(\.isLocked).sorted(by: NoteDoc.naturalOrder)
    }

    /// Don't let someone lock themselves out: a method needing a code they
    /// haven't set has no way back in.
    private var canLock: Bool {
        !vault.settings.notesLockMethod.needsStoredPasscode || lock.hasPasscode
    }

    private var methodFooter: String {
        var text = vault.settings.notesLockMethod.blurb
        if vault.settings.notesLockMethod.usesBiometrics, !NoteLockService.biometricsAvailable {
            text += "\n\nthis device has no biometrics set up, so it'll go straight to the fallback."
        }
        return text
    }

    private func forgetPasscode() {
        lock.clearPasscode()
        // Leaving the user on a method whose only key has just been thrown away
        // would lock them out of their own notes.
        if vault.settings.notesLockMethod.needsStoredPasscode {
            vault.settings.notesLockMethod = .device
        }
        Haptics.soft()
    }
}

// MARK: - Share sheet

#if os(iOS)
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: items.compactMap { $0 as? URL },
                                       asCopy: true)
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
#elseif os(macOS)
struct ShareSheet: View {
    let items: [Any]
    var body: some View {
        VStack(spacing: 12) {
            Text("your vault copy is at:")
                .font(Theme.label(.footnote))
            if let url = items.first as? URL {
                Text(url.path)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)

                HStack {
                    ShareLink(item: url) {
                        Label("share", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } label: {
                        Label("show in finder", systemImage: "folder")
                    }
                }
            }
        }
        .padding(24)
    }
}
#else
struct ShareSheet: View {
    let items: [Any]
    var body: some View { EmptyView() }
}
#endif

// macOS Form is a layout container rather than an automatically scrolling
// list. Give every Settings form an explicit viewport while preserving the
// native iOS Form behaviour.
private extension View {
    @ViewBuilder
    func dianSettingsScroll() -> some View {
        #if os(macOS)
        ScrollView {
            self
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity, alignment: .top)
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
        }
        #else
        self
        #endif
    }
}
