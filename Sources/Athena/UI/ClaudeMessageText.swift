// ClaudeMessageText.swift
// Athena — one Claude reply as selectable native text, with code-block copy buttons.
// Swift 6, strict concurrency.

@preconcurrency import AppKit
import SwiftUI

// MARK: - ClaudeRichText

/// Renders the markdown Claude writes into one attributed string, so a whole
/// reply selects and copies as a unit (⌘C, drag across paragraphs and code),
/// as it does in the extension's webview.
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
    }

    static func render(_ markdown: String, style: Style, caret: Bool = false) -> Rendered {
        let out = NSMutableAttributedString()
        var codeBlocks: [CodeBlock] = []
        let blocks = ClaudeMarkdownBlock.parse(markdown)
        var languages = fenceLanguages(markdown).makeIterator()

        let body = NSFont.systemFont(ofSize: style.fontSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacing = style.fontSize * 0.5
        paragraph.lineHeightMultiple = 1.08

        // A text block's margins paint inside its box, so the room after a
        // code block is space above the paragraph that follows it.
        var spaceBeforeAt: Int?
        for (index, block) in blocks.enumerated() {
            let isLast = index == blocks.count - 1
            let blockStart = out.length
            defer {
                if let at = spaceBeforeAt, at == blockStart, out.length > at {
                    let range = (out.string as NSString).paragraphRange(for: NSRange(location: at, length: 0))
                    if let current = out.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle {
                        let spaced = current.mutableCopy() as! NSMutableParagraphStyle
                        spaced.paragraphSpacingBefore = max(spaced.paragraphSpacingBefore, style.fontSize * 0.7)
                        out.addAttribute(.paragraphStyle, value: spaced, range: range)
                    }
                    spaceBeforeAt = nil
                }
            }
            switch block {
            case .paragraph(let source):
                out.append(inline(source, font: body, paragraph: paragraph))

            case .heading(let level, let source):
                let size = style.fontSize + (level <= 1 ? 2 : level == 2 ? 1 : 0)
                let heading = paragraph.mutableCopy() as! NSMutableParagraphStyle
                heading.paragraphSpacingBefore = style.fontSize * 0.35
                out.append(inline(source, font: .systemFont(ofSize: size, weight: .semibold), paragraph: heading))

            case .listItem(let marker, let source):
                let item = paragraph.mutableCopy() as! NSMutableParagraphStyle
                let depth = CGFloat(marker.prefix { $0 == " " }.count / 2)
                let markerWidth = style.fontSize * 1.4
                item.firstLineHeadIndent = depth * markerWidth
                item.headIndent = (depth + 1) * markerWidth
                item.tabStops = [NSTextTab(textAlignment: .left, location: (depth + 1) * markerWidth)]
                item.paragraphSpacing = style.fontSize * 0.2
                let line = NSMutableAttributedString(
                    string: marker.trimmingCharacters(in: .whitespaces) + "\t",
                    attributes: [.font: body, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: item]
                )
                line.append(inline(source, font: body, paragraph: item))
                out.append(line)

            case .code(let code):
                let language = languages.next() ?? nil
                let start = out.length
                out.append(codeBlock(code, language: language, style: style))
                codeBlocks.append(CodeBlock(range: NSRange(location: start, length: out.length - start), code: code))
            }
            if !isLast { out.append(NSAttributedString(string: "\n", attributes: [.font: body, .paragraphStyle: paragraph])) }
            if case .code = block, !isLast { spaceBeforeAt = out.length }
        }

        if caret {
            out.append(NSAttributedString(string: blocks.isEmpty ? "▍" : " ▍", attributes: [
                .font: body, .foregroundColor: NSColor.controlAccentColor,
            ]))
        }
        return Rendered(text: out, codeBlocks: codeBlocks)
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
    static func inline(_ source: String, font: NSFont, paragraph: NSParagraphStyle) -> NSAttributedString {
        let parsed = (try? AttributedString(
            markdown: source,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(source)

        let out = NSMutableAttributedString()
        for run in parsed.runs {
            let text = String(parsed[run.range].characters)
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph,
            ]
            let intent = run.inlinePresentationIntent ?? []
            var traits: NSFontDescriptor.SymbolicTraits = []
            if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
            if intent.contains(.emphasized) { traits.insert(.italic) }
            if !traits.isEmpty {
                let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits))
                attributes[.font] = NSFont(descriptor: descriptor, size: font.pointSize) ?? font
            }
            if intent.contains(.code) {
                attributes[.font] = NSFont.monospacedSystemFont(ofSize: font.pointSize * 0.92, weight: .regular)
                attributes[.backgroundColor] = NSColor.secondaryLabelColor.withAlphaComponent(0.12)
            }
            if intent.contains(.strikethrough) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            if let link = run.link {
                attributes[.link] = link
            }
            out.append(NSAttributedString(string: text, attributes: attributes))
        }
        return out
    }

    // MARK: Code

    static func codeBlock(_ code: String, language: String?, style: Style) -> NSAttributedString {
        let block = NSTextBlock()
        block.backgroundColor = style.theme.background
        block.setWidth(8, type: .absoluteValueType, for: .padding)
        block.setWidth(1, type: .absoluteValueType, for: .border)
        block.setBorderColor(NSColor.separatorColor)
        block.setValue(100, type: .percentageValueType, for: .width)

        let paragraph = NSMutableParagraphStyle()
        paragraph.textBlocks = [block]
        paragraph.lineHeightMultiple = 1.05

        let fontSize = style.fontSize * 0.88
        let highlighter = SyntaxHighlighter(
            language: language.flatMap(Self.language(forFence:)) ?? .plaintext,
            theme: style.theme, fontSize: fontSize, fontLigatures: false, lineHeight: 1.05
        )
        let colored = NSMutableAttributedString(attributedString: highlighter.highlight(code.isEmpty ? " " : code))
        let full = NSRange(location: 0, length: colored.length)
        colored.addAttribute(.paragraphStyle, value: paragraph, range: full)
        colored.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular), range: full)

        return colored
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
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand,
        ]
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: MessageTextView, context: Context) {
        context.coordinator.onSelectionChange = onSelectionChange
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
                .foregroundColor: NSColor.labelColor,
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
        guard let selection = transcriptSelection, let id = transcriptId, let window,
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
            let button = NSButton(image: NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy")!,
                                  target: self, action: #selector(copyCode(_:)))
            button.isBordered = false
            button.bezelStyle = .accessoryBarAction
            button.contentTintColor = .secondaryLabelColor
            button.toolTip = "Copy"
            button.tag = index
            addSubview(button)
            return button
        }
        positionCopyButtons()
    }

    private func positionCopyButtons() {
        guard let layout = layoutManager, let container = textContainer, !copyButtons.isEmpty else { return }
        for (button, block) in zip(copyButtons, codeBlocks) {
            guard NSMaxRange(block.range) <= (textStorage?.length ?? 0) else { button.isHidden = true; continue }
            let glyphs = layout.glyphRange(forCharacterRange: block.range, actualCharacterRange: nil)
            let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
            let size: CGFloat = 20
            button.frame = NSRect(x: bounds.width - size - 4, y: rect.minY + textContainerOrigin.y - 4,
                                  width: size, height: size)
            button.isHidden = false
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
            sender?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy")
            sender?.toolTip = "Copy"
        }
    }
}
