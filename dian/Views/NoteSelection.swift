//
//  NoteSelection.swift
//  dian
//
//  Choosing several notes in the list you're already reading. The actions
//  stay pinned to the bottom of the screen: under the list itself they were
//  a whole notebook of scrolling away.
//

import SwiftUI

struct NoteSelection: Equatable {
    private(set) var isActive = false
    private(set) var paths: Set<String> = []

    /// From a held note, that note comes already chosen.
    mutating func begin(with path: String? = nil) {
        isActive = true
        paths = path.map { [$0] } ?? []
    }

    mutating func toggle(_ path: String) {
        if !paths.insert(path).inserted { paths.remove(path) }
    }

    mutating func add(_ more: [String]) { paths.formUnion(more) }
    mutating func remove(_ gone: [String]) { paths.subtract(gone) }
    mutating func end() { self = NoteSelection() }
}

extension View {
    /// Put this on the screen holding a `NoteListPanel`, around its scroll
    /// view, so the bar is always in reach and the last note clears it.
    func noteSelectionBar(_ selection: Binding<NoteSelection>) -> some View {
        modifier(NoteSelectionBar(selection: selection))
    }
}

private struct NoteSelectionBar: ViewModifier {
    @Binding var selection: NoteSelection

    @Environment(VaultStore.self) private var vault
    @Environment(NoteLockService.self) private var lock
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Held here rather than in the bar, which goes away with the selection.
    @State private var moving: MoveSheet.Subject?
    @State private var confirmTrash = false

    /// A note locked again since it was chosen (you left the app) drops out:
    /// nothing acts on a note through a shut lock.
    private var chosen: [NoteDoc] {
        vault.visibleNotes(vault.notes.filter { selection.paths.contains($0.path) },
                           unlocked: lock.isUnlocked)
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selection.isActive {
                    bar(chosen)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: selection.isActive)
            .sheet(item: $moving) { subject in
                MoveSheet(subject: subject) { selection.end() }
            }
            .alert("move \(countLabel(chosen.count)) to trash?", isPresented: $confirmTrash) {
                Button("cancel", role: .cancel) {}
                Button("move to trash", role: .destructive) {
                    for note in chosen { vault.delete(note) }
                    selection.end()
                    Haptics.tap()
                }
            } message: {
                Text("trash keeps notes for 30 days.")
            }
    }

    private func bar(_ notes: [NoteDoc]) -> some View {
        let allPinned = !notes.isEmpty && notes.allSatisfy(\.isPinned)
        return VStack(spacing: 4) {
            Text(notes.isEmpty ? "tap the notes you want" : "\(countLabel(notes.count)) selected")
                .font(Theme.label(.caption))
                .foregroundStyle(Theme.faintInk)

            HStack(spacing: 0) {
                Button {
                    vault.flush()
                    moving = .notes(notes)
                } label: { action("move", symbol: "folder") }

                ShareLink(items: notes.map { note in
                    MarkdownNoteShare(title: note.title) { [vault, path = note.path] in
                        try vault.shareableNoteFile(path)
                    }
                }, preview: { SharePreview($0.title) }) {
                    action("share", symbol: "square.and.arrow.up")
                }

                Button {
                    for note in notes { vault.setPinned(!allPinned, note: note) }
                    selection.end()
                    Haptics.success()
                } label: {
                    action(allPinned ? "unpin" : "pin", symbol: allPinned ? "pin.slash" : "pin")
                }

                Button(role: .destructive) { confirmTrash = true } label: {
                    action("trash", symbol: "trash", color: Theme.accent)
                }
            }
            .buttonStyle(.plain)
            .disabled(notes.isEmpty)
            .opacity(notes.isEmpty ? 0.4 : 1)
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
        .padding(.horizontal, 12)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(Theme.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { RowDivider() }
    }

    private func action(_ title: String, symbol: String, color: Color = Theme.ink) -> some View {
        VStack(spacing: 4) {
            // The symbols differ in height; hidden "M" gives them one line.
            Text("M").font(.body).hidden()
                .overlay { Image(systemName: symbol).font(.body) }
            Text(title.lowercased())
                .font(Theme.label(.caption2))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, minHeight: 50)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private func countLabel(_ count: Int) -> String {
        "\(count) note\(count == 1 ? "" : "s")"
    }
}
