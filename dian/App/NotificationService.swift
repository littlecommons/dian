//
//  NotificationService.swift
//  dian
//
//  Local notifications are projections of the vault, never another source of
//  task state. They are rebuilt whenever a durable vault mutation lands.
//

import Foundation
import Observation
import UserNotifications

@Observable
@MainActor
final class DianNotificationService {
    static let shared = DianNotificationService()

    @ObservationIgnored private weak var vault: VaultStore?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private let center = UNUserNotificationCenter.current()

    private init() {}

    func start(vault: VaultStore) {
        guard !hasStarted else { return }
        hasStarted = true
        self.vault = vault
        vault.notificationChangeHandler = { [weak self] in self?.scheduleRefresh() }
        scheduleRefresh(immediately: true)
    }

    func settingsChanged() {
        scheduleRefresh(immediately: true)
    }

    private func scheduleRefresh(immediately: Bool = false) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(for: .milliseconds(900)) }
            guard !Task.isCancelled else { return }
            await self?.rebuild()
        }
    }

    private func rebuild() async {
        guard let vault else { return }
        let settings = vault.settings
        let hasSpecificTimedNotification = vault.pages.values.flatMap(\.entries).contains {
            $0.notificationLeadMinutes != nil || $0.notificationAtTime != nil
        }
        let timedEnabled = settings.timedNotificationsEnabled || hasSpecificTimedNotification
        let enabled = settings.dailySummaryNotificationEnabled || timedEnabled

        if enabled {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            guard granted else { return }
        }

        let existing = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix("dian.") }
        center.removePendingNotificationRequests(withIdentifiers: existing)
        guard enabled else { return }

        if settings.dailySummaryNotificationEnabled {
            scheduleDailySummary(vault: vault, settings: settings)
        }
        if timedEnabled {
            scheduleTimedEntries(vault: vault, settings: settings)
        }
    }

    private func scheduleDailySummary(vault: VaultStore, settings: VaultSettings) {
        let openProjects = vault.longTasks.filter { !$0.isArchived && !vault.isComplete($0) }.count
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        var scheduled = 0
        var offset = 0

        // Date-specific requests keep tomorrow's counts truthful even if the
        // app is not relaunched at midnight. Seven summaries leave most of the
        // system's 64-request allowance available for timed entries.
        while scheduled < 7, offset < 9 {
            defer { offset += 1 }
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                  let fire = calendar.date(byAdding: .minute,
                                           value: settings.dailySummaryNotificationMinute,
                                           to: day),
                  fire > Date()
            else { continue }

            let dayEntries = vault.entries(on: day).filter { $0.state.isOutstanding }
            let overdue = vault.overdueEntries(asOf: day).count
            // Match Today's Open tasks section for this notification's day.
            let openTasks = vault.openPeriodTasks(asOf: day).count
            let tasksDue = dayEntries.filter { $0.kind == .task }.count
            let events = dayEntries.filter { $0.kind == .event }.count
            let parts: [String] = [
                overdue > 0 ? "\(overdue) overdue" : nil,
                tasksDue > 0 ? "\(tasksDue) task\(tasksDue == 1 ? "" : "s") due today" : nil,
                events > 0 ? "\(events) event\(events == 1 ? "" : "s") today" : nil,
                openProjects > 0 ? "\(openProjects) open project\(openProjects == 1 ? "" : "s")" : nil,
                openTasks > 0 ? "\(openTasks) open task\(openTasks == 1 ? "" : "s")" : nil
            ].compactMap { $0 }

            let content = UNMutableNotificationContent()
            content.title = "today in dian"
            content.body = parts.isEmpty ? "nothing owed today." : parts.joined(separator: " · ")
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute],
                                                       from: fire),
                repeats: false
            )
            center.add(UNNotificationRequest(identifier: "dian.daily.\(DateKey.day(day))",
                                             content: content,
                                             trigger: trigger))
            scheduled += 1
        }
    }

    private func scheduleTimedEntries(vault: VaultStore, settings: VaultSettings) {
        let now = Date()
        let horizon = now.addingTimeInterval(90 * 86_400)
        let entries = vault.pages.values.flatMap(\.entries).filter {
            $0.state.isOutstanding && $0.startMinute != nil
        }.sorted {
            (($0.date ?? $0.home.anchorDate) ?? .distantFuture)
                < (($1.date ?? $1.home.anchorDate) ?? .distantFuture)
        }
        var requestCount = 0

        for entry in entries {
            let inherits = entry.notificationLeadMinutes == nil && entry.notificationAtTime == nil
            guard (!inherits || settings.timedNotificationsEnabled),
                  entry.notificationLeadMinutes != -1,
                  let day = entry.date ?? entry.home.anchorDate,
                  let minute = entry.startMinute,
                  let starts = Calendar.current.date(byAdding: .minute,
                                                     value: minute,
                                                     to: Calendar.current.startOfDay(for: day)),
                  starts > now, starts <= horizon
            else { continue }

            let lead = entry.notificationLeadMinutes
                ?? (settings.timedNotificationsEnabled ? settings.timedNotificationLeadMinutes : 0)
            if lead > 0 {
                guard requestCount < 50 else { break }
                addTimedNotification(entry: entry,
                                     at: starts.addingTimeInterval(TimeInterval(-lead * 60)),
                                     identifier: "dian.timed.\(entry.id).lead",
                                     body: "\(entry.kind.label) in \(lead) minute\(lead == 1 ? "" : "s")")
                requestCount += 1
            }

            if entry.notificationAtTime
                ?? (settings.timedNotificationsEnabled && settings.timedNotificationsAtTime) {
                guard requestCount < 50 else { break }
                addTimedNotification(entry: entry,
                                     at: starts,
                                     identifier: "dian.timed.\(entry.id).at",
                                     body: "\(entry.kind.label) now")
                requestCount += 1
            }
        }
    }

    private func addTimedNotification(entry: Entry, at date: Date,
                                      identifier: String, body: String) {
        guard date > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = entry.title
        content.body = body
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute],
                                                          from: date),
            repeats: false
        )
        center.add(UNNotificationRequest(identifier: identifier,
                                         content: content,
                                         trigger: trigger))
    }
}

private extension UNUserNotificationCenter {
    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        await withCheckedContinuation { continuation in
            getPendingNotificationRequests { continuation.resume(returning: $0) }
        }
    }
}
