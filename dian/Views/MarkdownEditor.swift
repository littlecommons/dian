//
//  MarkdownEditor.swift
//  dian
//
//  The writing surfaces — preludes, reflections, notes, project notes.
//  Write in plain markdown; read it rendered.
//
//  Inline syntax (**bold**, *italic*, `code`, [links]) is handled by
//  AttributedString. Block syntax (headings, lists, quotes, rules, fences) is
//  handled here, because AttributedString's inline-only parser drops it.
//

import SwiftUI

// MARK: - Block model

private enum MarkdownBlock: Identifiable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet(depth: Int, text: String)
    case numbered(depth: Int, number: Int, text: String)
    case checkbox(checked: Bool, text: String)
    case quote(String)
    case code(String)
    case rule

    var id: String {
        switch self {
        case .heading(let l, let t):     return "h\(l)-\(t)"
        case .paragraph(let t):          return "p-\(t)"
        case .bullet(let d, let t):      return "b\(d)-\(t)"
        case .numbered(let d, let n, let t): return "n\(d)-\(n)-\(t)"
        case .checkbox(let c, let t):    return "c\(c)-\(t)"
        case .quote(let t):              return "q-\(t)"
        case .code(let t):               return "code-\(t)"
        case .rule:                      return "rule-\(UUID().uuidString)"
        }
    }
}

private func parseBlocks(_ text: String) -> [MarkdownBlock] {
    var blocks: [MarkdownBlock] = []
    var codeBuffer: [String] = []
    var inFence = false
    var paragraphBuffer: [String] = []

    func flushParagraph() {
        let joined = paragraphBuffer.joined(separator: "\n")
        if !joined.trimmingCharacters(in: .whitespaces).isEmpty {
            blocks.append(.paragraph(joined))
        }
        paragraphBuffer.removeAll()
    }

    for rawLine in text.components(separatedBy: .newlines) {
        let line = rawLine
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        if trimmed.hasPrefix("```") {
            if inFence {
                blocks.append(.code(codeBuffer.joined(separator: "\n")))
                codeBuffer.removeAll()
            } else {
                flushParagraph()
            }
            inFence.toggle()
            continue
        }
        if inFence { codeBuffer.append(line); continue }

        if trimmed.isEmpty { flushParagraph(); continue }

        // Horizontal rule
        if trimmed == "---" || trimmed == "***" || trimmed == "___" {
            flushParagraph()
            blocks.append(.rule)
            continue
        }

        // Headings
        if trimmed.hasPrefix("#") {
            let hashes = trimmed.prefix(while: { $0 == "#" }).count
            if hashes <= 6, trimmed.dropFirst(hashes).hasPrefix(" ") {
                flushParagraph()
                blocks.append(.heading(level: hashes,
                                       text: String(trimmed.dropFirst(hashes + 1))))
                continue
            }
        }

        // Blockquote
        if trimmed.hasPrefix("> ") {
            flushParagraph()
            blocks.append(.quote(String(trimmed.dropFirst(2))))
            continue
        }

        let indent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
        let depth = min(indent / 2, 3)

        // Checkbox
        if let match = trimmed.range(of: #"^[-*+] \[( |x|X)\] "#, options: .regularExpression) {
            flushParagraph()
            let checked = trimmed[match].lowercased().contains("x")
            blocks.append(.checkbox(checked: checked, text: String(trimmed[match.upperBound...])))
            continue
        }

        // Bullet
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
            flushParagraph()
            blocks.append(.bullet(depth: depth, text: String(trimmed.dropFirst(2))))
            continue
        }

        // Numbered
        if let dot = trimmed.firstIndex(of: "."),
           let number = Int(trimmed[trimmed.startIndex..<dot]),
           trimmed[dot...].hasPrefix(". ") {
            flushParagraph()
            blocks.append(.numbered(depth: depth, number: number,
                                    text: String(trimmed[trimmed.index(dot, offsetBy: 2)...])))
            continue
        }

        paragraphBuffer.append(trimmed)
    }

    if inFence, !codeBuffer.isEmpty { blocks.append(.code(codeBuffer.joined(separator: "\n"))) }
    flushParagraph()
    return blocks
}

/// Inline markdown → AttributedString, falling back to the raw text.
func inlineMarkdown(_ text: String) -> AttributedString {
    (try? AttributedString(
        markdown: text,
        options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    )) ?? AttributedString(text)
}

// MARK: - Renderer

struct MarkdownRenderer: View {
    let text: String
    var baseFont: Font = .system(.body, design: .serif)
    /// Called when a `[[wiki link]]` is tapped.
    var onWikiLink: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(parseBlocks(preprocessed), id: \.id) { block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Turn `[[target]]` into a tappable link with a private scheme.
    private var preprocessed: String {
        guard onWikiLink != nil else { return text }
        var out = text
        var scan = Substring(out)
        var replacements: [(String, String)] = []
        while let open = scan.range(of: "[["),
              let close = scan.range(of: "]]", range: open.upperBound..<scan.endIndex) {
            let target = String(scan[open.upperBound..<close.lowerBound])
            let encoded = target.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? target
            replacements.append(("[[\(target)]]", "[\(target)](dian-note://\(encoded))"))
            scan = scan[close.upperBound...]
        }
        for (from, to) in replacements { out = out.replacingOccurrences(of: from, with: to) }
        return out
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inlineMarkdown(text))
                .font(headingFont(level))
                .foregroundStyle(Theme.ink)
                .padding(.top, level <= 2 ? 8 : 4)

        case .paragraph(let text):
            linkedText(text)
                .font(baseFont)
                .foregroundStyle(Theme.ink)

        case .bullet(let depth, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(Theme.faintInk)
                linkedText(text).font(baseFont).foregroundStyle(Theme.ink)
            }
            .padding(.leading, CGFloat(depth) * 16)

        case .numbered(let depth, let number, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(number).")
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(Theme.faintInk)
                linkedText(text).font(baseFont).foregroundStyle(Theme.ink)
            }
            .padding(.leading, CGFloat(depth) * 16)

        case .checkbox(let checked, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: checked ? "checkmark.square" : "square")
                    .foregroundStyle(checked ? Theme.accent : Theme.faintInk)
                linkedText(text)
                    .font(baseFont)
                    .foregroundStyle(checked ? Theme.faintInk : Theme.ink)
                    .strikethrough(checked, color: Theme.faintInk)
            }

        case .quote(let text):
            HStack(spacing: 10) {
                Rectangle().fill(Theme.accent.opacity(0.5)).frame(width: 3)
                linkedText(text)
                    .font(.system(.body, design: .serif).italic())
                    .foregroundStyle(Theme.faintInk)
            }

        case .code(let text):
            Text(text)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(Theme.ink)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))

        case .rule:
            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.vertical, 4)
        }
    }

    private func linkedText(_ text: String) -> Text {
        Text(inlineMarkdown(text))
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1:  return .system(.title, design: .serif).weight(.semibold)
        case 2:  return .system(.title2, design: .serif).weight(.semibold)
        case 3:  return .system(.title3, design: .serif).weight(.semibold)
        default: return .system(.headline, design: .serif)
        }
    }
}

// MARK: - Editor

/// A markdown writing block. You type; the moment you tap away it renders.
/// There's no "done" step to forget — finishing *is* the render.
struct EditorFindRequest: Equatable {
    var id = UUID()
    let query: String
    var line: Int? = nil
    /// `.fromCursor` only counts (typing in the find field); it never moves
    /// the selection. `.next`/`.previous` select a match.
    var direction: NoteFind.Direction = .next
    /// Whether the note takes the keyboard. Never while the find field has
    /// it: Return there steps again, and in the note it would replace the
    /// selected match with a newline.
    var focusesEditor = true
}

struct MarkdownSection: View {
    let title: String
    @Binding var text: String
    var placeholder: String = "start writing…"
    var minHeight: CGFloat = 120
    /// Hide the little title row when the section is already inside a titled screen.
    var showsTitle: Bool = true
    var onWikiLink: ((String) -> Void)?
    /// Long-form notes are a writing surface, not a preview that disappears
    /// whenever a toolbar button or another control takes focus.
    var persistentEditor: Bool = false
    var startsFocused: Bool = false
    var fillsAvailableSpace: Bool = false
    var usesCard: Bool = true
    /// Pair insertion is useful in small Markdown fields but can make a normal
    /// prose editor feel like it is fighting the cursor.
    var autoPairsEnabled: Bool = true
    var findRequest: EditorFindRequest?
    var onFindResult: ((NoteFind.Status) -> Void)?

    @State private var isEditing = false
    @FocusState private var focused: Bool

    private var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Group {
            if usesCard {
                sectionContent
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .paperCard()
            } else {
                sectionContent
                    .frame(maxWidth: .infinity,
                           maxHeight: fillsAvailableSpace ? .infinity : nil,
                           alignment: .topLeading)
            }
        }
        // Tapping away renders short journal sections. A full note remains a
        // stable editor so focus changes never rearrange the entire screen.
        .onChange(of: focused) { _, nowFocused in
            if !nowFocused, isEditing, !persistentEditor {
                withAnimation(.smooth(duration: 0.2)) { isEditing = false }
            }
        }
        .onChange(of: findRequest?.id) { _, _ in
            // Counting, or stepping from the find field, must not take the
            // keyboard away from it.
            guard findRequest?.focusesEditor == true else { return }
            isEditing = true
            focused = true
        }
        .onAppear {
            guard startsFocused else { return }
            isEditing = true
            DispatchQueue.main.async { focused = true }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "dian-note", let onWikiLink else { return .systemAction }
            let target = (url.host() ?? url.absoluteString.replacingOccurrences(of: "dian-note://", with: ""))
                .removingPercentEncoding ?? ""
            onWikiLink(target)
            return .handled
        })
    }

    private var sectionContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsTitle { titleRow }

            if isEditing || persistentEditor {
                MarkdownTextEditor(text: $text,
                                   placeholder: placeholder,
                                   minHeight: minHeight,
                                   fillsAvailableSpace: fillsAvailableSpace,
                                   autoPairsEnabled: autoPairsEnabled,
                                   findRequest: findRequest,
                                   onFindResult: onFindResult)
                    .focused($focused)
                    .frame(maxHeight: fillsAvailableSpace ? .infinity : nil)
            } else if isEmpty {
                Button(action: beginEditing) {
                    Text(placeholder)
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Theme.faintInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
            } else {
                MarkdownRenderer(text: text, onWikiLink: onWikiLink)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: beginEditing)
            }
        }
        .frame(maxHeight: fillsAvailableSpace ? .infinity : nil, alignment: .top)
    }

    private var titleRow: some View {
        HStack {
            Text(title.lowercased())
                .font(Theme.label())
                .foregroundStyle(Theme.faintInk)
            Spacer()
            if isEditing {
                Button {
                    Haptics.tap()
                    focused = false
                } label: {
                    Label("done", systemImage: "checkmark")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func beginEditing() {
        Haptics.tap()
        withAnimation(.smooth(duration: 0.2)) { isEditing = true }
        focused = true
    }
}

// MARK: - Raw editing surface

/// The text field plus its formatting bar. Handles auto-closing pairs so
/// quotes, brackets and emphasis markers come in twos with the cursor between.
struct MarkdownTextEditor: View {
    @Binding var text: String
    var placeholder: String = ""
    var minHeight: CGFloat = 120
    var fillsAvailableSpace: Bool = false
    var autoPairsEnabled: Bool = true
    var findRequest: EditorFindRequest?
    var onFindResult: ((NoteFind.Status) -> Void)?

    @State private var selection: TextSelection?
    @State private var recountTask: Task<Void, Never>?
    @State private var headingsExpanded = false
    /// Guards the auto-pair handler against reacting to its own edit.
    @State private var isAutoPairing = false

    /// Characters that arrive in pairs. `*` and `[` also double up: type the
    /// second one and you get `**|**` / `[[|]]`.
    private static let pairs: [Character: Character] = [
        "\"": "\"",
        "(": ")",
        "[": "]",
        "{": "}",
        "`": "`",
        "*": "*",
        "_": "_",
        // iOS smart punctuation turns a typed " into a curly opening quote
        // before this ever sees it, so the curly forms need entries too.
        "\u{201C}": "\u{201D}",
        "\u{2018}": "\u{2019}",
        "\u{00AB}": "\u{00BB}"
    ]
    private static let doubling: Set<Character> = ["*", "[", "_", "`"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Theme.faintInk)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text, selection: $selection)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: minHeight,
                           maxHeight: fillsAvailableSpace ? .infinity : nil)
                    .onChange(of: text) { old, new in
                        handleAutoPair(old: old, new: new)
                        scheduleRecount()
                    }
                    .onChange(of: findRequest?.id) { _, _ in runFind() }
            }

            formatBar
        }
        .frame(maxHeight: fillsAvailableSpace ? .infinity : nil, alignment: .top)
    }

    /// Find in the editor's own text, never rewriting it (`NoteFind`). An
    /// outline jump goes straight to its line; a find step selects a match
    /// and reports "3 of 12" back; typing only counts.
    private func runFind() {
        guard let request = findRequest else { return }
        let query = request.query
        guard !query.isEmpty else {
            onFindResult?(.empty)
            return
        }
        if let line = request.line {
            // An outline jump: its heading's line, or failing that (the
            // outline reads the saved body, the editor holds the draft) the
            // next place the heading appears. It never touches the find bar.
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.indices.contains(line - 1), let range = lines[line - 1].range(of: query, options: [.caseInsensitive]) {
                selection = TextSelection(range: range)
            } else {
                let matches = NoteFind.matches(of: query, in: text)
                if let step = NoteFind.step(.next, matches: matches, selection: selectionOffsets) {
                    select(matches[step.index])
                }
            }
            return
        }
        let matches = NoteFind.matches(of: query, in: text)
        guard let step = NoteFind.step(request.direction, matches: matches,
                                       selection: selectionOffsets) else {
            onFindResult?(.empty)
            return
        }
        if request.direction != .fromCursor {
            select(matches[step.index])
            if step.wrapped {
                AccessibilityNotification.Announcement(
                    NoteFind.wrapAnnouncement(request.direction)
                ).post()
            }
        }
        onFindResult?(NoteFind.Status(index: step.index, count: matches.count))
    }

    private func select(_ match: Range<Int>) {
        let lower = String.Index(utf16Offset: match.lowerBound, in: text)
        let upper = String.Index(utf16Offset: match.upperBound, in: text)
        selection = TextSelection(range: lower..<upper)
    }

    /// Editing the note while a query is active recounts it once you pause
    /// (300 ms), so the counter and the chevrons don't go stale. Never per
    /// keystroke, and nothing at all with no query.
    private func scheduleRecount() {
        recountTask?.cancel()
        guard let request = findRequest, request.line == nil, !request.query.isEmpty,
              let onFindResult else { return }
        let query = request.query
        recountTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let matches = NoteFind.matches(of: query, in: text)
            let step = NoteFind.step(.fromCursor, matches: matches, selection: selectionOffsets)
            onFindResult(step.map { NoteFind.Status(index: $0.index, count: matches.count) } ?? .empty)
        }
    }

    /// The current selection or cursor as UTF-16 offsets, for `NoteFind`.
    private var selectionOffsets: Range<Int>? {
        guard let selection, case .selection(let range) = selection.indices,
              range.upperBound <= text.endIndex else { return nil }
        return range.lowerBound.utf16Offset(in: text)..<range.upperBound.utf16Offset(in: text)
    }

    // MARK: Format bar

    private var formatBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                formatButton("bold", symbol: "bold") { wrap("**") }
                formatButton("italic", symbol: "italic") { wrap("*") }
                formatButton("code", symbol: "chevron.left.forwardslash.chevron.right") { wrap("`") }
                formatButton("strike", symbol: "strikethrough") { wrap("~~") }

                Divider().frame(height: 18)

                headingGroup

                Divider().frame(height: 18)

                formatButton("list", symbol: "list.bullet") { prefixSelectedLines("- ") }
                formatButton("numbered", symbol: "list.number") {
                    prefixSelectedLines("1. ", numbered: true)
                }
                formatButton("todo", symbol: "checklist") { prefixSelectedLines("- [ ] ") }
                formatButton("quote", symbol: "text.quote") { prefixSelectedLines("> ") }
                formatButton("link", symbol: "link") { insertWithCursor("[", "](url)") }
                formatButton("note link", symbol: "doc.text.magnifyingglass") { insertWithCursor("[[", "]]") }
            }
            .padding(.vertical, 2)
        }
    }

    /// H1 sits out front; the rest fold away until you want them.
    private var headingGroup: some View {
        HStack(spacing: 6) {
            textButton("h1") { prefixLine("# ") }

            if headingsExpanded {
                ForEach(2...6, id: \.self) { level in
                    textButton("h\(level)") {
                        prefixLine(String(repeating: "#", count: level) + " ")
                    }
                }
            }

            Button {
                Haptics.tap()
                withAnimation(.smooth(duration: 0.2)) { headingsExpanded.toggle() }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.faintInk)
                    .rotationEffect(.degrees(headingsExpanded ? 180 : 0))
                    .frame(width: 22, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(headingsExpanded ? "fewer heading levels" : "more heading levels")
        }
    }

    private func formatButton(_ label: String, symbol: String,
                              action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.ink)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func textButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(label)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.ink)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: Cursor

    private var cursor: String.Index? {
        guard let selection else { return nil }
        switch selection.indices {
        case .selection(let range): return range.lowerBound
        default: return nil
        }
    }

    private var selectedRange: Range<String.Index>? {
        guard let selection else { return nil }
        switch selection.indices {
        case .selection(let range): return range.isEmpty ? nil : range
        default: return nil
        }
    }

    private func place(at index: String.Index) {
        selection = TextSelection(insertionPoint: index)
    }

    // MARK: Auto-pairing

    /// Every text change lands here. One typed character may open a pair; one
    /// deleted character may close one. Where it happened comes from the two
    /// drafts (`KeystrokeEdit`), never from the selection alone: here the
    /// selection can still index the editor's copy of an earlier draft, and
    /// using it on `new` traps.
    private func handleAutoPair(old: String, new: String) {
        guard !isAutoPairing else { isAutoPairing = false; return }

        if new.utf8.count < old.utf8.count {
            if autoPairsEnabled { handleBackspace(old: old, new: new) }
            return
        }
        handleInsertion(old: old, new: new)
    }

    /// The cursor's raw offset, read without validating it against any
    /// string (validating a stale index is what traps). Only a hint for
    /// `KeystrokeEdit` inside a run of identical characters.
    private var cursorHint: Int? {
        cursor?.encodedOffset
    }

    /// Backspacing the opener of a pair we added takes the closer with it, so
    /// an unwanted `""` clears in one press rather than leaving a widow.
    private func handleBackspace(old: String, new: String) {
        guard let edit = KeystrokeEdit.deleted(old: old, new: new, cursorHint: cursorHint,
                                               wanted: { Self.pairs[$0] != nil }),
              let closer = Self.pairs[edit.old[edit.character.lowerBound]] else { return }

        let at = edit.position
        guard at < edit.new.endIndex, edit.new[at] == closer else { return }

        var updated = edit.new
        updated.remove(at: at)
        isAutoPairing = true
        text = updated
        place(at: at)
    }

    private func handleInsertion(old: String, new: String) {
        // Ordinary prose exits without acting: only a newline (to continue a
        // list) or, in fields that pair, a pair character is wanted. Finding
        // it compares bytes once; nothing counts or re-reads the draft.
        let pairs = autoPairsEnabled
        guard let edit = KeystrokeEdit.typed(old: old, new: new, cursorHint: cursorHint,
                                             wanted: { $0 == "\n" || (pairs && Self.pairs[$0] != nil) })
        else { return }

        let value = edit.text
        let typedIndex = edit.character.lowerBound
        let cursor = edit.character.upperBound
        let typed = value[typedIndex]

        if typed == "\n", continueList(in: value, before: typedIndex, cursor: cursor) {
            return
        }

        guard autoPairsEnabled else { return }
        guard let closer = Self.pairs[typed] else { return }

        let nextIsCloser = cursor < value.endIndex && value[cursor] == closer
        let previousIsSame = typedIndex > value.startIndex
            && value[value.index(before: typedIndex)] == typed

        // `*` → `*|*`, then typing `*` again → `**|**`. Same for `[[ ]]`.
        if nextIsCloser {
            guard Self.doubling.contains(typed), previousIsSame else { return }
        }

        var updated = value
        updated.insert(closer, at: cursor)
        isAutoPairing = true
        text = updated
        place(at: cursor)
    }

    /// Continue markdown lists on Return. An empty marker ends the list,
    /// matching the behaviour of ordinary outline editors.
    private func continueList(in value: String,
                              before newline: String.Index,
                              cursor: String.Index) -> Bool {
        let lineStart = value[..<newline].lastIndex(of: "\n")
            .map { value.index(after: $0) } ?? value.startIndex
        let line = String(value[lineStart..<newline])
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        let trimmed = String(line.dropFirst(indent.count))

        let marker: String
        let content: String

        if let bullet = trimmed.first, "-*+".contains(bullet) {
            let rest = String(trimmed.dropFirst())
            if rest.hasPrefix(" [ ] ") || rest.hasPrefix(" [x] ") || rest.hasPrefix(" [X] ") {
                marker = indent + String(bullet) + " [ ] "
                content = String(rest.dropFirst(5))
            } else if rest.hasPrefix(" ") {
                marker = indent + String(bullet) + " "
                content = String(rest.dropFirst())
            } else {
                return false
            }
        } else if let separator = trimmed.range(of: ". "),
                  separator.lowerBound != trimmed.startIndex,
                  let number = Int(trimmed[..<separator.lowerBound]) {
            marker = indent + "\(number + 1). "
            content = String(trimmed[separator.upperBound...])
        } else {
            return false
        }

        var updated = value
        isAutoPairing = true
        if content.trimmingCharacters(in: .whitespaces).isEmpty {
            let removedCount = value.distance(from: lineStart, to: newline)
            let cursorOffset = value.distance(from: value.startIndex, to: cursor) - removedCount
            updated.removeSubrange(lineStart..<newline)
            text = updated
            place(at: updated.index(updated.startIndex, offsetBy: cursorOffset))
        } else {
            let cursorOffset = value.distance(from: value.startIndex, to: cursor)
            updated.insert(contentsOf: marker, at: cursor)
            text = updated
            place(at: updated.index(updated.startIndex, offsetBy: cursorOffset + marker.count))
        }
        return true
    }

    // MARK: Editing operations

    /// Wrap the selection, or drop an empty pair and sit the cursor inside it.
    private func wrap(_ marker: String) {
        if let range = selectedRange {
            let selected = String(text[range])
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            text.replaceSubrange(range, with: marker + selected + marker)
            let end = text.index(text.startIndex,
                                 offsetBy: start + marker.count + selected.count)
            place(at: end)
        } else {
            insertWithCursor(marker, marker)
        }
    }

    /// Insert `before` + `after` at the cursor and leave the caret between them.
    private func insertWithCursor(_ before: String, _ after: String) {
        let insertAt = cursor ?? text.endIndex
        let offset = text.distance(from: text.startIndex, to: insertAt)
        text.insert(contentsOf: before + after, at: insertAt)
        let middle = text.index(text.startIndex, offsetBy: offset + before.count)
        place(at: middle)
    }

    /// Prefix the line containing the cursor, toggling it off if already there.
    ///
    /// The caret ends up just past the marker so you can type the heading
    /// straight away — and if there was already text on the line, it keeps its
    /// place in that text rather than jumping.
    private func prefixLine(_ marker: String) {
        let anchor = cursor ?? text.endIndex
        let lineStart = text[text.startIndex..<anchor].lastIndex(of: "\n")
            .map { text.index(after: $0) } ?? text.startIndex

        let lineStartOffset = text.distance(from: text.startIndex, to: lineStart)
        let anchorOffset = text.distance(from: text.startIndex, to: anchor)
        // How far into the line's text the caret was sitting.
        let intoLine = anchorOffset - lineStartOffset

        var shift = 0

        // Swap one heading level for another rather than stacking hashes.
        if marker.hasPrefix("#"), let existing = existingHeadingRange(from: lineStart) {
            let current = String(text[existing])
            let replacement = current == marker ? "" : marker
            text.replaceSubrange(existing, with: replacement)
            shift = replacement.count - current.count
        } else if text[lineStart...].hasPrefix(marker) {
            text.removeSubrange(lineStart..<text.index(lineStart, offsetBy: marker.count))
            shift = -marker.count
        } else {
            text.insert(contentsOf: marker, at: lineStart)
            shift = marker.count
        }

        // On an empty line the caret belongs right after the marker; otherwise
        // hold its position in the words that were already there.
        let markerWidth = max(0, shift)
        let target = intoLine <= 0
            ? lineStartOffset + markerWidth
            : max(lineStartOffset, anchorOffset + shift)
        let bounded = min(max(target, 0), text.count)
        place(at: text.index(text.startIndex, offsetBy: bounded))
    }

    /// Apply a block marker to every selected line. `TextEditor` gives us a
    /// character selection rather than line ranges, so expand it to the full
    /// first/last lines and replace the block in one edit. Numbered lists are
    /// generated sequentially instead of stamping every row with `1.`.
    private func prefixSelectedLines(_ marker: String, numbered: Bool = false) {
        guard let selected = selectedRange else {
            prefixLine(marker)
            return
        }

        let blockStart = text[text.startIndex..<selected.lowerBound].lastIndex(of: "\n")
            .map { text.index(after: $0) } ?? text.startIndex
        let blockEnd = text[selected.upperBound...].firstIndex(of: "\n") ?? text.endIndex
        let source = String(text[blockStart..<blockEnd])
        let lines = source.components(separatedBy: "\n")

        let transformed = lines.enumerated().map { offset, line in
            guard !line.isEmpty else { return line }
            let applied = numbered ? "\(offset + 1). " : marker
            return applied + line
        }.joined(separator: "\n")

        let startOffset = text.distance(from: text.startIndex, to: blockStart)
        text.replaceSubrange(blockStart..<blockEnd, with: transformed)
        let endOffset = startOffset + transformed.count
        let start = text.index(text.startIndex, offsetBy: startOffset)
        let end = text.index(text.startIndex, offsetBy: endOffset)
        selection = TextSelection(range: start..<end)
    }

    /// The `### ` already at the start of this line, if any.
    private func existingHeadingRange(from lineStart: String.Index) -> Range<String.Index>? {
        var index = lineStart
        var hashes = 0
        while index < text.endIndex, text[index] == "#", hashes < 6 {
            hashes += 1
            index = text.index(after: index)
        }
        guard hashes > 0, index < text.endIndex, text[index] == " " else { return nil }
        return lineStart..<text.index(after: index)
    }
}
