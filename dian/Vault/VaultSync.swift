//
//  VaultSync.swift
//  dian
//
//  The CloudKit layer never reaches into VaultStore's in-memory collections.
//  It exchanges these disk-shaped values instead, keeping Markdown as the
//  source of truth and making remote reloads testable without CloudKit.
//

import Foundation

enum VaultSyncItemKind: String, Codable, Sendable {
    case file
    case folder
    /// A Quick Catch voice recording. Audio remains a binary sidecar rather
    /// than pretending to be a Markdown note, but shares the vault's private
    /// CloudKit zone and offline queue.
    case audio
}

struct VaultSyncItem: Equatable, Sendable {
    var kind: VaultSyncItemKind
    var path: String
    var text: String?
    var modifiedAt: Date
}

/// A losing Markdown document preserved by the three-way merge. Conflict files
/// are syncable vault artifacts, but never live journal pages.
struct VaultConflictCopy: Identifiable, Equatable, Sendable {
    var id: String { path }
    var path: String
    var originalPath: String
    var createdAt: Date
}

struct VaultRemoteFileChange: Sendable {
    var id: String
    var path: String
    var remoteText: String
    var baseText: String?
    var remoteModifiedAt: Date
}

struct VaultRemoteFolderChange: Sendable {
    var id: String
    var path: String
}

struct VaultRemoteDeletionChange: Sendable {
    var id: String
    var kind: VaultSyncItemKind
    var path: String
    var baseText: String?
}

struct VaultAppliedRemoteFile: Sendable {
    var id: String
    var outcome: VaultMergeOutcome
    var conflictItem: VaultSyncItem?
}

struct VaultRemoteBatchResult: Sendable {
    var appliedFiles: [VaultAppliedRemoteFile] = []
    var appliedFolderIDs: Set<String> = []
    var deletionResults: [String: Bool] = [:]

    /// CKSyncEngine owns the aggregation off the UI actor; the payload itself
    /// is Sendable and contains no observable store state.
    nonisolated init() {}
}

/// File reads used by CloudKit do not need the observable store. Keeping them
/// here lets a sync actor scan a large Markdown vault without occupying the UI
/// actor. The store still flushes editor drafts before a full snapshot begins.
enum VaultSyncDisk {
    nonisolated static func snapshot(at root: URL) -> [VaultSyncItem] {
        let fm = FileManager.default
        let rootParts = canonicalParts(of: root)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey]
        var result: [VaultSyncItem] = []

        let enumerator = fm.enumerator(at: root,
                                       includingPropertiesForKeys: Array(keys),
                                       options: [.skipsHiddenFiles])
        while let url = enumerator?.nextObject() as? URL {
            let parts = relativeParts(of: url, under: rootParts)
            guard !parts.isEmpty else { continue }
            let path = parts.joined(separator: "/")
            let values = try? url.resourceValues(forKeys: keys)

            if values?.isDirectory == true {
                if parts.first == "notes", parts.count > 1 {
                    result.append(VaultSyncItem(kind: .folder,
                                                path: path,
                                                text: nil,
                                                modifiedAt: values?.contentModificationDate ?? .distantPast))
                }
                continue
            }

            guard url.pathExtension == "md",
                  let text = try? String(contentsOf: url, encoding: .utf8)
            else { continue }
            result.append(VaultSyncItem(kind: .file,
                                        path: path,
                                        text: text,
                                        modifiedAt: values?.contentModificationDate ?? .distantPast))
        }
        return result.sorted { ($0.kind.rawValue, $0.path) < ($1.kind.rawValue, $1.path) }
    }

    nonisolated static func item(at root: URL,
                                 kind: VaultSyncItemKind,
                                 path: String) -> VaultSyncItem? {
        guard isSafe(path: path, kind: kind) else { return nil }
        let url = root.appendingPathComponent(path)
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey,
                                                        .contentModificationDateKey])
        switch kind {
        case .file:
            guard values?.isDirectory == false,
                  let text = try? String(contentsOf: url, encoding: .utf8)
            else { return nil }
            return VaultSyncItem(kind: .file, path: path, text: text,
                                 modifiedAt: values?.contentModificationDate ?? .distantPast)
        case .folder:
            guard values?.isDirectory == true else { return nil }
            return VaultSyncItem(kind: .folder, path: path, text: nil,
                                 modifiedAt: values?.contentModificationDate ?? .distantPast)
        case .audio:
            // Audio lives in WatchAudioInboxStore, outside the Markdown root.
            return nil
        }
    }

    nonisolated static func conflictCopies(at root: URL, resolved: Bool = false) -> [VaultConflictCopy] {
        let prefix = resolved ? "conflicts/resolved" : "conflicts"
        let conflictRoot = root.appendingPathComponent(prefix, isDirectory: true)
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: conflictRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        return urls.compactMap { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey,
                                                            .isRegularFileKey])
            guard values?.isRegularFile == true, url.pathExtension == "md" else { return nil }
            let filename = url.lastPathComponent
            let encodedOriginal = filename.range(of: "--").map {
                String(filename[$0.upperBound...])
            } ?? filename
            let originalPath: String
            if encodedOriginal.hasPrefix("v2-") {
                let encodedPath = String(encodedOriginal.dropFirst(3))
                originalPath = encodedPath.removingPercentEncoding ?? encodedPath
            } else {
                // Compatibility with conflict copies made before paths used
                // unambiguous percent encoding.
                originalPath = encodedOriginal.replacingOccurrences(of: "--", with: "/")
            }
            return VaultConflictCopy(
                path: "\(prefix)/\(filename)",
                originalPath: originalPath,
                createdAt: values?.contentModificationDate ?? .distantPast
            )
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    nonisolated static func conflictItems(at root: URL) -> [VaultSyncItem] {
        conflictCopies(at: root).compactMap {
            item(at: root, kind: .file, path: $0.path)
        }
    }

    nonisolated private static func isSafe(path: String,
                                            kind: VaultSyncItemKind) -> Bool {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.split(separator: "/", omittingEmptySubsequences: false).contains("..")
        else { return false }
        switch kind {
        case .file: return URL(fileURLWithPath: path).pathExtension == "md"
        case .folder: return path.hasPrefix("notes/")
        case .audio: return false
        }
    }

    nonisolated private static func canonicalParts(of url: URL) -> [String] {
        url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
    }

    nonisolated private static func relativeParts(of url: URL,
                                                   under rootParts: [String]) -> [String] {
        let parts = canonicalParts(of: url)
        guard parts.count > rootParts.count,
              Array(parts.prefix(rootParts.count)) == rootParts
        else { return [] }
        return Array(parts.dropFirst(rootParts.count))
    }
}

enum VaultDiskChange: Sendable {
    case wroteFile(String)
    /// A bulk operation has already prepared these files. Carrying their text
    /// prevents sync from rereading hundreds of files on the main actor.
    case wroteItems([VaultSyncItem])
    case deletedFile(String)
    case createdFolder(String)
    case deletedDirectory(String)
}

struct VaultMergeOutcome: Equatable, Sendable {
    var text: String
    /// A complete copy of the losing document when prose changed on both
    /// devices. Entry-only conflicts are merged by stable bullet id instead.
    var conflictText: String?
}

enum VaultConflictMerger {
    /// Three-way merge for one Markdown file. Prose/frontmatter is LWW while
    /// the entry section is merged by dian's stable bullet IDs.
    static func merge(base: String?,
                      local: String,
                      remote: String,
                      path: String,
                      remoteWins: Bool) -> VaultMergeOutcome {
        if local == remote { return VaultMergeOutcome(text: local, conflictText: nil) }
        if let base, local == base { return VaultMergeOutcome(text: remote, conflictText: nil) }
        if let base, remote == base { return VaultMergeOutcome(text: local, conflictText: nil) }

        let localDoc = MarkdownDocument.parse(local)
        let remoteDoc = MarkdownDocument.parse(remote)
        let baseDoc = base.map(MarkdownDocument.parse)

        // Ritual completion is monotonic. Two devices may open/close
        // different periods while offline, so last-writer-wins would make a
        // completed ritual reappear. Union the ledger instead.
        if localDoc["type"] == "rituals", remoteDoc["type"] == "rituals" {
            var winner = remoteWins ? remoteDoc : localDoc
            let seen = Set(ritualIDs(in: localDoc)).union(ritualIDs(in: remoteDoc))
            winner.ensureSections(["Seen"])
            winner.setBody(seen.sorted().map { "- \($0)" }.joined(separator: "\n"),
                           of: "Seen")
            return VaultMergeOutcome(text: winner.serialize(), conflictText: nil)
        }

        guard localDoc["type"] == remoteDoc["type"],
              let home = pageRef(for: remoteDoc, path: path),
              !home.entrySection.isEmpty
        else {
            return VaultMergeOutcome(text: remoteWins ? remote : local,
                                     conflictText: remoteWins ? local : remote)
        }

        let heading = home.entrySection
        let localEntries = EntryCodec.decode(section: localDoc.body(of: heading), home: home)
        let remoteEntries = EntryCodec.decode(section: remoteDoc.body(of: heading), home: home)
        let baseEntries = baseDoc.map {
            EntryCodec.decode(section: $0.body(of: heading), home: home)
        } ?? []

        let mergedEntries = mergeEntries(base: baseEntries,
                                         local: localEntries,
                                         remote: remoteEntries,
                                         remoteWins: remoteWins)
        var winner = remoteWins ? remoteDoc : localDoc
        winner.setBody(EntryCodec.encode(mergedEntries), of: heading)

        let proseConflict: Bool
        if let baseDoc {
            proseConflict = prose(of: localDoc, excluding: heading) != prose(of: baseDoc, excluding: heading)
                && prose(of: remoteDoc, excluding: heading) != prose(of: baseDoc, excluding: heading)
                && prose(of: localDoc, excluding: heading) != prose(of: remoteDoc, excluding: heading)
        } else {
            proseConflict = prose(of: localDoc, excluding: heading) != prose(of: remoteDoc, excluding: heading)
        }

        return VaultMergeOutcome(text: winner.serialize(),
                                 conflictText: proseConflict ? (remoteWins ? local : remote) : nil)
    }

    private static func ritualIDs(in document: MarkdownDocument) -> [String] {
        document.lines(of: "Seen").compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("- ") else { return nil }
            let id = String(trimmed.dropFirst(2))
            return id.isEmpty ? nil : id
        }
    }

    private static func mergeEntries(base: [Entry],
                                     local: [Entry],
                                     remote: [Entry],
                                     remoteWins: Bool) -> [Entry] {
        // Hand-edited Markdown can contain a duplicated id. Treat the later
        // line as authoritative instead of crashing while building a map.
        let baseByID = base.reduce(into: [String: Entry]()) { $0[$1.id] = $1 }
        let localByID = local.reduce(into: [String: Entry]()) { $0[$1.id] = $1 }
        let remoteByID = remote.reduce(into: [String: Entry]()) { $0[$1.id] = $1 }
        let ids = Set(baseByID.keys).union(localByID.keys).union(remoteByID.keys)

        var resolved: [String: Entry] = [:]
        for id in ids {
            let ancestor = baseByID[id]
            let ours = localByID[id]
            let theirs = remoteByID[id]

            let value: Entry?
            if ours == theirs {
                value = ours
            } else if ours == ancestor {
                value = theirs
            } else if theirs == ancestor {
                value = ours
            } else {
                value = remoteWins ? theirs : ours
            }
            resolved[id] = value
        }

        // Keep the winner's visual order, then append entries that exist only
        // on the other device. IDs make the union deterministic and duplicate-free.
        let preferred = remoteWins ? remote : local
        let other = remoteWins ? local : remote
        var orderedIDs = preferred.map(\.id)
        orderedIDs.append(contentsOf: other.map(\.id).filter { !orderedIDs.contains($0) })
        orderedIDs.append(contentsOf: ids.sorted().filter { !orderedIDs.contains($0) })
        return orderedIDs.compactMap { resolved[$0] }
    }

    private static func prose(of document: MarkdownDocument,
                              excluding entryHeading: String) -> String {
        var copy = document
        copy.setBody("", of: entryHeading)
        return copy.serialize()
    }

    private static func pageRef(for document: MarkdownDocument, path: String) -> PageRef? {
        switch document["type"] {
        case "day":
            return document["date"].map { PageRef(kind: .day, key: $0) }
        case "week":
            return document["week"].map { PageRef(kind: .week, key: $0) }
        case "month":
            return document["month"].map { PageRef(kind: .month, key: $0) }
        case "inbox":
            return .inbox
        case "project":
            return PageRef(kind: .project,
                           key: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
        case "area":
            let parts = path.split(separator: "/")
            guard parts.count >= 2 else { return nil }
            return PageRef(kind: .area, key: String(parts[1]))
        default:
            return nil
        }
    }
}
