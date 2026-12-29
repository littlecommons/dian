import SwiftUI
import UniformTypeIdentifiers

/// What "Share as Markdown" hands the share sheet. The file is staged only
/// when you actually share (`VaultStore.shareableNoteFile` /
/// `shareableNoteFolder`), so it carries the draft you were just writing,
/// and opening the menu costs nothing.
nonisolated struct MarkdownNoteShare: Transferable {
    /// For a preview, where the note itself isn't at hand.
    var title = "note"
    let stage: @MainActor @Sendable () throws -> URL

    /// Built from the extension: `UTType.markdown` is only in the newest SDKs.
    static let markdown = UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: markdown) { share in
            SentTransferredFile(try await MainActor.run { try share.stage() })
        }
    }
}

/// A folder of notes, zipped with its subfolders.
nonisolated struct MarkdownFolderShare: Transferable {
    let stage: @MainActor @Sendable () throws -> URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .zip) { share in
            SentTransferredFile(try await MainActor.run { try share.stage() })
        }
    }
}
