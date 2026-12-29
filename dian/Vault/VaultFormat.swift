//
//  VaultFormat.swift
//  dian
//
//  The compatibility contract shared by local Markdown and CloudKit records.
//  Raise `current` only for a change an older build cannot safely understand.
//

import Foundation

enum VaultFormat {
    nonisolated static let current = 1
    nonisolated static let minimumReader = 1

    nonisolated static var writerBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "development"
    }
}
