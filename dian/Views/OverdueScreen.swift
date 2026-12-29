//
//  OverdueScreen.swift
//  dian
//
//  Every debt, oldest first.
//
//  The day page already shows all of them, freshest first, so that today reads
//  as "what did I just drop". This is the same list turned around: you start
//  at the bottom of the pile, with what you've been avoiding longest, grouped
//  by how long you've avoided it.
//
//  This is the migration ritual from the book: go through what you didn't do
//  and decide, one at a time, whether it was ever going to happen. There's no
//  "strike everything older than a month" — that would let you skip the only
//  part that does any work.
//

import SwiftUI

struct OverdueScreen: View {
    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    /// Oldest first here — the day page shows freshest first, but a review is
    /// worth doing from the bottom of the pile up.
    private var overdue: [Entry] {
        vault.overdueEntries().reversed()
    }

    private var buckets: [(label: String, entries: [Entry])] {
        var older: [Entry] = []
        var thisMonth: [Entry] = []
        var thisWeek: [Entry] = []

        for entry in overdue {
            switch vault.daysOverdue(entry) {
            case ..<8:   thisWeek.append(entry)
            case 8..<31: thisMonth.append(entry)
            default:     older.append(entry)
            }
        }

        var result: [(String, [Entry])] = []
        if !older.isEmpty { result.append(("more than a month late", older)) }
        if !thisMonth.isEmpty { result.append(("a few weeks late", thisMonth)) }
        if !thisWeek.isEmpty { result.append(("this past week", thisWeek)) }
        return result.map { (label: $0.0, entries: $0.1) }
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            if overdue.isEmpty {
                EmptyNote(text: "nothing overdue.\nyou're square with yourself.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        preamble

                        Button {
                            Haptics.tap()
                            navigator.push(.overdueReview)
                        } label: {
                            Text("start the review")
                                .font(.system(.headline, design: .monospaced))
                                .foregroundStyle(Theme.paper)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Theme.ink)
                                )
                        }
                        .buttonStyle(.plain)

                        ForEach(buckets, id: \.label) { bucket in
                            SectionBlock(title: bucket.label, count: bucket.entries.count) {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(bucket.entries.enumerated()), id: \.element.id) { index, entry in
                                        EntryRow(entry: entry, context: .overdue)
                                        if index < bucket.entries.count - 1 { RowDivider() }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 40)
                }
            }
        }
        .navigationTitle("overdue")
        .dianInlineTitle()
    }

    private var preamble: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(overdue.count) still owed")
                .font(Theme.serifLarge)
                .foregroundStyle(Theme.ink)
            Text("oldest first. for each one: write it out onto today, or let it go. something you won't rewrite was never going to get done.")
                .font(Theme.label(.footnote))
                .foregroundStyle(Theme.faintInk)
        }
    }
}
