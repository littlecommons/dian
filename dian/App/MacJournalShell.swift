//
//  MacJournalShell.swift
//  dian
//
//  The Mac is the same journal, not a stretched phone. Its persistent sidebar
//  replaces the five-tab bar while each section keeps the same independent
//  navigation path as iOS.
//

#if os(macOS)

import SwiftUI

struct MacJournalShell: View {
    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            ZStack {
                Theme.paper.ignoresSafeArea()

                VStack(spacing: 0) {
                    sidebarHeader
                    Rectangle().fill(Theme.hairline).frame(height: 1)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            sidebarSection("journal") {
                                ForEach(Array(AppTab.allCases.enumerated()), id: \.element.id) { index, tab in
                                    MacSidebarRow(
                                        title: tab.label,
                                        symbol: tab.symbolName,
                                        shortcut: "⌘\(index + 1)",
                                        isSelected: navigator.tab == tab && selectedLibraryRoute == nil
                                    ) {
                                        select(tab)
                                    }
                                }
                            }

                            sidebarSection("library") {
                                MacSidebarRow(title: "search",
                                              symbol: "magnifyingglass",
                                              shortcut: "⇧⌘F",
                                              isSelected: selectedLibraryRoute == .search,
                                              action: openSearch)
                                MacOverdueSidebarRow(isSelected: selectedLibraryRoute == .overdue) {
                                    open(.overdue, in: .today)
                                }
                                MacSidebarRow(title: "future log",
                                              symbol: "calendar.badge.clock",
                                              isSelected: selectedLibraryRoute == .futureLog) {
                                    open(.futureLog, in: .log)
                                }
                                MacSidebarRow(title: "projects",
                                              symbol: "flag",
                                              isSelected: selectedLibraryRoute == .projects) {
                                    open(.projects, in: .index)
                                }
                                MacSidebarRow(title: "areas",
                                              symbol: "square.grid.2x2",
                                              isSelected: selectedLibraryRoute == .areas) {
                                    open(.areas, in: .index)
                                }
                                MacSidebarRow(title: "habits",
                                              symbol: "slider.horizontal.3",
                                              isSelected: selectedLibraryRoute == .habits) {
                                    open(.habits, in: .index)
                                }
                                MacSidebarRow(title: "history",
                                              symbol: "clock.arrow.circlepath",
                                              isSelected: selectedLibraryRoute == .history) {
                                    open(.history, in: .today)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 18)
                    }

                    Rectangle().fill(Theme.hairline).frame(height: 1)
                    sidebarFooter
                }
            }
            .overlay(alignment: .trailing) {
                Rectangle().fill(Theme.hairline).frame(width: 1)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 280)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.paper)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbarBackground(Theme.paper, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .frame(minWidth: 780, minHeight: 560)
        .tint(Theme.accent)
        // The passcode sheet is still raised in one place. Several detail
        // routes can remain alive behind the split view just as they can in tabs.
        .passcodePrompt()
    }

    private var activePath: [Route] {
        switch navigator.tab {
        case .today: return navigator.todayPath
        case .log:   return navigator.logPath
        case .inbox: return navigator.inboxPath
        case .notes: return navigator.notesPath
        case .index: return navigator.indexPath
        }
    }

    /// Library destinations act as sidebar sections even while their detail
    /// stack grows, but only on the stack their row opens them in: Habits
    /// pushed from a Today header is still Today. Everything else belongs to
    /// its main journal section.
    private var selectedLibraryRoute: Route? {
        guard let root = activePath.first else { return nil }
        let home: AppTab
        switch root {
        case .search, .projects, .areas, .habits: home = .index
        case .futureLog:                          home = .log
        case .overdue, .history:                  home = .today
        default:                                  return nil
        }
        return navigator.tab == home ? root : nil
    }

    private var sidebarHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("dian")
                .font(.system(.title, design: .serif).weight(.semibold))
                .foregroundStyle(Theme.ink)
            Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)).lowercased())
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 4) {
            MacSettingsLink().fixedSize(horizontal: true, vertical: false)
            Text("\(vault.fileCount) files")
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
                .padding(.horizontal, 8)
            SyncBacklogLine(insets: EdgeInsets(top: 4, leading: 8, bottom: 0, trailing: 8))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.paper)
    }

    private func sidebarSection<Content: View>(_ title: String,
                                               @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.lowercased())
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
                .padding(.horizontal, 8)

            VStack(spacing: 3) { content() }
        }
    }

    @ViewBuilder
    private var detail: some View {
        @Bindable var navigator = navigator

        switch navigator.tab {
        case .today:
            NavigationStack(path: $navigator.todayPath) {
                DayView(isRoot: true)
                    .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
            }
        case .log:
            NavigationStack(path: $navigator.logPath) {
                WeekPageView(isRoot: true)
                    .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
            }
        case .inbox:
            NavigationStack(path: $navigator.inboxPath) {
                QuickCatchTabView()
                    .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
            }
        case .notes:
            NavigationStack(path: $navigator.notesPath) {
                NotesFolderView(folder: "")
                    .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
            }
        case .index:
            NavigationStack(path: $navigator.indexPath) {
                IndexView()
                    .navigationDestination(for: Route.self) { RouteDestination(route: $0) }
            }
        }
    }

    private func select(_ tab: AppTab) {
        if navigator.tab == tab {
            navigator.popToRoot(tab)
            if tab == .today { navigator.focusedDay = Date() }
        } else {
            navigator.tab = tab
        }
    }

    private func open(_ route: Route, in tab: AppTab) {
        navigator.tab = tab
        navigator.popToRoot(tab)
        navigator.push(route)
    }

    private func openSearch() {
        navigator.tab = .index
        navigator.indexPath = [.search]
    }
}

/// The library's Overdue row, with the whole pile's count, uncapped; the row
/// stays at zero. Its own view, so the vault scan behind the count re-runs
/// only here, not for the whole shell.
private struct MacOverdueSidebarRow: View {
    let isSelected: Bool
    let action: () -> Void
    @Environment(VaultStore.self) private var vault

    var body: some View {
        MacSidebarRow(title: "overdue",
                      symbol: "exclamationmark.circle",
                      count: MacLibraryRules.overdueCount(vault.overdueEntries().count),
                      isSelected: isSelected,
                      action: action)
    }
}

private struct MacSidebarRow: View {
    let title: String
    let symbol: String
    var shortcut: String?
    /// A live count in the shortcut slot (Overdue's); nil shows nothing.
    var count: Int?
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? Theme.accent : Theme.faintInk)
                    .frame(width: 18)

                Text(title)
                    .font(Theme.label(.subheadline))
                    .foregroundStyle(Theme.ink)

                Spacer(minLength: 8)

                if let count {
                    Text("\(count)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.faintInk)
                        .fixedSize()
                } else if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.faintInk.opacity(0.75))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Theme.surface : Theme.ink.opacity(isHovered ? 0.035 : 0))
            )
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 2, height: 18)
                    .padding(.leading, 1)
                    .opacity(isSelected ? 1 : 0)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct MacSettingsLink: View {
    @State private var isHovered = false

    var body: some View {
        SettingsLink {
            Label("settings", systemImage: "gearshape")
                .font(Theme.label(.caption))
                .foregroundStyle(Theme.faintInk)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.ink.opacity(isHovered ? 0.035 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
        }
    }
}

/// Desktop shortcuts stay next to the desktop shell rather than leaking into
/// the touch-first navigation code.
struct DianMacCommands: Commands {
    let navigator: Navigator
    let vault: VaultStore

    var body: some Commands {
        CommandMenu("journal") {
            // "Add to …" says what happens and where it lands; ⌘G is left
            // free for Find Next (D11).
            Button(MacLibraryRules.addToTodayTitle) {
                LaunchRoute.shared.requestQuickCatch(destination: .day(Date()))
            }
            .keyboardShortcut("n", modifiers: .command)

            Button(MacLibraryRules.addToCaughtTitle) {
                LaunchRoute.shared.requestQuickCatch()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            // ⌘N stays with capture; a note has its own command (§5.5).
            Button(MacLibraryRules.newNoteTitle) {
                navigator.createNoteInNotes(vault)
            }
            .keyboardShortcut("n", modifiers: [.command, .option])

            Divider()

            Button("today") { select(.today, clearingPath: true) }
                .keyboardShortcut("1", modifiers: .command)
            Button("log") { select(.log) }
                .keyboardShortcut("2", modifiers: .command)
            Button("quick catch") { select(.inbox, clearingPath: true) }
                .keyboardShortcut("3", modifiers: .command)
            Button("notes") { select(.notes) }
                .keyboardShortcut("4", modifiers: .command)
            Button("index") { select(.index) }
                .keyboardShortcut("5", modifiers: .command)

            Divider()

            Button("search everything") {
                navigator.tab = .index
                navigator.indexPath = [.search]
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
        }
    }

    private func select(_ tab: AppTab, clearingPath: Bool = false) {
        if tab == .today {
            navigator.goToToday()
        } else {
            navigator.tab = tab
            if clearingPath { navigator.popToRoot(tab) }
        }
    }
}

#endif
