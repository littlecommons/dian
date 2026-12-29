import SwiftUI

struct ConflictMergeEditor: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss
    let copy: VaultConflictCopy
    let current: String?
    let alternate: String
    var onApplied: () -> Void
    @State private var draft: ConflictMergeDraft
    @State private var error: String?

    init(copy: VaultConflictCopy, current: String?, alternate: String, onApplied: @escaping () -> Void) {
        self.copy = copy
        self.current = current
        self.alternate = alternate
        self.onApplied = onApplied
        _draft = State(initialValue: ConflictMergeDraft(current: current, alternate: alternate))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("start with current, then choose the changes you want. apply writes the merged result to \(copy.originalPath). both original versions remain in resolved history.")
                        .font(Theme.label(.caption))
                    if draft.fields.isEmpty && draft.writing.isEmpty {
                        Text("no selectable differences. the current version is already selected.")
                    }
                    ForEach($draft.fields) { $field in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(field.label).font(Theme.label(.headline))
                            Text("current: \(field.current ?? "not set · use default")")
                                .textSelection(.enabled)
                            Text("alternate: \(field.alternate ?? "not set · use default")")
                                .textSelection(.enabled)
                            Picker("use", selection: $field.useAlternate) {
                                Text("current").tag(false)
                                Text("alternate").tag(true)
                            }.pickerStyle(.segmented)
                        }
                    }
                    ForEach($draft.writing) { $section in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(section.heading.isEmpty ? "writing" : section.heading.lowercased())
                                .font(Theme.label(.headline))
                            DisclosureGroup("compare source writing") {
                                Text("current").font(Theme.label(.caption))
                                Text(section.current).textSelection(.enabled)
                                Divider()
                                Text("alternate").font(Theme.label(.caption))
                                Text(section.alternate).textSelection(.enabled)
                            }
                            HStack {
                                Button("use current") { section.result = section.current }
                                Button("use alternate") { section.result = section.alternate }
                                Button("combine both") {
                                    section.result = [section.current, section.alternate].filter { !$0.isEmpty }.joined(separator: "\n\n")
                                }
                            }.buttonStyle(.bordered)
                            Text("merged writing · edit to keep the parts you want")
                                .font(Theme.label(.caption))
                            TextEditor(text: $section.result)
                                .font(.system(.body, design: .monospaced))
                                .frame(minHeight: 200)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.hairline))
                        }
                    }
                    if draft.protectedHeading != nil {
                        Text("journal entries and completion records keep their current merged state. edit individual tasks in their details.")
                            .font(Theme.label(.caption))
                    }
                    DisclosureGroup("preview merged file") {
                        Text(draft.document().serialize())
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    if let error { Text(error).foregroundStyle(Theme.accent) }
                    Button("apply merged result") {
                        do {
                            try vault.applyConflictMerge(copy, expectedCurrent: current,
                                                         expectedPreserved: alternate, draft: draft)
                            onApplied()
                        } catch { self.error = error.localizedDescription }
                    }.buttonStyle(.borderedProminent)
                }
                .padding(24)
                .frame(maxWidth: 820)
            }
            .background(Theme.paper)
            .navigationTitle("merge versions")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } } }
            .keyboardDone()
        }
        .dianMacSheetFrame()
    }
}
