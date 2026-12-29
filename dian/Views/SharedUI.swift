//
//  SharedUI.swift
//  dian
//
//  Small reusable "paper" building blocks used across screens.
//

import SwiftUI

/// How to migrate a row, in the gesture this platform actually has.
enum EntryHint {
    #if os(macOS)
    static let migrateGesture = "hover it and choose migrate, or right-click it"
    #else
    static let migrateGesture = "swipe it left, or touch and hold it"
    #endif
}

/// A titled section rendered as a bordered paper card.
struct SectionCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage)
                .font(.system(.headline, design: .monospaced))
                .foregroundStyle(Theme.ink)
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
        }
    }
}

struct EmptyLine: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(.subheadline, design: .monospaced))
            .foregroundStyle(Theme.faintInk)
    }
}

struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text)
            .multilineTextAlignment(.center)
            .font(.system(.body, design: .monospaced))
            .foregroundStyle(Theme.faintInk)
            .frame(maxWidth: .infinity)
            .padding(40)
    }
}

/// The capsule choice used by the date row, the time chip and the task
/// variants: surface fill and hairline when off, accent when on. A dimmed
/// chip is shown but can't be chosen, and says why to VoiceOver.
struct ChoiceChip: View {
    let title: String
    /// A leading symbol, for action chips (`✕ Done`, `» Migrate`).
    var symbol: String? = nil
    var selected = false
    var unavailableReason: String? = nil
    var spokenLabel: String? = nil
    let action: () -> Void

    @State private var hovering = false

    private var enabled: Bool { unavailableReason == nil }

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(title)
            }
                .font(Theme.label(.caption))
                .lineLimit(1)
                .foregroundStyle(selected ? Theme.paper : enabled ? Theme.ink : Theme.faintInk)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Capsule().fill(selected ? Theme.accent
                                           : !enabled ? Color.clear
                                           : hovering ? Theme.hairline : Theme.surface))
                .overlay(Capsule().stroke(selected ? Theme.accent : Theme.hairline))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .accessibilityLabel([spokenLabel ?? title, unavailableReason].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Optional time as a small chip under the date row: `+ time`, then the
/// value (`14:30 · 60 min`). Tapping reveals the exact start and duration in
/// place; × clears them. Clock changes stay on the selected day, so there is
/// no ambiguous midnight slot that moves the deadline.
struct SmartDayTimeControls: View {
    let day: Date
    @Binding var hasTime: Bool
    @Binding var time: Date
    @Binding var durationMinutes: Int
    var onInteract: (() -> Void)? = nil

    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var chipTitle: String {
        guard hasTime else { return "+ time" }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        return "\(DateKey.time((parts.hour ?? 0) * 60 + (parts.minute ?? 0))) · \(durationMinutes) min"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChoiceChip(title: chipTitle, selected: hasTime && !revealed,
                       spokenLabel: hasTime ? "time, \(chipTitle)" : "add a time") {
                onInteract?()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    if hasTime { revealed.toggle() } else { hasTime = true; revealed = true }
                }
            }
            if hasTime && revealed {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("starts")
                        DatePicker("starts", selection: Binding(
                            get: { time },
                            set: { value in
                                let calendar = Calendar.current
                                let parts = calendar.dateComponents([.hour, .minute], from: value)
                                time = calendar.date(bySettingHour: parts.hour ?? 0,
                                                     minute: parts.minute ?? 0, second: 0, of: day) ?? day
                            }
                        ), displayedComponents: .hourAndMinute)
                        .datePickerStyle(.compact)
                        .labelsHidden()
                        Spacer(minLength: 8)
                        Button {
                            Haptics.tap()
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                hasTime = false
                                revealed = false
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.faintInk)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("clear the time")
                    }
                    DurationField(minutes: $durationMinutes)
                }
                .transition(.opacity)
            }
        }
        .font(Theme.label(.subheadline))
        .onChange(of: hasTime) { _, value in if !value { revealed = false } }
    }
}

/// A duration is a value, not a five-minute-choice ritual. This keeps the
/// compact stepper footprint while allowing any exact number of minutes to be
/// typed on iPhone or Mac.
struct DurationField: View {
    @Binding var minutes: Int
    var range: ClosedRange<Int> = 1...720

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text("lasts")
            Spacer(minLength: 12)
            TextField("minutes", text: $draft)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 64)
                .focused($isFocused)
                .durationKeyboard()
                .onSubmit(normalise)
            Text(minutes == 1 ? "minute" : "minutes")
                .foregroundStyle(Theme.faintInk)
                .frame(minWidth: 50, alignment: .leading)
        }
        .onAppear { draft = String(minutes) }
        .onChange(of: minutes) { _, value in
            if !isFocused { draft = String(value) }
        }
        .onChange(of: draft) { _, value in
            let digits = value.filter(\.isNumber)
            if digits != value { draft = digits; return }
            guard let value = Int(digits), range.contains(value) else { return }
            minutes = value
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { normalise() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("duration in minutes")
        .accessibilityValue("\(minutes)")
    }

    private func normalise() {
        let parsed = Int(draft) ?? minutes
        minutes = min(max(parsed, range.lowerBound), range.upperBound)
        draft = String(minutes)
    }
}

extension View {
    /// Wrap content in the standard bordered paper card.
    func paperCard(cornerRadius: CGFloat = 14) -> some View {
        self
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).stroke(Theme.hairline, lineWidth: 1))
    }
}

// MARK: - Undo bar

/// The transient bar after a one-tap strike or done: `struck` + title +
/// `undo`. Inverse ink is the only filled-dark element on a page, so it reads
/// as passing without needing colour (spec 5.7).
struct UndoBar: View {
    let record: EntryUndo
    @Environment(UndoCenter.self) private var center
    @Environment(VaultStore.self) private var vault

    var body: some View {
        HStack(spacing: 10) {
            Text(center.showsAlreadyChanged ? "already changed" : record.action.pastTense)
                .font(Theme.label(.caption))
                .foregroundStyle(Theme.paper.opacity(0.72))
                .fixedSize()
            if !center.showsAlreadyChanged {
                Text(record.title)
                    .font(.system(.subheadline, design: .serif))
                    .foregroundStyle(Theme.paper)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            if !center.showsAlreadyChanged {
                Button {
                    center.undo(in: vault)
                } label: {
                    Text("undo")
                        .font(Theme.label(.caption).weight(.semibold))
                        .foregroundStyle(Theme.paper)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // ⌘Z while the bar is up (spec 5.7, Mac).
                .keyboardShortcut("z", modifiers: .command)
                .accessibilityLabel("undo")
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .frame(minHeight: 44)
        .background(Capsule().fill(Theme.ink))
        .frame(maxWidth: 420)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .contentShape(Rectangle())
        // A downward swipe puts it away. The bar is one small element, not a
        // row in a scroll view, so a plain drag doesn't fight any scrolling.
        .gesture(DragGesture(minimumDistance: 12).onEnded { value in
            if value.translation.height > 16 { center.dismiss() }
        })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(center.showsAlreadyChanged
                            ? "already changed"
                            : "\(record.action.pastTense) \(record.title)")
    }
}

private struct UndoBarOverlay: ViewModifier {
    let surface: UndoSurface
    let registers: Bool
    @Environment(UndoCenter.self) private var center: UndoCenter?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                Group {
                    if let center, center.frontSurface == surface, let record = center.pending {
                        UndoBar(record: record)
                            .id(record.id)
                            .transition(reduceMotion
                                        ? .opacity
                                        : .opacity.combined(with: .offset(y: 12)))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: center?.pending?.id)
                .animation(.easeOut(duration: 0.2), value: center?.frontSurface)
            }
            .onAppear { if registers { center?.enter(surface) } }
            .onDisappear { if registers { center?.leave(surface) } }
    }
}

extension View {
    /// Where the journal's undo bar draws. Applied to each tab's navigation
    /// stack on iPhone so the bar floats above the tab bar, and to the shell
    /// on Mac. The journal surface is always registered.
    func undoBar(on surface: UndoSurface) -> some View {
        modifier(UndoBarOverlay(surface: surface, registers: false))
    }

    /// A sheet that shows the undo bar while it is frontmost (the ritual,
    /// capture's Search). The journal's bar hides underneath until it closes.
    func undoBarHost(_ id: UUID) -> some View {
        modifier(UndoBarOverlay(surface: .sheet(id), registers: true))
    }
}
