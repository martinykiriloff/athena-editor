// ClaudeMessageText.swift
// Athena — one Claude reply as selectable native text, with code-block copy buttons.
// Swift 6, strict concurrency.

@preconcurrency import AppKit
import SwiftUI

// MARK: - ClaudeRichText

/// Renders the markdown Claude writes into one attributed string, so a whole
/// reply selects and copies as a unit (⌘C, drag across paragraphs and code),
/// as it does in the extension's webview. Sizes and spacing follow the
/// webview's CSS: 13px text at 1.5 line height, `p` margins .1em/.2em,
/// browser-default headings and list margins, 0.9em code.
enum ClaudeRichText {

    /// A fenced code block's place in the rendered text.
    struct CodeBlock: Equatable {
        let range: NSRange
        let code: String
    }

    struct Rendered {
        let text: NSAttributedString
        let codeBlocks: [CodeBlock]
    }

    struct Style: Equatable {
        var fontSize: CGFloat
        var theme: EditorTheme
        /// The editor's font, as VS Code's webview uses for code.
        var monoFamily: String = "Menlo"
        /// Thinking text: all of it in the secondary colour.
        var secondary: Bool = false

        var tokens: ClaudeStyle { ClaudeStyle(isDark: theme.isDark, background: .clear, monoFamily: monoFamily) }
        var foreground: NSColor { NSColor(secondary ? tokens.secondaryForeground : tokens.foreground) }
        var codeSize: CGFloat { fontSize * 0.9 }
        /// px → points at this size (the CSS is written for 13px).
        var unit: CGFloat { fontSize / ClaudeStyle.fontSize }
    }

    /// Margins (top, bottom) of a block, collapsed between neighbours.
    private struct Margins { var top: CGFloat; var bottom: CGFloat }

    private enum Kind { case text, code, table }

    static func render(_ markdown: String, style: Style, caret: Bool = false) -> Rendered {
        let out = NSMutableAttributedString()
        var codeBlocks: [CodeBlock] = []
        let blocks = ClaudeMarkdownBlock.parse(markdown)
        var languages = fenceLanguages(markdown).makeIterator()

        let body = NSFont.systemFont(ofSize: style.fontSize)
        var previous: (kind: Kind, margins: Margins, range: NSRange, codeBlock: NSTextBlock?)?

        for (index, block) in blocks.enumerated() {
            let isLast = index == blocks.count - 1
            let start = out.length
            var kind = Kind.text
            var margins = Margins(top: 0, bottom: 0)
            var codeBlock: NSTextBlock?
            let u = style.unit

            switch block {
            case .paragraph(let source):
                margins = Margins(top: 1.3 * u, bottom: 2.6 * u)
                out.append(padLeadingCode(inline(source, font: body, style: style, paragraph: paragraphStyle(for: body)), style: style))

            case .heading(let level, let source):
                let sizes: [CGFloat] = [2, 1.5, 1.17, 1, 0.83, 0.67]
                let ems: [CGFloat] = [0.67, 0.83, 1, 1.33, 1.67, 2.33]
                let size = style.fontSize * sizes[level - 1]
                margins = Margins(top: size * ems[level - 1], bottom: size * ems[level - 1])
                let font = NSFont.systemFont(ofSize: size, weight: .bold)
                out.append(padLeadingCode(inline(source, font: font, style: style, paragraph: paragraphStyle(for: font)), style: style))

            case .listItem(let marker, let source):
                let depth = marker.prefix { $0 == " " }.count / 2
                let symbol = marker.trimmingCharacters(in: .whitespaces)
                let ordered = symbol != "•"
                // The list's own margins: 1em around a top-level list.
                let previousItem = index > 0 && { if case .listItem = blocks[index - 1] { return true }; return false }()
                let nextItem = !isLast && { if case .listItem = blocks[index + 1] { return true }; return false }()
                margins = Margins(top: previousItem ? 0 : (depth == 0 ? style.fontSize : 0),
                                  bottom: nextItem ? 0 : style.fontSize)
                let indent = 2 * style.fontSize        // padding-inline-start: 2em
                let item = paragraphStyle(for: body)
                item.headIndent = CGFloat(depth + 1) * indent
                item.firstLineHeadIndent = CGFloat(depth) * indent
                let glyph = ordered ? symbol : ["•", "◦", "▪"][min(depth, 2)]
                // The marker sits outside the text, right-aligned before it.
                let gap = ordered ? style.fontSize * 0.3 : style.fontSize * 0.55
                // Code first: its box starts where the text would, so the
                // text starts 4px further in.
                let probe = inline(source, font: body, style: style, paragraph: item)
                let codeFirst = probe.length > 0 && probe.attribute(.claudeInlineCode, at: 0, effectiveRange: nil) != nil
                item.tabStops = [
                    NSTextTab(textAlignment: .right, location: CGFloat(depth + 1) * indent - gap),
                    NSTextTab(textAlignment: .left, location: CGFloat(depth + 1) * indent + (codeFirst ? 4 * style.unit : 0)),
                ]
                let line = NSMutableAttributedString(string: "\t" + glyph + "\t", attributes: [
                    .font: body, .foregroundColor: style.foreground, .paragraphStyle: item,
                    .baselineOffset: baselineOffset(for: body),
                ])
                let itemText = inline(source, font: body, style: style, paragraph: item)
                line.append(itemText)
                out.append(line)

            case .code(let code):
                kind = .code
                margins = Margins(top: 8 * u, bottom: 8 * u)
                let language = languages.next() ?? nil
                let (text, textBlock) = codeBlockText(code, language: language, style: style)
                codeBlock = textBlock
                out.append(text)
                codeBlocks.append(CodeBlock(range: NSRange(location: start, length: out.length - start), code: code))

            case .table(let header, let alignments, let rows):
                kind = .table
                out.append(table(header: header, alignments: alignments, rows: rows, style: style))

            case .quote(let source):
                margins = Margins(top: style.fontSize, bottom: style.fontSize)
                let quote = paragraphStyle(for: body)
                quote.headIndent = 40 * u
                quote.firstLineHeadIndent = 40 * u
                out.append(padLeadingCode(inline(source, font: body, style: style, paragraph: quote), style: style))

            case .rule:
                margins = Margins(top: style.fontSize * 0.5, bottom: style.fontSize * 0.5)
                let rule = paragraphStyle(for: NSFont.systemFont(ofSize: 2))
                rule.minimumLineHeight = 2
                rule.maximumLineHeight = 2
                out.append(NSAttributedString(string: "\u{00A0}", attributes: [
                    .font: NSFont.systemFont(ofSize: 1), .paragraphStyle: rule,
                    .claudeRule: NSColor(style.tokens.inputBorder),
                ]))
            }

            let range = NSRange(location: start, length: out.length - start)
            if let previous {
                // CSS margins collapse: the larger of the two.
                let gap = max(previous.margins.bottom, margins.top)
                if kind == .code, let codeBlock {
                    codeBlock.setWidth(gap, type: .absoluteValueType, for: .margin, edge: .minY)
                } else if previous.kind == .code, let prior = previous.codeBlock {
                    prior.setWidth(gap, type: .absoluteValueType, for: .margin, edge: .maxY)
                } else if kind == .table {
                    if previous.kind == .text { addSpacing(after: previous.range, gap, in: out) }
                } else {
                    addSpacing(before: range, gap, in: out)
                }
            }
            previous = (kind, margins, range, codeBlock)
            if !isLast {
                let separator = paragraphStyle(for: body)
                out.append(NSAttributedString(string: "\n", attributes: [
                    .font: body, .paragraphStyle: out.length > 0
                        ? (out.attribute(.paragraphStyle, at: out.length - 1, effectiveRange: nil) as? NSParagraphStyle ?? separator)
                        : separator,
                ]))
            }
        }

        if caret {
            out.append(NSAttributedString(string: blocks.isEmpty ? "▍" : " ▍", attributes: [
                .font: body, .foregroundColor: NSColor(ClaudeStyle.claudeOrange),
                .paragraphStyle: paragraphStyle(for: body), .baselineOffset: baselineOffset(for: body),
            ]))
        }
        return Rendered(text: out, codeBlocks: codeBlocks)
    }

    // MARK: Spacing

    /// 1.5 line height, the text centred in it as CSS half-leading does.
    static func paragraphStyle(for font: NSFont) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = font.pointSize * 1.5
        style.maximumLineHeight = font.pointSize * 1.5
        return style
    }

    /// TextKit puts a fixed line height's extra room above the glyphs; this
    /// lifts them to the middle of it.
    static func baselineOffset(for font: NSFont) -> CGFloat {
        let natural = font.ascender - font.descender
        return max(0, (font.pointSize * 1.5 - natural) / 2)
    }

    private static func addSpacing(before range: NSRange, _ gap: CGFloat, in out: NSMutableAttributedString) {
        guard range.length > 0 else { return }
        let first = (out.string as NSString).paragraphRange(for: NSRange(location: range.location, length: 0))
        guard let current = out.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle,
              current.textBlocks.isEmpty else { return }
        let spaced = current.mutableCopy() as! NSMutableParagraphStyle
        spaced.paragraphSpacingBefore = gap
        out.addAttribute(.paragraphStyle, value: spaced, range: first)
    }

    private static func addSpacing(after range: NSRange, _ gap: CGFloat, in out: NSMutableAttributedString) {
        guard range.length > 0 else { return }
        let lastIndex = NSMaxRange(range) - 1
        let last = (out.string as NSString).paragraphRange(for: NSRange(location: lastIndex, length: 0))
        guard let current = out.attribute(.paragraphStyle, at: lastIndex, effectiveRange: nil) as? NSParagraphStyle,
              current.textBlocks.isEmpty else { return }
        let spaced = current.mutableCopy() as! NSMutableParagraphStyle
        spaced.paragraphSpacing = gap
        out.addAttribute(.paragraphStyle, value: spaced, range: last)
    }

    /// The language after each opening fence (```swift → "swift"), in order.
    static func fenceLanguages(_ markdown: String) -> [String?] {
        var languages: [String?] = []
        var open = false
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("```") else { continue }
            if !open {
                let tag = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                languages.append(tag.isEmpty ? nil : tag.lowercased())
            }
            open.toggle()
        }
        return languages
    }

    // MARK: Inline

    /// Bold, italics, code spans and links within one block.
    static func inline(_ source: String, font: NSFont, style: Style, paragraph: NSParagraphStyle) -> NSAttributedString {
        let parsed = (try? AttributedString(
            markdown: source,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(source)

        let tokens = style.tokens
        let offset = baselineOffset(for: font)
        let out = NSMutableAttributedString()
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: style.foreground, .paragraphStyle: paragraph,
                .baselineOffset: offset,
            ]
            let intent = run.inlinePresentationIntent ?? []
            var traits: NSFontDescriptor.SymbolicTraits = []
            if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
            if intent.contains(.emphasized) { traits.insert(.italic) }
            if !traits.isEmpty {
                let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits))
                attributes[.font] = NSFont(descriptor: descriptor, size: font.pointSize) ?? font
            }
            if intent.contains(.strikethrough) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let link = run.link {
                attributes[.link] = link
            }
            if intent.contains(.code) {
                // 0.9em, its own colours, a rounded box 4px wider each side.
                attributes[.font] = tokens.monoNSFont(font.pointSize * 0.9)
                if !style.secondary { attributes[.foregroundColor] = NSColor(tokens.inlineCodeForeground) }
                attributes[.claudeInlineCode] = NSColor(run.link == nil ? tokens.inlineCodeBackground : tokens.codeBlockBackground)
                let pad = 4 * style.unit
                // The room before the box goes on the character before it;
                // the room inside it, after its last character.
                if out.length > 0 {
                    let previous = out.length - 1
                    let kern = (out.attribute(.kern, at: previous, effectiveRange: nil) as? CGFloat) ?? 0
                    out.addAttribute(.kern, value: kern + pad, range: NSRange(location: previous, length: 1))
                    out.addAttribute(.claudeInlineCodeLead, value: true, range: NSRange(location: previous, length: 1))
                }
                // At the very start the caller makes the room: see `padLeadingCode`.
                let code = NSMutableAttributedString(string: text, attributes: attributes)
                if code.length > 0 {
                    code.addAttribute(.kern, value: pad, range: NSRange(location: code.length - 1, length: 1))
                }
                out.append(code)
                continue
            }
            out.append(NSAttributedString(string: text, attributes: attributes))
        }
        return out
    }

    /// Room for an inline code box that opens a block: the first line moves
    /// in by the box's padding.
    static func padLeadingCode(_ text: NSAttributedString, style: Style) -> NSAttributedString {
        guard text.length > 0, text.attribute(.claudeInlineCode, at: 0, effectiveRange: nil) != nil,
              let paragraph = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        else { return text }
        let padded = paragraph.mutableCopy() as! NSMutableParagraphStyle
        padded.firstLineHeadIndent += 4 * style.unit
        let out = NSMutableAttributedString(attributedString: text)
        out.addAttribute(.paragraphStyle, value: padded, range: NSRange(location: 0, length: out.length))
        return out
    }

    // MARK: Code

    /// `.codeBlockWrapper pre`: code background, radius 4, padding 8, 0.9em.
    static func codeBlockText(_ code: String, language: String?, style: Style) -> (NSAttributedString, NSTextBlock) {
        let block = ClaudeCodeTextBlock()
        block.backgroundColor = NSColor(style.tokens.codeBlockBackground)
        block.setWidth(8 * style.unit, type: .absoluteValueType, for: .padding)
        block.setValue(100, type: .percentageValueType, for: .width)

        let font = style.tokens.monoNSFont(style.codeSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.textBlocks = [block]
        paragraph.minimumLineHeight = style.codeSize * 1.5
        paragraph.maximumLineHeight = style.codeSize * 1.5

        let highlighter = SyntaxHighlighter(
            language: language.flatMap(Self.language(forFence:)) ?? .plaintext,
            theme: style.theme, fontSize: style.codeSize, fontLigatures: false, lineHeight: 1.0
        )
        let colored = NSMutableAttributedString(attributedString: highlighter.highlight(code.isEmpty ? " " : code))
        let full = NSRange(location: 0, length: colored.length)
        colored.addAttribute(.paragraphStyle, value: paragraph, range: full)
        colored.addAttribute(.font, value: font, range: full)
        colored.addAttribute(.baselineOffset, value: baselineOffset(for: font), range: full)
        colored.removeAttribute(.backgroundColor, range: full)
        return (colored, block)
    }

    /// Kept for callers that only want the text.
    static func codeBlock(_ code: String, language: String?, style: Style) -> NSAttributedString {
        codeBlockText(code, language: language, style: style).0
    }

    // MARK: Table

    /// `th, td { border: 1px solid input-border; padding: 2px }`, header
    /// cells bold, as wide as their content.
    static func table(header: [String], alignments: [String?], rows: [[String]], style: Style) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let table = NSTextTable()
        table.numberOfColumns = header.count
        table.collapsesBorders = true
        table.layoutAlgorithm = .automaticLayoutAlgorithm
        table.hidesEmptyCells = false

        let body = NSFont.systemFont(ofSize: style.fontSize)
        let bold = NSFont.systemFont(ofSize: style.fontSize, weight: .bold)
        let border = NSColor(style.tokens.inputBorder)
        let allRows = [header] + rows

        // Each column as wide as its widest cell (width: fit-content).
        var widths = Array(repeating: CGFloat(0), count: header.count)
        for (rowIndex, row) in allRows.enumerated() {
            for (column, cell) in row.enumerated() where column < widths.count {
                let font = rowIndex == 0 ? bold : body
                let text = inline(cell, font: font, style: style, paragraph: paragraphStyle(for: font))
                let lead: CGFloat = text.length > 0 && text.attribute(.claudeInlineCode, at: 0, effectiveRange: nil) != nil ? 4 * style.unit : 0
                widths[column] = max(widths[column], ceil(text.size().width + lead) + 1)
            }
        }

        for (rowIndex, row) in allRows.enumerated() {
            for column in 0..<header.count {
                let cell = column < row.count ? row[column] : ""
                let block = NSTextTableBlock(table: table, startingRow: rowIndex, rowSpan: 1,
                                             startingColumn: column, columnSpan: 1)
                block.setWidth(1, type: .absoluteValueType, for: .border)
                block.setBorderColor(border)
                block.setWidth(2 * style.unit, type: .absoluteValueType, for: .padding)
                block.setValue(widths[column], type: .absoluteValueType, for: .width)
                let font = rowIndex == 0 ? bold : body
                let paragraph = paragraphStyle(for: font)
                paragraph.textBlocks = [block]
                switch alignments.indices.contains(column) ? alignments[column] : nil {
                case "center": paragraph.alignment = .center
                case "right": paragraph.alignment = .right
                default: paragraph.alignment = rowIndex == 0 ? .center : .left
                }
                let text = NSMutableAttributedString(attributedString: padLeadingCode(
                    inline(cell.isEmpty ? "\u{00A0}" : cell, font: font, style: style, paragraph: paragraph), style: style))
                text.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: paragraph]))
                out.append(text)
            }
        }
        // The last cell's newline ends the table; the caller adds its own.
        if out.length > 0, out.string.hasSuffix("\n") {
            out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1))
        }
        return out
    }

    /// `swift`, `ts`, `tsx`, `py`, `sh`… → the editor's language.
    static func language(forFence tag: String) -> Language? {
        let aliases = ["sh": "sh", "bash": "sh", "zsh": "sh", "shell": "sh", "js": "js", "javascript": "js",
                       "ts": "ts", "typescript": "ts", "py": "py", "python": "py", "rb": "rb", "ruby": "rb",
                       "yml": "yaml", "md": "md", "markdown": "md", "objc": "m", "c++": "cpp", "golang": "go",
                       "rust": "rs", "kotlin": "kt", "jsonc": "json"]
        let ext = aliases[tag] ?? tag
        let language = Language.detect(from: URL(fileURLWithPath: "x.\(ext)"))
        return language == .plaintext ? nil : language
    }
}

// MARK: - ClaudeMessageTextView

/// A reply as read-only native text: selectable across paragraphs and code,
/// ⌘C, links, and a copy button on every code block.
struct ClaudeMessageTextView: NSViewRepresentable {
    let markdown: String
    let style: ClaudeRichText.Style
    var isStreaming: Bool = false
    /// The selected text as it changes (plan comments use it).
    var onSelectionChange: ((String) -> Void)? = nil
    /// Shown as typed, not as markdown (the user's own prompts).
    var isPlain: Bool = false
    /// Takes part in selecting across messages, as this timeline item.
    var transcript: (selection: ClaudeTranscriptSelection, id: String)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MessageTextView {
        let view = MessageTextView(usingTextLayoutManager: false)
        view.textContainer?.replaceLayoutManager(ClaudeMessageLayoutManager())
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: MessageTextView, context: Context) {
        context.coordinator.onSelectionChange = onSelectionChange
        view.linkTextAttributes = [
            .foregroundColor: NSColor(style.tokens.link),
            .cursor: NSCursor.pointingHand,
        ]
        if view.transcriptId != transcript?.id || view.transcriptSelection !== transcript?.selection {
            if let id = view.transcriptId { view.transcriptSelection?.unregister(view, id: id) }
            view.transcriptSelection = transcript?.selection
            view.transcriptId = transcript?.id
        }
        let key = Coordinator.Key(markdown: markdown, style: style, streaming: isStreaming, plain: isPlain)
        guard key != context.coordinator.key else { return }
        context.coordinator.key = key
        let rendered = isPlain
            ? ClaudeRichText.Rendered(text: NSAttributedString(string: markdown, attributes: [
                .font: NSFont.systemFont(ofSize: style.fontSize),
                .foregroundColor: style.foreground,
                .paragraphStyle: ClaudeRichText.paragraphStyle(for: NSFont.systemFont(ofSize: style.fontSize)),
                .baselineOffset: ClaudeRichText.baselineOffset(for: NSFont.systemFont(ofSize: style.fontSize)),
            ]), codeBlocks: [])
            : ClaudeRichText.render(markdown, style: style, caret: isStreaming)
        // Keep the user's selection across streaming updates when it still fits.
        let selection = view.selectedRanges
        view.textStorage?.setAttributedString(rendered.text)
        if let first = selection.first?.rangeValue, NSMaxRange(first) <= rendered.text.length {
            view.selectedRanges = selection
        }
        view.codeBlocks = isStreaming ? [] : rendered.codeBlocks
        view.invalidateIntrinsicContentSize()
        // Registered once its text is in, so a selection in progress can
        // mark the right part of it.
        if let transcript { transcript.selection.register(view, id: transcript.id) }
    }

    static func dismantleNSView(_ view: MessageTextView, coordinator: Coordinator) {
        if let id = view.transcriptId { view.transcriptSelection?.unregister(view, id: id) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: MessageTextView, context: Context) -> CGSize? {
        let width = max(40, proposal.width ?? 320)
        return CGSize(width: width, height: view.height(forWidth: width))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        struct Key: Equatable {
            let markdown: String
            let style: ClaudeRichText.Style
            let streaming: Bool
            let plain: Bool
        }
        var key: Key?
        var onSelectionChange: ((String) -> Void)?

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let onSelectionChange, let view = notification.object as? NSTextView else { return }
            let range = view.selectedRange()
            onSelectionChange(range.length > 0 ? (view.string as NSString).substring(with: range) : "")
        }
    }
}

// MARK: - MessageTextView

/// NSTextView that sizes to its text and floats a copy button at the top
/// right of each code block.
final class MessageTextView: NSTextView {

    var codeBlocks: [ClaudeRichText.CodeBlock] = [] {
        didSet { if codeBlocks != oldValue { rebuildCopyButtons() } }
    }
    private var copyButtons: [NSButton] = []

    /// Selecting across messages: the conversation's shared selection, and
    /// which item this view shows.
    weak var transcriptSelection: ClaudeTranscriptSelection?
    var transcriptId: String?

    // MARK: Selecting across messages

    /// A plain click-and-drag is tracked here so it can carry on into the
    /// messages above and below. Double and triple clicks, shift and ⌘
    /// clicks, links and dragging a selection away keep NSTextView's own
    /// handling.
    override func mouseDown(with event: NSEvent) {
        guard let selection = transcriptSelection, transcriptId != nil, let window,
              event.clickCount == 1,
              event.modifierFlags.isDisjoint(with: [.shift, .command, .option, .control])
        else {
            transcriptSelection?.clear()
            super.mouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        let current = selectedRange()
        let onLink = index < (textStorage?.length ?? 0) && textStorage?.attribute(.link, at: index, effectiveRange: nil) != nil
        if onLink || (current.length > 0 && NSLocationInRange(index, current) && !selection.spansMessages) {
            selection.clear()
            super.mouseDown(with: event)
            return
        }

        window.makeFirstResponder(self)
        // Periodic events keep the conversation scrolling while the pointer
        // rests past its top or bottom.
        NSEvent.startPeriodicEvents(afterDelay: 0.1, withPeriod: 0.05)
        defer { NSEvent.stopPeriodicEvents() }
        trackSelection(from: event, at: index, in: window) {
            window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .periodic])
        }
    }

    /// Follows a drag that began at `index` in this message until the mouse
    /// goes up, extending the shared selection into whichever message the
    /// pointer is over. `nextEvent` is AppKit's event queue in the app.
    func trackSelection(from start: NSEvent, at index: Int, in window: NSWindow, nextEvent: () -> NSEvent?) {
        guard let selection = transcriptSelection, let id = transcriptId else { return }
        selection.begin(.init(id: id, offset: index))
        var lastDrag = start
        while let next = nextEvent() {
            if next.type == .leftMouseUp { break }
            if next.type == .leftMouseDragged { lastDrag = next }
            // Past the top or bottom: the conversation scrolls on.
            _ = autoscroll(with: lastDrag)
            if let point = Self.selectionPoint(at: lastDrag.locationInWindow, in: window, selection: selection) {
                selection.extend(to: point)
            }
        }
        if !selection.spansMessages, selectedRange().length == 0 { selection.clear() }
    }

    /// The message and offset under `location`: the message there, else the
    /// start or end of the one the drag is in, by which side it has left.
    private static func selectionPoint(at location: NSPoint, in window: NSWindow,
                                       selection: ClaudeTranscriptSelection) -> ClaudeTranscriptSelection.Point? {
        var hit = window.contentView?.hitTest(location)
        while let view = hit, !(view is MessageTextView) { hit = view.superview }
        if let target = hit as? MessageTextView, target.transcriptSelection === selection, let id = target.transcriptId {
            return .init(id: id, offset: target.characterIndexForInsertion(at: target.convert(location, from: nil)))
        }
        guard let focus = selection.focus, let view = selection.view(for: focus.id) else { return nil }
        let local = view.convert(location, from: nil)
        if local.y < 0 { return .init(id: focus.id, offset: 0) }
        if local.y > view.bounds.height { return .init(id: focus.id, offset: (view.string as NSString).length) }
        return .init(id: focus.id, offset: view.characterIndexForInsertion(at: local))
    }

    /// ⌘C over a selection that spans messages copies all of it.
    override func copy(_ sender: Any?) {
        if let text = transcriptSelection?.copiedText() {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return
        }
        super.copy(sender)
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        guard let container = textContainer, let layout = layoutManager else { return 0 }
        if container.size.width != width {
            container.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        }
        layout.ensureLayout(for: container)
        return ceil(layout.usedRect(for: container).height)
    }

    override func layout() {
        super.layout()
        positionCopyButtons()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        positionCopyButtons()
    }

    // Scrolling belongs to the conversation, not to each reply.
    override func scrollWheel(with event: NSEvent) {
        nextResponder?.scrollWheel(with: event)
    }

    private func rebuildCopyButtons() {
        copyButtons.forEach { $0.removeFromSuperview() }
        copyButtons = codeBlocks.enumerated().map { index, _ in
            let button = NSButton(image: Self.copyImage, target: self, action: #selector(copyCode(_:)))
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.contentTintColor = NSColor(ClaudeStyle(isDark: effectiveAppearance.isDark, background: .clear).secondaryForeground)
            button.wantsLayer = true
            button.layer?.cornerRadius = 4
            button.layer?.borderWidth = 1
            button.toolTip = "Copy code"
            button.setAccessibilityLabel("Copy code")
            button.tag = index
            button.alphaValue = 0
            addSubview(button)
            return button
        }
        styleCopyButtons()
        positionCopyButtons()
    }

    private static var copyImage: NSImage {
        let image = (ClaudeIcon.copy.image.copy() as? NSImage) ?? ClaudeIcon.copy.image
        image.size = NSSize(width: 14, height: 14)
        image.isTemplate = true
        return image
    }

    /// `.copyButton`: the tool background, an input-coloured border.
    private func styleCopyButtons() {
        let tokens = ClaudeStyle(isDark: effectiveAppearance.isDark, background: .clear)
        for button in copyButtons {
            button.layer?.backgroundColor = NSColor(tokens.toolBackground).cgColor
            button.layer?.borderColor = NSColor(tokens.inputBorder).cgColor
            button.contentTintColor = NSColor(tokens.secondaryForeground)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        styleCopyButtons()
    }

    /// Each code block's box, in view coordinates.
    private func codeBlockRect(_ block: ClaudeRichText.CodeBlock) -> NSRect? {
        guard let layout = layoutManager, let storage = textStorage, NSMaxRange(block.range) <= storage.length,
              block.range.length > 0,
              let paragraph = storage.attribute(.paragraphStyle, at: block.range.location, effectiveRange: nil) as? NSParagraphStyle,
              let textBlock = paragraph.textBlocks.first else { return nil }
        let glyph = layout.glyphIndexForCharacter(at: block.range.location)
        var rect = layout.boundsRect(for: textBlock, at: glyph, effectiveRange: nil)
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        return rect
    }

    private func positionCopyButtons() {
        guard !copyButtons.isEmpty else { return }
        for (button, block) in zip(copyButtons, codeBlocks) {
            guard let rect = codeBlockRect(block) else { button.isHidden = true; continue }
            let size: CGFloat = 24
            button.frame = NSRect(x: rect.maxX - size - 4, y: rect.minY + 4, width: size, height: size)
            button.isHidden = false
        }
    }

    // MARK: Hover

    /// The copy button shows while the pointer is over its code block.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.userInfo?["claudeCopy"] != nil }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self, userInfo: ["claudeCopy": true]))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateCopyHover(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateCopyHover(nil)
    }

    private func updateCopyHover(_ point: NSPoint?) {
        for (button, block) in zip(copyButtons, codeBlocks) {
            let inside = point.flatMap { p in codeBlockRect(block).map { $0.contains(p) } } ?? false
            button.alphaValue = inside ? 1 : 0
        }
    }

    @objc private func copyCode(_ sender: NSButton) {
        guard codeBlocks.indices.contains(sender.tag) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(codeBlocks[sender.tag].code, forType: .string)
        sender.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        sender.toolTip = "Copied"
        Task { @MainActor [weak sender] in
            let clock = ContinuousClock()
            try? await clock.sleep(until: clock.now.advanced(by: .seconds(1.5)))
            sender?.image = Self.copyImage
            sender?.toolTip = "Copy code"
        }
    }
}

// MARK: - Drawing

extension NSAttributedString.Key {
    /// Inline code: the colour of its rounded box.
    static let claudeInlineCode = NSAttributedString.Key("athena.claude.inlineCode")
    /// The character whose kern makes room for the box after it.
    static let claudeInlineCodeLead = NSAttributedString.Key("athena.claude.inlineCodeLead")
    /// A horizontal rule: its colour.
    static let claudeRule = NSAttributedString.Key("athena.claude.rule")
}

/// Draws inline code as the webview does — a box with 3px corners, 4px
/// wider than the code on each side, 2px above and below — and rules.
final class ClaudeMessageLayoutManager: NSLayoutManager {

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)

        storage.enumerateAttribute(.claudeInlineCode, in: characters) { value, range, _ in
            guard let color = value as? NSColor else { return }
            let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
            let unit = (font?.pointSize ?? 11.7) / 11.7
            let height = (font.map { $0.ascender - $0.descender } ?? 14) + 4 * unit
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                    in: container) { rect, _ in
                let box = NSRect(x: rect.minX - 4 * unit + origin.x, y: rect.midY - height / 2 + origin.y,
                                 width: rect.width + 4 * unit, height: height)
                color.setFill()
                NSBezierPath(roundedRect: box, xRadius: 3 * unit, yRadius: 3 * unit).fill()
            }
        }

        storage.enumerateAttribute(.claudeRule, in: characters) { value, range, _ in
            guard let color = value as? NSColor else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let fragment = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            color.setFill()
            NSRect(x: origin.x, y: fragment.midY + origin.y - 0.5, width: container.size.width, height: 1).fill()
        }
    }
}

/// A code block's background with the webview's 4px corners.
final class ClaudeCodeTextBlock: NSTextBlock {
    override func drawBackground(withFrame frameRect: NSRect, in controlView: NSView,
                                 characterRange charRange: NSRange, layoutManager: NSLayoutManager) {
        guard let color = backgroundColor else { return }
        let top = width(for: .margin, edge: .minY)
        let bottom = width(for: .margin, edge: .maxY)
        let box = NSRect(x: frameRect.minX, y: frameRect.minY + top,
                         width: frameRect.width, height: frameRect.height - top - bottom)
        color.setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}
