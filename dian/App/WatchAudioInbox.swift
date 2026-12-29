//
//  WatchAudioInbox.swift
//  dian
//
//  Quick Catch recordings are binary sidecars, deliberately outside the
//  Markdown vault. CloudSync uploads them as assets so a catch made on Watch,
//  iPhone, or Mac is available for playback and placement on every device.
//

import Foundation
import Observation
import AVFoundation

struct WatchAudioCapture: Identifiable, Hashable {
    let id: String
    let createdAt: Date
    let url: URL
}

enum VoiceAudioChange: Sendable {
    case saved(VaultSyncItem)
    case deleted(path: String)
}

@Observable
final class WatchAudioInboxStore {
    static let shared = WatchAudioInboxStore()

    private(set) var captures: [WatchAudioCapture] = []

    @ObservationIgnored private let root: URL
    @ObservationIgnored var changeHandler: ((VoiceAudioChange) -> Void)?

    init(root: URL? = nil) {
        self.root = root ?? Self.defaultRoot()
        try? FileManager.default.createDirectory(at: self.root,
                                                 withIntermediateDirectories: true)
        reload()
    }

    nonisolated static func defaultRoot() -> URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                 in: .userDomainMask,
                                                 appropriateFor: nil,
                                                 create: true))
            ?? URL.temporaryDirectory
        return base.appendingPathComponent("WatchAudioInbox", isDirectory: true)
    }

    nonisolated static func destinationURL(for id: String) -> URL {
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return defaultRoot().appendingPathComponent((safe.isEmpty ? UUID().uuidString : safe) + ".m4a")
    }

    func newCaptureURL() -> URL {
        root.appendingPathComponent(UUID().uuidString + ".m4a")
    }

    func syncSnapshot() -> [VaultSyncItem] {
        captures.compactMap(syncItem(for:))
    }

    func syncItem(path: String) -> VaultSyncItem? {
        guard let id = Self.captureID(fromSyncPath: path),
              let capture = captures.first(where: { $0.id == id })
        else { return nil }
        return syncItem(for: capture)
    }

    func fileURL(forSyncPath path: String) -> URL? {
        guard let id = Self.captureID(fromSyncPath: path) else { return nil }
        let url = root.appendingPathComponent(id + ".m4a")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        captures = urls
            .filter { $0.pathExtension.lowercased() == "m4a" }
            .map { url in
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
                return WatchAudioCapture(
                    id: url.deletingPathExtension().lastPathComponent,
                    createdAt: values?.contentModificationDate ?? .distantPast,
                    url: url
                )
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func registerTransferredFile(at url: URL, createdAt: Date) {
        try? FileManager.default.setAttributes([.modificationDate: createdAt],
                                               ofItemAtPath: url.path)
        reload()
        if let capture = captures.first(where: { $0.url == url }),
           let item = syncItem(for: capture) {
            changeHandler?(.saved(item))
        }
    }

    func registerLocalRecording(at url: URL, createdAt: Date = Date()) {
        registerTransferredFile(at: url, createdAt: createdAt)
    }

    /// Copy a fetched CKAsset before CloudKit releases its temporary URL.
    /// The file operation runs away from the UI actor; only the small
    /// observable-list refresh returns to it.
    func applyRemoteRecording(from source: URL,
                              path: String,
                              createdAt: Date,
                              refreshesList: Bool = true) async -> Bool {
        guard let id = Self.captureID(fromSyncPath: path) else { return false }
        let destination = root.appendingPathComponent(id + ".m4a")
        let success = await Task.detached(priority: .utility) {
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: destination.deletingLastPathComponent(),
                                       withIntermediateDirectories: true)
                if fm.fileExists(atPath: destination.path) {
                    try fm.removeItem(at: destination)
                }
                try fm.copyItem(at: source, to: destination)
                try fm.setAttributes([.modificationDate: createdAt],
                                     ofItemAtPath: destination.path)
                return true
            } catch {
                return false
            }
        }.value
        if success && refreshesList { reload() }
        return success
    }

    func applyRemoteDeletion(path: String) async -> Bool {
        guard let id = Self.captureID(fromSyncPath: path) else { return false }
        WatchAudioPlayback.shared.stop()
        let destination = root.appendingPathComponent(id + ".m4a")
        let success = await Task.detached(priority: .utility) {
            do {
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                return true
            } catch {
                return false
            }
        }.value
        if success {
            captures.removeAll { $0.id == id }
        }
        return success
    }

    func delete(_ capture: WatchAudioCapture) {
        WatchAudioPlayback.shared.stop()
        do {
            if FileManager.default.fileExists(atPath: capture.url.path) {
                try FileManager.default.removeItem(at: capture.url)
            }
            captures.removeAll { $0.id == capture.id }
            changeHandler?(.deleted(path: Self.syncPath(for: capture.id)))
        } catch {}
    }

    private func syncItem(for capture: WatchAudioCapture) -> VaultSyncItem? {
        let values = try? capture.url.resourceValues(forKeys: [.fileSizeKey,
                                                                .contentModificationDateKey])
        guard let size = values?.fileSize else { return nil }
        let modified = values?.contentModificationDate ?? capture.createdAt
        // `text` is a compact revision fingerprint used by CloudSync's
        // bookkeeping. The recording itself is always sent as a CKAsset.
        let fingerprint = "\(size):\(modified.timeIntervalSince1970)"
        return VaultSyncItem(kind: .audio,
                             path: Self.syncPath(for: capture.id),
                             text: fingerprint,
                             modifiedAt: modified)
    }

    nonisolated private static func syncPath(for id: String) -> String {
        "voice-catches/\(id).m4a"
    }

    nonisolated private static func captureID(fromSyncPath path: String) -> String? {
        guard path.hasPrefix("voice-catches/"),
              path.hasSuffix(".m4a"),
              !path.contains("..") else { return nil }
        let filename = String(path.dropFirst("voice-catches/".count).dropLast(4))
        guard !filename.isEmpty,
              filename.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        else { return nil }
        return filename
    }
}

@Observable
final class VoiceCaptureRecorder {
    private(set) var isRecording = false
    private(set) var errorMessage: String?

    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var recordingURL: URL?
    @ObservationIgnored private var wantsRecording = false

    func toggle(in inbox: WatchAudioInboxStore) async {
        if isRecording {
            finish(in: inbox)
        } else {
            wantsRecording = true
            await start(in: inbox)
        }
    }

    func finish(in inbox: WatchAudioInboxStore) {
        wantsRecording = false
        guard isRecording, let recordingURL else { return }
        recorder?.stop()
        recorder = nil
        self.recordingURL = nil
        isRecording = false
        inbox.registerLocalRecording(at: recordingURL)
    }

    private func start(in inbox: WatchAudioInboxStore) async {
        errorMessage = nil
        let allowed: Bool
        #if os(iOS)
        allowed = await AVAudioApplication.requestRecordPermission()
        #elseif os(macOS)
        allowed = await AVCaptureDevice.requestAccess(for: .audio)
        #else
        allowed = false
        #endif
        guard wantsRecording else { return }
        guard allowed else {
            wantsRecording = false
            errorMessage = "microphone access is off. enable it in system settings."
            return
        }

        WatchAudioPlayback.shared.stop()

        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord,
                                    mode: .spokenAudio,
                                    options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
        } catch {
            wantsRecording = false
            errorMessage = "dian couldn't start the microphone."
            return
        }
        #endif

        let url = inbox.newCaptureURL()
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        do {
            let next = try AVAudioRecorder(url: url, settings: settings)
            next.prepareToRecord()
            guard next.record() else { throw CocoaError(.fileWriteUnknown) }
            recorder = next
            recordingURL = url
            isRecording = true
        } catch {
            wantsRecording = false
            try? FileManager.default.removeItem(at: url)
            errorMessage = "dian couldn't start the recording."
        }
    }
}

@Observable
final class WatchAudioPlayback: NSObject, AVAudioPlayerDelegate {
    static let shared = WatchAudioPlayback()

    private(set) var playingID: String?
    @ObservationIgnored private var player: AVAudioPlayer?

    func toggle(_ capture: WatchAudioCapture) {
        if playingID == capture.id {
            stop()
            return
        }
        do {
            stop()
            let next = try AVAudioPlayer(contentsOf: capture.url)
            next.delegate = self
            next.prepareToPlay()
            guard next.play() else { return }
            player = next
            playingID = capture.id
        } catch {
            stop()
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playingID = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer,
                                                 successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}
