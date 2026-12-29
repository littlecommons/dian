//
//  OverdueWidget.swift
//  dianWidgets
//
//  "The overdue pile, always counted." The full number on the Lock Screen,
//  at zero too, uncapped (four digits shrink to fit), never privacy-redacted:
//  it's the number dian exists to keep in view (D6). Tap: the Overdue screen.
//

import SwiftUI
import WidgetKit

struct OverdueWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dian.overdue", provider: DianTimelineProvider()) { entry in
            OverdueCircle(entry: entry)
                .dianBackground(for: .accessoryCircular)
                .widgetURL(WidgetLinks.overdue)
        }
        .configurationDisplayName("overdue")
        .description("the overdue pile, always counted.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct OverdueCircle: View {
    let entry: DianEntry

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Text(number)
                    .font(.system(size: 22, weight: .bold, design: .serif))
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .contentTransition(.numericText())
                    .widgetAccentable()
                Text(label)
                    .font(WidgetStyle.label(.caption2))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 4)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// No snapshot is not zero: it says so instead of showing a number.
    private var number: String {
        switch entry.display {
        case .noSnapshot: return "–"
        case .current(let day, _): return "\(day.overdueCount)"
        case .stale(let last, _, _): return last.map { "\($0.overdueCount)" } ?? "–"
        }
    }

    private var label: String {
        switch entry.display {
        case .noSnapshot: return "open dian"
        case .current: return "overdue"
        case .stale: return "saved"
        }
    }

    private var spoken: String {
        switch entry.display {
        case .noSnapshot: return "open dian once to start."
        case .current(let day, _): return WidgetDay.spokenOverdue(day.overdueCount)
        case .stale(let last, let savedAt, _):
            return WidgetDay.spokenOverdue(last?.overdueCount ?? 0) + " "
                + WidgetDisplay.staleLabel(savedAt: savedAt)
        }
    }
}
