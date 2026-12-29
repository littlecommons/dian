//  Minimal stand-ins for the SwiftUI-side symbols the Vault layer touches,
//  so the vault can be exercised headlessly.

import Foundation

enum AccentChoice: String, CaseIterable, Identifiable {
    case crimson, blueprint, forest, amber, plum, graphite
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    static var current: AccentChoice { .crimson }
}

extension Date {
    var startOfDay: Date { Calendar.current.startOfDay(for: self) }
    func isSameDay(as other: Date) -> Bool { Calendar.current.isDate(self, inSameDayAs: other) }
    var dayKey: String { DateKey.day(self) }
    var startOfMonth: Date {
        Calendar.current.dateInterval(of: .month, for: self)?.start ?? startOfDay
    }
    func adding(_ value: Int, _ component: Calendar.Component) -> Date {
        Calendar.current.date(byAdding: component, value: value, to: self) ?? self
    }
}

extension String {
    func cappedToWords(_ n: Int) -> String {
        let parts = split(whereSeparator: { $0 == " " || $0 == "\n" })
        guard parts.count > n else { return self }
        return parts.prefix(n).joined(separator: " ")
    }
    var wordCount: Int { split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).count }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
