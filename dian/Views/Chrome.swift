//
//  Chrome.swift
//  dian
//
//  The shared furniture: section blocks, date steppers, the week strip.
//
//  The rule this file exists to enforce — nothing important hides behind a
//  tap. Sections stack down one scrolling page; only the long-form writing
//  collapses, and even that shows a preview line when it's closed.
//

import SwiftUI

// MARK: - Section block

/// A titled block of content on a page. The title is a quiet monospaced label,
/// the content sits on paper.
///
/// A header that leads somewhere is one 44 pt button ending in `›`; a header
/// that doesn't is plain text. Headers never carry actions.
struct SectionBlock<Content: View>: View {
    let title: String
    var count: Int?
    /// Where the header leads, for VoiceOver ("Opens the full list").
    var opens: HeaderDestination?
    var destination: (() -> Void)?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .paperCard()
        }
    }

    @ViewBuilder
    private var header: some View {
        if let destination {
            Button {
                Haptics.tap()
                destination()
            } label: {
                headerRow(leads: true)
            }
            .buttonStyle(SectionHeaderButtonStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(HeaderDestination.accessibilityLabel(title: title, count: count, destination: opens))
            .accessibilityAddTraits(.isButton)
        } else {
            headerRow(leads: false)
                .foregroundStyle(Theme.faintInk)
        }
    }

    private func headerRow(leads: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.lowercased())
                .font(Theme.label())

            if let count, count > 0 {
                Text("\(count)")
                    .font(Theme.label(.caption2).weight(.semibold))
                    .foregroundStyle(Theme.faintInk)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.ink.opacity(0.07)))
            }

            Spacer(minLength: 6)

            if leads {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.faintInk)
            }
        }
        .padding(.horizontal, 4)
        .frame(minHeight: leads ? 44 : nil)
        .contentShape(Rectangle())
    }
}

/// The header's press: the title goes to ink for the press only.
private struct SectionHeaderButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.isPressed ? Theme.ink : Theme.faintInk)
    }
}

/// A section that starts closed. Used only for long-form writing, and it still
/// shows the first line so you know whether there's anything in there.
struct CollapsibleBlock<Content: View>: View {
    let title: String
    var preview: String = ""
    var startsOpen: Bool = false
    @ViewBuilder var content: Content

    @State private var isOpen: Bool?

    private var open: Bool { isOpen ?? startsOpen }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Haptics.tap()
                withAnimation(.smooth(duration: 0.24)) { isOpen = !open }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.faintInk)
                        .rotationEffect(.degrees(open ? 90 : 0))

                    Text(title.lowercased())
                        .font(Theme.label())
                        .foregroundStyle(Theme.faintInk)

                    if !open, !preview.isEmpty {
                        Text("· " + preview)
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk.opacity(0.8))
                            .lineLimit(1)
                    }

                    Spacer()

                    if !open, preview.isEmpty {
                        Text("empty")
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk.opacity(0.6))
                    }
                }
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open { content }
        }
    }
}

// MARK: - Date stepper

/// ‹ title › with a jump back to today. Every dated page gets one, so you're
/// never more than one tap from the neighbouring day, week, or month.
struct DateStepper: View {
    let title: String
    var subtitle: String = ""
    var isCurrent: Bool = false
    var onPrevious: () -> Void
    var onNext: () -> Void
    var onToday: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            stepButton("chevron.left", action: onPrevious)

            VStack(spacing: 2) {
                Text(title)
                    .font(.system(.title3, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }
            }
            .frame(maxWidth: .infinity)

            stepButton("chevron.right", action: onNext)
        }
        .overlay(alignment: .trailing) {
            if !isCurrent, let onToday {
                Button {
                    Haptics.tap()
                    onToday()
                } label: {
                    Text("today")
                        .font(Theme.label(.caption2).weight(.semibold))
                        .foregroundStyle(Theme.paper)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Theme.accent))
                }
                .buttonStyle(.plain)
                .offset(y: 30)
            }
        }
    }

    private func stepButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.faintInk)
                .frame(width: 40, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Week strip

/// Seven days across the top. Tapping one switches the day in place — no push,
/// no back button. Swiping sideways moves a week.
struct WeekStrip: View {
    @Binding var selected: Date
    var markCounts: (Date) -> Int = { _ in 0 }

    private var calendar: Calendar { Calendar.current }

    private var days: [Date] {
        guard let start = calendar.dateInterval(of: .weekOfYear, for: selected)?.start
        else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    var body: some View {
        #if os(iOS)
        strip
            // The strip pages horizontally, but it lives immediately above a
            // vertical day scroller. A regular child gesture claims vertical
            // drags before it discovers their direction in `onEnded`, making
            // the page feel intermittently stuck. Let the parent observe the
            // same drag; only the horizontal case changes the selected week.
            .simultaneousGesture(
                DragGesture(minimumDistance: 30)
                    .onEnded { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        moveWeek(value.translation.width < 0 ? 1 : -1)
                    }
            )
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: moveWeek(1)
                case .decrement: moveWeek(-1)
                @unknown default: break
                }
            }
        #else
        // A parent drag recognizer can intermittently win over child button
        // clicks on macOS. Keep the chips as reliable buttons and give week
        // paging its own explicit controls instead.
        HStack(spacing: 0) {
            weekButton("chevron.left", label: "previous week") { moveWeek(-1) }
            strip
            weekButton("chevron.right", label: "next week") { moveWeek(1) }
        }
        #endif
    }

    private func moveWeek(_ direction: Int) {
        Haptics.soft()
        withAnimation(.smooth(duration: 0.25)) {
            selected = selected.adding(direction * 7, .day)
        }
    }

    #if os(macOS)
    private func weekButton(_ symbol: String,
                            label: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.faintInk)
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
    #endif

    private var strip: some View {
        HStack(spacing: 4) {
            ForEach(days, id: \.self) { day in
                dayChip(day)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private func dayChip(_ day: Date) -> some View {
        let isSelected = day.isSameDay(as: selected)
        let isToday = day.isSameDay(as: Date())
        let marks = markCounts(day)

        return Button {
            Haptics.tap()
            withAnimation(.smooth(duration: 0.2)) { selected = day }
        } label: {
            VStack(spacing: 4) {
                Text(day.formatted(.dateTime.weekday(.narrow)).lowercased())
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(isSelected ? Theme.paper.opacity(0.8) : Theme.faintInk)

                Text("\(calendar.component(.day, from: day))")
                    .font(.system(size: 15, weight: isToday ? .bold : .regular, design: .serif))
                    .foregroundStyle(isSelected ? Theme.paper : (isToday ? Theme.accent : Theme.ink))

                // A dot per item, capped — enough to see a busy day at a glance.
                HStack(spacing: 2) {
                    ForEach(0..<min(marks, 3), id: \.self) { _ in
                        Circle()
                            .fill(isSelected ? Theme.paper.opacity(0.7) : Theme.faintInk)
                            .frame(width: 3, height: 3)
                    }
                }
                .frame(height: 3)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            // A clear SwiftUI background does not contribute to a plain
            // button's hit-test shape on macOS. Define the whole visible chip
            // explicitly so the weekday, whitespace, number, and dots all click.
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Theme.ink : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isToday && !isSelected ? Theme.accent.opacity(0.5) : .clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

// MARK: - Breadcrumbs

/// "in week 31 · August" — the page's parents, tappable. Keeps you oriented
/// without a back-button trail.
struct BreadcrumbBar: View {
    let refs: [PageRef]
    @Environment(Navigator.self) private var navigator

    var body: some View {
        HStack(spacing: 6) {
            ForEach(refs) { ref in
                Button {
                    Haptics.tap()
                    navigator.push(.page(ref))
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: ref.symbolName)
                            .font(.system(size: 8))
                        Text(ref.shortTitle)
                    }
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Theme.ink.opacity(0.05)))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }
}

// MARK: - Rows and hints

/// The standard "tap through to another page" row.
struct DisclosureRow: View {
    let title: String
    var detail: String = ""
    var symbol: String?
    var badge: Int = 0
    var emphasised: Bool = false
    var titleFont: Font = .system(.body, design: .serif)
    var detailLineLimit: Int? = 1

    var body: some View {
        HStack(spacing: 12) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13))
                    .foregroundStyle(emphasised ? Theme.accent : Theme.faintInk)
                    .frame(width: 20)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(titleFont)
                    .foregroundStyle(emphasised ? Theme.accent : Theme.ink)
                    .multilineTextAlignment(.leading)
                if !detail.isEmpty {
                    Text(detail)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                        .lineLimit(detailLineLimit)
                        .multilineTextAlignment(.leading)
                }
            }

            Spacer(minLength: 6)

            if badge > 0 {
                Text("\(badge)")
                    .font(Theme.label(.caption2).weight(.semibold))
                    .foregroundStyle(Theme.faintInk)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.ink.opacity(0.07)))
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.faintInk.opacity(0.7))
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

/// A hairline between rows inside a block.
struct RowDivider: View {
    var body: some View {
        Rectangle().fill(Theme.hairline).frame(height: 1)
    }
}

/// One quiet line where a section has nothing in it.
struct EmptyHint: View {
    let text: String
    var body: some View {
        Text(text)
            .font(Theme.label(.footnote))
            .foregroundStyle(Theme.faintInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
    }
}

// MARK: - The thumb-zone +

/// Whether this build shows the floating `+`: iOS on a phone or iPad, never the
/// Mac (native or the iOS app running on one), where ⌘N does it.
enum ThumbAdd {
    static var isAvailable: Bool {
        #if os(iOS)
        !ProcessInfo.processInfo.isiOSAppOnMac
        #else
        false
        #endif
    }

    /// The bottom padding a day/week/month page leaves under its last block.
    static var pageBottomPadding: CGFloat {
        CGFloat(ThumbAddRules.pageBottomPadding(showsThumbAdd: isAvailable))
    }
}

#if os(iOS)
/// The one ink-filled round control on a page. It lies on top of the paper,
/// so it carries a soft shadow; it never moves with the scroll.
struct ThumbAddButton: View {
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.paper)
                .frame(width: 56, height: 56)
                .background(Circle().fill(Theme.ink))
                .overlay(Circle().stroke(Theme.hairline, lineWidth: 1))
                .shadow(color: Theme.ink.opacity(0.12), radius: 8, y: 3)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        // Last in reading order on the page.
        .accessibilitySortPriority(-1)
    }
}

private struct ThumbAddModifier: ViewModifier {
    let ref: PageRef

    @Environment(UndoCenter.self) private var undoCenter: UndoCenter?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The undo bar's 44 pt grows with its text.
    @ScaledMetric(relativeTo: .subheadline) private var undoBarHeight: CGFloat = 44
    @State private var keyboardUp = false
    @State private var capturing = false

    private var undoBarShowing: Bool {
        guard let undoCenter else { return false }
        return undoCenter.frontSurface == .journal && undoCenter.pending != nil
    }

    private var shown: Bool { ThumbAddRules.isShown(keyboardUp: keyboardUp) }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) {
                // Faded rather than removed: the sheet below must outlive the
                // keyboard its own title field raises.
                ThumbAddButton(accessibilityLabel: ThumbAddRules.accessibilityLabel(for: ref)) {
                    capturing = true
                }
                .opacity(shown ? 1 : 0)
                .scaleEffect(shown || reduceMotion ? 1 : 0.9)
                .allowsHitTesting(shown)
                .accessibilityHidden(!shown)
                .padding(.trailing, 16)
                .padding(.bottom, 16 + CGFloat(ThumbAddRules.lift(undoBarShowing: undoBarShowing,
                                                                  barHeight: Double(undoBarHeight))))
                .animation(.smooth(duration: 0.2), value: shown)
                .animation(.easeOut(duration: 0.2), value: undoBarShowing)
            }
            .sheet(isPresented: $capturing) {
                QuickCatchView(fixedDestination: ref)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                keyboardUp = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardUp = false
            }
    }
}
#endif

extension View {
    /// The thumb-zone `+` on a day, week or month page (iOS only): compact
    /// capture with this page already chosen.
    @ViewBuilder
    func thumbAdd(_ ref: PageRef) -> some View {
        #if os(iOS)
        if ThumbAdd.isAvailable && ThumbAddRules.applies(to: ref) {
            modifier(ThumbAddModifier(ref: ref))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

// MARK: - Who makes it

/// The little commons bird, as tall as `height` at the standard text size.
struct LittleCommonsLogo: View {
    @ScaledMetric private var height: CGFloat

    init(height: CGFloat, relativeTo style: Font.TextStyle) {
        _height = ScaledMetric(wrappedValue: height, relativeTo: style)
    }

    var body: some View {
        LittleCommonsBird()
            .stroke(style: StrokeStyle(lineWidth: height * LittleCommonsBird.line,
                                       lineCap: .round, lineJoin: .round))
            .frame(width: height * LittleCommonsBird.aspect, height: height)
            // A logo, so it never flips.
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityHidden(true)
    }
}

/// The quiet signature in the top left corner of today. It isn't a link: the
/// way back to today sits in the same corner, and a second tap there would
/// leave the app. The link is in settings.
struct ByLittleCommons: ToolbarContent {
    /// The bird alone where the name doesn't fit beside an iPad's tabs: an
    /// item without room goes into a "…" button that would lead nowhere.
    var showsName = true

    var body: some ToolbarContent {
        if #available(iOS 26.0, macOS 26.0, *) {
            // No glass behind it, or it would look like a button.
            ToolbarItem(placement: .dianLeading) { mark }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .dianLeading) { mark }
        }
    }

    private var mark: some View {
        HStack(spacing: 7) {
            LittleCommonsLogo(height: showsName ? 13 : 16, relativeTo: .footnote)
            if showsName {
                Text("by little commons")
                    .font(.system(.footnote, design: .serif))
            }
        }
        .fixedSize()
        .padding(.leading, Self.inset)
        .foregroundStyle(Theme.faintInk)
        // The bar doesn't grow with the text, so this stops growing too.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("by little commons")
    }

    /// The bars of an iPad and a Mac start nearer the edge than the page does.
    private static var inset: CGFloat {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? 8 : 0
        #else
        8
        #endif
    }

    /// Whether the bar of a page this wide has room for the name.
    static func nameFits(_ width: CGFloat, isCompact: Bool) -> Bool {
        #if os(iOS)
        guard UIDevice.current.userInterfaceIdiom == .pad else { return true }
        // Narrow windows have their tabs below, so only the window buttons
        // and the tools share the bar.
        return width >= (isCompact ? 430 : 1000)
        #else
        return true
        #endif
    }
}

// MARK: - The way back after a day jump

extension EnvironmentValues {
    /// The page being browsed, for the day links inside it (its day rows,
    /// its calendars). A day opened from here offers `‹ week 45` back.
    @Entry var dayJumpOrigin: DayJumpOrigin? = nil
}

/// `‹ week 45` in Today's toolbar after a day jump: back to exactly where
/// you were. Same look as the `today` button beside it.
struct BackChip: View {
    let origin: DayJumpOrigin
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                Text(origin.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .font(Theme.label(.subheadline))
        }
        .tint(Theme.accent)
        .accessibilityLabel(origin.accessibilityLabel)
    }
}
