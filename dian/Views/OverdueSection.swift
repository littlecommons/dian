//
//  OverdueSection.swift
//  dian
//
//  Debts, handled the same way as everything else that moves.
//
//  An overdue task doesn't quietly roll over to today — that's how a to-do
//  list becomes a graveyard nobody reads. It stays written where you wrote it
//  and shows up here as something owed, until you either write it out again
//  onto today or admit it isn't happening and strike it.
//
//  It's the monthly migration from the book, run every morning.
//
//  Nothing here is capped. An overwhelming pile is not a display problem to be
//  tidied away behind a "+14 more" — it's the whole message. If the list is
//  too long to face, that is the app telling you most of it should never have
//  been written down, and hiding the tail would hide exactly the items most
//  in need of striking. The list is lazy so length costs nothing to render.
//

import SwiftUI

struct OverdueSection: View {
    var onStartReview: (() -> Void)?

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    /// False in the ritual, where nothing may move the journal underneath.
    @Environment(\.entryPageLinksAllowed) private var pageLinksAllowed

    private var overdue: [Entry] { vault.overdueEntries() }

    var body: some View {
        if !overdue.isEmpty {
            SectionBlock(title: "overdue",
                         count: overdue.count,
                         opens: .overdueList,
                         destination: HeaderDestination.shown(.overdueList, pageLinksAllowed: pageLinksAllowed) == nil
                            ? nil : { navigator.push(.overdue) }) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text(preamble)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                        .padding(.bottom, 8)

                    // The same row as everywhere: tap for details, the glyph
                    // refuses with the rule, » and – stay visible.
                    ForEach(Array(overdue.enumerated()), id: \.element.id) { index, entry in
                        EntryRow(entry: entry, context: .overdue)
                        if index < overdue.count - 1 { RowDivider() }
                    }

                    // Everything remains visible above; this starts the
                    // one-at-a-time ritual rather than replacing the list.
                    Button {
                        Haptics.tap()
                        if let onStartReview {
                            onStartReview()
                        } else {
                            navigator.push(.overdueReview)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("review them one at a time")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.accent)
                        .padding(.top, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Say the size of it plainly. A long list is the point, not an apology.
    private var preamble: String {
        switch overdue.count {
        case 1:      return "one thing still owed from before today"
        case 2...9:  return "still owed from before today — move each onto today, or let it go"
        default:
            return "\(overdue.count) still owed. that's a lot to be carrying — most of it probably shouldn't be."
        }
    }
}
