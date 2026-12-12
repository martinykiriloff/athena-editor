// ClaudeTimelineRows.swift
// Athena — row views for the Claude panel timeline (tools, diffs, permissions).
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - ClaudeToolRow

/// A tool call as the extension draws it: bold name, a file link or argument,
/// a grey line beneath ("Added 8 lines"), and an IN/OUT box. Nothing folds;
/// long text is clipped and opens in a tab on click.
struct ClaudeToolRow: View {
    @Environment(AppState.self) private var appState

    let call: ClaudeToolCall
    /// Opens a file the call touched in the editor.
    var onOpenFile: (String) -> Void = { _ in }

    var body: some View {
        let presentation = ClaudeToolPresentation(call)
        let style = appState.claudeStyle
        VStack(alignment: .leading, spacing: 0) {
            header(presentation, style: style)
            if let line = presentation.secondaryLine {
                ClaudeToolSecondaryLine(text: line)
            }
            switch presentation.body {
            case .none:
                EmptyView()
            case .grid(let rows):
                ClaudeToolBodyGrid(rows: rows, toolName: call.name)
            case .plainText(let text):
                Text(text)
                    .font(.system(size: appState.sf(ClaudeStyle.fontSize)))
                    .foregroundStyle(style.foreground.opacity(0.5))
                    .padding(appState.sf(8))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .claudeToolBox(style: style, scale: appState.sf(1))
            case .todos(let items):
                ClaudeTodoList(items: items)
            }
            // A long Bash command or agent can be moved out of the way.
            if call.status == .running && ["Bash", "Task", "Agent"].contains(call.name) {
                Button("Run in background") { appState.runClaudeCallInBackground(call.id) }
                    .buttonStyle(.plain)
                    .font(.system(size: appState.sf(ClaudeStyle.smallFontSize)))
                    .foregroundStyle(style.link)
                    .help("Keep it running while Claude goes on")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            if let path = call.filePath {
                Button("Open \(ClaudeToolCall.shortPath(path))") { onOpenFile(path) }
            }
            Button("Copy tool input") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(call.input.displayText, forType: .string)
            }
            if !call.resultText.isEmpty {
                Button("Copy result") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(call.resultText, forType: .string)
                }
            }
        }
    }

    // MARK: Header

    /// `toolSummary`: up to two lines.
    private func header(_ presentation: ClaudeToolPresentation, style: ClaudeStyle) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(presentation.name)
                .font(.system(size: appState.sf(ClaudeStyle.fontSize), weight: .bold))
                .foregroundStyle(style.foreground)
                .fixedSize()
                .padding(.trailing, appState.sf(4))
            if let secondary = presentation.secondary {
                switch presentation.secondaryStyle {
                case .file(let path):
                    Button { onOpenFile(path) } label: {
                        Text(secondary)
                            .font(style.mono(appState.sf(ClaudeStyle.smallFontSize)))
                            .foregroundStyle(style.link)
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .help(path)
                case .code:
                    Text(secondary)
                        .font(style.mono(appState.sf(ClaudeStyle.smallFontSize)))
                        .foregroundStyle(style.foreground)
                        .lineLimit(2)
                case .plain:
                    Text(secondary)
                        .font(.system(size: appState.sf(ClaudeStyle.fontSize)))
                        .foregroundStyle(style.secondaryForeground)
                        .lineLimit(2)
                }
            }
            if let suffix = presentation.suffix {
                Text(suffix)
                    .font(.system(size: appState.sf(ClaudeStyle.fontSize)))
                    .foregroundStyle(style.foreground)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: appState.sf(19.5))
    }
}

// MARK: - ClaudeToolSecondaryLine

/// `secondaryLine`: grey 0.85em text under a tool's name.
struct ClaudeToolSecondaryLine: View {
    @Environment(AppState.self) private var appState

    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: appState.sf(ClaudeStyle.smallFontSize)))
            .foregroundStyle(appState.claudeStyle.secondaryForeground.opacity(0.7))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, appState.sf(2))
            .textSelection(.enabled)
    }
}

// MARK: - ClaudeToolBodyGrid

/// `toolBody` / `toolBodyGrid`: label column (IN, OUT) and content, rows
/// split by a hairline, inside a bordered box.
struct ClaudeToolBodyGrid: View {
    @Environment(AppState.self) private var appState

    let rows: [ClaudeToolPresentation.BodyRow]
    let toolName: String

    var body: some View {
        let style = appState.claudeStyle
        // The label column is as wide as its widest label (max-content).
        let font = style.monoNSFont(appState.sf(ClaudeStyle.smallFontSize))
        let widest = rows.contains { $0.kind != .input } ? "OUT" : "IN"
        let labelWidth = ceil((widest as NSString).size(withAttributes: [.font: font]).width) + appState.sf(12)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 {
                    Rectangle().fill(style.inputBorder).frame(height: 0.5)
                }
                ClaudeToolBodyRow(row: row, toolName: toolName, labelWidth: labelWidth)
            }
        }
        .claudeToolBox(style: style, scale: appState.sf(1))
    }
}

// MARK: - ClaudeToolBodyRow

struct ClaudeToolBodyRow: View {
    @Environment(AppState.self) private var appState

    let row: ClaudeToolPresentation.BodyRow
    let toolName: String
    let labelWidth: CGFloat

    @State private var isHovered = false

    /// `Ap`: past 250 characters or three lines, a click opens it in a tab.
    private var opens: Bool {
        row.text.count > 250 || row.text.components(separatedBy: "\n").count > 3
    }

    /// Clipped at 60px (10em for errors) and faded, unless it is short
    /// enough to show whole.
    private var clipHeight: CGFloat? {
        switch row.kind {
        case .error: return opens ? appState.sf(130) : nil
        case .input, .output: return appState.sf(60)
        }
    }

    var body: some View {
        let style = appState.claudeStyle
        HStack(alignment: .top, spacing: 0) {
            Text(row.label)
                .font(style.mono(appState.sf(ClaudeStyle.smallFontSize)))
                .foregroundStyle(style.secondaryForeground.opacity(0.5))
                .padding(EdgeInsets(top: appState.sf(4), leading: appState.sf(4),
                                    bottom: appState.sf(4), trailing: appState.sf(8)))
                .fixedSize()
                .frame(width: labelWidth, alignment: .leading)
            content(style: style)
        }
        .padding(appState.sf(4))
        .overlay(alignment: .topTrailing) {
            if row.copyable {
                ClaudeCopyButton(text: row.text, label: "Copy command")
                    .opacity(isHovered ? 1 : 0)
                    .padding(appState.sf(4))
            }
        }
        .onHover { isHovered = $0 }
    }

    private func content(style: ClaudeStyle) -> some View {
        let text = Text(row.text)
            .font(style.mono(appState.sf(ClaudeStyle.smallFontSize)))
            .foregroundStyle(style.foreground)
            .lineSpacing(appState.sf(ClaudeStyle.smallFontSize) * 0.5 - 2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(row.filled ? style.codeBlockBackground : .clear)
        return Group {
            if let clipHeight {
                text
                    .padding(appState.sf(4))
                    .frame(maxHeight: clipHeight, alignment: .top)
                    .clipped()
                    .mask {
                        LinearGradient(
                            stops: [.init(color: .black, location: (clipHeight - appState.sf(10)) / clipHeight),
                                    .init(color: .clear, location: 1)],
                            startPoint: .top, endPoint: .bottom)
                    }
            } else {
                text.padding(appState.sf(4))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard opens else { return }
            appState.openClaudeContent(row.text, title: "\(toolName) tool \(row.kind == .input ? "input" : "output")")
        }
        .pointerStyle(opens ? .link : nil)
        .help(opens ? "Open in an editor tab" : "")
    }
}

// MARK: - ClaudeCopyButton

/// The extension's copy button: copy icon, a check for a moment after.
struct ClaudeCopyButton: View {
    @Environment(AppState.self) private var appState

    let text: String
    var label = "Copy"
    var size: CGFloat = 24

    @State private var copied = false

    var body: some View {
        let style = appState.claudeStyle
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task { @MainActor in
                let clock = ContinuousClock()
                try? await clock.sleep(until: clock.now.advanced(by: .seconds(1.5)))
                copied = false
            }
        } label: {
            Group {
                if copied {
                    Image(systemName: "checkmark").font(.system(size: appState.sf(10), weight: .semibold))
                } else {
                    ClaudeIconView(icon: .copy, size: appState.sf(14))
                }
            }
            .foregroundStyle(style.secondaryForeground)
            .frame(width: appState.sf(size), height: appState.sf(size))
            .background(style.toolBackground, in: RoundedRectangle(cornerRadius: appState.sf(4)))
            .overlay(RoundedRectangle(cornerRadius: appState.sf(4)).stroke(style.inputBorder, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(copied ? "Copied" : label)
        .accessibilityLabel(label)
    }
}

// MARK: - Tool box

extension View {
    /// `.toolBody`: 0.5px input border, tool background, radius 5, 8px
    /// above and below.
    func claudeToolBox(style: ClaudeStyle, scale: CGFloat) -> some View {
        self
            .background(style.toolBackground, in: RoundedRectangle(cornerRadius: 5 * scale))
            .overlay(RoundedRectangle(cornerRadius: 5 * scale).strokeBorder(style.inputBorder, lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 5 * scale))
            .padding(.vertical, 8 * scale)
    }
}

// MARK: - ClaudeCodeBlock

/// Monospaced, scrollable, truncated-with-disclosure text — used for commands,
/// tool output and file contents.
struct ClaudeCodeBlock: View {
    @Environment(AppState.self) private var appState

    let text: String
    var tint: Color? = nil
    var lineLimit: Int = 12

    @State private var showAll = false

    private var lines: [String] { text.components(separatedBy: .newlines) }
    private var isTruncated: Bool { lines.count > lineLimit }

    private var displayed: String {
        guard isTruncated, !showAll else { return text }
        return lines.prefix(lineLimit).joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: appState.sf(2)) {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(displayed)
                    .font(.system(size: appState.sf(10.5), design: .monospaced))
                    .foregroundStyle(tint ?? .secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if isTruncated {
                Button(showAll ? "Show less" : "Show \(lines.count - lineLimit) more lines") {
                    showAll.toggle()
                }
                .buttonStyle(.plain)
                .font(.system(size: appState.sf(9.5)))
                .foregroundStyle(Color.accentColor)
            }
        }
        .padding(appState.sf(6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.5), in: RoundedRectangle(cornerRadius: appState.sf(4)))
    }
}

// MARK: - ClaudeDiffBlock

/// A unified before/after view of an `Edit`, coloured like the editor's own
/// diff gutter so a proposed change reads at a glance.
struct ClaudeDiffBlock: View {
    @Environment(AppState.self) private var appState

    let old: String
    let new: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: appState.sf(4)) {
                    Text(row.marker)
                        .font(.system(size: appState.sf(10.5), design: .monospaced))
                        .foregroundStyle(row.color)
                        .frame(width: appState.sf(10), alignment: .leading)
                    Text(row.text.isEmpty ? " " : row.text)
                        .font(.system(size: appState.sf(10.5), design: .monospaced))
                        .foregroundStyle(row.isChange ? .primary : .secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, appState.sf(4))
                .padding(.vertical, appState.sf(0.5))
                .background(row.color.opacity(row.isChange ? 0.12 : 0))
            }
        }
        .padding(.vertical, appState.sf(4))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor).opacity(0.5), in: RoundedRectangle(cornerRadius: appState.sf(4)))
    }

    // MARK: Diff rows

    private struct Row {
        let marker: String
        let text: String
        let color: Color
        let isChange: Bool
    }

    /// Removals then additions, with the shared head/tail collapsed away so a
    /// one-line change in a long block doesn't render as a wall of red/green.
    private var rows: [Row] {
        let oldLines = old.isEmpty ? [] : old.components(separatedBy: .newlines)
        let newLines = new.isEmpty ? [] : new.components(separatedBy: .newlines)

        var prefix = 0
        while prefix < oldLines.count, prefix < newLines.count, oldLines[prefix] == newLines[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < oldLines.count - prefix,
              suffix < newLines.count - prefix,
              oldLines[oldLines.count - 1 - suffix] == newLines[newLines.count - 1 - suffix] {
            suffix += 1
        }

        // Keep up to two lines of shared context on each side.
        let headContext = max(0, prefix - 2)
        let contextHead = Array(oldLines[headContext..<prefix])
        let tailEnd = min(oldLines.count, oldLines.count - suffix + 2)
        let contextTail = Array(oldLines[(oldLines.count - suffix)..<tailEnd])

        var result: [Row] = []
        if headContext > 0 {
            result.append(Row(marker: "", text: "⋯", color: .secondary, isChange: false))
        }
        result += contextHead.map { Row(marker: " ", text: $0, color: .secondary, isChange: false) }
        result += oldLines[prefix..<(oldLines.count - suffix)]
            .map { Row(marker: "-", text: $0, color: .red, isChange: true) }
        result += newLines[prefix..<(newLines.count - suffix)]
            .map { Row(marker: "+", text: $0, color: .green, isChange: true) }
        result += contextTail.map { Row(marker: " ", text: $0, color: .secondary, isChange: false) }
        if tailEnd < oldLines.count {
            result.append(Row(marker: "", text: "⋯", color: .secondary, isChange: false))
        }
        return result
    }
}

// MARK: - ClaudeTodoList

/// `TodoWrite`'s list as the extension draws it: a disabled checkbox per
/// item (✓ done, ✽ in progress), done items struck through and dimmed.
struct ClaudeTodoList: View {
    @Environment(AppState.self) private var appState

    let items: [ClaudeTodoItem]

    var body: some View {
        let style = appState.claudeStyle
        VStack(alignment: .leading, spacing: appState.sf(4)) {
            ForEach(items) { item in
                HStack(alignment: .top, spacing: appState.sf(8)) {
                    checkbox(item, style: style)
                        .padding(.top, appState.sf(3.25))
                    Text(item.content)
                        .font(.system(size: appState.sf(ClaudeStyle.fontSize)))
                        .foregroundStyle(item.isDone ? style.secondaryForeground.opacity(0.7) : style.foreground)
                        .strikethrough(item.isDone)
                        .lineSpacing(appState.sf(ClaudeStyle.lineSpacing) - 3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .opacity(item.isDone ? 0.7 : 1)
            }
        }
        .padding(.vertical, appState.sf(8))
    }

    private func checkbox(_ item: ClaudeTodoItem, style: ClaudeStyle) -> some View {
        let side = appState.sf(13)
        return RoundedRectangle(cornerRadius: appState.sf(2))
            .fill(style.inputBackground)
            .overlay(RoundedRectangle(cornerRadius: appState.sf(2)).strokeBorder(style.inputBorder, lineWidth: 1))
            .overlay {
                if item.isDone {
                    Text("✓").font(.system(size: appState.sf(11.7)))
                } else if item.isInProgress {
                    Text("✽").font(.system(size: appState.sf(10.4)))
                }
            }
            .foregroundStyle(style.foreground)
            .frame(width: side, height: side)
            .padding(appState.sf(2))
            .opacity(item.isDone ? 0.7 : 1)
    }
}

// MARK: - ClaudePermissionCard

/// The Allow / Always allow / Deny prompt raised by a `can_use_tool` control
/// request — the panel's equivalent of the CLI's permission dialog.
struct ClaudePermissionCard: View {
    @Environment(AppState.self) private var appState

    let request: ClaudePermissionRequest
    let onDecision: (ClaudePermissionDecision) -> Void
    /// Opens the side-by-side review; set for edits that can be expanded.
    var onReview: (() -> Void)? = nil

    @State private var isDenying = false
    @State private var denyMessage = ""
    @FocusState private var denyFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: appState.sf(8)) {
            HStack(spacing: appState.sf(6)) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: appState.sf(11)))
                    .foregroundStyle(.orange)
                Text(Self.question(for: request))
                    .font(.system(size: appState.sf(12), weight: .semibold))
                Spacer()
            }

            if let reason = request.reason, !reason.isEmpty {
                Text(reason)
                    .font(.system(size: appState.sf(10.5)))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            preview

            if isDenying {
                denyEditor
            } else {
                buttons
            }
        }
        .padding(appState.sf(10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: appState.sf(8)))
        .overlay(
            RoundedRectangle(cornerRadius: appState.sf(8))
                .strokeBorder(Color.orange.opacity(0.45), lineWidth: 1)
        )
        .padding(.horizontal, appState.sf(10))
        .padding(.vertical, appState.sf(4))
    }

    /// The prompt's question — the extension's own wording where it has one.
    static func question(for request: ClaudePermissionRequest) -> String {
        switch request.toolName {
        case "SandboxNetworkAccess": return "Allow network connection to this host?"
        default:                     return "Allow \(request.displayName)?"
        }
    }

    // MARK: Preview of what is being approved

    @ViewBuilder
    private var preview: some View {
        let call = request.previewCall
        switch call.detail {
        case .code(let text) where !text.isEmpty:
            ClaudeCodeBlock(text: text, lineLimit: 10)
        case .diff(let old, let new):
            ClaudeDiffBlock(old: old, new: new)
        default:
            if !call.summary.isEmpty {
                Text(call.summary)
                    .font(.system(size: appState.sf(11), design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
    }

    // MARK: Actions

    private var buttons: some View {
        VStack(alignment: .leading, spacing: appState.sf(6)) {
            HStack(spacing: appState.sf(6)) {
                Button("Allow") { onDecision(.allowOnce) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .keyboardShortcut(.defaultAction)

                Button("Deny") { isDenying = true; denyFocused = true }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                Spacer()

                if let onReview {
                    Button {
                        onReview()
                    } label: {
                        Label("Review changes", systemImage: "rectangle.split.2x1")
                            .font(.system(size: appState.sf(10.5)))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .help("Compare side by side, edit the proposal, accept or reject per change")
                }
            }

            // "Always allow" comes straight from the CLI's own rule
            // suggestions, so approving here writes the same settings entry
            // the terminal client would.
            ForEach(request.suggestions) { suggestion in
                Button {
                    onDecision(.allowAlways(suggestion: suggestion))
                } label: {
                    HStack(spacing: appState.sf(4)) {
                        Image(systemName: "checkmark.shield")
                        Text(suggestion.label)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .font(.system(size: appState.sf(10.5)))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
        }
    }

    private var denyEditor: some View {
        VStack(alignment: .leading, spacing: appState.sf(6)) {
            TextField("Tell Claude what to do instead (optional)", text: $denyMessage, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: appState.sf(11)))
                .lineLimit(1...4)
                .focused($denyFocused)
                .onSubmit { submitDenial() }

            HStack(spacing: appState.sf(6)) {
                Button("Send denial") { submitDenial() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Cancel") { isDenying = false }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Spacer()
            }
        }
    }

    private func submitDenial() {
        let trimmed = denyMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        onDecision(.deny(message: trimmed.isEmpty ? nil : trimmed))
    }
}

// MARK: - ClaudeNoticeRow

/// `metaMessage`: grey italic text across the conversation ("Idle 19h 33m.
/// The prompt cache has likely expired…"); warnings and errors take the
/// extension's warning and error colours.
struct ClaudeNoticeRow: View {
    @Environment(AppState.self) private var appState

    let text: String
    let level: ClaudeNoticeLevel

    var body: some View {
        let style = appState.claudeStyle
        Text(text)
            .font(.system(size: appState.sf(ClaudeStyle.fontSize)))
            .italic(level == .info)
            .foregroundStyle(color(style))
            .opacity(level == .info ? 0.8 : 1)
            .lineSpacing(appState.sf(ClaudeStyle.lineSpacing) - 3)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(appState.sf(8))
            .padding(.vertical, appState.sf(4))
    }

    private func color(_ style: ClaudeStyle) -> Color {
        switch level {
        case .info:    return style.secondaryForeground
        case .warning: return ClaudeStyle.dotWarning
        case .error:   return style.errorForeground
        }
    }
}

// MARK: - ClaudeThinkingRow

/// Extended thinking as the extension's `thinkingV2` row: grey "Thinking"
/// (or "Thought for 4s"), a chevron that turns when open, and the thinking
/// text in grey beneath. A block without text is a static label.
struct ClaudeThinkingRow: View {
    @Environment(AppState.self) private var appState

    let text: String
    let isStreaming: Bool
    var thinkingMillis: Int? = nil

    @State private var isExpanded = false
    @State private var isHovered = false

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let style = appState.claudeStyle
        VStack(alignment: .leading, spacing: 0) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: appState.sf(4)) {
                    Text(Self.label(isStreaming: isStreaming, millis: thinkingMillis,
                                    estimate: appState.claudeThinkingTokenEstimate))
                        .font(.system(size: appState.sf(ClaudeStyle.fontSize)))
                    if hasText {
                        Image(systemName: "chevron.right")
                            .font(.system(size: appState.sf(9), weight: .semibold))
                            .frame(width: appState.sf(16), height: appState.sf(16))
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .animation(AccessibilityPrefs.animation(.easeOut(duration: 0.15)), value: isExpanded)
                    }
                }
                .foregroundStyle(style.secondaryForeground)
                .opacity(hasText && (isExpanded || isHovered) ? 1 : 0.8)
                .frame(minHeight: appState.sf(19.5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!hasText)
            .onHover { isHovered = $0 }

            if hasText && isExpanded {
                ClaudeMessageTextView(
                    markdown: text,
                    style: ClaudeRichText.Style(fontSize: appState.sf(ClaudeStyle.fontSize), theme: appState.currentTheme,
                                                monoFamily: appState.editorFontFamily, secondary: true),
                    isStreaming: isStreaming
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, appState.sf(4))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The extension's header: "Thinking... · 1.2k tokens" while it writes,
    /// then "Thought for 4s" (or "Thinking" when the length isn't known).
    static func label(isStreaming: Bool, millis: Int?, estimate: Int?) -> String {
        if isStreaming {
            guard let estimate, estimate > 0 else { return "Thinking..." }
            let count = estimate < 1000 ? "\(estimate)" : String(format: "%.1fk", Double(estimate) / 1000)
            return "Thinking... · \(count) tokens"
        }
        return millis.map { "Thought for \(Int((Double($0) / 1000).rounded()))s" } ?? "Thinking"
    }
}

// MARK: - ClaudeTurnSummaryRow

/// Cost and token accounting for one completed turn.
struct ClaudeTurnSummaryRow: View {
    @Environment(AppState.self) private var appState

    let result: ClaudeTurnResult

    var body: some View {
        HStack(spacing: appState.sf(8)) {
            Rectangle().fill(Color.secondary.opacity(0.15)).frame(height: 1)
            Text(label)
                .font(.system(size: appState.sf(9)))
                .foregroundStyle(.tertiary)
                .fixedSize()
            Rectangle().fill(Color.secondary.opacity(0.15)).frame(height: 1)
        }
        .padding(.horizontal, appState.sf(12))
        .padding(.vertical, appState.sf(6))
    }

    private var label: String {
        var parts: [String] = []
        if result.durationMs > 0 {
            parts.append(String(format: "%.1fs", Double(result.durationMs) / 1000))
        }
        if result.outputTokens > 0 {
            parts.append("\(result.outputTokens.formatted()) out")
        }
        if appState.claudeSessionInfo?.isBilledPerToken == true, result.costUSD > 0 {
            parts.append(String(format: "$%.4f", result.costUSD))
        }
        return parts.isEmpty ? "Done" : parts.joined(separator: " · ")
    }
}

// MARK: - ClaudeQuestionCard

/// `AskUserQuestion`, answered in place: option buttons per question, an
/// "Other" field for a free-form answer, then one Submit for all of them.
struct ClaudeQuestionCard: View {
    @Environment(AppState.self) private var appState

    let questions: [ClaudeQuestion]
    /// The answers keyed by question text, or `nil` when the user skips.
    let onAnswer: ([String: String]?) -> Void

    @State private var selections: [String: Set<String>] = [:]
    @State private var otherText: [String: String] = [:]
    /// The question shown, when there are several (one tab each).
    @State private var current = 0
    /// The option whose preview is shown, per question.
    @State private var highlighted: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: appState.sf(10)) {
            HStack(spacing: appState.sf(6)) {
                Image(systemName: "questionmark.bubble.fill")
                    .font(.system(size: appState.sf(11)))
                    .foregroundStyle(Color.accentColor)
                Text(questions.count == 1 ? "Claude has a question" : "Claude has \(questions.count) questions")
                    .font(.system(size: appState.sf(12), weight: .semibold))
                Spacer()
            }

            if questions.count > 1 { tabs }

            if questions.indices.contains(current) {
                questionBlock(questions[current])
            }

            HStack(spacing: appState.sf(6)) {
                Button("Submit answers") { onAnswer(answers) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!isComplete)
                    .keyboardShortcut(.defaultAction)
                Button("Skip") { onAnswer(nil) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                if questions.count > 1 && current < questions.count - 1 {
                    Button("Next") { current += 1 }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Spacer()
            }
        }
        .padding(appState.sf(10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: appState.sf(8)))
        .overlay(
            RoundedRectangle(cornerRadius: appState.sf(8))
                .strokeBorder(Color.accentColor.opacity(0.4), lineWidth: 1)
        )
        .padding(.horizontal, appState.sf(10))
        .padding(.vertical, appState.sf(4))
    }

    /// One tab per question, marked once answered.
    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: appState.sf(4)) {
                ForEach(Array(questions.enumerated()), id: \.element.id) { index, question in
                    let answered = answers[question.question] != nil
                    Button { current = index } label: {
                        HStack(spacing: appState.sf(3)) {
                            if answered {
                                Image(systemName: "checkmark").font(.system(size: appState.sf(8), weight: .bold))
                            }
                            Text(question.header.isEmpty ? "Question \(index + 1)" : question.header)
                                .font(.system(size: appState.sf(10.5), weight: index == current ? .semibold : .regular))
                        }
                        .padding(.horizontal, appState.sf(7))
                        .padding(.vertical, appState.sf(3))
                        .background(index == current ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05),
                                    in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(index == current ? .isSelected : [])
                    .accessibilityValue(answered ? "Answered" : "Not answered")
                }
            }
        }
    }

    private func questionBlock(_ question: ClaudeQuestion) -> some View {
        VStack(alignment: .leading, spacing: appState.sf(6)) {
            if !question.header.isEmpty && questions.count == 1 {
                Text(question.header.uppercased())
                    .font(.system(size: appState.sf(9), weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
            }
            Text(question.question)
                .font(.system(size: appState.sf(12)))
                .fixedSize(horizontal: false, vertical: true)

            ForEach(question.options) { option in
                optionRow(option, in: question)
            }

            TextField("Type your answer…", text: Binding(
                get: { otherText[question.id] ?? "" },
                set: { value in
                    otherText[question.id] = value
                    // A typed answer replaces a single choice, as in the CLI.
                    if !question.multiSelect, !value.isEmpty { selections[question.id] = [] }
                }
            ))
            .textFieldStyle(.roundedBorder)
            .font(.system(size: appState.sf(11)))
            .onSubmit { if current < questions.count - 1 { current += 1 } }

            if question.options.contains(where: { $0.preview != nil }) {
                previewPane(question)
            }
        }
    }

    /// The highlighted option's preview, captioned with its label.
    private func previewPane(_ question: ClaudeQuestion) -> some View {
        let label = highlighted[question.id]
            ?? question.options.first { selections[question.id]?.contains($0.label) == true }?.label
            ?? question.options.first?.label
        let option = question.options.first { $0.label == label }
        return VStack(alignment: .leading, spacing: appState.sf(4)) {
            if let label {
                Text(label).font(.system(size: appState.sf(9.5), weight: .semibold)).foregroundStyle(.secondary)
            }
            if let preview = option?.preview {
                AssistantTextRow(text: preview, isStreaming: false)
            } else {
                Text("No preview for this option").font(.system(size: appState.sf(10.5))).foregroundStyle(.tertiary)
            }
        }
        .padding(appState.sf(8))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: appState.sf(6)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview: \(label ?? "")")
    }

    private func optionRow(_ option: ClaudeQuestion.Option, in question: ClaudeQuestion) -> some View {
        let selected = selections[question.id]?.contains(option.label) == true
        let glyph = question.multiSelect
            ? (selected ? "checkmark.square.fill" : "square")
            : (selected ? "largecircle.fill.circle" : "circle")

        return Button {
            toggle(option.label, in: question)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: appState.sf(8)) {
                Image(systemName: glyph)
                    .font(.system(size: appState.sf(11)))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: appState.sf(1)) {
                    Text(option.label)
                        .font(.system(size: appState.sf(11.5), weight: .medium))
                        .foregroundStyle(.primary)
                    if !option.description.isEmpty {
                        Text(option.description)
                            .font(.system(size: appState.sf(10.5)))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, appState.sf(8))
            .padding(.vertical, appState.sf(6))
            .background(
                RoundedRectangle(cornerRadius: appState.sf(6))
                    .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in if inside { highlighted[question.id] = option.label } }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func toggle(_ label: String, in question: ClaudeQuestion) {
        var chosen = selections[question.id] ?? []
        highlighted[question.id] = label
        if question.multiSelect {
            if chosen.contains(label) { chosen.remove(label) } else { chosen.insert(label) }
        } else {
            chosen = [label]
            otherText[question.id] = ""
        }
        selections[question.id] = chosen
        // A single choice moves on to the next question, as in the extension.
        if !question.multiSelect, let index = questions.firstIndex(of: question), index == current,
           current < questions.count - 1 {
            current += 1
        }
    }

    /// The answer per question: chosen labels in option order, then any
    /// typed text, joined with ", " for multi-select.
    private var answers: [String: String] {
        var result: [String: String] = [:]
        for question in questions {
            let chosen = question.options.map(\.label).filter { selections[question.id]?.contains($0) == true }
            let other = (otherText[question.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = chosen + (other.isEmpty ? [] : [other])
            if !parts.isEmpty { result[question.question] = parts.joined(separator: ", ") }
        }
        return result
    }

    private var isComplete: Bool {
        answers.count == questions.count
    }
}

// MARK: - ClaudePlanCard

/// How the user answers a plan.
enum ClaudePlanDecision: Equatable {
    /// Approve and continue in the given mode; comments go along as feedback.
    case approve(ClaudePermissionMode, comments: [ClaudePlanComment] = [])
    /// Keep planning, with what to change and any comments on the plan.
    case keepPlanning(feedback: String, comments: [ClaudePlanComment] = [])
}

/// `ExitPlanMode`'s plan, rendered as the document it is, with the three
/// answers the CLI and VS Code offer.
struct ClaudePlanCard: View {
    @Environment(AppState.self) private var appState

    let plan: ClaudePlanProposal
    let onDecision: (ClaudePlanDecision) -> Void

    @State private var feedback = ""
    @State private var isGivingFeedback = false
    @FocusState private var feedbackFocused: Bool
    /// Comments on passages of the plan, and the one being written.
    @State private var comments: [ClaudePlanComment] = []
    @State private var selection = ""
    @State private var commentPassage: String?
    @State private var commentText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: appState.sf(8)) {
            HStack(spacing: appState.sf(6)) {
                Image(systemName: "list.bullet.clipboard.fill")
                    .font(.system(size: appState.sf(11)))
                    .foregroundStyle(Color.accentColor)
                Text(comments.isEmpty ? "Accept this plan?" : "Continue planning")
                    .font(.system(size: appState.sf(12), weight: .semibold))
                Spacer()
                if let path = plan.filePath {
                    Button {
                        Task { await appState.openFile(URL(fileURLWithPath: path)) }
                    } label: {
                        Label("Open plan", systemImage: "arrow.up.forward.square")
                            .font(.system(size: appState.sf(10.5)))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .help("Open the plan in the editor — edits you make there are sent when you approve")
                }
            }

            ScrollView {
                AssistantTextRow(text: plan.text, isStreaming: false,
                                 onSelectionChange: { selection = $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            }
            .frame(maxHeight: appState.sf(360))
            .padding(appState.sf(8))
            .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: appState.sf(6)))

            commentsSection

            if isGivingFeedback {
                feedbackEditor
            } else {
                buttons
            }
        }
        .padding(appState.sf(10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: appState.sf(8)))
        .overlay(
            RoundedRectangle(cornerRadius: appState.sf(8))
                .strokeBorder(Color.accentColor.opacity(0.4), lineWidth: 1)
        )
        .padding(.horizontal, appState.sf(10))
        .padding(.vertical, appState.sf(4))
    }

    /// "Select text in the preview to add comments", the comments so far,
    /// and the one being written.
    @ViewBuilder
    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: appState.sf(5)) {
            if !comments.isEmpty {
                Text("Comments (\(comments.count))").font(.system(size: appState.sf(10.5), weight: .semibold))
                ForEach(comments) { comment in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\"" + (comment.selectedText.count > 80 ? String(comment.selectedText.prefix(80)) + "…" : comment.selectedText) + "\"")
                                .font(.system(size: appState.sf(10), design: .serif)).italic().foregroundStyle(.secondary)
                            Text(comment.comment).font(.system(size: appState.sf(11)))
                        }
                        Spacer()
                        Button("×") { comments.removeAll { $0.id == comment.id } }
                            .buttonStyle(.plain)
                            .help("Remove comment")
                    }
                }
            }
            if let passage = commentPassage {
                TextField("Comment on “\(passage.prefix(40))…”", text: $commentText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: appState.sf(11)))
                    .onSubmit(addComment)
                HStack {
                    Button("Add comment", action: addComment).controlSize(.small)
                        .disabled(commentText.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Cancel") { commentPassage = nil; commentText = "" }.controlSize(.small)
                }
            } else {
                HStack {
                    Text(comments.isEmpty ? "Select text in the preview to add comments"
                         : "\(comments.count) comment\(comments.count == 1 ? "" : "s") will be included as feedback")
                        .font(.system(size: appState.sf(10.5)))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !selection.isEmpty {
                        Button("Comment on selection") { commentPassage = selection }
                            .controlSize(.small)
                    }
                }
            }
        }
    }

    private func addComment() {
        guard let passage = commentPassage else { return }
        let text = commentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        comments.append(ClaudePlanComment(selectedText: passage, comment: text))
        commentPassage = nil
        commentText = ""
    }

    private var buttons: some View {
        VStack(alignment: .leading, spacing: appState.sf(6)) {
            Button {
                onDecision(.approve(.acceptEdits, comments: comments))
            } label: {
                Text("Yes, and auto-accept edits").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .keyboardShortcut(.defaultAction)

            Button {
                onDecision(.approve(.normal, comments: comments))
            } label: {
                Text("Yes, and manually approve edits").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                if comments.isEmpty {
                    isGivingFeedback = true
                    feedbackFocused = true
                } else {
                    onDecision(.keepPlanning(feedback: "", comments: comments))
                }
            } label: {
                Text(comments.isEmpty ? "No, keep planning" : "Send feedback and keep planning").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var feedbackEditor: some View {
        VStack(alignment: .leading, spacing: appState.sf(6)) {
            TextField("What should Claude change in the plan?", text: $feedback, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: appState.sf(11)))
                .lineLimit(1...6)
                .focused($feedbackFocused)
                .onSubmit { submitFeedback() }
            HStack(spacing: appState.sf(6)) {
                Button(feedback.trimmingCharacters(in: .whitespaces).isEmpty ? "No, keep planning" : "Send feedback and keep planning") { submitFeedback() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Cancel") { isGivingFeedback = false }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Spacer()
            }
        }
    }

    private func submitFeedback() {
        let trimmed = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
        onDecision(.keepPlanning(feedback: trimmed, comments: comments))
    }
}
