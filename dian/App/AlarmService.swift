//
//  AlarmService.swift
//  dian
//
//  Phone alarms are a local projection of explicitly alarmed tasks. They are
//  intentionally not notifications: there is no global default, no fallback
//  notification, and no alarm unless an individual task carries one.
//

#if os(iOS)
import AlarmKit
import CryptoKit
import Foundation
import Observation
import SwiftUI

@Observable
@MainActor
final class DianAlarmService {
    static let shared = DianAlarmService()

    private(set) var lastError: String?

    @ObservationIgnored private weak var vault: VaultStore?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private let fingerprintsKey = "dian.alarm.fingerprints.v1"

    private init() {}

    func start(vault: VaultStore) {
        guard !hasStarted else { return }
        hasStarted = true
        self.vault = vault
        vault.alarmChangeHandler = { [weak self] in self?.scheduleRefresh() }
        scheduleRefresh(immediately: true)
    }

    /// Called only when a person turns on an individual task's alarm.
    /// This permission is never requested by a general setting because no
    /// general alarm setting exists.
    func requestAuthorization() async -> Bool {
        guard #available(iOS 26.0, *) else {
            lastError = "phone alarms require iOS 26 or later."
            return false
        }
        do {
            let state = try await AlarmManager.shared.requestAuthorization()
            if state == .authorized {
                lastError = nil
                scheduleRefresh(immediately: true)
                return true
            }
            lastError = "alarm access is off for dian in settings."
            return false
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    private func scheduleRefresh(immediately: Bool = false) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(for: .milliseconds(700)) }
            guard !Task.isCancelled else { return }
            await self?.rebuild()
        }
    }

    private func rebuild() async {
        guard #available(iOS 26.0, *), let vault else { return }
        await rebuildAlarmKit(from: vault)
    }

    @available(iOS 26.0, *)
    private func rebuildAlarmKit(from vault: VaultStore) async {
        let now = Date()
        var desired: [UUID: (entry: Entry, fire: Date)] = [:]
        for entry in vault.pages.values.flatMap(\.entries) {
            guard entry.kind == .task,
                  entry.state.isOutstanding,
                  let fire = entry.alarmDateTime,
                  fire > now
            else { continue }
            desired[alarmID(for: entry.id)] = (entry, fire)
        }

        let manager = AlarmManager.shared
        do {
            var authorization = manager.authorizationState
            if !desired.isEmpty, authorization == .notDetermined {
                authorization = try await manager.requestAuthorization()
            }
            guard authorization == .authorized else {
                // Do not ask for alarm access merely because the app opened.
                // With no desired alarms there cannot be anything for dian to
                // reconcile before a person has granted access once.
                if desired.isEmpty {
                    saveFingerprints([:])
                    lastError = nil
                } else {
                    lastError = "alarm access is off for dian in settings."
                }
                return
            }

            let existing = try manager.alarms

            // Removing, completing, striking, or migrating a task removes its
            // old system alarm even when no new alarms remain.
            for alarm in existing where desired[alarm.id] == nil {
                try? manager.cancel(id: alarm.id)
            }
            guard !desired.isEmpty else {
                saveFingerprints([:])
                lastError = nil
                return
            }

            let existingByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
            let oldFingerprints = loadFingerprints()
            var nextFingerprints: [String: String] = [:]

            for (id, item) in desired {
                let fingerprint = "\(item.entry.title)|\(item.fire.timeIntervalSince1970)"
                let key = id.uuidString
                nextFingerprints[key] = fingerprint

                let scheduledDate: Date? = {
                    guard let schedule = existingByID[id]?.schedule,
                          case .fixed(let date) = schedule else { return nil }
                    return date
                }()
                let unchanged = scheduledDate.map {
                    abs($0.timeIntervalSince(item.fire)) < 1
                } == true && oldFingerprints[key] == fingerprint
                if unchanged { continue }

                if existingByID[id] != nil { try? manager.cancel(id: id) }
                let attributes = alarmAttributes(for: item.entry)
                let configuration = AlarmManager.AlarmConfiguration<DianAlarmMetadata>.alarm(
                    schedule: .fixed(item.fire),
                    attributes: attributes
                )
                _ = try await manager.schedule(id: id, configuration: configuration)
            }

            saveFingerprints(nextFingerprints)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    @available(iOS 26.0, *)
    private func alarmAttributes(for entry: Entry) -> AlarmAttributes<DianAlarmMetadata> {
        let title = LocalizedStringResource(stringLiteral: entry.title)
        let stop = AlarmButton(text: "stop", textColor: .white,
                               systemImageName: "stop.fill")
        let alert = AlarmPresentation.Alert(title: title, stopButton: stop)
        return AlarmAttributes(
            presentation: AlarmPresentation(alert: alert),
            metadata: DianAlarmMetadata(entryID: entry.id),
            tintColor: .red
        )
    }

    private func alarmID(for entryID: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("dian.task.\(entryID)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    private func loadFingerprints() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: fingerprintsKey) as? [String: String] ?? [:]
    }

    private func saveFingerprints(_ values: [String: String]) {
        UserDefaults.standard.set(values, forKey: fingerprintsKey)
    }
}

@available(iOS 26.0, *)
private struct DianAlarmMetadata: AlarmMetadata {
    let entryID: String
}
#endif
