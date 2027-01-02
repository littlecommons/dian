//
//  Platform.swift
//  dian
//
//  Cross-platform (iOS + macOS) shims so the rest of the codebase can stay
//  platform-agnostic. Anything that only exists in UIKit/AppKit lives here.
//

import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// Colour helpers (`Color(hex:)`, `Color(light:dark:)`) live in
// ThemeTokens.swift, which the widget extension compiles too.

// MARK: - Haptics (no-op where unavailable)

enum Haptics {
    static func tap() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }
    static func soft() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        #endif
    }
    static func success() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
}

// MARK: - Image from raw Data on any platform

extension Image {
    /// Build an Image from encoded image data, or nil if it can't be decoded.
    static func fromData(_ data: Data) -> Image? {
        #if canImport(UIKit)
        guard let img = UIImage(data: data) else { return nil }
        return Image(uiImage: img)
        #elseif canImport(AppKit)
        guard let img = NSImage(data: data) else { return nil }
        return Image(nsImage: img)
        #else
        return nil
        #endif
    }
}

// MARK: - Toolbar placements that differ by platform

extension ToolbarItemPlacement {
    static var dianLeading: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .navigation
        #endif
    }
    static var dianTrailing: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }

    /// A note's fold button: beside the back button on an iPad, whose tabs
    /// leave too little room for it among the other tools.
    static var noteFold: ToolbarItemPlacement {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad { return .topBarLeading }
        #endif
        return .dianTrailing
    }

    /// A note's … menu. On an iPad the system may never fold it into its own
    /// overflow button, however narrow the window.
    static var noteMenu: ToolbarItemPlacement {
        #if os(iOS)
        if #available(iOS 27.0, *), UIDevice.current.userInterfaceIdiom == .pad {
            return .topBarPinnedTrailing
        }
        #endif
        return .dianTrailing
    }
}

// MARK: - Pasteboard

enum Pasteboard {
    /// Put plain text on the system clipboard.
    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

// MARK: - Keyboard

enum Keyboard {
    /// Resign whatever is focused. Works from anywhere, so a single Done
    /// button can serve every field on a screen.
    static func dismiss() {
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
        #endif
    }
}

#if os(iOS)
/// Fills in the "done" above the keyboard where the system leaves it out.
///
/// When code focuses a field, SwiftUI can leave the keyboard's bar empty: the
/// quick catch tab gets that every time it opens, while the same field tapped
/// by hand gets its button. So a bar that stays empty is swapped for one that
/// looks the same. It sits in the system's own place: it moves with the
/// keyboard, and the page makes room for it.
@MainActor
final class KeyboardDoneBar: NSObject {
    static let shared = KeyboardDoneBar()

    private static let height: CGFloat = 48
    private var isWatching = false
    private weak var field: UIResponder?

    func startWatching() {
        guard !isWatching else { return }
        isWatching = true
        let center = NotificationCenter.default
        for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
            center.addObserver(self, selector: #selector(editingBegan), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(keyboardWillShow),
                           name: UIResponder.keyboardWillShowNotification, object: nil)
    }

    @objc private func editingBegan(_ notification: Notification) {
        field = notification.object as? UIResponder
    }

    /// Not when editing begins: a bar that is going to get its button can
    /// still be empty then. By now it has it, or never will.
    @objc private func keyboardWillShow() {
        guard let field, isEmpty(field.inputAccessoryView) else { return }
        DispatchQueue.main.async { [weak self, weak field] in
            guard let self, let field, field.isFirstResponder, self.isEmpty(field.inputAccessoryView) else { return }
            if let field = field as? UITextView {
                field.inputAccessoryView = self.makeBar()
            } else if let field = field as? UITextField {
                field.inputAccessoryView = self.makeBar()
            }
            field.reloadInputViews()
        }
    }

    /// No bar at all is a field that never asked for one.
    private func isEmpty(_ bar: UIView?) -> Bool {
        bar?.subviews.isEmpty ?? false
    }

    private func makeBar() -> UIView {
        var look: UIButton.Configuration
        if #available(iOS 26.0, *) { look = .glass() } else { look = .gray() }
        look.cornerStyle = .capsule
        look.baseForegroundColor = UIColor(Theme.accent)
        var title = AttributedString("done")
        // The bar's height is fixed, so the largest text sizes stop here.
        let size = min(UIFont.preferredFont(forTextStyle: .body).pointSize, 23)
        title.font = UIFont.systemFont(ofSize: size, weight: .semibold)
        look.attributedTitle = title
        look.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)

        let button = UIButton(configuration: look, primaryAction: UIAction { _ in
            Haptics.tap()
            Keyboard.dismiss()
        })
        button.translatesAutoresizingMaskIntoConstraints = false

        let bar = OpenBar(frame: CGRect(x: 0, y: 0, width: 0, height: Self.height))
        bar.autoresizingMask = .flexibleWidth
        bar.addSubview(button)
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: bar.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            button.topAnchor.constraint(equalTo: bar.topAnchor),
            button.heightAnchor.constraint(equalToConstant: Self.height),
        ])
        return bar
    }

    /// Only the button takes touches; the page shows, and works, beside it.
    private final class OpenBar: UIView {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let hit = super.hitTest(point, with: event)
            return hit === self ? nil : hit
        }
    }
}
#endif

// MARK: - View helpers with platform-specific behaviour

extension View {
    /// A Done button above the keyboard.
    ///
    /// Multi-line fields swallow Return — it inserts a newline rather than
    /// submitting — so without this there's no way out of a description, a
    /// prelude, or a reflection once you're in it. Apply once per screen or
    /// sheet; it covers every field underneath.
    @ViewBuilder func keyboardDone() -> some View {
        #if os(iOS)
        self.toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button {
                    Haptics.tap()
                    Keyboard.dismiss()
                } label: {
                    Text("done").fontWeight(.semibold)
                }
                .tint(Theme.accent)
            }
        }
        .onAppear { KeyboardDoneBar.shared.startWatching() }
        #else
        self
        #endif
    }

    /// A number pad where there is one. Used by the passcode fields — a code is
    /// digits, and the full keyboard only invites something that isn't.
    @ViewBuilder func numericKeyboard() -> some View {
        #if os(iOS)
        self.keyboardType(.numberPad)
        #else
        self
        #endif
    }

    /// Exact durations are typed as minutes. Keep the full desktop field and
    /// use the numeric keyboard where a software keyboard is present.
    @ViewBuilder func durationKeyboard() -> some View {
        #if os(iOS)
        self.keyboardType(.numberPad)
        #else
        self
        #endif
    }

    /// Inline navigation title on iOS; a no-op on macOS (which has no such modifier).
    /// Pass `false` for a tab root that wants the large title. It can't follow a
    /// page in from the edge, so with a reading margin it goes inline too.
    @ViewBuilder func dianInlineTitle(_ inline: Bool = true) -> some View {
        #if os(iOS)
        if inline {
            self.navigationBarTitleDisplayMode(.inline)
        } else {
            modifier(LargeTitle())
        }
        #else
        self
        #endif
    }

    /// Search lives in the navigation-bar drawer on iPhone and the window
    /// toolbar on Mac. The drawer placement is explicitly unavailable on macOS.
    @ViewBuilder func dianSearchable(text: Binding<String>, prompt: String) -> some View {
        #if os(iOS)
        self.searchable(text: text,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: Text(prompt))
        #else
        self.searchable(text: text, placement: .toolbar, prompt: Text(prompt))
        #endif
    }

    /// iPhone naturally gives sheets a useful full-screen canvas. macOS does
    /// not: without an explicit presentation size, content-heavy editors often
    /// open as narrow phone-shaped panels.
    @ViewBuilder func dianMacSheetFrame(minWidth: CGFloat = 600,
                                        idealWidth: CGFloat = 720,
                                        minHeight: CGFloat = 540,
                                        idealHeight: CGFloat = 680) -> some View {
        #if os(macOS)
        self.frame(minWidth: minWidth, idealWidth: idealWidth,
                   minHeight: minHeight, idealHeight: idealHeight)
        #else
        self
        #endif
    }
}

#if os(iOS)
extension EnvironmentValues {
    /// Set by `readingWidth` when the page is narrower than its screen.
    @Entry var pageHasMargin = false
}

private struct LargeTitle: ViewModifier {
    @Environment(\.pageHasMargin) private var pageHasMargin

    func body(content: Content) -> some View {
        content.navigationBarTitleDisplayMode(pageHasMargin ? .inline : .large)
    }
}
#endif
