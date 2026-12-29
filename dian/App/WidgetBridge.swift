//
//  WidgetBridge.swift
//  dian
//
//  The iPhone side of the widgets. The extension never opens the Markdown
//  vault: this writes `WidgetSnapshot` into the App Group whenever something
//  the widgets show could have changed, and asks WidgetKit to reload only
//  when the bytes actually differ, so note edits and unrelated settings cost
//  none of the reload budget.
//

#if os(iOS)
import Foundation
import WidgetKit

@MainActor
final class WidgetBridge {
    static let shared = WidgetBridge()
    private init() {}

    private weak var vault: VaultStore?
    private var refreshTask: Task<Void, Never>?
    private var hasStarted = false
    /// Survives a later debounced refresh cancelling the activation's one.
    private var reloadPending = false

    /// Called from service startup, so a `DIAN_PREVIEW_VAULT` launch (which
    /// skips services) never reaches the home screen.
    func start(vault: VaultStore) {
        guard !hasStarted else { return }
        hasStarted = true
        self.vault = vault
        vault.widgetChangeHandler = { [weak self] in self?.scheduleRefresh() }
        scheduleRefresh(immediately: true)
    }

    /// The accent changed (a defaults write, not a vault write): byte-
    /// compared, so usually a no-op.
    func refresh() {
        guard hasStarted else { return }
        scheduleRefresh(immediately: true)
    }

    /// The app became active. Writes only if the content changed, but asks
    /// WidgetKit to reload either way: a widget that couldn't read the file
    /// (before the first unlock after a reboot, say) would otherwise wait for
    /// the next real change. Reloads while dian is in the foreground don't
    /// spend the widgets' background budget.
    func refreshOnActivation() {
        guard hasStarted else { return }
        scheduleRefresh(immediately: true, reloadAlways: true)
    }

    private func scheduleRefresh(immediately: Bool = false, reloadAlways: Bool = false) {
        if reloadAlways { reloadPending = true }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(for: .milliseconds(800)) }
            guard !Task.isCancelled else { return }
            self?.writeIfChanged()
        }
    }

    private func writeIfChanged() {
        let reloadAlways = reloadPending
        reloadPending = false
        guard let vault, let url = WidgetSnapshot.fileURL() else { return }
        let snapshot = vault.widgetSnapshot(accent: AccentChoice.current.rawValue)

        if let existing = try? Data(contentsOf: url),
           let previous = try? WidgetSnapshot.decoder().decode(WidgetSnapshot.self, from: existing),
           previous.hasSameContent(as: snapshot) {
            if reloadAlways { WidgetCenter.shared.reloadAllTimelines() }
            return
        }
        guard let data = snapshot.encoded() else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            // Readable after the first unlock, so the Lock Screen can show it.
            try data.write(to: url, options: [.atomic,
                                               .completeFileProtectionUntilFirstUserAuthentication])
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // The widgets are an optional view. A failed write must never
            // interfere with the vault; they keep showing the last snapshot.
        }
    }
}
#endif
