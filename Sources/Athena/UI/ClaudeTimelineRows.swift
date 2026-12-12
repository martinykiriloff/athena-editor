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

// MARK: - Plans

/// How the user answers a plan.
enum ClaudePlanDecision: Equatable {
    /// Approve and continue in the given mode; comments go along as feedback.
    case approve(ClaudePermissionMode, comments: [ClaudePlanComment] = [])
    /// Keep planning, with what to change and any comments on the plan.
    case keepPlanning(feedback: String, comments: [ClaudePlanComment] = [])
}

/// `ExitPlanMode`'s plan, as the document it is — Athena's stand-in for
/// the extension's markdown preview tab. Select a passage to comment on it;
/// the comments go with the answer given in the composer's card.
struct ClaudePlanDocument: View {
    @Environment(AppState.self) private var appState

    let request: ClaudePermissionRequest
    let plan: ClaudePlanProposal

    @State private var selection = ""
    @State private var commentPassage: String?
    @State private var commentText = ""
    @FocusState private var commentFocused: Bool

    var body: some View {
        let style = appState.claudeStyle
        let shape = RoundedRectangle(cornerRadius: appState.sf(5))
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                AssistantTextRow(text: plan.text, isStreaming: false,
                                 onSelectionChange: { selection = $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            }
            .frame(maxHeight: appState.sf(360))
            .fixedSize(horizontal: false, vertical: true)
            .padding(appState.sf(8))

            Rectangle().fill(style.border).frame(height: 1)

            commentBar
                .padding(.horizontal, appState.sf(10))
                .padding(.vertical, appState.sf(6))
        }
        .background(style.toolBackground, in: shape)
        .overlay(shape.strokeBorder(style.border, lineWidth: 1))
        // Under the tool row's text, out to the timeline's edge (the row
        // sits 10pt outside the timeline's own padding).
        .padding(.leading, appState.sf(ClaudeStyle.railInset + 10))
        .padding(.trailing, appState.sf(ClaudeStyle.sidePadding - 10))
        .padding(.vertical, appState.sf(4))
    }

    /// "Select text in the preview to add comments", or the comment being
    /// written on the selected passage.
    @ViewBuilder
    private var commentBar: some View {
        let style = appState.claudeStyle
        if let passage = commentPassage {
            VStack(alignment: .leading, spacing: appState.sf(6)) {
                Text("\"" + (passage.count > 80 ? String(passage.prefix(80)) + "…" : passage) + "\"")
                    .font(.system(size: appState.sf(11.05))).italic()
                    .foregroundStyle(style.secondaryForeground)
                TextField("Add a comment", text: $commentText, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: appState.sf(13)))
                    .lineLimit(1...4)
                    .focused($commentFocused)
                    .onSubmit(addComment)
                    .onExitCommand { commentPassage = nil; commentText = "" }
                HStack(spacing: appState.sf(6)) {
                    Button("Add comment", action: addComment)
                        .controlSize(.small)
                        .disabled(commentText.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Cancel") { commentPassage = nil; commentText = "" }
                        .controlSize(.small)
                }
            }
        } else {
            HStack(spacing: appState.sf(8)) {
                Text("Select text in the preview to add comments")
                    .font(.system(size: appState.sf(11.05)))
                    .foregroundStyle(style.secondaryForeground)
                Spacer(minLength: 0)
                if !selection.isEmpty {
                    Button("Comment") {
                        commentPassage = selection
                        commentFocused = true
                    }
                    .controlSize(.small)
                }
                if let path = plan.filePath {
                    Button("Open plan") {
                        Task { await appState.openFile(URL(fileURLWithPath: path)) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: appState.sf(11.05)))
                    .foregroundStyle(style.link)
                    .help("Open the plan in the editor — edits you make there are sent when you approve")
                }
            }
        }
    }

    private func addComment() {
        guard let passage = commentPassage else { return }
        let text = commentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        appState.claudePlanComments[request.id, default: []].append(ClaudePlanComment(selectedText: passage, comment: text))
        commentPassage = nil
        commentText = ""
    }
}
