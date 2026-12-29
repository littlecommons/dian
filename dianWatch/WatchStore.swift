import Foundation
import Observation
import WatchConnectivity

@Observable
@MainActor
final class WatchStore: NSObject, WCSessionDelegate {
    private(set) var package: WatchTodayPackage?
    private(set) var outbox: [WatchOutboxItem] = []
    private(set) var connectionLabel = "offline copy"

    @ObservationIgnored private let session = WCSession.default
    @ObservationIgnored private let root: URL
    @ObservationIgnored private let packageURL: URL
    @ObservationIgnored private let outboxURL: URL
    @ObservationIgnored private let audioRoot: URL

    override init() {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                 in: .userDomainMask,
                                                 appropriateFor: nil,
                                                 create: true))
            ?? URL.temporaryDirectory
        root = base.appendingPathComponent("DianWatch", isDirectory: true)
        packageURL = root.appendingPathComponent("TodayPackage.json")
        outboxURL = root.appendingPathComponent("Outbox.json")
        audioRoot = root.appendingPathComponent("AudioOutbox", isDirectory: true)
        super.init()

        try? FileManager.default.createDirectory(at: audioRoot,
                                                 withIntermediateDirectories: true)
        loadDurableState()
        if WCSession.isSupported() {
            session.delegate = self
            session.activate()
        }
    }

    var pendingCount: Int { outbox.count }

    func catchText(_ title: String, kind: WatchCatchKind) {
        let written = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !written.isEmpty else { return }
        outbox.append(WatchOutboxItem(
            id: "watch-" + UUID().uuidString.lowercased(),
            kind: .text,
            createdAt: Date(),
            title: written,
            entryKind: kind
        ))
        saveOutbox()
        flushOutbox()
    }

    func newAudioURL() -> URL {
        audioRoot.appendingPathComponent("watch-" + UUID().uuidString.lowercased() + ".m4a")
    }

    func catchAudio(at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        outbox.append(WatchOutboxItem(
            id: url.deletingPathExtension().lastPathComponent,
            kind: .audio,
            createdAt: Date(),
            filename: url.lastPathComponent
        ))
        saveOutbox()
        flushOutbox()
    }

    func requestFreshPackage() {
        guard session.activationState == .activated else { return }
        flushOutbox()
        guard session.isReachable else {
            connectionLabel = "offline copy"
            return
        }
        connectionLabel = "updating…"
        session.sendMessage(["type": "requestSnapshot"], replyHandler: { _ in }, errorHandler: { _ in })
    }

    private func acceptPackage(_ data: Data) {
        guard let decoded = try? JSONDecoder().decode(WatchTodayPackage.self, from: data),
              decoded.schema <= WatchTodayPackage.currentSchema
        else { return }
        do {
            try data.write(to: packageURL, options: .atomic)
            package = decoded
            connectionLabel = "updated"
        } catch {
            // Keep the previous durable package instead of showing a value we
            // could not recover after suspension.
        }
    }

    private func acknowledge(_ id: String) {
        guard let item = outbox.first(where: { $0.id == id }) else { return }
        if item.kind == .audio, let filename = item.filename {
            try? FileManager.default.removeItem(at: audioRoot.appendingPathComponent(filename))
        }
        outbox.removeAll { $0.id == id }
        saveOutbox()
        flushOutbox()
    }

    private func flushOutbox() {
        guard session.activationState == .activated else { return }
        let queuedTextIDs = Set(session.outstandingUserInfoTransfers.compactMap {
            $0.userInfo["id"] as? String
        })
        let queuedFileIDs = Set(session.outstandingFileTransfers.compactMap {
            $0.file.metadata?["id"] as? String
        })

        for item in outbox {
            switch item.kind {
            case .text:
                guard !queuedTextIDs.contains(item.id), let title = item.title else { continue }
                session.transferUserInfo([
                    "type": "textCatch",
                    "id": item.id,
                    "createdAt": item.createdAt.timeIntervalSince1970,
                    "title": title,
                    "entryKind": item.entryKind?.rawValue ?? WatchCatchKind.task.rawValue
                ])
            case .audio:
                guard !queuedFileIDs.contains(item.id), let filename = item.filename else { continue }
                let url = audioRoot.appendingPathComponent(filename)
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                session.transferFile(url, metadata: [
                    "type": "audioCatch",
                    "id": item.id,
                    "createdAt": item.createdAt.timeIntervalSince1970
                ])
            }
        }
    }

    private func loadDurableState() {
        if let data = try? Data(contentsOf: packageURL),
           let decoded = try? JSONDecoder().decode(WatchTodayPackage.self, from: data),
           decoded.schema <= WatchTodayPackage.currentSchema {
            package = decoded
        }
        if let data = try? Data(contentsOf: outboxURL),
           let decoded = try? JSONDecoder().decode([WatchOutboxItem].self, from: data) {
            outbox = decoded
        }
    }

    private func saveOutbox() {
        guard let data = try? JSONEncoder().encode(outbox) else { return }
        try? data.write(to: outboxURL, options: .atomic)
    }

    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in
            guard activationState == .activated else {
                self.connectionLabel = "offline copy"
                return
            }
            if let data = session.receivedApplicationContext["payload"] as? Data {
                self.acceptPackage(data)
            }
            self.flushOutbox()
            self.requestFreshPackage()
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in
            self.connectionLabel = session.isReachable ? "connected" : "offline copy"
            if session.isReachable { self.requestFreshPackage() }
        }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["payload"] as? Data else { return }
        Task { @MainActor in self.acceptPackage(data) }
    }

    nonisolated func session(_ session: WCSession,
                             didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard userInfo["type"] as? String == "ack",
              let id = userInfo["id"] as? String
        else { return }
        Task { @MainActor in self.acknowledge(id) }
    }
}
