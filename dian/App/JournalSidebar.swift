//
//  JournalSidebar.swift
//  dian
//
//  What the Mac's sidebar and the iPad's share: the header, the library rows
//  and the keyboard shortcuts. Each platform draws its own journal rows, the
//  Mac by hand and the iPad with the system's tab bar.
//

import SwiftUI

// MARK: - The library

extension Navigator {
    private var activePath: [Route] {
        switch tab {
        case .today: return todayPath
        case .log:   return logPath
        case .inbox: return inboxPath
        case .notes: return notesPath
        case .index: return indexPath
        }
    }

    /// Library destinations act as sidebar sections even while their detail
    /// stack grows, but only on the stack their row opens them in: Habits
    /// pushed from a Today header is still Today. Everything else belongs to
    /// its main journal section.
    var openLibraryRoute: Route? {
        guard let root = activePath.first else { return nil }
        let home: AppTab
        switch root {
        case .search, .projects, .areas, .habits: home = .index
        case .futureLog:                          home = .log
        case .overdue, .history:                  home = .today
        #if os(macOS)
        case .page(let ref) where ref.kind == .month: home = .log
        #endif
        default:                                  return nil
        }
        return tab == home ? root : nil
    }

    func openLibrary(_ route: Route, in tab: AppTab) {
        self.tab = tab
        popToRoot(tab)
        push(route)
    }

    #if os(macOS)
    /// The calendar is the top of the month's page.
    var isCalendarOpen: Bool {
        if case .page = openLibraryRoute { return true }
        return false
    }

    func openCalendar() { openLibrary(.page(.month(Date())), in: .log) }
    #endif

    func openSearch() {
        tab = .index
        indexPath = [.search]
    }
}

struct LibrarySidebarSection: View {
    /// After a row opened its page.
    var onOpen: () -> Void = {}

    @Environment(Navigator.self) private var navigator

    var body: some View {
        SidebarSection("library") {
            SidebarRow(title: "search", symbol: "magnifyingglass", shortcut: "⇧⌘F",
                       isSelected: navigator.openLibraryRoute == .search) {
                navigator.openSearch()
                onOpen()
            }
            OverdueSidebarRow(isSelected: navigator.openLibraryRoute == .overdue) {
                navigator.openLibrary(.overdue, in: .today)
                onOpen()
            }
            #if os(macOS)
            SidebarRow(title: "calendar", symbol: "calendar.day.timeline.left",
                       isSelected: navigator.isCalendarOpen) {
                navigator.openCalendar()
                onOpen()
            }
            #endif
            row("future log", "calendar.badge.clock", .futureLog, in: .log)
            row("projects", "flag", .projects, in: .index)
            row("areas", "square.grid.2x2", .areas, in: .index)
            row("habits", "slider.horizontal.3", .habits, in: .index)
            row("history", "clock.arrow.circlepath", .history, in: .today)
        }
    }

    private func row(_ title: String, _ symbol: String, _ route: Route, in tab: AppTab) -> some View {
        SidebarRow(title: title, symbol: symbol,
                   isSelected: navigator.openLibraryRoute == route) {
            navigator.openLibrary(route, in: tab)
            onOpen()
        }
    }
}

// MARK: - Pieces

struct SidebarHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("dian")
                .font(.system(.title, design: .serif).weight(.semibold))
                .foregroundStyle(Theme.ink)
            Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)).lowercased())
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SidebarSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
                .padding(.horizontal, 8)

            VStack(spacing: 3) { content }
        }
    }
}

/// The library's Overdue row, with the whole pile's count, uncapped; the row
/// stays at zero. Its own view, so the vault scan behind the count re-runs
/// only here, not for the whole shell.
private struct OverdueSidebarRow: View {
    let isSelected: Bool
    let action: () -> Void
    @Environment(VaultStore.self) private var vault

    var body: some View {
        SidebarRow(title: "overdue",
                      symbol: "exclamationmark.circle",
                      count: MacLibraryRules.overdueCount(vault.overdueEntries().count),
                      isSelected: isSelected,
                      action: action)
    }
}

struct SidebarRow: View {
    let title: String
    let symbol: String
    var shortcut: String?
    /// A live count in the shortcut slot (Overdue's); nil shows nothing.
    var count: Int?
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    // On an iPad these rows sit under the system's own tab rows, so they take
    // their type and a finger's height.
    #if os(iOS)
    private static let minHeight: CGFloat = 44
    private static let symbolWidth: CGFloat = 18
    private static let symbolFont = Font.body
    private static let titleFont = Font.body
    private static let showsShortcuts = false
    #else
    private static let minHeight: CGFloat = 0
    private static let symbolWidth: CGFloat = 18
    private static let symbolFont = Font.system(size: 13, weight: .medium)
    private static let titleFont = Theme.label(.subheadline)
    private static let showsShortcuts = true
    #endif

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(Self.symbolFont)
                    .foregroundStyle(isSelected ? Theme.accent : Theme.faintInk)
                    .frame(width: Self.symbolWidth)

                Text(title)
                    .font(Self.titleFont)
                    .foregroundStyle(Theme.ink)

                Spacer(minLength: 8)

                if let count {
                    Text("\(count)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.faintInk)
                        .fixedSize()
                } else if let shortcut, Self.showsShortcuts {
                    Text(shortcut)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.faintInk.opacity(0.75))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(minHeight: Self.minHeight)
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

// MARK: - Keyboard shortcuts

/// The journal's keyboard shortcuts: the Mac's menu, and an iPad with a
/// keyboard.
struct JournalCommands: Commands {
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
                navigator.openSearch()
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
