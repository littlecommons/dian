//
//  CatchWidget.swift
//  dianWidgets
//
//  "Opens Quick Catch, ready to write." The quietest thing on the home
//  screen: paper, the tiny task bullet (as on the app icon) and a serif line.
//  The whole tile is one tap. No counts, no other text. Capture always opens
//  the app; a widget can't take text, and this one never writes.
//

import AppIntents
import SwiftUI
import WidgetKit

struct CatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dian.catch", provider: CatchProvider()) { _ in
            CatchWidgetView()
        }
        .configurationDisplayName("catch")
        .description("opens quick catch, ready to write.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct CatchWidgetView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .dianBackground(for: family)
            .widgetURL(WidgetLinks.quickCatch)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("catch something in dian")
    }

    @ViewBuilder
    private var content: some View {
        if family == .accessoryCircular {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 3) {
                    ZStack {
                        Circle().strokeBorder(lineWidth: 1.2).frame(width: 18, height: 18)
                        Circle().frame(width: 6, height: 6)
                    }
                    .widgetAccentable()
                    Text("catch").font(WidgetStyle.label(.caption2))
                }
            }
        } else {
            VStack(alignment: .leading) {
                Circle()
                    .fill(WidgetStyle.ink)
                    .frame(width: 7, height: 7)
                    .widgetAccentable()
                Spacer(minLength: 0)
                Text("catch something")
                    .font(WidgetStyle.serif(.title3))
                    .foregroundStyle(WidgetStyle.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// The tile never changes, so one entry and no reloads: it doesn't read the
/// snapshot or spend the reload budget.
struct CatchProvider: TimelineProvider {
    func placeholder(in context: Context) -> DianEntry { entry }
    func getSnapshot(in context: Context, completion: @escaping (DianEntry) -> Void) {
        completion(entry)
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DianEntry>) -> Void) {
        completion(Timeline(entries: [entry], policy: .never))
    }
    private var entry: DianEntry { DianEntry(date: Date(), display: .noSnapshot) }
}

/// Control Centre and the Lock Screen's bottom buttons: Quick Catch for a
/// phone without an Action Button. It runs the app's existing
/// `OpenQuickCatchIntent` (`openAppWhenRun`), which performs in the app.
struct CatchControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dian.catch-control") {
            ControlWidgetButton(action: OpenQuickCatchIntent()) {
                Label("catch", systemImage: "tray")
            }
        }
        .displayName("catch")
        .description("opens quick catch, ready to write.")
    }
}
