//
//  WaitingStrip.swift
//  dian
//
//  "waiting for you": one block for everything Apple and the recurring
//  templates are holding for this page. Each row opens that source's own
//  sheet, where every item is still written out by hand, one at a time.
//  The strip only gathers the ways in; nothing here claims anything.
//
//  The sheets are hosted by the page (`waitingSheets`), not by the strip:
//  writing out the last item empties the strip, and a sheet owned by the
//  strip would be torn down before it could say "all brought in."
//

import SwiftUI

/// The sheet a strip row asked for, with the page captured when it was tapped.
struct WaitingSheetRequest: Identifiable, Equatable {
    let source: WaitingSource
    let ref: PageRef
    var id: String { source.rawValue + ":" + ref.raw }
}

struct WaitingStrip: View {
    let ref: PageRef
    @Binding var request: WaitingSheetRequest?

    @Environment(VaultStore.self) private var vault

    private var counts: WaitingCounts {
        let apple: [Entry]
        if WaitingCounts.appleApplies(to: ref,
                                      calendarEnabled: vault.settings.appleCalendarEnabled,
                                      remindersEnabled: vault.settings.appleRemindersEnabled),
           let date = ref.anchorDate {
            apple = AppleCalendarBridge.shared.pending(on: date, claimed: vault.claimedExternalIds)
        } else {
            apple = []
        }
        return WaitingCounts(apple: apple, recurring: vault.pendingRecurring(for: ref).count)
    }

    var body: some View {
        let counts = counts
        if !counts.isEmpty {
            let rows = counts.rows
            SectionBlock(title: "waiting for you", count: counts.total) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.source) { index, row in
                        Button {
                            Haptics.tap()
                            request = WaitingSheetRequest(source: row.source, ref: ref)
                        } label: {
                            DisclosureRow(title: row.headline,
                                          detail: row.line,
                                          symbol: row.source.symbolName,
                                          titleFont: .system(.subheadline, design: .serif),
                                          detailLineLimit: nil)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        if index < rows.count - 1 { RowDivider() }
                    }
                }
            }
        }
    }
}

extension WaitingSource {
    var symbolName: String {
        switch self {
        case .apple:     return "applelogo"
        case .recurring: return "repeat"
        }
    }
}

extension View {
    /// Hosts the waiting strip's sheets on a view that's always there.
    func waitingSheets(_ request: Binding<WaitingSheetRequest?>) -> some View {
        sheet(item: request) { request in
            switch request.source {
            case .apple:     AppleImportSheet(ref: request.ref)
            case .recurring: RecurringAddSheet(ref: request.ref)
            }
        }
    }
}
