//
//  EntryViews.swift
//  dian
//
//  Rendering and editing a single bullet.
//

import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - Bullet glyph

struct BulletGlyph: View {
    let kind: EntryKind
    let state: EntryState
    var signifiers: Set<Signifier> = []
    var size: CGFloat = 15

    var body: some View {
        HStack(spacing: 3) {
            // Signifiers sit to the left of the bullet, as in the book.
            if !signifiers.isEmpty {
                HStack(spacing: 1) {
                    ForEach(Signifier.allCases.filter { signifiers.contains($0) }) { sig in
                        Image(systemName: sig.symbolName)
                            .font(.system(size: size * 0.62, weight: .bold))
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            glyph
                .frame(width: size + 4, alignment: .center)
        }
    }

    @ViewBuilder
    private var glyph: some View {
        switch (kind, state) {
        case (_, .done):
            Image(systemName: "xmark")
                .font(.system(size: size * 0.85, weight: .semibold))
                .foregroundStyle(Theme.faintInk)
        case (_, .migrated):
            Image(systemName: "chevron.right")
                .font(.system(size: size * 0.85, weight: .semibold))
                .foregroundStyle(Theme.faintInk)
        case (_, .scheduled):
            Image(systemName: "chevron.left")
                .font(.system(size: size * 0.85, weight: .semibold))
                .foregroundStyle(Theme.faintInk)
        case (_, .irrelevant):
            Image(systemName: "minus")
                .font(.system(size: size * 0.9, weight: .bold))
                .foregroundStyle(Theme.faintInk)
        case (.task, _):
            Circle()
                .fill(Theme.ink)
                .frame(width: size * 0.5, height: size * 0.5)
        case (.event, _):
            Circle()
                .strokeBorder(Theme.ink, lineWidth: 1.5)
                .frame(width: size * 0.72, height: size * 0.72)
        case (.note, _):
            Rectangle()
                .fill(Theme.faintInk)
                .frame(width: size * 0.72, height: 1.5)
        }
    }
}

// MARK: - Entry row

/// Where a row is shown. An overdue row says how late it is in place of its
/// due chip and keeps its two answers, `»` and `–`, visible (spec 5.3).
enum EntryRowContext {
    case page
    case overdue
}

/// The only entry row in the app. Every list renders it, so a tap, the
/// glyph, the swipes and the menu mean the same thing everywhere.
struct EntryRow: View {
    let entry: Entry
    /// Shown but not lived-in here — rendered faintly with a "lives in" chip.
    var isVisiting: Bool = false
    var showsDate: Bool = false
    var context: EntryRowContext = .page

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(UndoCenter.self) private var undoCenter: UndoCenter?
    @Environment(\.entrySheets) private var entrySheets
    @Environment(\.entryPageLinksAllowed) private var pageLinksAllowed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Only used where no surface hosts the sheets (`entrySheetHost`).
    @State private var detailEntry: Entry?
    @State private var migratingEntry: Entry?
    @State private var isHovered = false
    @State private var glyphHovered = false
    @State private var showDeleteConfirmation = false
    @State private var swipeOffset: CGFloat = 0
    /// A Button can still receive the release that ends a simultaneous drag.
    /// Keep the row — glyph included — inert briefly after *any* drag began
    /// so a cancelled swipe or ordinary vertical scroll never masquerades as
    /// a tap, and can never tick a task.
    @State private var suppressTap = false
    /// "overdue · migrate it first", for a moment after a refused glyph tap.
    @State private var showsOverdueHint = false
    @State private var hintTask: Task<Void, Never>?

    private var isStruck: Bool { entry.state == .done || entry.state == .irrelevant }
    private var isTombstone: Bool { EntryActions.isTombstone(entry) }
    private var canComplete: Bool { vault.canComplete(entry) }
    private var options: [EntryActionOption] {
        EntryActions.actions(for: entry, canComplete: canComplete)
    }
    private var glyphAction: GlyphAction {
        EntryActions.glyphAction(for: entry, canComplete: canComplete)
    }

    /// Where this entry went, if it's a migration tombstone.
    private var movedDestination: PageRef? {
        guard isTombstone else { return nil }
        let last = vault.migrationHistory(for: entry).last ?? entry
        return last.migratedTo ?? last.home
    }

    /// Apple Calendar / Reminders items are mirrored in — dian shows them but
    /// doesn't own them. Tombstones aren't editable either: the live copy is
    /// somewhere else, and editing a dead line would be editing nothing.
    private var isEditable: Bool { !entry.isExternal && !isTombstone }

    var body: some View {
        swipeableRow
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .opacity(isVisiting ? 0.72 : 1)
            .onHover { isHovered = $0 }
            // Rows live in plain stacks rather than Lists. The custom gesture above
            // restores the direct iPhone actions while the context menu keeps the
            // complete action set available without a gesture.
            .contextMenu { rowActions }
            .sheet(item: $detailEntry) { shown in
                EntryDetailSheet(entry: shown)
                    .entrySheetEnvironment(vault: vault, navigator: navigator,
                                           undoCenter: undoCenter,
                                           pageLinksAllowed: pageLinksAllowed)
                    .dianMacSheetFrame()
            }
            .sheet(item: $migratingEntry) { moving in
                MigrationSheet(entry: moving)
                    .entrySheetEnvironment(vault: vault, navigator: navigator,
                                           undoCenter: undoCenter,
                                           pageLinksAllowed: pageLinksAllowed)
                    .dianMacSheetFrame()
            }
            .confirmationDialog("delete this entry?", isPresented: $showDeleteConfirmation,
                                titleVisibility: .visible) {
                Button("delete", role: .destructive) {
                    vault.delete(entry)
                    Haptics.soft()
                }
                Button("cancel", role: .cancel) {}
            } message: {
                Text("this also removes its migration trail. this cannot be undone.")
            }
            .onDisappear { hintTask?.cancel() }
    }

    private var swipeableRow: some View {
        ZStack {
            #if os(iOS)
            swipeActionBackground
            #endif

            entryRowContent
                // Entry rows live inside the recessed card surface. `paper` is
                // true black in dark mode, which made the moving row look like
                // an unrelated black rectangle while its action was exposed.
                .background(Theme.surface)
                .offset(x: swipeOffset)
        }
        .clipped()
        #if os(iOS)
        // This UIKit-backed recognizer refuses vertical pans before it begins,
        // leaving the surrounding ScrollView fully in charge of scrolling.
        // A SwiftUI DragGesture on every row made long day lists feel sticky.
        .gesture(HorizontalRowSwipeGesture(
            changed: handleSwipeChange,
            ended: handleSwipeEnd
        ))
        #endif
    }

    private var entryRowContent: some View {
        HStack(alignment: .center, spacing: 8) {
            glyphButton

            Button(action: openDetails) {
                rowContent
            }
            .buttonStyle(.plain)
            // Mirrored Apple items are read-only here — they're owned elsewhere.
            .disabled(entry.isExternal)
            .accessibilityLabel(spokenSummary)
            .accessibilityHint(entry.isExternal ? "" : "opens details")
            .accessibilityActions {
                ForEach(options.filter(\.isEnabled)) { option in
                    Button(option.action.title) { perform(option.action) }
                }
                if !entry.isExternal {
                    Button("details") { openDetails() }
                }
            }

            if isOverdueRow {
                overdueAnswers
            } else {
                #if os(macOS)
                macQuickActions
                #endif
            }
        }
        .contentShape(Rectangle())
    }

    private var isOverdueRow: Bool { context == .overdue && isEditable }

    private var overdueLine: String {
        EntryActions.overdueLine(days: vault.daysOverdue(entry), from: entry.home)
    }

    /// Bring it forward (the full rewrite) or let it go. Drawn as small
    /// circles, hit as 44 pt targets; on Mac they replace the hover Migrate.
    private var overdueAnswers: some View {
        HStack(spacing: 4) {
            overdueAnswer(symbol: EntryAction.migrate.symbolName, weight: .semibold,
                          tint: Theme.accent, fill: Theme.accent.opacity(0.1),
                          label: "migrate") { perform(.migrate) }
            overdueAnswer(symbol: EntryAction.strike.symbolName, weight: .bold,
                          tint: Theme.faintInk, fill: Theme.ink.opacity(0.06),
                          label: "strike") { perform(.strike) }
            #if os(macOS)
            Menu {
                rowActions
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.faintInk)
                    .frame(width: 28, height: 26)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("more actions")
            #endif
        }
        .fixedSize()
    }

    private func overdueAnswer(symbol: String, weight: Font.Weight, tint: Color,
                               fill: Color, label: String,
                               action: @escaping () -> Void) -> some View {
        Button {
            guard !suppressTap else { return }
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: weight))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(Circle().fill(fill))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: The glyph

    /// 44 pt at the leading edge. A task's glyph ticks it off or reopens it;
    /// everything else opens details like the row. It never changes type.
    private var glyphButton: some View {
        Button(action: glyphTapped) {
            BulletGlyph(kind: entry.kind, state: entry.state, signifiers: entry.signifiers)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: entry.state)
                .frame(width: 44, height: 44)
                .background(
                    Circle()
                        .stroke(Theme.hairline, lineWidth: 1)
                        .frame(width: 32, height: 32)
                        .opacity(glyphHovered && glyphAction != .none ? 1 : 0)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(glyphAction == .none)
        .onHover { glyphHovered = $0 }
        .accessibilityLabel(glyphSpokenLabel)
    }

    private var glyphSpokenLabel: String {
        switch glyphAction {
        case .complete:      return "mark done"
        case .reopen:        return "reopen"
        case .refuseOverdue: return "overdue, migrate it first"
        case .openDetails, .openLiveCopy, .none:
            return "\(entry.kind.label) details"
        }
    }

    private func glyphTapped() {
        guard !suppressTap else { return }
        switch glyphAction {
        case .complete:      perform(.done)
        case .reopen:        perform(.reopen)
        case .refuseOverdue: refuseCompletion()
        case .openDetails, .openLiveCopy: openDetails()
        case .none:          break
        }
    }

    /// The store refuses an overdue completion whatever the UI does; this
    /// just says so where the tap landed.
    private func refuseCompletion() {
        Haptics.soft()
        hintTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showsOverdueHint = true }
        AccessibilityNotification.Announcement("overdue. migrate it first.").post()
        hintTask = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showsOverdueHint = false }
        }
    }

    // MARK: Actions

    /// Every surface — glyph, swipe, menu, VoiceOver, Mac hover — ends here.
    private func perform(_ action: EntryAction) {
        switch action {
        case .done:
            guard let record = vault.performUndoable(.done, on: entry) else {
                refuseCompletion()
                return
            }
            Haptics.success()
            undoCenter?.offer(record)
        case .reopen, .restore:
            vault.setState(.open, for: entry)
            Haptics.tap()
        case .migrate:
            Haptics.tap()
            if let entrySheets { entrySheets.migrating = entry } else { migratingEntry = entry }
        case .strike:
            guard let record = vault.performUndoable(.struck, on: entry) else { return }
            Haptics.soft()
            undoCenter?.offer(record)
        }
    }

    /// A row tap always opens details, on every screen. A tombstone opens its
    /// newest live copy's details; nothing here navigates (spec D7).
    private func openDetails() {
        guard !suppressTap, !entry.isExternal else { return }
        Haptics.tap()
        let shown = isTombstone ? (vault.liveEntry(following: entry) ?? entry) : entry
        if let entrySheets { entrySheets.details = shown } else { detailEntry = shown }
    }

    #if os(iOS)
    private var leadingSwipeAction: EntryAction? {
        EntryActions.leadingSwipe(for: entry, canComplete: canComplete)
    }

    private var canSwipeLeft: Bool {
        EntryActions.trailingSwipe(for: entry, canComplete: canComplete) != nil
    }

    private func handleSwipeChange(_ horizontal: CGFloat) {
        suppressTap = true
        let directionIsAllowed = (horizontal > 0 && leadingSwipeAction != nil)
            || (horizontal < 0 && canSwipeLeft)
        swipeOffset = directionIsAllowed
            ? max(-104, min(104, horizontal))
            : 0
    }

    private func handleSwipeEnd(_ projected: CGFloat) {
        let direction = swipeOffset
        let projectionContinuesDirection = projected.sign == direction.sign
        let shouldAct = direction != 0
            && (abs(direction) >= 68
                || (projectionContinuesDirection && abs(projected) >= 150))

        releaseTapSuppression()

        guard shouldAct else {
            withAnimation(.easeOut(duration: 0.16)) { swipeOffset = 0 }
            return
        }

        // Clear the offset before mutating the row or presenting a sheet.
        swipeOffset = 0
        if direction > 0 {
            if let action = leadingSwipeAction { perform(action) }
        } else if canSwipeLeft {
            perform(.migrate)
        }
    }

    @ViewBuilder
    private var swipeActionBackground: some View {
        ZStack {
            HStack {
                if let action = leadingSwipeAction {
                    swipeLabel(action.title, symbol: action.symbolName,
                               foreground: Theme.paper)
                }
                Spacer(minLength: 0)
            }
            .opacity(swipeOffset > 0 ? swipeProgress : 0)

            HStack {
                Spacer(minLength: 0)
                swipeLabel(EntryAction.migrate.title, symbol: EntryAction.migrate.symbolName,
                           foreground: Theme.ink)
            }
            .opacity(swipeOffset < 0 ? swipeProgress : 0)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(swipeBackground)
        .allowsHitTesting(false)
    }

    private var swipeProgress: CGFloat {
        min(1, abs(swipeOffset) / 68)
    }

    private var swipeBackground: Color {
        if swipeOffset > 0 { return Theme.accent.opacity(0.92 * swipeProgress) }
        if swipeOffset < 0 { return Theme.accent.opacity(0.14 * swipeProgress) }
        return .clear
    }

    private func swipeLabel(_ title: String, symbol: String,
                            foreground: Color) -> some View {
        Label(title, systemImage: symbol)
            .font(Theme.label(.caption))
            .foregroundStyle(foreground)
    }

    private func releaseTapSuppression() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            suppressTap = false
        }
    }
    #endif

    private var rowContent: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(isStruck || entry.state == .migrated ? Theme.faintInk : Theme.ink)
                    .strikethrough(isStruck, color: Theme.faintInk)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: entry.state)
                    .multilineTextAlignment(.leading)

                if showsOverdueHint {
                    // Replaces the second line for a moment; the rule, said once.
                    Text(EntryActions.overdueHint)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.accent)
                        .transition(.opacity)
                } else if isOverdueRow {
                    Text(overdueLine)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.accent)
                        .multilineTextAlignment(.leading)
                }
                if !showsOverdueHint || isOverdueRow {
                    if !entry.detail.isEmpty {
                        Text(entry.detail)
                            .font(Theme.label(.caption))
                            .foregroundStyle(Theme.faintInk)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }

                    chips
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// One VoiceOver element: "Call the bank, task, due Monday 2 November".
    private var spokenSummary: String {
        var parts = [entry.title, entry.kind.label.lowercased()]
        switch entry.state {
        case .done:       parts.append("done")
        case .irrelevant: parts.append("struck")
        case .migrated, .scheduled:
            if let to = movedDestination { parts.append("moved to \(to.title)") }
        default: break
        }
        if entry.kind == .task, let due = entry.due {
            parts.append("due \(DateRowRules.spokenDay(due))")
        } else if entry.kind == .event, let date = entry.date {
            parts.append("on \(DateRowRules.spokenDay(date))")
        }
        if let time = entry.timeLabel { parts.append(time) }
        if isOverdueRow { parts.append(overdueLine) }
        if entry.isExternal { parts.append("from apple") }
        return parts.joined(separator: ", ")
    }

    #if os(macOS)
    /// Desktop rows keep their common actions visible. The glyph is the
    /// Done / Reopen button now (spec D8); Migrate and `…` stay on hover.
    private var macQuickActions: some View {
        HStack(spacing: 5) {
            if options.contains(where: { $0.action == .migrate }) {
                macAction(EntryAction.migrate.title, symbol: EntryAction.migrate.symbolName) {
                    perform(.migrate)
                }
                .help("migrate to another day")
            }

            if isEditable || isTombstone {
                Menu {
                    rowActions
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.faintInk)
                        .frame(width: 28, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Theme.ink.opacity(isHovered ? 0.07 : 0.035))
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("more actions")
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .opacity(isHovered ? 1 : 0.78)
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    private func macAction(
        _ title: String,
        symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(Theme.label(.caption))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.ink.opacity(isHovered ? 0.09 : 0.05))
                )
        }
        .buttonStyle(.plain)
    }
    #endif

    /// The complete action set, in the same order everywhere: Done (or
    /// Reopen / Restore) · Migrate · Strike · Details · Delete. An overdue
    /// task shows Done disabled, so the rule is visible.
    @ViewBuilder
    private var rowActions: some View {
        if isEditable {
            ForEach(options) { option in
                Button {
                    perform(option.action)
                } label: {
                    Label(option.menuTitle, systemImage: option.action.symbolName)
                }
                .disabled(!option.isEnabled)
            }

            Button { openDetails() } label: { Label("details", systemImage: "info.circle") }

            Button(role: .destructive) {
                showDeleteConfirmation = true
            } label: { Label("delete", systemImage: "trash") }
        } else if isTombstone {
            Button { openDetails() } label: { Label("details", systemImage: "info.circle") }
        }
    }

    // MARK: Metadata chips

    @ViewBuilder
    private var chips: some View {
        let items = chipItems
        if !items.isEmpty {
            HStack(spacing: 6) {
                ForEach(items, id: \.text) { chip in
                    HStack(spacing: 3) {
                        if let symbol = chip.symbol {
                            Image(systemName: symbol).font(.system(size: 8, weight: .semibold))
                        }
                        Text(chip.text)
                    }
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(chip.emphasised ? Theme.accent : Theme.faintInk)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(chip.emphasised
                                       ? Theme.accent.opacity(0.12)
                                       : Theme.ink.opacity(0.06))
                    )
                }
            }
        }
    }

    private struct Chip {
        var text: String
        var symbol: String?
        var emphasised: Bool = false
    }

    private var chipItems: [Chip] {
        var chips: [Chip] = []

        if showsDate, let date = entry.date {
            chips.append(Chip(text: date.formatted(.dateTime.day().month(.abbreviated)).lowercased(),
                              symbol: "calendar"))
        }
        if entry.state == .done, let completedOn = entry.completedOn {
            chips.append(Chip(text: "done " + completedOn.formatted(.dateTime.day().month(.abbreviated)).lowercased(),
                              symbol: "checkmark"))
        }
        if let time = entry.timeLabel {
            chips.append(Chip(text: time, symbol: "clock"))
        }
        if entry.kind == .task, let alarmMinute = entry.alarmMinute {
            chips.append(Chip(text: DateKey.time(alarmMinute),
                              symbol: "alarm.fill",
                              emphasised: true))
        }
        // An overdue row's accent line already says it (the same fact once).
        if let due = entry.due, !isOverdueRow {
            // A ranged task must keep its final deadline explicit even if
            // another date happens to be shown alongside it.
            let duplicatesShownDate = entry.notBefore == nil && showsDate && entry.date.map {
                Calendar.current.isDate($0, inSameDayAs: due)
            } == true
            if !duplicatesShownDate {
                chips.append(Chip(text: due.formatted(.dateTime.day().month(.abbreviated)).lowercased(),
                                  symbol: "flag",
                                  emphasised: entry.isOverdue))
            }
        }
        if let importance = entry.importance {
            chips.append(Chip(text: "i\(importance)", emphasised: importance >= 8))
        }
        if let flexibility = entry.flexibility {
            chips.append(Chip(text: "f\(flexibility)"))
        }
        if let projectId = entry.projectId, let task = vault.longTask(id: projectId) {
            chips.append(Chip(text: task.title, symbol: "flag"))
        }
        if entry.state == .migrated || entry.state == .scheduled, let to = movedDestination {
            chips.append(Chip(text: "now in \(to.shortTitle)",
                              symbol: entry.state == .scheduled ? "chevron.left" : "chevron.right",
                              emphasised: true))
        }
        if entry.isExternal {
            chips.append(Chip(text: "apple", symbol: "applelogo"))
        } else if isVisiting {
            chips.append(Chip(text: "lives in \(entry.home.shortTitle)", symbol: "house"))
        }
        return chips
    }
}

#if os(iOS)
/// A row pan that only begins when the user's intent is clearly horizontal.
/// It cooperates with the ScrollView's recognizer and refuses vertical drags.
private struct HorizontalRowSwipeGesture: UIGestureRecognizerRepresentable {
    var changed: (CGFloat) -> Void
    var ended: (CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * 1.25
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Only cooperate with vertical content scrolling. In particular,
            // navigation's back pan must not move the whole screen with a row.
            guard let scroll = otherGestureRecognizer.view as? UIScrollView else { return false }
            return otherGestureRecognizer === scroll.panGestureRecognizer
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard otherGestureRecognizer is UIPanGestureRecognizer,
                  !(otherGestureRecognizer.view is UIScrollView),
                  let rowView = gestureRecognizer.view,
                  let otherView = otherGestureRecognizer.view else { return false }
            // Ancestor navigation pans wait for the row's horizontal intent.
            // Vertical drags still fail shouldBegin and scroll normally.
            return rowView !== otherView && rowView.isDescendant(of: otherView)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.minimumNumberOfTouches = 1
        recognizer.maximumNumberOfTouches = 1
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(
        _ recognizer: UIPanGestureRecognizer,
        context: Context
    ) {
        let translation = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began, .changed:
            changed(translation)
        case .ended:
            // UIKit does not expose SwiftUI's predictedEndTranslation. A short
            // velocity projection preserves the intentional quick-flick action.
            let velocity = recognizer.velocity(in: recognizer.view).x
            ended(translation + velocity * 0.18)
        case .cancelled, .failed:
            changed(0)
            ended(0)
        default:
            break
        }
    }
}
#endif

// MARK: - Rating pips (importance / flexibility, 1–10)

struct RatingPips: View {
    let label: String
    @Binding var value: Int?
    var tint: Color = Theme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label.lowercased())
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
                Spacer()
                if let value {
                    Text("\(value)/10")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(tint)
                    Button {
                        Haptics.tap()
                        self.value = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.faintInk)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("unrated")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }
            }

            HStack(spacing: 4) {
                ForEach(1...10, id: \.self) { pip in
                    let filled = (value ?? 0) >= pip
                    Button {
                        Haptics.tap()
                        value = (value == pip) ? nil : pip
                    } label: {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(filled ? tint : Theme.ink.opacity(0.1))
                            .frame(height: 20)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Entry details

extension EnvironmentValues {
    /// False inside the opening ritual: nothing in it may move the journal
    /// underneath, so details hide `go to its page ›` and history links.
    @Entry var entryPageLinksAllowed: Bool = true
    /// How a page link leaves the sheets it's in (capture's Search closes
    /// itself and capture, draft-aware). nil: details close, then navigate.
    @Entry var entryPageLeave: EntryPageLeave? = nil
}

/// Where a surface presents entry details and a row's migration sheet. A
/// row's own sheet would close the moment the row leaves its list — Done
/// moves a row from the live list to the closed one, a caught pile filters
/// done entries out — and spec 5.4 says Done keeps details open. So the
/// journal, the Mac shell and the ritual each host the sheets once, above
/// every list, and rows ask them to present.
@Observable
final class EntrySheetPresenter {
    var details: Entry?
    var migrating: Entry?
}

extension EnvironmentValues {
    @Entry var entrySheets: EntrySheetPresenter? = nil
}

private struct EntrySheetHost: ViewModifier {
    @State private var presenter = EntrySheetPresenter()
    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(UndoCenter.self) private var undoCenter: UndoCenter?
    @Environment(\.entryPageLinksAllowed) private var pageLinksAllowed

    func body(content: Content) -> some View {
        @Bindable var presenter = presenter
        content
            .environment(\.entrySheets, presenter)
            .sheet(item: $presenter.details) { entry in
                EntryDetailSheet(entry: entry)
                    .entrySheetEnvironment(vault: vault, navigator: navigator,
                                           undoCenter: undoCenter,
                                           pageLinksAllowed: pageLinksAllowed)
                    .dianMacSheetFrame()
            }
            .sheet(item: $presenter.migrating) { entry in
                MigrationSheet(entry: entry)
                    .entrySheetEnvironment(vault: vault, navigator: navigator,
                                           undoCenter: undoCenter,
                                           pageLinksAllowed: pageLinksAllowed)
                    .dianMacSheetFrame()
            }
    }
}

extension View {
    /// Host entry details and migration for every row underneath.
    func entrySheetHost() -> some View { modifier(EntrySheetHost()) }

    /// Everything an entry sheet reads, passed on explicitly: the
    /// UIKit-on-Mac presentation bridge doesn't reliably carry Observation
    /// environments into a sheet, and a sheet over the ritual must keep
    /// knowing it can't move the journal underneath.
    func entrySheetEnvironment(vault: VaultStore, navigator: Navigator,
                               undoCenter: UndoCenter?, pageLinksAllowed: Bool) -> some View {
        self
            .environment(vault)
            .environment(navigator)
            .environment(undoCenter)
            .environment(\.entryPageLinksAllowed, pageLinksAllowed)
    }
}

/// A container's way of leaving for a page. Compared by identity so the
/// environment doesn't invalidate every reader on each update.
struct EntryPageLeave: Equatable {
    let id: UUID
    let open: (PageRef) -> Void

    static func == (lhs: EntryPageLeave, rhs: EntryPageLeave) -> Bool { lhs.id == rhs.id }
}

/// Details in their own sheet. Migrate pushes inside it, so a page never
/// stacks a second sheet for the rewrite (spec 5.5).
struct EntryDetailSheet: View {
    let entry: Entry
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            // `dismiss` is taken here, outside the stack, so the pushed
            // migration's Move it / Strike close the whole sheet.
            EntryDetailContent(entry: entry, showsClose: true, onClose: { dismiss() })
        }
        .tint(Theme.accent)
        .keyboardDone()
    }
}

/// One entry's details: the entry, its actions, when, project, more and
/// history (spec 5.4). Everything applies as you go; there is no Save and no
/// Cancel, only Close (D5). Shown in `EntryDetailSheet`, or pushed inside
/// capture's Search sheet.
struct EntryDetailContent: View {
    let showsClose: Bool
    let onClose: () -> Void

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(UndoCenter.self) private var undoCenter: UndoCenter?
    @Environment(\.entryPageLinksAllowed) private var pageLinksAllowed
    @Environment(\.entryPageLeave) private var pageLeave
    @Environment(\.scenePhase) private var scenePhase

    @State private var draft: Entry
    @State private var migrating = false
    @State private var projectWarning: String?
    @State private var exportMessage: String?
    @State private var confirmsDelete = false
    @FocusState private var focus: Field?

    private enum Field { case title, detail }

    init(entry: Entry, showsClose: Bool = true, onClose: @escaping () -> Void) {
        _draft = State(initialValue: entry)
        self.showsClose = showsClose
        self.onClose = onClose
    }

    /// The stored entry, while it is still the live copy. nil once it has
    /// been migrated or deleted underneath (here or on another device).
    private var stored: Entry? {
        guard let stored = vault.entry(id: draft.id),
              !EntryActions.isTombstone(stored) else { return nil }
        return stored
    }

    private var isGone: Bool { stored == nil }
    private var canComplete: Bool { stored.map { vault.canComplete($0) } ?? false }
    private var options: [EntryActionOption] {
        EntryActions.actions(for: draft, canComplete: canComplete)
    }
    private var isOverdueTask: Bool {
        !isGone && draft.kind == .task && draft.state == .open && !canComplete
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    entryBlock
                    actionsBlock
                    whenBlock
                    if draft.kind == .task { projectBlock }
                    moreBlock
                    if history.count > 1 { historyBlock }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .navigationTitle(draft.kind.label)
        .dianInlineTitle()
        .toolbar { toolbarContent }
        .navigationDestination(isPresented: $migrating) {
            if let stored {
                MigrationSheet(entry: stored, presentation: .pushed(onFinish: onClose))
            }
        }
        .onAppear(perform: refreshFromStore)
        .onChange(of: draft) { old, new in
            // Text waits for editing to end; everything else applies now.
            if Self.withoutText(old) != Self.withoutText(new) { writeFields(from: old, to: new) }
        }
        // A change from another device, or the undo bar, shows here at once.
        .onChange(of: stored) { _, _ in mergeFromStore() }
        .onChange(of: draft.title) { old, new in
            switch OneLineTitleEdit.interpret(old: old, new: new) {
            case .unchanged: break
            case .returnKey(let typed):
                draft.title = typed
                focus = nil
            case .flattened(let flat):
                draft.title = flat
            }
        }
        .onChange(of: focus) { old, new in
            if old != nil, old != new { writeText(restoringEmptyTitle: true) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { writeText() }
        }
        .onDisappear { writeText() }
        .confirmationDialog("delete this entry?", isPresented: $confirmsDelete,
                            titleVisibility: .visible) {
            Button("delete", role: .destructive) {
                if let stored { vault.delete(stored) }
                Haptics.soft()
                onClose()
            }
            Button("cancel", role: .cancel) {}
        } message: {
            Text("this also removes its migration trail. this cannot be undone.")
        }
        .alert("apple", isPresented: Binding(
            get: { exportMessage != nil },
            set: { if !$0 { exportMessage = nil } }
        )) {
            Button("ok", role: .cancel) {}
        } message: {
            Text(exportMessage ?? "")
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if showsClose {
            ToolbarItem(placement: .cancellationAction) {
                // Not "Done": in dian, Done means ticking off.
                Button("close", action: close)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button(action: exportToApple) {
                    Label(draft.kind == .event ? "copy to apple calendar" : "copy to reminders",
                          systemImage: "square.and.arrow.up")
                }
                Divider()
                Button(role: .destructive) {
                    confirmsDelete = true
                } label: {
                    Label("delete…", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .disabled(isGone)
            .accessibilityLabel("more")
        }
    }

    // MARK: 1. The entry

    private var entryBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                BulletGlyph(kind: draft.kind, state: draft.state,
                            signifiers: draft.signifiers, size: 20)
                    .frame(minWidth: 24, minHeight: 28)
                    .accessibilityHidden(true)
                TextField("", text: $draft.title,
                          prompt: Text("title").foregroundColor(Theme.faintInk),
                          axis: .vertical)
                    .font(.system(.title3, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .textFieldStyle(.plain)
                    .focused($focus, equals: .title)
                    .accessibilityLabel("title")
            }
            TextField("", text: $draft.detail,
                      prompt: Text("add a description").foregroundColor(Theme.faintInk),
                      axis: .vertical)
                .font(.system(.body, design: .serif))
                .foregroundStyle(Theme.ink)
                .lineLimit(1...8)
                .textFieldStyle(.plain)
                .focused($focus, equals: .detail)
                .padding(.leading, 36)
                .accessibilityLabel("description")
        }
        .disabled(isGone)
    }

    // MARK: 2. Actions

    private var actionsBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !options.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { actionChips }
                    VStack(alignment: .leading, spacing: 8) { actionChips }
                }
            }
            if isOverdueTask {
                Text(EntryActions.overdueDetailLine)
                    .font(Theme.label(.caption))
                    .foregroundStyle(Theme.accent)
            }
            if isGone {
                Text("this entry has moved. close to see its current copy.")
                    .font(Theme.label(.caption))
                    .foregroundStyle(Theme.accent)
            }
        }
    }

    @ViewBuilder
    private var actionChips: some View {
        ForEach(options) { option in
            ChoiceChip(title: option.action.title,
                       symbol: option.action.symbolName,
                       unavailableReason: isGone ? "it has moved" : option.unavailableReason) {
                act(option.action)
            }
        }
    }

    /// Chips apply at once. Done keeps the sheet open, so "done on" can be
    /// corrected; Strike closes it with the undo bar; Migrate pushes (D6).
    private func act(_ action: EntryAction) {
        writeText()
        focus = nil
        guard let current = stored else { return }
        switch action {
        case .done:
            if !vault.setState(.done, for: current) { Haptics.soft() }
            mergeFromStore()
        case .reopen, .restore:
            vault.setState(.open, for: current)
            mergeFromStore()
        case .strike:
            if let record = vault.performUndoable(.struck, on: current) {
                undoCenter?.offer(record)
            }
            onClose()
        case .migrate:
            migrating = true
        }
    }

    // MARK: 3. When

    private var whenBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            blockLabel("when")
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(placementLine)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                if pageLinksAllowed, !isGone {
                    Button {
                        goToPage(draft.home)
                    } label: {
                        Text("go to its page ›")
                            .font(Theme.label(.caption))
                            .foregroundStyle(Theme.accent)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if let start = draft.notBefore {
                Text("start showing on \(DateRowRules.pickedLabel(.day(start), today: Date()))")
                    .font(Theme.label(.subheadline))
                    .foregroundStyle(Theme.faintInk)
            }
            if showsTime, let day = draft.home.anchorDate {
                SmartDayTimeControls(day: day, hasTime: hasTimeBinding, time: timeBinding,
                                     durationMinutes: durationBinding,
                                     onInteract: { focus = nil })
            }
            if draft.state == .done {
                DatePicker("done on", selection: completedOnBinding,
                           in: ...Date(), displayedComponents: .date)
                    .font(Theme.label(.subheadline))
                if draft.completedOn == nil {
                    Text("no completion date was recorded for this older task. choose a date to record it.")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }
            }
            Text("placement is the deadline. to change it, migrate.")
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
        }
        .disabled(isGone)
    }

    private var placementLine: String {
        let areaName = draft.home.kind == .area ? vault.area(slug: draft.home.key)?.name : nil
        return DateRowRules.placementLine(home: draft.home, kind: draft.kind, due: draft.due,
                                          undatedName: areaName, today: Date())
    }

    private var showsTime: Bool { draft.home.kind == .day && draft.kind != .note }

    private var hasTimeBinding: Binding<Bool> {
        Binding(
            get: { draft.startMinute != nil },
            set: { on in
                if on {
                    guard draft.startMinute == nil else { return }
                    let parts = Calendar.current.dateComponents([.hour, .minute], from: Date())
                    draft.startMinute = (parts.hour ?? 9) * 60 + (parts.minute ?? 0)
                    draft.durationMinutes = draft.durationMinutes ?? 60
                } else {
                    draft.startMinute = nil
                    draft.durationMinutes = nil
                }
            }
        )
    }

    /// Clock changes stay on the entry's day and move an existing alarm by
    /// the same offset; they never create one.
    private var timeBinding: Binding<Date> {
        Binding(
            get: {
                let minute = draft.startMinute ?? 9 * 60
                let day = draft.home.anchorDate ?? Date()
                return Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60,
                                             second: 0, of: day) ?? day
            },
            set: { value in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: value)
                let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                guard minute != draft.startMinute else { return }
                draft.moveAlarmWithTaskTime(from: draft.startMinute, to: minute)
                draft.startMinute = minute
            }
        )
    }

    private var durationBinding: Binding<Int> {
        Binding(get: { draft.durationMinutes ?? 60 }, set: { draft.durationMinutes = $0 })
    }

    private var completedOnBinding: Binding<Date> {
        Binding(
            get: { draft.completedOn ?? Calendar.current.startOfDay(for: Date()) },
            set: { draft.completedOn = Calendar.current.startOfDay(for: $0) }
        )
    }

    // MARK: 4. Project

    private var projectBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            blockLabel("project")
            ProjectSelectionField(label: "project", selection: projectBinding,
                                  projects: vault.longTasks)
                .font(Theme.label(.subheadline))
            if let projectWarning {
                Text(projectWarning)
                    .font(Theme.label(.caption))
                    .foregroundStyle(Theme.accent)
            }
        }
        .disabled(isGone)
    }

    /// A subtask can't be owed after its project ends. Placement is fixed
    /// here, so a tag that would breach that is refused, with the reason.
    private var projectBinding: Binding<String?> {
        Binding(
            get: { draft.projectId },
            set: { id in
                var candidate = draft
                candidate.projectId = id
                if let breach = vault.projectDeadlineBreach(for: candidate) {
                    Haptics.soft()
                    let ceiling = breach.ceiling.formatted(.dateTime.day().month(.wide)).lowercased()
                    projectWarning = "“\(breach.project.title)” ends \(ceiling), before this is due. migrate it first, or change the project's end."
                } else {
                    projectWarning = nil
                    draft.projectId = id
                }
            }
        )
    }

    // MARK: 5. More

    private var moreBlock: some View {
        #if os(macOS)
        let startsOpen = true
        #else
        let startsOpen = false
        #endif
        return CollapsibleBlock(title: "more", preview: moreSummary, startsOpen: startsOpen) {
            VStack(alignment: .leading, spacing: 16) {
                Picker("type", selection: $draft.kind) {
                    ForEach(EntryKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                VStack(alignment: .leading, spacing: 6) {
                    blockLabel("signifiers")
                    ForEach(Signifier.allCases) { sig in
                        Toggle(isOn: Binding(
                            get: { draft.signifiers.contains(sig) },
                            set: { on in
                                if on { draft.signifiers.insert(sig) } else { draft.signifiers.remove(sig) }
                            }
                        )) {
                            Label(sig.label, systemImage: sig.symbolName)
                                .font(Theme.label(.subheadline))
                        }
                        #if os(macOS)
                        .toggleStyle(.checkbox)
                        #endif
                        .tint(Theme.accent)
                    }
                }

                if draft.kind == .task {
                    RatingPips(label: "importance", value: $draft.importance)
                    RatingPips(label: "flexibility", value: $draft.flexibility, tint: Theme.ink)
                }

                if draft.home.kind == .day, draft.startMinute != nil, draft.kind != .note {
                    VStack(alignment: .leading, spacing: 8) {
                        blockLabel("notifications")
                        EntryNotificationSettings(entry: $draft)
                    }
                    .font(Theme.label(.subheadline))
                }

                if draft.home.kind == .day, draft.kind == .task, let day = draft.home.anchorDate {
                    VStack(alignment: .leading, spacing: 8) {
                        blockLabel("phone alarm")
                        TaskAlarmControls(day: day, alarmMinute: $draft.alarmMinute,
                                          suggestedMinute: draft.startMinute)
                    }
                    .font(Theme.label(.subheadline))
                }
            }
            .padding(.horizontal, 4)
        }
        .disabled(isGone)
    }

    /// What's inside `more`, so closed it still says what's set.
    private var moreSummary: String {
        var parts = [draft.kind.label.lowercased()]
        parts += Signifier.allCases.filter { draft.signifiers.contains($0) }.map { $0.label.lowercased() }
        if draft.kind == .task {
            if let importance = draft.importance { parts.append("i\(importance)") }
            if let flexibility = draft.flexibility { parts.append("f\(flexibility)") }
            if let alarm = draft.alarmMinute { parts.append("alarm \(DateKey.time(alarm))") }
        }
        return parts.joined(separator: " · ")
    }

    // MARK: 6. History

    private var history: [Entry] { vault.migrationHistory(for: draft) }

    private var historyBlock: some View {
        let stops = history
        return VStack(alignment: .leading, spacing: 10) {
            blockLabel("history")
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                    historyRow(stop.id == draft.id ? draft : stop, index: index, count: stops.count)
                    if index < stops.count - 1 { RowDivider() }
                }
            }
        }
    }

    @ViewBuilder
    private func historyRow(_ stop: Entry, index: Int, count: Int) -> some View {
        let isCurrent = index == count - 1
        let row = HStack(alignment: .top, spacing: 10) {
            Text("\(index + 1)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(isCurrent ? Theme.paper : Theme.faintInk)
                .frame(width: 24, height: 24)
                .background(Circle().fill(isCurrent ? Theme.accent : Theme.ink.opacity(0.07)))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(stop.home.title)
                        .font(Theme.label(.subheadline))
                        .foregroundStyle(Theme.ink)
                    if isCurrent {
                        Text("current")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.accent)
                    }
                }
                Text(stop.title)
                    .font(.system(.caption, design: .serif))
                    .foregroundStyle(Theme.faintInk)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 0)
            if pageLinksAllowed {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.faintInk)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        let spoken = "\(isCurrent ? "current location" : "migration stop \(index + 1)"), \(stop.home.title), \(stop.title)"

        if pageLinksAllowed {
            Button { goToPage(stop.home) } label: { row }
                .buttonStyle(.plain)
                .accessibilityLabel(spoken)
                .accessibilityHint("goes to its page")
        } else {
            row
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
        }
    }

    private func blockLabel(_ text: String) -> some View {
        Text(text)
            .font(Theme.label(.caption2))
            .foregroundStyle(Theme.faintInk)
    }

    // MARK: Writing

    private static func withoutText(_ entry: Entry) -> Entry {
        var copy = entry
        copy.title = ""
        copy.detail = ""
        return copy
    }

    /// Opening on a tombstone shows the newest live copy (D7); otherwise
    /// pick up anything that changed since the row was drawn.
    private func refreshFromStore() {
        if let live = vault.liveEntry(following: draft) {
            draft = live
        } else {
            mergeFromStore()
        }
    }

    /// The stored entry with whatever text is still being typed.
    private func mergeFromStore() {
        guard let fresh = vault.entry(id: draft.id) else { return }
        var merged = fresh
        merged.title = draft.title
        merged.detail = draft.detail
        if merged != draft { draft = merged }
    }

    /// Pickers and toggles write at once, carrying only what just changed
    /// onto the stored entry (`EntryEdit`). State itself only ever changes
    /// through the action chips, never through this write.
    private func writeFields(from old: Entry, to new: Entry) {
        guard let current = stored else { return }
        let updated = EntryEdit.applyingFieldChanges(from: old, to: new, onto: current)
        guard updated != current else { return }
        vault.save(updated)
        mergeFromStore()
    }

    /// Text writes when editing ends, before an action, on Close and when
    /// the app leaves the foreground. A title cleared to nothing isn't
    /// saved: it falls back to the last saved title.
    private func writeText(restoringEmptyTitle: Bool = false) {
        guard let current = stored else { return }
        var updated = current
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { updated.title = title }
        updated.detail = draft.detail
        if restoringEmptyTitle, title.isEmpty { draft.title = current.title }
        guard updated != current else { return }
        vault.save(updated)
    }

    private func close() {
        writeText()
        onClose()
    }

    /// Page links leave every sheet they're in first, then open the page.
    private func goToPage(_ ref: PageRef) {
        Haptics.tap()
        writeText()
        onClose()
        if let pageLeave { pageLeave.open(ref) } else { navigator.open(ref) }
    }

    private func exportToApple() {
        guard let stored else { return }
        do {
            _ = try AppleCalendarBridge.shared.export(stored)
            Haptics.success()
            exportMessage = stored.kind == .event ? "copied to apple calendar." : "copied to reminders."
        } catch {
            Haptics.soft()
            exportMessage = error.localizedDescription
        }
    }
}

private struct EntryNotificationSettings: View {
    @Binding var entry: Entry
    @Environment(VaultStore.self) private var vault

    private enum Mode: String, CaseIterable, Identifiable {
        case inherit, custom, off
        var id: String { rawValue }
        var label: String {
            switch self {
            case .inherit: return "use default"
            case .custom: return "custom"
            case .off: return "off"
            }
        }
    }

    private var mode: Mode {
        if entry.notificationLeadMinutes == -1 { return .off }
        if entry.notificationLeadMinutes != nil || entry.notificationAtTime != nil { return .custom }
        return .inherit
    }

    var body: some View {
        Picker("notify", selection: modeBinding) {
            ForEach(Mode.allCases) { mode in Text(mode.label).tag(mode) }
        }
        .pickerStyle(.segmented)

        if mode == .custom {
            Stepper("\(leadBinding.wrappedValue) minutes before",
                    value: leadBinding, in: 0...120, step: 5)
            Toggle("at the start time", isOn: atTimeBinding)
                .tint(Theme.accent)
        } else if mode == .inherit {
            Text(vault.settings.timedNotificationsEnabled
                 ? "\(vault.settings.timedNotificationLeadMinutes) minutes before"
                    + (vault.settings.timedNotificationsAtTime ? " and at the start time" : "")
                 : "the general timed notification is off.")
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
        }
    }

    private var modeBinding: Binding<Mode> {
        Binding(
            get: { mode },
            set: { next in
                switch next {
                case .inherit:
                    entry.notificationLeadMinutes = nil
                    entry.notificationAtTime = nil
                case .custom:
                    entry.notificationLeadMinutes = vault.settings.timedNotificationLeadMinutes
                    entry.notificationAtTime = vault.settings.timedNotificationsAtTime
                case .off:
                    entry.notificationLeadMinutes = -1
                    entry.notificationAtTime = false
                }
            }
        )
    }

    private var leadBinding: Binding<Int> {
        Binding(
            get: { max(0, entry.notificationLeadMinutes ?? vault.settings.timedNotificationLeadMinutes) },
            set: { entry.notificationLeadMinutes = $0 }
        )
    }

    private var atTimeBinding: Binding<Bool> {
        Binding(
            get: { entry.notificationAtTime ?? vault.settings.timedNotificationsAtTime },
            set: { entry.notificationAtTime = $0 }
        )
    }
}
