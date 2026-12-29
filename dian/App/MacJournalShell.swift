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

    /// The opening screen can't cover the toolbar, so it lends it its colour.
    var toolbarColor = Theme.paper

    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            ZStack {
                Theme.paper.ignoresSafeArea()

                VStack(spacing: 0) {
                    SidebarHeader()
                        .padding(.horizontal, 18)
                        .padding(.top, 18)
                        .padding(.bottom, 14)
                    Rectangle().fill(Theme.hairline).frame(height: 1)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            SidebarSection("journal") {
                                ForEach(Array(AppTab.allCases.enumerated()), id: \.element.id) { index, tab in
                                    SidebarRow(
                                        title: tab.label,
                                        symbol: tab.symbolName,
                                        shortcut: "⌘\(index + 1)",
                                        isSelected: navigator.tab == tab && navigator.openLibraryRoute == nil
                                    ) {
                                        select(tab)
                                    }
                                }
                            }

                            LibrarySidebarSection()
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
        .toolbarBackground(toolbarColor, for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .frame(minWidth: 780, minHeight: 560)
        .tint(Theme.accent)
        // The passcode sheet is still raised in one place. Several detail
        // routes can remain alive behind the split view just as they can in tabs.
        .passcodePrompt()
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

#endif
