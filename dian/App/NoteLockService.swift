//
//  NoteLockService.swift
//  dian
//
//  Proving it's you, so the locked notes open.
//
//  Which things are locked is the vault's business (NoteLock.swift). This is
//  only the door: it holds the unlocked-for-now flag, talks to Face ID, and
//  keeps the dian passcode.
//
//  Two rules worth stating out loud, because both are easy to get wrong:
//
//    · The unlock is for this visit only. Leaving the app re-locks, always —
//      no timeout to reason about, no "was it 5 minutes or 15?".
//    · The passcode is never stored. What goes in the Keychain is a random
//      salt and a hash; dian can check a code and cannot recover one. Which is
//      also the honest reason a forgotten dian passcode can't be recovered.
//

import Foundation
import Observation
import CryptoKit

#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

@Observable
@MainActor
final class NoteLockService {

    /// Open for this visit. Reset whenever the app leaves the foreground.
    private(set) var isUnlocked = false

    /// Set when biometrics failed or aren't the method — the interface puts up
    /// the passcode screen in response.
    var isAskingForPasscode = false

    /// The last thing that went wrong, in words a person can act on.
    var lastError: String?

    /// The system's own Face ID or passcode screen is up. It covers dian, which
    /// looks like leaving the app but isn't.
    private(set) var isCheckingIdentity = false

    // MARK: Unlocking

    /// Try to open the lock. Returns true when the notes are now readable;
    /// false either because it failed or because a passcode is being asked for.
    @discardableResult
    func unlock(method: NoteLockMethod, reason: String = "open your locked notes") async -> Bool {
        lastError = nil
        if isUnlocked { return true }

        guard method.usesBiometrics else {
            guard hasPasscode else {
                lastError = "set a dian code on this device first. lock choices sync; the code itself deliberately does not."
                return false
            }
            isAskingForPasscode = true
            return false
        }

        // Only `.device` lets the system offer the device passcode; the other
        // biometric method falls back to dian's own code instead.
        isCheckingIdentity = true
        let outcome = await evaluateBiometrics(reason: reason,
                                               allowsDevicePasscode: method == .device)
        isCheckingIdentity = false
        switch outcome {
        case .success:
            open()
            return true

        case .unavailable:
            // No sensor, or none enrolled. Fall back to whatever this method
            // says comes next rather than leaving the user stuck at a door.
            if method.needsStoredPasscode {
                if hasPasscode {
                    isAskingForPasscode = true
                } else {
                    lastError = "set a dian code on this device first. lock choices sync; the code itself deliberately does not."
                }
            } else {
                lastError = "this device has no way to check it's you. set a device passcode, or switch to a dian passcode in settings."
            }
            return false

        case .failed(let message):
            if method.needsStoredPasscode {
                if hasPasscode {
                    isAskingForPasscode = true
                } else {
                    lastError = "set a dian code on this device first. lock choices sync; the code itself deliberately does not."
                }
            } else {
                lastError = message
            }
            return false

        case .cancelled:
            return false
        }
    }

    /// Check a typed dian passcode. Returns true when it opens the lock.
    @discardableResult
    func submitPasscode(_ code: String) -> Bool {
        guard NoteLockKeychain.verify(code) else {
            lastError = "that isn't the code."
            return false
        }
        isAskingForPasscode = false
        open()
        return true
    }

    func cancelPasscode() {
        isAskingForPasscode = false
    }

    /// Close it again. Called on leaving the foreground, and by the user.
    func lock() {
        isUnlocked = false
        isAskingForPasscode = false
        lastError = nil
    }

    private func open() {
        isUnlocked = true
        lastError = nil
    }

    // MARK: The dian passcode

    var hasPasscode: Bool { NoteLockKeychain.hasPasscode }

    /// Set or replace the dian passcode. Returns false if it's too short to be
    /// worth having.
    @discardableResult
    func setPasscode(_ code: String) -> Bool {
        guard code.count >= 4 else {
            lastError = "use at least four digits."
            return false
        }
        NoteLockKeychain.store(code)
        lastError = nil
        return true
    }

    func clearPasscode() {
        NoteLockKeychain.clear()
    }

    // MARK: Biometrics

    private enum BiometricOutcome {
        case success
        case cancelled
        case unavailable
        case failed(String)
    }

    /// Whether this device can check a face or a fingerprint at all. Drives the
    /// wording in Settings, so we don't offer Face ID on a Mac without it.
    static var biometricsAvailable: Bool {
        #if canImport(LocalAuthentication)
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        #else
        return false
        #endif
    }

    /// What to call it in the interface — "Face ID", "Touch ID", or neither.
    static var biometricName: String {
        #if canImport(LocalAuthentication)
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        else { return "biometrics" }
        switch context.biometryType {
        case .faceID:  return "face id"
        case .touchID: return "touch id"
        default:       return "biometrics"
        }
        #else
        return "biometrics"
        #endif
    }

    private func evaluateBiometrics(reason: String,
                                    allowsDevicePasscode: Bool) async -> BiometricOutcome {
        #if canImport(LocalAuthentication)
        let context = LAContext()
        // `.deviceOwnerAuthenticationWithBiometrics` deliberately excludes the
        // device passcode, which is the entire point of `.biometricPasscode`:
        // the people who know your phone code are often exactly the ones these
        // notes are locked against.
        let policy: LAPolicy = allowsDevicePasscode
            ? .deviceOwnerAuthentication
            : .deviceOwnerAuthenticationWithBiometrics
        // An empty fallback title hides the system's "Enter Passcode" button in
        // the biometrics-only case, where it would lead nowhere.
        if !allowsDevicePasscode { context.localizedFallbackTitle = "" }

        var probeError: NSError?
        guard context.canEvaluatePolicy(policy, error: &probeError) else {
            return .unavailable
        }

        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(policy, localizedReason: reason) { success, error in
                if success {
                    continuation.resume(returning: .success)
                    return
                }
                let code = (error as? LAError)?.code
                switch code {
                case .userCancel, .appCancel, .systemCancel:
                    continuation.resume(returning: .cancelled)
                case .biometryNotAvailable, .biometryNotEnrolled, .biometryLockout:
                    continuation.resume(returning: .unavailable)
                default:
                    continuation.resume(
                        returning: .failed(error?.localizedDescription.lowercased() ?? "that didn't work.")
                    )
                }
            }
        }
        #else
        return .unavailable
        #endif
    }
}

// MARK: - Where the passcode lives

/// The dian passcode, as a salt and a hash in the Keychain.
///
/// Stored `WhenUnlockedThisDeviceOnly`, so it never travels in a backup or to
/// another device. That's the right call for a device-local gate — and it's
/// also the reason a synced dian passcode will need rethinking when sync lands.
enum NoteLockKeychain {
    private static let service = "app.dian.notelock"
    private static let account = "passcode"
    private static let saltBytes = 16

    static var hasPasscode: Bool { read() != nil }

    static func store(_ code: String) {
        let salt = Data((0..<saltBytes).map { _ in UInt8.random(in: 0...255) })
        write(salt + hash(code, salt: salt))
    }

    static func verify(_ code: String) -> Bool {
        guard let record = read(), record.count > saltBytes else { return false }
        let salt = record.prefix(saltBytes)
        let stored = record.dropFirst(saltBytes)
        let candidate = hash(code, salt: Data(salt))
        // Constant-time-ish: compare the whole thing, never short-circuit.
        guard candidate.count == stored.count else { return false }
        var difference: UInt8 = 0
        for (a, b) in zip(candidate, stored) { difference |= a ^ b }
        return difference == 0
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: Primitives

    private static func hash(_ code: String, salt: Data) -> Data {
        Data(SHA256.hash(data: salt + Data(code.utf8)))
    }

    private static func read() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    private static func write(_ data: Data) {
        clear()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }
}
