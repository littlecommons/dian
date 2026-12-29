//
//  DianWidgetsBundle.swift
//  dianWidgets
//
//  dian outside the app: Today, the overdue count, and a way into Quick
//  Catch. Read-only, always (spec D2): every widget shows, and every tap
//  opens dian. Nothing here writes vault state, and no intent in this
//  extension ever will. Ticking, striking and migrating have rules, an undo
//  bar and a rewrite behind them, and those live in the app.
//

import SwiftUI
import WidgetKit

@main
struct DianWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        OverdueWidget()
        CatchWidget()
        CatchControl()
    }
}
