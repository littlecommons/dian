//
//  QuickAddBar.swift
//  dian
//
//  Rapid logging where you actually are. Type and hit return — the entry lands on this page without a sheet, a
//  form, or a trip through Quick Catch.
//
//  The bullet opens the full capture sheet for the rare entry that needs
//  another type, ratings, a time, or a description. New entries start as the
//  default kind from Settings, like Quick Catch.
//

import SwiftUI

struct QuickAddBar: View {
    let destination: PageRef
    var placeholder: String = "add to this page…"

    @Environment(VaultStore.self) private var vault
    @State private var text: String = ""
    /// New entries start as the default kind from Settings.
    private var kind: EntryKind { vault.settings.quickCatchDefaultKind }
    @State private var showFullCapture = false
    @FocusState private var focused: Bool

    private var canCommit: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(spacing: 10) {
            // Open explicit settings; tapping a glyph never changes its type.
            Button {
                showFullCapture = true
                Haptics.tap()
            } label: {
                BulletGlyph(kind: kind, state: .open, size: 16)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Theme.ink.opacity(0.05)))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("open capture settings. type: \(kind.label).")
            .accessibilityValue(kind.label)

            TextField("", text: $text,
                      prompt: Text(placeholder).foregroundColor(Theme.faintInk))
                .font(.system(.body, design: .serif))
                .foregroundStyle(Theme.ink)
                .focused($focused)
                .submitLabel(.return)
                .onSubmit(commit)

            if canCommit {
                Button {
                    commit()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }

        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(focused ? Theme.accent.opacity(0.4) : Theme.hairline, lineWidth: 1)
        )
        .animation(.smooth(duration: 0.2), value: canCommit)
        .sheet(isPresented: $showFullCapture) {
            QuickCatchView(fixedDestination: destination,
                           presetKind: kind,
                           presetTitle: text,
                           startsExpanded: true,
                           onFiled: { _ in text = "" })
                .dianMacSheetFrame()
        }
    }

    /// File it and stay put, cursor still in the field, ready for the next one.
    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var entry = Entry(kind: kind, title: trimmed)
        if kind == .event { entry.date = destination.anchorDate }
        vault.add(entry, to: destination)
        Haptics.success()

        text = ""
        focused = true
    }
}
