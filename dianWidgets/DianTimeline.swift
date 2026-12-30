//
//  DianTimeline.swift
//  dianWidgets
//
//  One provider for every widget. It reads the app's snapshot file and lays
//  out entries at the moments the content changes by itself: midnights (the
//  next day's counts are already precomputed) and each timed event's end.
//  Its only logic is "which day is it, and has an event ended"; every journal
//  rule stays in the app's vault layer (`WidgetSnapshot.swift`).
//

import Foundation
import WidgetKit

struct DianEntry: TimelineEntry {
    let date: Date
    let display: WidgetDisplay
    /// Today's remaining events and the next seven days', for the medium.
    let events: [WidgetEventDay]

    var dayKey: String { WidgetDayKey.string(from: date) }

    init(date: Date, display: WidgetDisplay, events: [WidgetEventDay] = []) {
        self.date = date
        self.display = display
        self.events = events
    }

    /// Everything a widget shows at a moment, from the app's file.
    init(date: Date, snapshot: WidgetSnapshot?) {
        self.init(date: date, display: WidgetDisplay.resolve(snapshot: snapshot, at: date),
                  events: snapshot?.comingEvents(at: date) ?? [])
    }
}

struct DianTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> DianEntry {
        // Drawn redacted by the system, so its shape is all that matters.
        DianEntry(date: Date(), display: .current(day: WidgetSamples.placeholderDay, accent: ""))
    }

    func getSnapshot(in context: Context, completion: @escaping (DianEntry) -> Void) {
        let now = Date()
        // The gallery shows the real journal when there is one, and the honest
        // "open dian once" otherwise: never invented tasks or counts.
        completion(DianEntry(date: now, snapshot: Self.readSnapshot()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DianEntry>) -> Void) {
        let now = Date()
        guard let snapshot = Self.readSnapshot() else {
            // The app reloads every timeline when it writes the file. A read
            // can also fail before the first unlock after a reboot, so look
            // again soon rather than waiting for the app.
            completion(Timeline(entries: [DianEntry(date: now, display: .noSnapshot)],
                                policy: .after(now.addingTimeInterval(15 * 60))))
            return
        }
        let dates = snapshot.timelineDates(from: now)
        let entries = dates.map { DianEntry(date: $0, snapshot: snapshot) }
        // At the last entry, read the same file again and keep going until
        // the horizon runs out; past it every entry is the stale state.
        let refresh = dates.last.map { max($0, now.addingTimeInterval(60)) }
            ?? now.addingTimeInterval(6 * 3600)
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }

    static func readSnapshot() -> WidgetSnapshot? {
        guard let url = WidgetSnapshot.fileURL(),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return WidgetSnapshot.decodeCurrent(data)
    }
}

/// The host build's own scheme (`dian` / `dian-dev`), so a dev widget can
/// never open the real journal.
enum WidgetLinks {
    static var scheme: String {
        if let value = Bundle.main.object(forInfoDictionaryKey: "DianURLScheme") as? String,
           !value.isEmpty, !value.hasPrefix("$(") {
            return value
        }
        #if DIAN_DEV
        return "dian-dev"
        #else
        return "dian"
        #endif
    }

    static var today: URL { url("today") }
    static var overdue: URL { url("overdue") }
    static var quickCatch: URL { url("quick-catch") }

    private static func url(_ command: String) -> URL {
        URL(string: "\(scheme)://\(command)") ?? URL(fileURLWithPath: "/")
    }
}
