//
//  AppleImportViews.swift
//  dian
//
//  Claiming things from Apple Calendar and Reminders.
//
//  Nothing arrives on its own. The day tells you what Apple is holding, and
//  you write each one out to bring it in — the same rewrite that migration and
//  recurring tasks ask for, and just as free: title it however you like. What
//  lands is a real dian entry: yours to rate, describe, and drop onto the
//  timeline.
//

import SwiftUI

// MARK: - Claiming them

struct AppleImportSheet: View {
    let ref: PageRef

    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss

    @State private var typed = ""
    @State private var detail = ""
    @State private var importance: Int?
    @State private var keepTime = true
    @State private var expanded = false
    @FocusState private var focused: Bool

    private var pending: [Entry] {
        guard let date = ref.anchorDate else { return [] }
        return AppleCalendarBridge.shared.pending(on: date, claimed: vault.claimedExternalIds)
    }

    private var current: Entry? { pending.first }

    private var written: Bool {
        guard current != nil else { return false }
        guard vault.settings.requiresRewriteToMigrate else { return true }
        return !typed.tidiedWhitespace.isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.paper.ignoresSafeArea()

                if let current {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            Text("\(pending.count) waiting")
                                .font(Theme.label(.caption))
                                .foregroundStyle(Theme.faintInk)

                            explanation
                            copyPanel(current)
                            extras(current)
                        }
                        .padding(20)
                        .padding(.bottom, 100)
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.accent)
                        Text("all brought in.")
                            .font(.system(.body, design: .serif))
                            .foregroundStyle(Theme.faintInk)
                    }
                }
            }
            .navigationTitle("from apple")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(current == nil ? "done" : "later") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { if current != nil { actionBar } }
        }
        .tint(Theme.accent)
        .keyboardDone()
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focused = true }
        }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("write it out to bring it in")
                .font(.system(.title3, design: .serif))
                .foregroundStyle(Theme.ink)
            Text("once it's yours you can rate it, describe it, and put it on the timeline. it stays in apple's app too — this is a copy, not a move.")
                .font(Theme.label(.footnote))
                .foregroundStyle(Theme.faintInk)
        }
    }

    private func copyPanel(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    BulletGlyph(kind: entry.kind, state: .open)
                    Text(entry.title)
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Theme.ink)
                }
                HStack(spacing: 8) {
                    Label(entry.kind == .event ? "apple calendar" : "reminders",
                          systemImage: "applelogo")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                    if let time = entry.timeLabel {
                        Text(time)
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk)
                    }
                }
                .padding(.leading, 26)
                if !entry.detail.isEmpty {
                    Text(entry.detail)
                        .font(Theme.label(.caption))
                        .foregroundStyle(Theme.faintInk)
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

            VStack(alignment: .leading, spacing: 8) {
                TextField("", text: $typed,
                          prompt: Text("write it out…").foregroundColor(Theme.faintInk),
                          axis: .vertical)
                    .font(.system(.body, design: .serif))
                    .focused($focused)
                    .padding(.vertical, 6)

                Rectangle().fill(written ? Theme.accent : Theme.hairline).frame(height: 1)

                if typed.tidiedWhitespace.isEmpty {
                    Text("your own words are fine.")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                } else {
                    Label("that'll do", systemImage: "checkmark.circle.fill")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.accent)
                }
            }
        }
        .padding(16)
        .paperCard()
    }

    /// Everything you might want to add now that it's yours.
    private func extras(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                Haptics.tap()
                withAnimation(.smooth) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text("add your own")
                    Spacer()
                }
                .font(Theme.label(.caption))
                .foregroundStyle(Theme.faintInk)
            }
            .buttonStyle(.plain)

            if expanded {
                TextField("", text: $detail,
                          prompt: Text("a description of your own…").foregroundColor(Theme.faintInk),
                          axis: .vertical)
                    .lineLimit(1...4)
                    .font(.system(.body, design: .monospaced))

                if entry.isTimed {
                    Toggle(isOn: $keepTime) {
                        Text("keep \(entry.timeLabel ?? "the time")")
                            .font(Theme.label(.subheadline))
                    }
                    .tint(Theme.accent)
                }

                RatingPips(label: "importance", value: $importance)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
    }

    private var actionBar: some View {
        VStack(spacing: 10) {
            Button(action: claim) {
                Text("bring it in")
                    .font(.system(.headline, design: .monospaced))
                    .foregroundStyle(Theme.paper)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(written ? Theme.ink : Theme.faintInk)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!written)

            Button {
                guard let current else { return }
                Haptics.soft()
                vault.dismissExternal(current, on: ref)
                reset()
            } label: {
                Text("leave it in apple")
                    .font(Theme.label(.caption))
                    .foregroundStyle(Theme.faintInk)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .background(.ultraThinMaterial)
    }

    private func claim() {
        guard let current, written else { return }

        // With the rewrite turned off nothing need be typed, so fall back to
        // Apple's own title rather than landing an untitled entry.
        let title = typed.tidiedWhitespace.isEmpty ? current.title : typed.tidiedWhitespace
        var entry = Entry(kind: current.kind, title: title)
        entry.externalId = current.externalId
        entry.detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.importance = importance
        entry.date = current.date ?? ref.anchorDate
        if keepTime {
            entry.startMinute = current.startMinute
            entry.durationMinutes = current.durationMinutes
        }
        vault.add(entry, to: ref)
        Haptics.success()
        reset()
        if pending.isEmpty { dismiss() }
    }

    private func reset() {
        typed = ""
        detail = ""
        importance = nil
        keepTime = true
        expanded = false
    }
}
