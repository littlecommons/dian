//
//  LocalBackupService.swift
//  dian
//
//  Device-only rolling copies of the Markdown vault. These live beside the
//  vault, outside it, so CloudKit never sees or uploads them.
//

import Foundation
import Observation

private let localBackupLastBackupKey = "localBackupLastAt"

enum LocalBackupCadence: String, CaseIterable, Identifiable {
    case off, hourly, daily, weekly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "off"
        case .hourly: return "every hour"
        case .daily: return "every day"
        case .weekly: return "every week"
        }
    }

    var interval: TimeInterval? {
        switch self {
        case .off: return nil
        case .hourly: return 60 * 60
        case .daily: return 24 * 60 * 60
        case .weekly: return 7 * 24 * 60 * 60
        }
    }
}

@MainActor
@Observable
final class LocalBackupService {
    private(set) var isSaving = false
    private(set) var errorMessage: String?
    private(set) var lastBackupAt: Date? = {
        let timestamp = UserDefaults.standard.double(forKey: localBackupLastBackupKey)
        return timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : nil
    }()

    @ObservationIgnored private var schedulerTask: Task<Void, Never>?
    @ObservationIgnored private weak var vault: VaultStore?
    @ObservationIgnored private var cadence: LocalBackupCadence = .off

    func activate(vault: VaultStore, cadenceRaw: String) {
        self.vault = vault
        cadence = LocalBackupCadence(rawValue: cadenceRaw) ?? .off
        schedulerTask?.cancel()
        schedulerTask = nil

        guard cadence.interval != nil else { return }
        makeBackupIfDue()
        schedulerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                self?.makeBackupIfDue()
            }
        }
    }

    /// Background and inactive phases stop the clock entirely. A missed backup
    /// is made the next time the app is active, never by waking it in secret.
    func deactivate() {
        schedulerTask?.cancel()
        schedulerTask = nil
    }

    private func makeBackupIfDue(now: Date = Date()) {
        guard !isSaving,
              let interval = cadence.interval,
              lastBackupAt.map({ now.timeIntervalSince($0) >= interval }) ?? true,
              let vault else { return }

        vault.flush()
        let source = vault.root
        let backupsRoot = source.deletingLastPathComponent()
            .appendingPathComponent("LocalBackups", isDirectory: true)
        isSaving = true
        errorMessage = nil

        Task {
            do {
                let savedAt = try await Task.detached(priority: .utility) {
                    try Self.copyVault(from: source, into: backupsRoot, at: now)
                    return now
                }.value
                lastBackupAt = savedAt
                UserDefaults.standard.set(savedAt.timeIntervalSince1970,
                                          forKey: localBackupLastBackupKey)
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }

    nonisolated private static func copyVault(from source: URL,
                                               into backupsRoot: URL,
                                               at date: Date) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: backupsRoot, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        let destination = backupsRoot
            .appendingPathComponent("dian-\(formatter.string(from: date))", isDirectory: true)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.copyItem(at: source, to: destination)

        let copies = try fm.contentsOfDirectory(at: backupsRoot,
                                                includingPropertiesForKeys: nil,
                                                options: [.skipsHiddenFiles])
            .filter { $0.hasDirectoryPath && $0.lastPathComponent.hasPrefix("dian-") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for oldCopy in copies.dropFirst(12) {
            try? fm.removeItem(at: oldCopy)
        }
    }
}
