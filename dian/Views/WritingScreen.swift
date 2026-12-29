//
//  WritingScreen.swift
//  dian
//
//  Preludes and reflections get the whole screen. They're the part of the
//  journal you actually think in, and thinking in a collapsed box under a
//  task list doesn't work.
//

import SwiftUI

struct WritingScreen: View {
    let ref: PageRef
    /// "Prelude" or "Reflection" — the section heading in the page's markdown.
    let heading: String

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    private var text: Binding<String> {
        Binding(
            get: { vault.page(ref).doc.body(of: heading) },
            set: { newValue in vault.update(ref) { $0.doc.setBody(newValue, of: heading) } }
        )
    }

    private var prompt: String {
        switch (heading.lowercased(), ref.kind) {
        case ("prelude", .day):    return "how does today start?"
        case ("prelude", .week):   return "what does this week need to be?"
        case ("prelude", .month):  return "what does this month need to be?"
        case ("reflection", .day): return "what was today actually like?"
        case ("reflection", .week): return "how did the week go?"
        case ("reflection", _):    return "looking back — what actually happened?"
        default:                   return "start writing…"
        }
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 14) {
                    Text(ref.title)
                        .font(Theme.label(.caption))
                        .foregroundStyle(Theme.faintInk)

                    MarkdownSection(
                        title: heading.lowercased(),
                        text: text,
                        placeholder: prompt,
                        minHeight: 380,
                        showsTitle: false,
                        onWikiLink: { target in
                            if let note = vault.resolveLink(target) { navigator.push(.note(note.path)) }
                        },
                        persistentEditor: true,
                        startsFocused: true,
                        fillsAvailableSpace: true,
                        usesCard: false,
                        autoPairsEnabled: false
                    )
                }
                .padding(18)
                .frame(maxWidth: 900, maxHeight: .infinity, alignment: .top)
        }
        .navigationTitle(heading.lowercased())
        .dianInlineTitle()
        .keyboardDone()
    }
}

/// The row that opens one, with a preview of what's already there.
struct WritingRow: View {
    let ref: PageRef
    let heading: String
    var label: String?

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    private var body_: String { vault.page(ref).doc.body(of: heading) }

    private var preview: String {
        body_.components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
    }

    var body: some View {
        Button {
            Haptics.tap()
            navigator.push(.writing(ref, heading))
        } label: {
            DisclosureRow(
                title: label ?? heading.lowercased(),
                detail: preview.isEmpty ? "empty" : preview,
                symbol: heading.lowercased() == "prelude" ? "sunrise" : "moon"
            )
        }
        .buttonStyle(.plain)
    }
}
