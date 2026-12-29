//
//  DianWatchBridge.swift
//  dian
//
//  The iPhone side of the Watch companion. The phone remains the only writer
//  of Markdown; the Watch receives a compact Today projection and sends back
//  durable Quick Catch commands.
//

#if os(iOS)
import Foundation
import WatchConnectivity

@MainActor
final class DianWatchBridge: NSObject, WCSessionDelegate {
    private weak var vault: VaultStore?
    private let session = WCSession.default
    private var refreshTask: Task<Void, Never>?
    private var hasStarted = false

    func start(vault: VaultStore) {
        guard !hasStarted, WCSession.isSupported() else { return }
        hasStarted = true
        self.vault = vault
        vault.watchChangeHandler = { [weak self] in self?.scheduleSnapshot() }
        session.delegate = self
        session.activate()
        scheduleSnapshot(immediately: true)
    }

    private func scheduleSnapshot(immediately: Bool = false) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(for: .milliseconds(800)) }
            guard !Task.isCancelled else { return }
            self?.sendSnapshot()
        }
    }

    private func sendSnapshot() {
        guard session.activationState == .activated, session.isWatchAppInstalled,
              let vault,
              let data = try? JSONEncoder().encode(vault.watchTodayPackage())
        else { return }
        try? session.updateApplicationContext([
            "type": "todayPackage",
            "schema": WatchTodayPackage.currentSchema,
            "payload": data
        ])
    }

    private func acceptTextCatch(_ message: [String: Any]) {
        guard let vault,
              let id = message["id"] as? String,
              let title = message["title"] as? String
        else { return }

        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if vault.entry(id: id) == nil {
            let rawKind = message["entryKind"] as? String
            let kind = rawKind.flatMap(EntryKind.init(rawValue:)) ?? .task
            vault.add(Entry(id: id, kind: kind, title: trimmed), to: .inbox)
            // Acknowledgement means the catch is durable, not merely visible
            // in the phone's in-memory projection.
            vault.flush()
        }
        acknowledge(id)
    }

    private func acknowledge(_ id: String) {
        guard session.activationState == .activated else { return }
        session.transferUserInfo(["type": "ack", "id": id])
    }

    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in
            if activationState == .activated { self.scheduleSnapshot(immediately: true) }
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.scheduleSnapshot(immediately: true) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in self.scheduleSnapshot(immediately: true) }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard userInfo["type"] as? String == "textCatch" else { return }
        Task { @MainActor in self.acceptTextCatch(userInfo) }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        if message["type"] as? String == "requestSnapshot" {
            Task { @MainActor in
                self.sendSnapshot()
                replyHandler(["accepted": true])
            }
        } else {
            replyHandler(["accepted": false])
        }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // WatchConnectivity's temporary URL is valid only during this callback,
        // so stage it synchronously before hopping to the main actor.
        guard let id = file.metadata?["id"] as? String else { return }
        let createdAt = (file.metadata?["createdAt"] as? Double)
            .map(Date.init(timeIntervalSince1970:)) ?? Date()
        let destination = WatchAudioInboxStore.destinationURL(for: id)
        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if !FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.copyItem(at: file.fileURL, to: destination)
            }
        } catch {
            // No acknowledgement: the Watch retains its own durable outbox.
            return
        }
        Task { @MainActor in
            WatchAudioInboxStore.shared.registerTransferredFile(at: destination,
                                                               createdAt: createdAt)
            self.acknowledge(id)
        }
    }
}
#endif
