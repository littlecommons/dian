import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import LinkPresentation
#endif

/// What a "share" button asks for.
enum NoteShareRequest: Equatable {
    case notes([String])
    case folder(String, unlocked: Bool)
}

extension View {
    /// Shares notes as Markdown, from this view. The files are written before
    /// the share sheet opens, never while it does: the sheet holds the main
    /// thread until it has them, and only the main thread can read the vault.
    /// `ShareLink` with a `Transferable` made both wait for each other, about
    /// three seconds a note.
    func noteSharing(_ request: Binding<NoteShareRequest?>) -> some View {
        modifier(NoteSharing(request: request))
    }
}

private struct SharedNotes: Identifiable {
    let id = UUID()
    /// The note's `.md`, or a folder of them.
    let url: URL
    /// The folder zipped (iOS): Files and AirDrop take a folder, most apps don't.
    var zip: URL?
}

private struct NoteSharing: ViewModifier {
    @Binding var request: NoteShareRequest?

    @Environment(VaultStore.self) private var vault
    @State private var shared: SharedNotes?
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .background {
                if let shared {
                    ShareSheetAnchor(shared: shared) {
                        if self.shared?.id == shared.id { self.shared = nil }
                    }
                    .id(shared.id)
                    .accessibilityHidden(true)
                }
            }
            .onChange(of: request) { _, asked in
                guard let asked else { return }
                request = nil
                share(asked)
            }
            .alert("couldn\u{2019}t share", isPresented: $failed) {
                Button("ok", role: .cancel) {}
            } message: {
                Text("the notes couldn\u{2019}t be copied. nothing was changed.")
            }
    }

    private func share(_ request: NoteShareRequest) {
        do {
            let url = switch request {
            case .notes(let paths): try vault.shareableNotes(paths)
            case .folder(let folder, let unlocked): try vault.shareableNoteFolder(folder, unlocked: unlocked)
            }
            #if os(iOS)
            guard url.pathExtension != "md" else { return shared = SharedNotes(url: url) }
            Task {
                do {
                    let zip = try await Task.detached { try VaultStore.zipped(url) }.value
                    shared = SharedNotes(url: url, zip: zip)
                } catch { failed = true }
            }
            #else
            shared = SharedNotes(url: url)
            #endif
        } catch { failed = true }
    }
}

#if os(macOS)
/// Opens the Mac's share window once, pointing at this view.
private struct ShareSheetAnchor: NSViewRepresentable {
    let shared: SharedNotes
    let onClose: () -> Void

    func makeNSView(context: Context) -> Anchor { Anchor(url: shared.url, onClose: onClose) }
    func updateNSView(_ view: Anchor, context: Context) {}

    final class Anchor: NSView, NSSharingServicePickerDelegate {
        private var picker: NSSharingServicePicker?
        private let onClose: () -> Void

        init(url: URL, onClose: @escaping () -> Void) {
            self.onClose = onClose
            super.init(frame: .zero)
            picker = NSSharingServicePicker(items: [url])
            picker?.delegate = self
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // After this layout pass, so it points at the right place.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, let picker = self.picker else { return }
                self.picker = nil
                picker.show(relativeTo: self.bounds, of: self, preferredEdge: .maxY)
            }
        }

        func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
            DispatchQueue.main.async { [onClose] in onClose() }
        }
    }
}
#else
/// Opens the share sheet once; on an iPad it points at this view.
private struct ShareSheetAnchor: UIViewControllerRepresentable {
    let shared: SharedNotes
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> Anchor { Anchor(shared: shared, onClose: onClose) }
    func updateUIViewController(_ controller: Anchor, context: Context) {}

    final class Anchor: UIViewController {
        private var shared: SharedNotes?
        private let onClose: () -> Void

        init(shared: SharedNotes, onClose: @escaping () -> Void) {
            self.shared = shared
            self.onClose = onClose
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let shared else { return }
            self.shared = nil
            let sheet = UIActivityViewController(activityItems: [NoteShareItem(shared)],
                                                 applicationActivities: nil)
            sheet.completionWithItemsHandler = { [onClose] activity, completed, _, _ in
                // Backing out of one app leaves the sheet open for another.
                if activity == nil || completed { onClose() }
            }
            sheet.popoverPresentationController?.sourceView = view
            sheet.popoverPresentationController?.sourceRect = view.bounds
            present(sheet, animated: true)
        }
    }
}

/// Says "markdown", where the sheet would guess plain text, and gives a folder
/// to what can keep one.
private final class NoteShareItem: NSObject, UIActivityItemSource {
    private let shared: SharedNotes

    init(_ shared: SharedNotes) { self.shared = shared }

    private var file: URL { shared.zip ?? shared.url }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { file }

    func activityViewController(_ controller: UIActivityViewController,
                                itemForActivityType type: UIActivity.ActivityType?) -> Any? {
        type == .airDrop || type?.rawValue.contains("SaveToFiles") == true ? shared.url : file
    }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = shared.url.lastPathComponent
        // The second line is this address's last part, and there's no other
        // way to choose it.
        metadata.originalURL = URL(fileURLWithPath: shared.zip == nil ? "markdown" : "folder of markdown notes")
        return metadata
    }
}
#endif
