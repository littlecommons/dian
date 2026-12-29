//
//  UndoCenter.swift
//  dian
//
//  The single pending undo after a one-tap strike or done (spec 5.7).
//
//  There is no undo stack and no "undo all": a newer action replaces the
//  pending one, so only the last tap can be taken back. Striking stays a
//  deliberate decision; this only catches the mis-tap. The rule for whether
//  an undo may still apply lives in `VaultStore.undo`, where it's tested.
//

import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// A surface that can show the undo bar. Only the frontmost one does.
enum UndoSurface: Hashable {
    /// The journal under every sheet: the tabs on iPhone, the shell on Mac.
    case journal
    /// A sheet that hosts its own bar (the ritual, capture's Search).
    case sheet(UUID)
}

@Observable
final class UndoCenter {
    private(set) var pending: EntryUndo?
    /// Shown for a moment when the entry changed after the action.
    private(set) var showsAlreadyChanged = false
    /// Hosts in presentation order; the journal is always at the bottom.
    private(set) var surfaces: [UndoSurface] = [.journal]

    private var expiry: Task<Void, Never>?

    var frontSurface: UndoSurface { surfaces.last ?? .journal }

    /// Offer an undo for an action that just happened. Replaces any pending one.
    func offer(_ record: EntryUndo?) {
        guard let record else { return }
        pending = record
        showsAlreadyChanged = false
        let verb = record.action == .struck ? "struck" : "done"
        AccessibilityNotification.Announcement("\(verb) \(record.title). undo available.").post()
        expire(record.id, after: Self.voiceOverRunning ? 10 : 5)
    }

    /// Take the pending action back, if the entry is still as it left it.
    func undo(in vault: VaultStore) {
        guard let record = pending, !showsAlreadyChanged else { return }
        if vault.undo(record) {
            Haptics.tap()
            dismiss()
        } else {
            Haptics.soft()
            showsAlreadyChanged = true
            AccessibilityNotification.Announcement("already changed. nothing was undone.").post()
            expire(record.id, after: 1.6)
        }
    }

    func dismiss() {
        expiry?.cancel()
        pending = nil
        showsAlreadyChanged = false
    }

    func enter(_ surface: UndoSurface) {
        guard surface != .journal else { return }
        surfaces.removeAll { $0 == surface }
        surfaces.append(surface)
    }

    func leave(_ surface: UndoSurface) {
        guard surface != .journal else { return }
        surfaces.removeAll { $0 == surface }
    }

    private func expire(_ id: UUID, after seconds: Double) {
        expiry?.cancel()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.pending?.id == id else { return }
            self.dismiss()
        }
    }

    private static var voiceOverRunning: Bool {
        #if os(iOS)
        UIAccessibility.isVoiceOverRunning
        #else
        NSWorkspace.shared.isVoiceOverEnabled
        #endif
    }
}
