//
//  AlarmViews.swift
//  dian
//
//  The alarm control is deliberately reusable only from individual task
//  editors. There is no settings-level default and no notification fallback.
//

import SwiftUI

struct TaskAlarmControls: View {
    let day: Date
    @Binding var alarmMinute: Int?
    var suggestedMinute: Int?

    #if os(iOS)
    @State private var alarmService = DianAlarmService.shared
    #endif

    private var isEnabled: Binding<Bool> {
        Binding(
            get: { alarmMinute != nil },
            set: { enabled in
                if enabled {
                    alarmMinute = alarmMinute ?? suggestedMinute ?? defaultMinute
                    requestPermissionIfNeeded()
                } else {
                    alarmMinute = nil
                }
            }
        )
    }

    private var alarmTime: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    byAdding: .minute,
                    value: alarmMinute ?? defaultMinute,
                    to: Calendar.current.startOfDay(for: day)
                ) ?? day
            },
            set: { value in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: value)
                alarmMinute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            }
        )
    }

    private var defaultMinute: Int {
        if let suggestedMinute { return suggestedMinute }
        guard Calendar.current.isDateInToday(day) else { return 9 * 60 }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let nowMinute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return min(23 * 60 + 59, Int(ceil(Double(nowMinute + 1) / 30.0)) * 30)
    }

    private var fireDate: Date? {
        guard let alarmMinute else { return nil }
        return Calendar.current.date(byAdding: .minute,
                                     value: alarmMinute,
                                     to: Calendar.current.startOfDay(for: day))
    }

    private var canCreateOnThisDevice: Bool {
        #if os(iOS)
        if #available(iOS 26.0, *) { return true }
        return false
        #else
        // macOS edits the synced task metadata; the paired iPhone schedules it.
        return true
        #endif
    }

    var body: some View {
        Toggle(isOn: isEnabled) {
            Label("phone alarm", systemImage: "alarm.fill")
        }
        .tint(Theme.accent)
        .disabled(!canCreateOnThisDevice && alarmMinute == nil)

        if alarmMinute != nil {
            DatePicker("rings", selection: alarmTime, displayedComponents: .hourAndMinute)
                .datePickerStyle(.compact)

            if let fireDate, fireDate <= Date() {
                Label("that time has already passed. move the task to a future day or choose a later time.",
                      systemImage: "exclamationmark.triangle")
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.accent)
            }
        }

        #if os(iOS)
        if #unavailable(iOS 26.0) {
            Text("real phone alarms require iOS 26 or later. dian will not replace this with a notification.")
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
        } else if let error = alarmService.lastError, alarmMinute != nil {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.accent)
        } else {
            Text("this is a real alarm, separate from notifications. it can break through silent mode and focus.")
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
        }
        #else
        Text("this alarm is attached to this task only. it will ring on an authorized iPhone after the task syncs.")
            .font(Theme.label(.caption2))
            .foregroundStyle(Theme.faintInk)
        #endif
    }

    private func requestPermissionIfNeeded() {
        #if os(iOS)
        guard #available(iOS 26.0, *) else { return }
        Task {
            let granted = await alarmService.requestAuthorization()
            if !granted { alarmMinute = nil }
        }
        #endif
    }
}
