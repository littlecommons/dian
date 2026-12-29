//
//  NoteLockViews.swift
//  dian
//
//  The door itself: the panel a locked screen shows, and the passcode pad.
//
//  The Notes browser keeps locked rows visible so the notebook does not lose
//  its shape. Contents, previews, and broader discovery remain behind this
//  gate until the user deliberately unlocks the current visit.
//

import SwiftUI

// MARK: - The gate

/// Wraps a screen that may be locked. Shows the content when it's open, and
/// the door when it isn't.
struct NoteLockGate<Content: View>: View {
    /// What's behind this particular door, for the wording.
    var subject: String = "these notes"
    let isLocked: Bool
    @ViewBuilder var content: Content

    @Environment(NoteLockService.self) private var lock

    var body: some View {
        if isLocked && !lock.isUnlocked {
            ZStack {
                Theme.paper.ignoresSafeArea()
                LockedPanel(subject: subject)
            }
        } else {
            content
        }
    }
}

/// The "locked" screen. One button, one explanation, no drama.
struct LockedPanel: View {
    var subject: String = "these notes"

    @Environment(VaultStore.self) private var vault
    @Environment(NoteLockService.self) private var lock
    @State private var showPasscodeSetup = false

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock")
                .font(.system(size: 26))
                .foregroundStyle(Theme.faintInk)

            Text("\(subject) \(subject == "this note" ? "is" : "are") locked.")
                .font(.system(.body, design: .serif))
                .foregroundStyle(Theme.ink)

            Button {
                Haptics.tap()
                if needsLocalCode {
                    showPasscodeSetup = true
                } else {
                    Task { await lock.unlock(method: vault.settings.notesLockMethod) }
                }
            } label: {
                Label(unlockLabel, systemImage: unlockSymbol)
                    .font(Theme.label(.subheadline))
                    .foregroundStyle(Theme.paper)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Theme.ink))
            }
            .buttonStyle(.plain)

            if let error = lock.lastError {
                Text(error)
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.accent)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(40)
        .sheet(isPresented: $showPasscodeSetup) { PasscodeSetupSheet() }
    }

    private var method: NoteLockMethod { vault.settings.notesLockMethod }

    private var unlockLabel: String {
        if needsLocalCode { return "set a code on this device" }
        return method.usesBiometrics && NoteLockService.biometricsAvailable
            ? "unlock with \(NoteLockService.biometricName)"
            : "enter your code"
    }

    private var unlockSymbol: String {
        if needsLocalCode { return "key" }
        return method.usesBiometrics && NoteLockService.biometricsAvailable
            ? "faceid"
            : "lock.open"
    }

    private var needsLocalCode: Bool {
        method.needsStoredPasscode
            && !lock.hasPasscode
            && (!method.usesBiometrics || !NoteLockService.biometricsAvailable)
    }
}

// MARK: - The passcode pad

/// Asks for the dian passcode. Raised by the service whenever the chosen
/// method lands here — either because it's passcode-only, or because Face ID
/// declined and this is the agreed fallback.
struct PasscodeSheet: View {
    @Environment(NoteLockService.self) private var lock
    @Environment(\.dismiss) private var dismiss

    @State private var typed = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.paper.ignoresSafeArea()

                VStack(spacing: 18) {
                    Image(systemName: "lock")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.faintInk)

                    Text("your dian code")
                        .font(.system(.title3, design: .serif))
                        .foregroundStyle(Theme.ink)

                    PasscodeField(text: $typed, focused: $focused)
                        .onSubmit(submit)

                    if let error = lock.lastError {
                        Text(error)
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.accent)
                    }

                    Button(action: submit) {
                        Text("open")
                            .font(.system(.headline, design: .monospaced))
                            .foregroundStyle(Theme.paper)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(typed.count >= 4 ? Theme.ink : Theme.faintInk)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(typed.count < 4)

                    Spacer()
                }
                .padding(24)
            }
            .navigationTitle("locked")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("cancel") {
                        lock.cancelPasscode()
                        dismiss()
                    }
                }
            }
        }
        .tint(Theme.accent)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focused = true }
        }
    }

    private func submit() {
        guard lock.submitPasscode(typed) else {
            Haptics.soft()
            typed = ""
            focused = true
            return
        }
        Haptics.success()
        dismiss()
    }
}

/// A digits-only secure field, styled like the rest of the app.
struct PasscodeField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var prompt: String = "••••"

    var body: some View {
        SecureField("", text: $text, prompt: Text(prompt).foregroundColor(Theme.faintInk))
            .font(.system(.title2, design: .monospaced))
            .multilineTextAlignment(.center)
            .textContentType(.password)
            .focused(focused)
            .padding(.vertical, 10)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
            .frame(maxWidth: 200)
            .numericKeyboard()
            .onChange(of: text) { _, newValue in
                // Digits only, and long enough to be a code rather than a novel.
                let digits = newValue.filter(\.isNumber)
                if digits != newValue { text = digits }
                if text.count > 12 { text = String(text.prefix(12)) }
            }
    }
}

// MARK: - Setting one

/// Choose or change the dian passcode. Typed twice, because a code you can't
/// reproduce a second time is a code you've already forgotten.
struct PasscodeSetupSheet: View {
    @Environment(NoteLockService.self) private var lock
    @Environment(\.dismiss) private var dismiss

    @State private var first = ""
    @State private var second = ""
    @State private var problem: String?
    @FocusState private var firstFocused: Bool
    @FocusState private var secondFocused: Bool

    private var isChanging: Bool { lock.hasPasscode }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.paper.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 18) {
                        Text(isChanging ? "a new dian code" : "choose a dian code")
                            .font(.system(.title3, design: .serif))
                            .foregroundStyle(Theme.ink)

                        Text("four digits or more. dian keeps a hash of it, never the code itself — which also means nobody, including dian, can give it back to you if you forget it.")
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)

                        PasscodeField(text: $first, focused: $firstFocused, prompt: "code")
                        PasscodeField(text: $second, focused: $secondFocused, prompt: "again")

                        if let problem {
                            Text(problem)
                                .font(Theme.label(.caption2))
                                .foregroundStyle(Theme.accent)
                        }

                        Button(action: save) {
                            Text(isChanging ? "change it" : "set it")
                                .font(.system(.headline, design: .monospaced))
                                .foregroundStyle(Theme.paper)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(canSave ? Theme.ink : Theme.faintInk)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!canSave)
                    }
                    .padding(24)
                }
            }
            .navigationTitle(isChanging ? "change code" : "set a code")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("cancel") { dismiss() }
                }
            }
        }
        .tint(Theme.accent)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { firstFocused = true }
        }
    }

    private var canSave: Bool { first.count >= 4 && second.count >= 4 }

    private func save() {
        guard first == second else {
            problem = "those two don't match."
            second = ""
            secondFocused = true
            Haptics.soft()
            return
        }
        guard lock.setPasscode(first) else {
            problem = lock.lastError
            Haptics.soft()
            return
        }
        Haptics.success()
        dismiss()
    }
}

// MARK: - Raising the pad from anywhere

extension View {
    /// Puts up the passcode sheet whenever the service asks for one.
    ///
    /// Applied in exactly one place — `JournalTabs` — and deliberately not on
    /// the screens that trigger an unlock. Several gated screens are alive at
    /// once (a folder, the note pushed on top of it, search behind them), and
    /// every one of them carrying its own `.sheet` bound to the same flag means
    /// several sheets racing to present the moment it flips.
    func passcodePrompt() -> some View {
        modifier(PasscodePrompt())
    }
}

private struct PasscodePrompt: ViewModifier {
    @Environment(NoteLockService.self) private var lock

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { lock.isAskingForPasscode },
            set: { showing in if !showing { lock.cancelPasscode() } }
        )) {
            PasscodeSheet()
        }
    }
}
