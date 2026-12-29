//
//  RaycastBridge.swift
//  dian
//
//  A tiny local bridge for the private Raycast extension. Raycast reads this
//  projection; it never reads or writes the Markdown vault directly.
//

#if os(macOS)

import Foundation
import Observation

@Observable
@MainActor
final class RaycastBridge {
    @ObservationIgnored private weak var vault: VaultStore?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var resultLog = RaycastResultLog()

    func start(vault: VaultStore) {
        guard !hasStarted else { return }
        hasStarted = true
        self.vault = vault
        vault.raycastChangeHandler = { [weak self] in self?.scheduleSnapshot() }
        scheduleSnapshot(immediately: true)
        LaunchRoute.shared.entryResultHandler = { [weak self] in self?.publish($0) }
    }

    /// The snapshot first, so a list re-read on the answer is already right.
    private func publish(_ result: RaycastEntryResult) {
        writeSnapshot()
        resultLog.append(result)
        guard let folder, let data = try? JSONEncoder().encode(resultLog) else { return }
        try? data.write(to: folder.appendingPathComponent("command-results.json"),
                        options: .atomic)
    }

    private var folder: URL? {
        vault?.root.deletingLastPathComponent()
            .appendingPathComponent("Raycast", isDirectory: true)
    }

    private func scheduleSnapshot(immediately: Bool = false) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(for: .milliseconds(800)) }
            guard !Task.isCancelled else { return }
            self?.writeSnapshot()
        }
    }

    private func writeSnapshot() {
        guard let vault, let folder else { return }
        do {
            try FileManager.default.createDirectory(at: folder,
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let todayData = try encoder.encode(RaycastTodaySnapshot(package: vault.watchTodayPackage()))
            try todayData.write(to: folder.appendingPathComponent("today.json"), options: .atomic)
            let searchData = try encoder.encode(vault.raycastSearchSnapshot())
            try searchData.write(to: folder.appendingPathComponent("search.json"), options: .atomic)
        } catch {
            // Raycast remains an optional local view. A snapshot failure must
            // never interfere with the vault or CloudKit persistence.
        }
    }
}

private struct RaycastSearchSnapshot: Codable {
    var schema = 1
    var generatedAt = Date()
    var commands = RaycastEntryCommand.supported
    var items: [RaycastSearchItem]
}

private struct RaycastSearchItem: Codable {
    var id: String
    var kind: String
    var title: String
    var content: String
    var subtitle: String
    var destination: String
    var state: String?
    var due: Date?
    var startMinute: Int?
}

private extension VaultStore {
    func raycastSearchSnapshot() -> RaycastSearchSnapshot {
        var items: [RaycastSearchItem] = []

        // Locked notes never cross this bridge. Raycast has no authentication
        // relationship with dian, so it cannot inherit a temporary unlock.
        items.append(contentsOf: notes.filter { !isLocked(note: $0) }.map { note in
            RaycastSearchItem(
                id: "note:\(note.path)", kind: "note", title: note.title,
                content: note.body, subtitle: note.folder,
                destination: note.ref.raw, state: nil, due: nil, startMinute: nil
            )
        })

        for page in pages.values {
            items.append(contentsOf: page.entries.map { entry in
                RaycastSearchItem(
                    id: "entry:\(entry.id)", kind: entry.kind.rawValue,
                    title: entry.title, content: entry.detail,
                    subtitle: entry.home.title, destination: entry.home.raw,
                    state: entry.state.rawValue, due: entry.due,
                    startMinute: entry.startMinute
                )
            })
        }

        items.append(contentsOf: longTasks.map { project in
            RaycastSearchItem(
                id: "project:\(project.id)", kind: "project", title: project.title,
                content: project.notes, subtitle: project.spanLabel,
                destination: project.ref.raw,
                state: longTaskState(of: project).rawValue,
                due: project.due, startMinute: nil
            )
        })

        return RaycastSearchSnapshot(items: items)
    }
}

#endif
