//
//  CloudSync.swift
//  dian
//
//  One private CloudKit record per vault item. Markdown remains the local
//  source of truth; CKSyncEngine supplies scheduling, pushes, and change tokens.
//

import CloudKit
import Network
import CryptoKit
import Foundation
import Observation

/// CKFetchRecordZoneChangesOperation delivers records through callbacks. Keep
/// their mutable accumulation synchronized and outside the sync actor so a
/// complete-zone audit can bridge cleanly into async/await.
nonisolated private final class CompleteZoneFetch: @unchecked Sendable {
    private let lock = NSLock()
    private var records: [CKRecord] = []
    private var firstError: Error?

    func accept(_ result: Result<CKRecord, Error>) {
        lock.lock()
        defer { lock.unlock() }
        switch result {
        case .success(let record): records.append(record)
        case .failure(let error):
            if firstError == nil { firstError = error }
        }
    }

    func result() throws -> [CKRecord] {
        lock.lock()
        defer { lock.unlock() }
        if let firstError { throw firstError }
        return records
    }
}

@Observable
@MainActor
final class CloudSyncStatus {
    enum Phase: Equatable {
        case starting
        case syncing
        case upToDate
        case waiting
        case notSignedIn
        case updateRequired(Int, String?)
        case failed(String)
    }

    var phase: Phase = .starting
    var lastSyncedAt: Date?
    var pendingChangeCount = 0
    /// When the queue last went from empty to not, or last sent something
    /// while staying non-empty. `SyncBacklog` reads it.
    var waitingSince: Date?
    var isInventoryVerified = false

    var backlogBlocker: SyncBacklog.Blocker {
        switch phase {
        case .notSignedIn:    return .notSignedIn
        case .failed:         return .failing
        case .updateRequired: return .updateRequired
        default:              return .none
        }
    }

    @ObservationIgnored var syncNow: (() -> Void)?
    @ObservationIgnored var resume: (() -> Void)?

    var label: String {
        switch phase {
        case .starting: return "starting…"
        case .syncing: return "syncing…"
        case .upToDate: return isInventoryVerified ? "all files verified" : "sync complete"
        case .waiting: return "waiting for iCloud"
        case .notSignedIn: return "not signed in"
        case .updateRequired: return "update required"
        case .failed: return "needs attention"
        }
    }

    var environmentLabel: String {
        #if DIAN_DEV
        "development · dian dev"
        #elseif DEBUG
        "development · local debug"
        #else
        "production · testflight/app store"
        #endif
    }

    var detail: String? {
        switch phase {
        case .failed(let message): return message
        case .notSignedIn: return "sign in to iCloud in system settings to sync this vault."
        case .waiting: return "changes are safe on this device and will retry automatically."
        case .updateRequired(let format, let build):
            let writer = build.map { " by build \($0)" } ?? ""
            return "this vault was written\(writer) in format \(format). update dian before syncing; local changes remain safe on this device."
        default: return nil
        }
    }

    func requestSync() { syncNow?() }

    /// The app came back to the foreground: finish connecting if launch
    /// couldn't (no network yet, iCloud unavailable for a moment).
    func requestResume() { resume?() }
}

actor VaultCloudSync {
    static let containerIdentifier = "iCloud.com.may.dian"

    private static let recordType = "VaultItem"
    private static let zoneID = CKRecordZone.ID(zoneName: "dian-vault",
                                                ownerName: CKCurrentUserDefaultName)

    private struct RecordMetadata: Codable {
        var kind: VaultSyncItemKind
        var path: String
        var systemFields: Data?
        var baseText: String?
    }

    private struct MetadataFile: Codable {
        var records: [String: RecordMetadata] = [:]
    }

    private struct SentPayload {
        var text: String?
        /// Uploads use disposable staging files so an edit or deletion cannot
        /// invalidate a CKAsset while CloudKit is still reading it.
        var temporaryAssetURL: URL?
    }

    /// CloudKit keeps completely separate databases for development builds and
    /// distributed builds. Its change tokens and encoded record system fields
    /// are valid only in the database that created them.
    private enum PersistenceEnvironment: String {
        case development
        case production

        static var current: Self {
            #if DEBUG || DIAN_DEV
            .development
            #else
            // TestFlight and App Store builds are Release builds and CloudKit
            // routes them to the production environment.
            .production
            #endif
        }
    }

    private let vault: VaultStore
    private let voiceAudioInbox: WatchAudioInboxStore
    private let status: CloudSyncStatus
    private let container: CKContainer
    private let vaultRoot: URL
    private let supportRoot: URL
    private let stateURL: URL
    private let metadataURL: URL
    private let assetsRoot: URL
    private let environmentURL: URL

    private var syncEngine: CKSyncEngine?
    private var metadata: MetadataFile
    private var sentPayloads: [String: SentPayload] = [:]
    private var shouldLoadPersistedEngineState = true
    private var hasStarted = false
    private var isCompatibilityBlocked = false
    /// Record uploads wait for one reader-first fetch. This prevents queued
    /// offline edits from racing ahead of a newer vault-format warning.
    private var canSendRecords = false
    /// Connecting (account, zone, that first fetch) can fail at launch: a Mac
    /// opening dian at login or on wake before the network is up. It used to
    /// be tried once, so a failed launch sent nothing for the rest of the
    /// session (tasks added on the Mac reached the iPhone days later, when
    /// dian was reopened). Now it's retried: in the foreground, on Sync now,
    /// on iCloud sign-in, and on a backoff timer for a Mac left open behind
    /// other windows.
    private var isConnecting = false
    private var retryTask: Task<Void, Never>?
    private var retryDelaySeconds: UInt64 = 30
    /// Wi-Fi coming back reconnects (or sends) at once, rather than waiting
    /// for the backoff, which can be 10 minutes after a long offline spell.
    private var pathMonitor: NWPathMonitor?
    private var networkWasUp = true

    init(vault: VaultStore,
         status: CloudSyncStatus,
         voiceAudioInbox: WatchAudioInboxStore) {
        self.vault = vault
        self.status = status
        self.voiceAudioInbox = voiceAudioInbox
        self.container = CKContainer(identifier: Self.containerIdentifier)
        self.vaultRoot = vault.root
        self.supportRoot = vault.root.deletingLastPathComponent()
            .appendingPathComponent("CloudSync", isDirectory: true)
        self.stateURL = supportRoot.appendingPathComponent("engine-state.json")
        self.metadataURL = supportRoot.appendingPathComponent("records.json")
        self.assetsRoot = supportRoot.appendingPathComponent("Assets", isDirectory: true)
        self.environmentURL = supportRoot.appendingPathComponent("environment.txt")
        self.metadata = MetadataFile()
    }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        metadata = Self.loadMetadata(from: metadataURL)

        do {
            try preparePersistenceForCurrentEnvironment()
        } catch {
            await setPhase(.failed("could not prepare iCloud sync state. your journal is still safe on this device."))
            return
        }
        await MainActor.run {
            vault.diskChangeHandler = { [weak self] change in
                Task { await self?.localDiskDidChange(change) }
            }
            voiceAudioInbox.changeHandler = { [weak self] change in
                Task { await self?.localAudioDidChange(change) }
            }
            status.syncNow = { [weak self] in
                Task { await self?.synchronizeNow() }
            }
            status.resume = { [weak self] in
                Task { await self?.resume() }
            }
        }
        initializeEngine()
        watchNetwork()
        await connect()
    }

    private func watchNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            Task { await self?.networkChanged(up: up) }
        }
        monitor.start(queue: DispatchQueue(label: "dian.sync.network"))
        pathMonitor = monitor
    }

    private func networkChanged(up: Bool) async {
        let cameBack = up && !networkWasUp
        networkWasUp = up
        guard cameBack, let syncEngine else { return }
        if !canSendRecords {
            retryTask?.cancel()
            retryTask = nil
            retryDelaySeconds = 30
            await connect()
        } else if !syncEngine.state.pendingRecordZoneChanges.isEmpty {
            try? await syncEngine.sendChanges()
            await updateVisibleStatus(finished: true)
        }
    }

    /// Finish connecting if it hasn't happened yet. Cheap when connected.
    func resume() async {
        guard hasStarted, !canSendRecords, !isCompatibilityBlocked else { return }
        await connect()
    }

    private func connect() async {
        guard !isConnecting, !canSendRecords, !isCompatibilityBlocked else { return }
        isConnecting = true
        defer { isConnecting = false }

        guard await updateAccountStatus() else {
            scheduleRetry()
            return
        }
        guard let syncEngine else { return }
        syncEngine.state.add(pendingDatabaseChanges: [
            .saveZone(CKRecordZone(zoneID: Self.zoneID))
        ])

        // Create/confirm the zone, pull first, then advertise the local vault.
        // Pulling first prevents a second device's existing journal from being
        // mistaken for a blank server during first launch.
        do {
            try await syncEngine.sendChanges()
            try await syncEngine.fetchChanges()
            guard !isCompatibilityBlocked else { return }
            canSendRecords = true
            retryTask?.cancel()
            retryTask = nil
            retryDelaySeconds = 30
            // Metadata already knows the last uploaded body. Re-advertising
            // every Markdown file on every launch made an unchanged vault do
            // hundreds of main-thread reads and unnecessary record saves.
            await enqueueCurrentVault(onlyUnsynced: true)
            try await syncEngine.sendChanges()
            await updateVisibleStatus(finished: true)
        } catch let error as CKError {
            await reflect(error)
            if !canSendRecords { scheduleRetry() }
        } catch {
            await setPhase(.failed(error.localizedDescription))
            if !canSendRecords { scheduleRetry() }
        }
    }

    /// 30 s, then doubling to 10 minutes, until connecting works.
    private func scheduleRetry() {
        guard retryTask == nil else { return }
        let delay = retryDelaySeconds
        retryDelaySeconds = min(retryDelaySeconds * 2, 600)
        retryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.retryFired()
        }
    }

    private func retryFired() async {
        retryTask = nil
        await resume()
    }

    func synchronizeNow() async {
        guard let syncEngine else { return }
        guard !isCompatibilityBlocked else { return }
        // Nothing can be sent before connecting; Sync now is a way to retry.
        if !canSendRecords {
            await connect()
            guard canSendRecords else { return }
        }
        await MainActor.run {
            status.isInventoryVerified = false
            status.phase = .syncing
        }
        do {
            try await syncEngine.fetchChanges()
            let serverRecords = try await fetchCompleteServerInventory()
            guard await applyCompleteServerInventory(serverRecords) else { return }
            await enqueueFilesMissingFromServer(serverRecords)
            try await syncEngine.sendChanges()
            await updateVisibleStatus(finished: true, inventoryVerified: true)
        } catch let error as CKError {
            await reflect(error)
        } catch {
            await setPhase(.failed(error.localizedDescription))
        }
    }

    private func initializeEngine() {
        let serialization: CKSyncEngine.State.Serialization? = {
            guard shouldLoadPersistedEngineState else { return nil }
            guard let data = try? Data(contentsOf: stateURL) else { return nil }
            return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
        }()
        var configuration = CKSyncEngine.Configuration(
            database: container.privateCloudDatabase,
            stateSerialization: serialization,
            delegate: self
        )
        configuration.automaticallySync = true
        configuration.subscriptionID = "dian-vault-private-changes"
        syncEngine = CKSyncEngine(configuration)
    }

    private func updateAccountStatus() async -> Bool {
        do {
            switch try await container.accountStatus() {
            case .available:
                await setPhase(.starting)
                return true
            case .noAccount, .restricted:
                await setPhase(.notSignedIn)
                return false
            case .couldNotDetermine, .temporarilyUnavailable:
                await setPhase(.waiting)
                return false
            @unknown default:
                await setPhase(.waiting)
                return false
            }
        } catch {
            await setPhase(.waiting)
            return false
        }
    }

    // MARK: Local changes

    private func localDiskDidChange(_ change: VaultDiskChange) async {
        guard let syncEngine else { return }
        await MainActor.run { status.isInventoryVerified = false }
        switch change {
        case .wroteFile(let path):
            if let item = VaultSyncDisk.item(at: vaultRoot, kind: .file, path: path) {
                enqueueSave(item)
            }
        case .wroteItems(let items):
            for item in items { enqueueSave(item) }
        case .deletedFile(let path):
            enqueueDelete(kind: .file, path: path)
        case .createdFolder(let path):
            if let item = VaultSyncDisk.item(at: vaultRoot, kind: .folder, path: path) {
                enqueueSave(item)
            }
        case .deletedDirectory(let path):
            let doomed = metadata.records.filter {
                $0.value.path == path || $0.value.path.hasPrefix(path + "/")
            }
            for (recordName, _) in doomed {
                syncEngine.state.add(pendingRecordZoneChanges: [
                    .deleteRecord(recordID(named: recordName))
                ])
            }
        }
        persistMetadata()
        await updateVisibleStatus()
    }

    private func localAudioDidChange(_ change: VoiceAudioChange) async {
        guard syncEngine != nil else { return }
        await MainActor.run { status.isInventoryVerified = false }
        switch change {
        case .saved(let item): enqueueSave(item)
        case .deleted(let path): enqueueDelete(kind: .audio, path: path)
        }
        persistMetadata()
        await updateVisibleStatus()
    }

    private func enqueueCurrentVault(onlyUnsynced: Bool = false) async {
        let items = await currentVaultSnapshot()
        for item in items {
            let name = recordName(kind: item.kind, path: item.path)
            if onlyUnsynced,
               let known = metadata.records[name],
               known.systemFields != nil,
               known.baseText == item.text {
                continue
            }
            enqueueSave(item)
        }
        persistMetadata()
        await updateVisibleStatus()
    }

    private func enqueueSave(_ item: VaultSyncItem) {
        guard let syncEngine else { return }
        let name = recordName(kind: item.kind, path: item.path)
        var known = metadata.records[name]
            ?? RecordMetadata(kind: item.kind, path: item.path,
                              systemFields: nil, baseText: nil)
        known.kind = item.kind
        known.path = item.path
        metadata.records[name] = known
        syncEngine.state.add(pendingRecordZoneChanges: [
            .saveRecord(recordID(named: name))
        ])
    }

    /// Records this device has deleted (a renamed note's old file, a note
    /// left empty, Trash) but not yet told the server about. A fetched copy
    /// of one is older than that delete: applying it wrote the file back,
    /// which is how a note you'd just named came back beside itself as
    /// "untitled". The engine fetches before it sends, so the window is real:
    /// launch, Sync now, a push. The local delete always wins; it's sent next.
    private func pendingLocalDeletes() -> Set<CKRecord.ID> {
        guard let syncEngine else { return [] }
        var ids: Set<CKRecord.ID> = []
        for change in syncEngine.state.pendingRecordZoneChanges {
            if case .deleteRecord(let id) = change { ids.insert(id) }
        }
        return ids
    }

    private func enqueueDelete(kind: VaultSyncItemKind, path: String) {
        guard let syncEngine else { return }
        let name = recordName(kind: kind, path: path)
        if metadata.records[name] == nil {
            metadata.records[name] = RecordMetadata(kind: kind, path: path,
                                                    systemFields: nil, baseText: nil)
        }
        syncEngine.state.add(pendingRecordZoneChanges: [
            .deleteRecord(recordID(named: name))
        ])
    }

    // MARK: CKSyncEngine delegate

    func handleEvent(_ event: CKSyncEngine.Event,
                     syncEngine: CKSyncEngine) async {
        switch event {
        case .stateUpdate(let update):
            persist(state: update.stateSerialization)
        case .accountChange(let change):
            await handleAccountChange(change)
        case .fetchedRecordZoneChanges(let changes):
            await handleFetched(changes)
        case .sentRecordZoneChanges(let changes):
            await handleSent(changes, syncEngine: syncEngine)
        case .fetchedDatabaseChanges(let changes):
            await handleFetchedDatabaseChanges(changes, syncEngine: syncEngine)
        case .sentDatabaseChanges(let changes):
            await handleSentDatabaseChanges(changes)
        case .willFetchChanges, .willSendChanges:
            await setPhase(.syncing)
        case .didFetchChanges, .didSendChanges:
            await updateVisibleStatus(finished: true)
        case .willFetchRecordZoneChanges, .didFetchRecordZoneChanges:
            break
        @unknown default:
            break
        }
    }

    func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard canSendRecords, !isCompatibilityBlocked else { return nil }
        let changes = syncEngine.state.pendingRecordZoneChanges
            .filter { context.options.scope.contains($0) }

        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { [weak self] id in
            guard let self else { return nil }
            return await self.recordToSave(id, syncEngine: syncEngine)
        }
    }

    private func recordToSave(_ id: CKRecord.ID,
                              syncEngine: CKSyncEngine) async -> CKRecord? {
        guard let known = metadata.records[id.recordName] else {
            syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(id)])
            return nil
        }
        guard let item = await currentSyncItem(kind: known.kind,
                                               path: known.path) else {
            syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(id)])
            syncEngine.state.add(pendingRecordZoneChanges: [.deleteRecord(id)])
            return nil
        }

        let record = known.systemFields.flatMap(decodeRecord)
            ?? CKRecord(recordType: Self.recordType, recordID: id)
        record["kind"] = item.kind.rawValue
        record["path"] = item.path
        record["modifiedAt"] = item.modifiedAt
        record["vaultFormat"] = Int64(VaultFormat.current)
        record["minimumReader"] = Int64(VaultFormat.minimumReader)
        record["writerBuild"] = VaultFormat.writerBuild

        var temporaryAssetURL: URL?
        if item.kind == .audio {
            guard let source = await MainActor.run(body: {
                voiceAudioInbox.fileURL(forSyncPath: item.path)
            }) else {
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(id)])
                syncEngine.state.add(pendingRecordZoneChanges: [.deleteRecord(id)])
                return nil
            }
            let staged = assetsRoot.appendingPathComponent(UUID().uuidString + ".m4a")
            do {
                try FileManager.default.copyItem(at: source, to: staged)
                record["content"] = CKAsset(fileURL: staged)
                record["contentHash"] = item.text
                temporaryAssetURL = staged
            } catch {
                try? FileManager.default.removeItem(at: staged)
                await setPhase(.failed("could not prepare a voice catch for iCloud."))
                return nil
            }
        } else if let text = item.text {
            let url = assetsRoot.appendingPathComponent(UUID().uuidString + ".md")
            do {
                try Data(text.utf8).write(to: url, options: .atomic)
                record["content"] = CKAsset(fileURL: url)
                record["contentHash"] = contentHash(text)
                temporaryAssetURL = url
            } catch {
                await setPhase(.failed("could not prepare a markdown file for iCloud."))
                return nil
            }
        } else {
            record["content"] = nil
            record["contentHash"] = nil
        }

        cleanupPayload(named: id.recordName)
        sentPayloads[id.recordName] = SentPayload(text: item.text,
                                                  temporaryAssetURL: temporaryAssetURL)
        return record
    }

    // MARK: Incoming changes

    private func handleFetched(_ event: CKSyncEngine.Event.FetchedRecordZoneChanges) async {
        guard let syncEngine else { return }
        if let incompatible = event.modifications.lazy
            .map(\.record)
            .compactMap(incompatibleWriter(for:))
            .first {
            isCompatibilityBlocked = true
            await setPhase(.updateRequired(incompatible.format, incompatible.build))
            return
        }
        guard !isCompatibilityBlocked else { return }

        var files: [VaultRemoteFileChange] = []
        var folders: [VaultRemoteFolderChange] = []
        var deletions: [VaultRemoteDeletionChange] = []
        var fetchedMetadata: [String: RecordMetadata] = [:]
        var remoteTextByName: [String: String] = [:]
        var receivedNewAudio = false
        let deletingHere = pendingLocalDeletes()

        for modification in event.modifications {
            let record = modification.record
            guard !deletingHere.contains(record.recordID) else { continue }
            guard record.recordType == Self.recordType,
                  let rawKind = record["kind"] as? String,
                  let kind = VaultSyncItemKind(rawValue: rawKind),
                  let path = record["path"] as? String
            else { continue }

            let name = record.recordID.recordName
            let previous = metadata.records[name]
            var known = RecordMetadata(kind: kind,
                                       path: path,
                                       systemFields: encodeSystemFields(record),
                                       baseText: previous?.baseText)
            switch kind {
            case .folder:
                known.baseText = nil
                folders.append(VaultRemoteFolderChange(id: name, path: path))
            case .file:
                guard let asset = record["content"] as? CKAsset,
                      let url = asset.fileURL,
                      let remoteText = try? String(contentsOf: url, encoding: .utf8)
                else { continue }
                let remoteDate = (record["modifiedAt"] as? Date)
                    ?? record.modificationDate
                    ?? Date()
                files.append(VaultRemoteFileChange(id: name,
                                                   path: path,
                                                   remoteText: remoteText,
                                                   baseText: previous?.baseText,
                                                   remoteModifiedAt: remoteDate))
                remoteTextByName[name] = remoteText
            case .audio:
                guard let asset = record["content"] as? CKAsset,
                      let url = asset.fileURL else { continue }
                let remoteDate = (record["modifiedAt"] as? Date)
                    ?? record.modificationDate
                    ?? Date()
                let serverFingerprint = record["contentHash"] as? String
                let localFingerprint = await voiceAudioInbox.syncItem(path: path)?.text
                if localFingerprint != serverFingerprint {
                    guard await voiceAudioInbox.applyRemoteRecording(
                        from: url,
                        path: path,
                        createdAt: remoteDate,
                        refreshesList: false
                    ) else { continue }
                    receivedNewAudio = true
                }
                known.baseText = serverFingerprint
                metadata.records[name] = known
            }
            fetchedMetadata[name] = known
        }
        if receivedNewAudio { await voiceAudioInbox.reload() }

        for deletion in event.deletions {
            let name = deletion.recordID.recordName
            guard let known = metadata.records[name] else { continue }
            if known.kind == .audio {
                if await voiceAudioInbox.applyRemoteDeletion(path: known.path) {
                    cleanupPayload(named: name)
                    metadata.records[name] = nil
                } else {
                    syncEngine.state.add(pendingRecordZoneChanges: [
                        .saveRecord(recordID(named: name))
                    ])
                }
                continue
            }
            deletions.append(VaultRemoteDeletionChange(id: name,
                                                       kind: known.kind,
                                                       path: known.path,
                                                       baseText: known.baseText))
        }

        // Keep each main-actor turn bounded. A large opening fetch used to do
        // all merging, disk IO, and a whole-vault reparse in one UI-blocking
        // turn. VaultStore now refreshes only touched projections; yielding
        // between small chunks lets scrolling and taps keep being serviced.
        let fetchedFiles = files
        let fetchedFolders = folders
        let fetchedDeletions = deletions
        let chunkSize = 6
        var result = VaultRemoteBatchResult()
        var folderChunk = fetchedFolders

        var fileIndex = 0
        while fileIndex < fetchedFiles.count {
            let end = min(fileIndex + chunkSize, fetchedFiles.count)
            let chunk = Array(fetchedFiles[fileIndex..<end])
            let foldersForChunk = folderChunk
            folderChunk.removeAll()
            let partial = await MainActor.run {
                vault.applyRemoteChanges(files: chunk,
                                         folders: foldersForChunk,
                                         deletions: [])
            }
            result.appliedFiles.append(contentsOf: partial.appliedFiles)
            result.appliedFolderIDs.formUnion(partial.appliedFolderIDs)
            result.deletionResults.merge(partial.deletionResults) { _, new in new }
            fileIndex = end
            await Task.yield()
        }

        // A folder-only event still needs applying.
        if !folderChunk.isEmpty {
            let foldersForChunk = folderChunk
            let partial = await MainActor.run {
                vault.applyRemoteChanges(files: [],
                                         folders: foldersForChunk,
                                         deletions: [])
            }
            result.appliedFolderIDs.formUnion(partial.appliedFolderIDs)
            await Task.yield()
        }

        var deletionIndex = 0
        while deletionIndex < fetchedDeletions.count {
            let end = min(deletionIndex + chunkSize, fetchedDeletions.count)
            let chunk = Array(fetchedDeletions[deletionIndex..<end])
            let partial = await MainActor.run {
                vault.applyRemoteChanges(files: [], folders: [], deletions: chunk)
            }
            result.appliedFiles.append(contentsOf: partial.appliedFiles)
            result.appliedFolderIDs.formUnion(partial.appliedFolderIDs)
            result.deletionResults.merge(partial.deletionResults) { _, new in new }
            deletionIndex = end
            await Task.yield()
        }

        for id in result.appliedFolderIDs {
            if let known = fetchedMetadata[id] { metadata.records[id] = known }
        }

        for applied in result.appliedFiles {
            guard var known = fetchedMetadata[applied.id],
                  let remoteText = remoteTextByName[applied.id]
            else { continue }
            known.baseText = remoteText
            metadata.records[applied.id] = known
            if applied.outcome.text != remoteText {
                syncEngine.state.add(pendingRecordZoneChanges: [
                    .saveRecord(recordID(named: applied.id))
                ])
            }
            if let conflict = applied.conflictItem {
                let conflictName = recordName(kind: conflict.kind, path: conflict.path)
                if metadata.records[conflictName] == nil { enqueueSave(conflict) }
            }
        }

        for deletion in fetchedDeletions {
            if result.deletionResults[deletion.id] == true {
                cleanupPayload(named: deletion.id)
                metadata.records[deletion.id] = nil
            } else {
                syncEngine.state.add(pendingRecordZoneChanges: [
                    .saveRecord(recordID(named: deletion.id))
                ])
            }
        }
        persistMetadata()
    }

    /// A manual sync is also an integrity check. CKSyncEngine's incremental
    /// token can truthfully have no new changes while a device is still
    /// missing an older record (for example after stale local bookkeeping).
    /// Fetching the custom zone from its beginning gives us an independent
    /// inventory to repair both missed downloads and records that never
    /// reached CloudKit. This deliberately avoids CKQuery, which requires a
    /// Production query index and caused `recordName is not marked queryable`.
    private func fetchCompleteServerInventory() async throws -> [CKRecord] {
        let database = container.privateCloudDatabase
        return try await withCheckedThrowingContinuation { continuation in
            let collected = CompleteZoneFetch()
            let configuration = CKFetchRecordZoneChangesOperation.ZoneConfiguration(
                previousServerChangeToken: nil
            )
            let operation = CKFetchRecordZoneChangesOperation(
                recordZoneIDs: [Self.zoneID],
                configurationsByRecordZoneID: [Self.zoneID: configuration]
            )
            operation.fetchAllChanges = true
            operation.recordWasChangedBlock = { _, result in
                collected.accept(result)
            }
            operation.fetchRecordZoneChangesResultBlock = { result in
                switch result {
                case .success:
                    do { continuation.resume(returning: try collected.result()) }
                    catch { continuation.resume(throwing: error) }
                case .failure(let error):
                    continuation.resume(throwing: error)
                }
            }
            database.add(operation)
        }
    }

    /// Apply a full-inventory fetch in small UI batches. This intentionally
    /// does not infer remote deletions from absence: a local-only Markdown
    /// file is safer to upload than erase.
    private func applyCompleteServerInventory(_ records: [CKRecord]) async -> Bool {
        if let incompatible = records.lazy.compactMap(incompatibleWriter(for:)).first {
            isCompatibilityBlocked = true
            await setPhase(.updateRequired(incompatible.format, incompatible.build))
            return false
        }

        let chunkSize = 6
        var index = 0
        while index < records.count {
            let end = min(index + chunkSize, records.count)
            let chunk = records[index..<end]
            var files: [VaultRemoteFileChange] = []
            var folders: [VaultRemoteFolderChange] = []
            var fetchedMetadata: [String: RecordMetadata] = [:]
            var remoteTextByName: [String: String] = [:]
            var receivedNewAudio = false
            let deletingHere = pendingLocalDeletes()

            for record in chunk {
                guard !deletingHere.contains(record.recordID) else { continue }
                guard record.recordType == Self.recordType,
                      let rawKind = record["kind"] as? String,
                      let kind = VaultSyncItemKind(rawValue: rawKind),
                      let path = record["path"] as? String
                else { continue }

                let name = record.recordID.recordName
                let previous = metadata.records[name]
                var known = RecordMetadata(kind: kind,
                                           path: path,
                                           systemFields: encodeSystemFields(record),
                                           baseText: previous?.baseText)
                switch kind {
                case .folder:
                    known.baseText = nil
                    folders.append(VaultRemoteFolderChange(id: name, path: path))
                case .file:
                    guard let asset = record["content"] as? CKAsset,
                          let url = asset.fileURL,
                          let remoteText = try? String(contentsOf: url, encoding: .utf8)
                    else { continue }
                    let remoteDate = (record["modifiedAt"] as? Date)
                        ?? record.modificationDate
                        ?? Date()
                    files.append(VaultRemoteFileChange(id: name,
                                                       path: path,
                                                       remoteText: remoteText,
                                                       baseText: previous?.baseText,
                                                       remoteModifiedAt: remoteDate))
                    remoteTextByName[name] = remoteText
                case .audio:
                    guard let asset = record["content"] as? CKAsset,
                          let url = asset.fileURL else { continue }
                    let remoteDate = (record["modifiedAt"] as? Date)
                        ?? record.modificationDate
                        ?? Date()
                    let serverFingerprint = record["contentHash"] as? String
                    let localFingerprint = await voiceAudioInbox.syncItem(path: path)?.text
                    if localFingerprint != serverFingerprint {
                        guard await voiceAudioInbox.applyRemoteRecording(
                            from: url,
                            path: path,
                            createdAt: remoteDate,
                            refreshesList: false
                        ) else { continue }
                        receivedNewAudio = true
                    }
                    known.baseText = serverFingerprint
                    metadata.records[name] = known
                }
                fetchedMetadata[name] = known
            }
            if receivedNewAudio { await voiceAudioInbox.reload() }

            let filesForChunk = files
            let foldersForChunk = folders
            let result = await MainActor.run {
                vault.applyRemoteChanges(files: filesForChunk,
                                         folders: foldersForChunk,
                                         deletions: [])
            }
            for id in result.appliedFolderIDs {
                if let known = fetchedMetadata[id] { metadata.records[id] = known }
            }
            for applied in result.appliedFiles {
                guard var known = fetchedMetadata[applied.id],
                      let remoteText = remoteTextByName[applied.id]
                else { continue }
                known.baseText = remoteText
                metadata.records[applied.id] = known
                if applied.outcome.text != remoteText {
                    syncEngine?.state.add(pendingRecordZoneChanges: [
                        .saveRecord(recordID(named: applied.id))
                    ])
                }
                if let conflict = applied.conflictItem { enqueueSave(conflict) }
            }

            index = end
            await Task.yield()
        }
        persistMetadata()
        return true
    }

    private func enqueueFilesMissingFromServer(_ records: [CKRecord]) async {
        let serverNames = Set(records.map { $0.recordID.recordName })
        let items = await currentVaultSnapshot()
        for item in items {
            let name = recordName(kind: item.kind, path: item.path)
            if !serverNames.contains(name) { enqueueSave(item) }
        }
        persistMetadata()
        await updateVisibleStatus()
    }

    private func merge(record: CKRecord, queueIfNeeded: Bool) async {
        guard !pendingLocalDeletes().contains(record.recordID) else { return }
        if let incompatible = incompatibleWriter(for: record) {
            isCompatibilityBlocked = true
            await setPhase(.updateRequired(incompatible.format, incompatible.build))
            return
        }
        guard record.recordType == Self.recordType,
              let rawKind = record["kind"] as? String,
              let kind = VaultSyncItemKind(rawValue: rawKind),
              let path = record["path"] as? String
        else { return }

        let name = record.recordID.recordName
        let previous = metadata.records[name]
        var known = RecordMetadata(kind: kind, path: path,
                                   systemFields: encodeSystemFields(record),
                                   baseText: previous?.baseText)

        switch kind {
        case .folder:
            await MainActor.run { vault.applyRemoteFolder(path: path) }
            known.baseText = nil
        case .file:
            guard let asset = record["content"] as? CKAsset,
                  let url = asset.fileURL,
                  let remoteText = try? String(contentsOf: url, encoding: .utf8)
            else { return }
            let remoteDate = (record["modifiedAt"] as? Date)
                ?? record.modificationDate
                ?? Date()
            guard let outcome = await MainActor.run(body: {
                vault.applyRemoteFile(path: path,
                                      text: remoteText,
                                      base: previous?.baseText,
                                      remoteModifiedAt: remoteDate)
            }) else { return }
            known.baseText = remoteText
            metadata.records[name] = known
            if queueIfNeeded, outcome.text != remoteText {
                syncEngine?.state.add(pendingRecordZoneChanges: [
                    .saveRecord(record.recordID)
                ])
            }
            if outcome.conflictText != nil {
                await enqueueNewConflictCopies()
            }
            return
        case .audio:
            guard let asset = record["content"] as? CKAsset,
                  let url = asset.fileURL else { return }
            let remoteDate = (record["modifiedAt"] as? Date)
                ?? record.modificationDate
                ?? Date()
            let serverFingerprint = record["contentHash"] as? String
            let localFingerprint = await voiceAudioInbox.syncItem(path: path)?.text
            if localFingerprint != serverFingerprint {
                guard await voiceAudioInbox.applyRemoteRecording(from: url,
                                                                  path: path,
                                                                  createdAt: remoteDate)
                else { return }
            }
            known.baseText = serverFingerprint
        }
        metadata.records[name] = known
    }

    private func incompatibleWriter(for record: CKRecord) -> (format: Int, build: String?)? {
        let format = (record["vaultFormat"] as? NSNumber)?.intValue ?? 1
        let minimumReader = (record["minimumReader"] as? NSNumber)?.intValue ?? 1
        guard format > VaultFormat.current || minimumReader > VaultFormat.current else {
            return nil
        }
        return (max(format, minimumReader), record["writerBuild"] as? String)
    }

    private func handleFetchedDatabaseChanges(
        _ event: CKSyncEngine.Event.FetchedDatabaseChanges,
        syncEngine: CKSyncEngine
    ) async {
        guard event.deletions.contains(where: { $0.zoneID == Self.zoneID }) else { return }
        // There is no in-app "erase cloud vault" action. If the custom zone
        // disappears externally, preserve the local journal and rebuild it.
        clearSystemFields()
        syncEngine.state.add(pendingDatabaseChanges: [
            .saveZone(CKRecordZone(zoneID: Self.zoneID))
        ])
        await enqueueCurrentVault()
    }

    private func handleSentDatabaseChanges(
        _ event: CKSyncEngine.Event.SentDatabaseChanges
    ) async {
        for failure in event.failedZoneSaves where failure.zone.zoneID == Self.zoneID {
            switch failure.error.code {
            case .networkFailure, .networkUnavailable, .zoneBusy,
                 .serviceUnavailable, .notAuthenticated, .operationCancelled,
                 .accountTemporarilyUnavailable, .requestRateLimited:
                await setPhase(.waiting)
            default:
                await setPhase(.failed(failure.error.localizedDescription))
            }
        }
    }

    // MARK: Sent changes and retries

    private func handleSent(_ event: CKSyncEngine.Event.SentRecordZoneChanges,
                            syncEngine: CKSyncEngine) async {
        if !event.savedRecords.isEmpty || !event.deletedRecordIDs.isEmpty {
            // Progress: the "not in iCloud yet" clock starts again.
            await MainActor.run { status.waitingSince = Date() }
        }
        for record in event.savedRecords {
            let name = record.recordID.recordName
            guard var known = metadata.records[name] else { continue }
            known.systemFields = encodeSystemFields(record)
            if let sent = sentPayloads.removeValue(forKey: name) {
                known.baseText = sent.text
                if let assetURL = sent.temporaryAssetURL {
                    try? FileManager.default.removeItem(at: assetURL)
                }
                let kind = known.kind
                let path = known.path
                let current = await currentSyncItem(kind: kind, path: path)
                if current?.text != sent.text {
                    syncEngine.state.add(pendingRecordZoneChanges: [
                        .saveRecord(record.recordID)
                    ])
                }
            }
            metadata.records[name] = known
        }

        for id in event.deletedRecordIDs {
            metadata.records[id.recordName] = nil
            cleanupPayload(named: id.recordName)
        }

        for failed in event.failedRecordSaves {
            let id = failed.record.recordID
            cleanupPayload(named: id.recordName)
            switch failed.error.code {
            case .serverRecordChanged:
                if let server = failed.error.serverRecord {
                    await merge(record: server, queueIfNeeded: false)
                    syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(id)])
                }
            case .zoneNotFound:
                clearSystemFields()
                syncEngine.state.add(pendingDatabaseChanges: [
                    .saveZone(CKRecordZone(zoneID: Self.zoneID))
                ])
                syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(id)])
            case .unknownItem:
                if var known = metadata.records[id.recordName] {
                    known.systemFields = nil
                    metadata.records[id.recordName] = known
                }
                syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(id)])
            case .networkFailure, .networkUnavailable, .zoneBusy,
                 .serviceUnavailable, .notAuthenticated, .operationCancelled,
                 .accountTemporarilyUnavailable, .requestRateLimited:
                await setPhase(.waiting)
            default:
                await setPhase(.failed(failed.error.localizedDescription))
            }
        }

        for (id, error) in event.failedRecordDeletes {
            switch error.code {
            case .unknownItem:
                metadata.records[id.recordName] = nil
            case .zoneNotFound:
                metadata.records[id.recordName] = nil
                clearSystemFields()
            case .networkFailure, .networkUnavailable, .zoneBusy,
                 .serviceUnavailable, .notAuthenticated, .operationCancelled,
                 .accountTemporarilyUnavailable, .requestRateLimited:
                await setPhase(.waiting)
            default:
                await setPhase(.failed(error.localizedDescription))
            }
        }

        persistMetadata()
        await updateVisibleStatus(finished: true)
    }

    private func handleAccountChange(_ event: CKSyncEngine.Event.AccountChange) async {
        switch event.changeType {
        case .signIn:
            await setPhase(.starting)
            await enqueueCurrentVault(onlyUnsynced: true)
            // Launch may have stopped at "not signed in"; connect now, after
            // this event is handled rather than inside it.
            Task { await self.resume() }
        case .signOut:
            // The Markdown vault remains available locally. Signing out of
            // iCloud must never erase a journal from the device.
            await setPhase(.notSignedIn)
        case .switchAccounts:
            // Keep local data, discard record change tags from the previous
            // account, and merge into the newly selected private database.
            clearServerKnowledge()
            await setPhase(.starting)
            await enqueueCurrentVault()
        @unknown default:
            await setPhase(.waiting)
        }
        persistMetadata()
    }

    // MARK: Persistence and helpers

    /// Invalidates only CloudKit's local bookkeeping when a build moves
    /// between Development and Production. The Markdown vault is a sibling of
    /// `CloudSync/` and is deliberately never touched here. A missing marker is
    /// treated as legacy state and reset once, making an update from builds
    /// released before this safeguard safe as well.
    private func preparePersistenceForCurrentEnvironment() throws {
        let fileManager = FileManager.default
        let current = PersistenceEnvironment.current.rawValue
        let previous = try? String(contentsOf: environmentURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if previous != current {
            shouldLoadPersistedEngineState = false
            metadata = MetadataFile()
            sentPayloads.removeAll()

            for url in [stateURL, metadataURL, assetsRoot]
                where fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
        }

        try fileManager.createDirectory(at: assetsRoot,
                                        withIntermediateDirectories: true)
        try Data(current.utf8).write(to: environmentURL, options: .atomic)
    }

    private func persist(state: CKSyncEngine.State.Serialization) {
        do {
            try FileManager.default.createDirectory(at: supportRoot,
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
        } catch {
            Task { await setPhase(.failed("could not save iCloud sync state.")) }
        }
    }

    private func persistMetadata() {
        do {
            try FileManager.default.createDirectory(at: supportRoot,
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(metadata).write(to: metadataURL, options: .atomic)
        } catch {
            Task { await setPhase(.failed("could not save iCloud record metadata.")) }
        }
    }

    private static func loadMetadata(from url: URL) -> MetadataFile {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(MetadataFile.self, from: data)
        else { return MetadataFile() }
        return decoded
    }

    private func recordID(named name: String) -> CKRecord.ID {
        CKRecord.ID(recordName: name, zoneID: Self.zoneID)
    }

    private func recordName(kind: VaultSyncItemKind, path: String) -> String {
        let digest = SHA256.hash(data: Data("\(kind.rawValue):\(path)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func contentHash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private func encodeSystemFields(_ record: CKRecord) -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archiver)
        archiver.finishEncoding()
        return archiver.encodedData
    }

    private func decodeRecord(_ data: Data) -> CKRecord? {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        unarchiver.requiresSecureCoding = true
        defer { unarchiver.finishDecoding() }
        return CKRecord(coder: unarchiver)
    }

    private func clearSystemFields() {
        for name in metadata.records.keys {
            metadata.records[name]?.systemFields = nil
        }
    }

    private func clearServerKnowledge() {
        for name in metadata.records.keys {
            metadata.records[name]?.systemFields = nil
            metadata.records[name]?.baseText = nil
        }
    }

    /// Commit any live editor draft on the UI actor, then perform the expensive
    /// directory walk and Markdown reads on a utility task.
    private func currentVaultSnapshot() async -> [VaultSyncItem] {
        await MainActor.run { vault.flush() }
        let root = vaultRoot
        let markdown = await Task.detached(priority: .utility) {
            VaultSyncDisk.snapshot(at: root)
        }.value
        let audio = await MainActor.run { voiceAudioInbox.syncSnapshot() }
        return markdown + audio
    }

    private func currentSyncItem(kind: VaultSyncItemKind,
                                 path: String) async -> VaultSyncItem? {
        if kind == .audio {
            return await MainActor.run { voiceAudioInbox.syncItem(path: path) }
        }
        return VaultSyncDisk.item(at: vaultRoot, kind: kind, path: path)
    }

    private func enqueueNewConflictCopies() async {
        let root = vaultRoot
        let items = await Task.detached(priority: .utility) {
            VaultSyncDisk.conflictItems(at: root)
        }.value
        for item in items {
            let name = recordName(kind: item.kind, path: item.path)
            if metadata.records[name] == nil { enqueueSave(item) }
        }
    }

    private func cleanupPayload(named name: String) {
        if let url = sentPayloads.removeValue(forKey: name)?.temporaryAssetURL {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func updateVisibleStatus(finished: Bool = false,
                                     inventoryVerified: Bool = false) async {
        let pending = syncEngine?.state.pendingRecordZoneChanges.count ?? 0
        await MainActor.run {
            if pending == 0 {
                status.waitingSince = nil
            } else if status.pendingChangeCount == 0 || status.waitingSince == nil {
                status.waitingSince = Date()
            }
            status.pendingChangeCount = pending
            switch status.phase {
            case .notSignedIn, .updateRequired, .failed:
                return
            default:
                break
            }
            if finished && pending == 0 {
                status.phase = .upToDate
                status.lastSyncedAt = Date()
                status.isInventoryVerified = inventoryVerified
            } else if pending > 0, status.phase != .syncing {
                status.phase = .waiting
                status.isInventoryVerified = false
            }
        }
    }

    private func setPhase(_ phase: CloudSyncStatus.Phase) async {
        if isCompatibilityBlocked {
            if case .updateRequired = phase {
                await MainActor.run { status.phase = phase }
            }
            return
        }
        await MainActor.run { status.phase = phase }
    }

    private func reflect(_ error: CKError) async {
        switch error.code {
        case .notAuthenticated:
            await setPhase(.notSignedIn)
        case .networkFailure, .networkUnavailable, .zoneBusy,
             .serviceUnavailable, .accountTemporarilyUnavailable,
             .requestRateLimited, .operationCancelled:
            await setPhase(.waiting)
        default:
            await setPhase(.failed(error.localizedDescription))
        }
    }
}

extension VaultCloudSync: CKSyncEngineDelegate {}
