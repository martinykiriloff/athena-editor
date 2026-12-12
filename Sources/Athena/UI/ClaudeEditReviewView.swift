// ClaudeEditReviewView.swift
// Athena — side-by-side review of an edit Claude wants to make, over the editor.
// Swift 6, strict concurrency.

import SwiftUI
@preconcurrency import AppKit

// MARK: - ClaudeEditReviewView

/// The original file beside Claude's proposal. The proposal is editable;
/// each change can be accepted or reverted on its own; Accept / Reject
/// answer the permission prompt — VS Code's diff review, natively.
struct ClaudeEditReviewView: View {
    @Environment(AppState.self) private var appState

    @State private var focusedChange: Int = 0
    /// Changes marked reviewed, by their position — cosmetic only.
    @State private var acceptedChanges: Set<String> = []
    @State private var isDenying = false
    @State private var denyMessage = ""
    @FocusState private var denyFocused: Bool

    var body: some View {
        if let review = appState.claudeEditReview {
            VStack(spacing: 0) {
                header(review)
                Divider()
                if review.changes.count <= ClaudeEditReview.perChangeLimit, !review.changes.isEmpty {
                    changeBar(review)
                    Divider()
                }
                panes(review)
                Divider()
                footer(review)
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .onKeyPress(.escape) {
                appState.closeClaudeEditReview()
                return .handled
            }
            .onChange(of: review.requestId) { _, _ in
                focusedChange = 0
                acceptedChanges = []
                isDenying = false
                denyMessage = ""
            }
        }
    }

    // MARK: Header

    private func header(_ review: ClaudeEditReview) -> some View {
        HStack(spacing: appState.sf(8)) {
            Image(systemName: review.isNewFile ? "doc.badge.plus" : "pencil.line")
                .font(.system(size: appState.sf(13)))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 0) {
                Text(review.isNewFile ? "Claude wants to create \(fileName(review))" : "Claude wants to edit \(fileName(review))")
                    .font(.system(size: appState.sf(12.5), weight: .semibold))
                    .lineLimit(1)
                Text(relativePath(review))
                    .font(.system(size: appState.sf(10.5)))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: appState.sf(8))
            if review.isModified {
                Text("Edited by you")
                    .font(.system(size: appState.sf(10), weight: .medium))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, appState.sf(6))
                    .padding(.vertical, appState.sf(2))
                    .background(Color.orange.opacity(0.14), in: Capsule())
            }
            Text("+\(review.insertions)")
                .font(.system(size: appState.sf(11), weight: .medium).monospacedDigit())
                .foregroundStyle(.green)
            Text("−\(review.deletions)")
                .font(.system(size: appState.sf(11), weight: .medium).monospacedDigit())
                .foregroundStyle(.red)
            Button {
                appState.closeClaudeEditReview()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: appState.sf(11)))
                    .foregroundStyle(.secondary)
                    .frame(width: appState.sf(22), height: appState.sf(22))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close — the prompt stays in the Claude panel (Esc)")
        }
        .padding(.horizontal, appState.sf(12))
        .frame(height: appState.sf(44))
    }

    // MARK: Change navigator

    private func changeBar(_ review: ClaudeEditReview) -> some View {
        let changes = review.changes
        let index = min(focusedChange, changes.count - 1)
        let change = changes[index]
        let isAccepted = acceptedChanges.contains(key(change))

        return HStack(spacing: appState.sf(6)) {
            Text("Change \(index + 1) of \(changes.count)")
                .font(.system(size: appState.sf(11)).monospacedDigit())
                .foregroundStyle(.secondary)
            Button { focusedChange = (index - 1 + changes.count) % changes.count } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)
            .help("Previous change")
            Button { focusedChange = (index + 1) % changes.count } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .help("Next change")

            Spacer()

            Button("Reject this change") {
                appState.claudeEditReview?.reject(change)
                focusedChange = max(0, min(index, (appState.claudeEditReview?.changes.count ?? 1) - 1))
            }
            .controlSize(.small)
            .help("Revert this change in the proposal")

            Button(isAccepted ? "Accepted" : "Accept this change") {
                acceptedChanges.insert(key(change))
                if index + 1 < changes.count { focusedChange = index + 1 }
            }
            .controlSize(.small)
            .disabled(isAccepted)
            .help("Mark this change as reviewed")
        }
        .padding(.horizontal, appState.sf(12))
        .padding(.vertical, appState.sf(5))
    }

    private func key(_ change: ClaudeEditReview.Change) -> String {
        "\(change.oldLines.lowerBound):\(change.newLines.lowerBound):\(change.newLines.count)"
    }

    // MARK: Panes

    private func panes(_ review: ClaudeEditReview) -> some View {
        let changes = review.changes
        let focus = changes.isEmpty ? nil : changes[min(focusedChange, changes.count - 1)]

        return HStack(spacing: 0) {
            pane(
                title: review.isNewFile ? "Original (new file)" : "Original",
                text: .constant(review.original),
                isEditable: false,
                highlights: changes.map(\.oldLines),
                color: .systemRed,
                focusLine: focus?.oldLines.lowerBound
            )
            Divider()
            pane(
                title: "Proposed — editable",
                text: Binding(
                    get: { appState.claudeEditReview?.proposal ?? "" },
                    set: { appState.claudeEditReview?.proposal = $0 }
                ),
                isEditable: true,
                highlights: changes.map(\.newLines),
                color: .systemGreen,
                focusLine: focus?.newLines.lowerBound
            )
        }
    }

    private func pane(
        title: String,
        text: Binding<String>,
        isEditable: Bool,
        highlights: [Range<Int>],
        color: NSColor,
        focusLine: Int?
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title.uppercased())
                .font(.system(size: appState.sf(9), weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, appState.sf(10))
                .padding(.vertical, appState.sf(4))
            ClaudeReviewTextView(
                text: text,
                isEditable: isEditable,
                highlightedLines: highlights,
                highlightColor: color,
                focusLine: focusLine,
                fontSize: appState.sf(12),
                language: Language.detect(from: URL(fileURLWithPath: appState.claudeEditReview?.filePath ?? "")),
                theme: appState.currentTheme
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Footer

    @ViewBuilder
    private func footer(_ review: ClaudeEditReview) -> some View {
        let request = appState.claudePendingPermissions.first { $0.id == review.requestId }
        let modeSuggestion = request?.suggestions.first { request?.mode(of: $0) != nil }

        HStack(spacing: appState.sf(8)) {
            if isDenying {
                TextField("Tell Claude what to do instead (optional)", text: $denyMessage)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: appState.sf(11.5)))
                    .focused($denyFocused)
                    .onSubmit { reject() }
                Button("Send") { reject() }
                    .buttonStyle(.borderedProminent)
                Button("Cancel") { isDenying = false }
            } else {
                if review.rejectsEverything {
                    Text("Every change is reverted — accepting rejects the edit.")
                        .font(.system(size: appState.sf(11)))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Reject") {
                    isDenying = true
                    denyFocused = true
                }
                if let modeSuggestion {
                    Button(modeSuggestion.label) {
                        appState.acceptClaudeEditReview(alwaysAllow: [modeSuggestion])
                    }
                    .help("Accept, and stop asking before edits for the rest of this session")
                }
                Button(review.isModified ? "Accept with my changes" : "Accept") {
                    appState.acceptClaudeEditReview(alwaysAllow: [])
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Accept (⌘↩)")
            }
        }
        .controlSize(.regular)
        .padding(.horizontal, appState.sf(12))
        .padding(.vertical, appState.sf(8))
    }

    private func reject() {
        let trimmed = denyMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        appState.rejectClaudeEditReview(message: trimmed.isEmpty ? nil : trimmed)
    }

    // MARK: Paths

    private func fileName(_ review: ClaudeEditReview) -> String {
        URL(fileURLWithPath: review.filePath).lastPathComponent
    }

    private func relativePath(_ review: ClaudeEditReview) -> String {
        ClaudeContextRef(url: URL(fileURLWithPath: review.filePath)).path(relativeTo: appState.workspace?.rootURL)
    }
}

// MARK: - ClaudeReviewTextView

/// A monospaced `NSTextView` pane whose changed lines are tinted with
/// temporary attributes, so the tint survives edits without touching the text.
struct ClaudeReviewTextView: NSViewRepresentable {
    @Binding var text: String
    var isEditable: Bool
    var highlightedLines: [Range<Int>]
    var highlightColor: NSColor
    var focusLine: Int?
    var fontSize: CGFloat
    /// Coloured like the editor, so the review reads as code.
    var language: Language = .plaintext
    var theme: EditorTheme = .athenaMidnight

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.textContainerInset = NSSize(width: 6, height: 6)
        // No wrapping, like the editor: long lines scroll sideways so the
        // two panes stay line-aligned.
        textView.isHorizontallyResizable = true
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.delegate = context.coordinator
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }

        let coordinator = context.coordinator
        textView.isEditable = isEditable
        textView.backgroundColor = theme.background
        textView.insertionPointColor = theme.cursor
        textView.selectedTextAttributes = [.backgroundColor: theme.selection]
        scrollView.backgroundColor = theme.background
        // Scrollers follow the theme, not the window: dark code, dark scrollers.
        let luminance = theme.background.usingColorSpace(.sRGB).map {
            0.2126 * $0.redComponent + 0.7152 * $0.greenComponent + 0.0722 * $0.blueComponent
        } ?? 1
        scrollView.appearance = NSAppearance(named: luminance < 0.5 ? .darkAqua : .aqua)

        let style = Coordinator.Style(language: language, theme: theme, fontSize: fontSize)
        let styleChanged = style != coordinator.style
        if styleChanged {
            coordinator.style = style
            coordinator.highlighter = SyntaxHighlighter(
                language: language, theme: theme, fontSize: fontSize, fontLigatures: false
            )
            textView.typingAttributes = coordinator.highlighter?.baseAttributes() ?? [:]
        }
        if textView.string != text {
            textView.string = text
            coordinator.recolour()
        } else if styleChanged {
            coordinator.recolour()
        }
        applyHighlights(to: textView)

        if let focusLine, focusLine != context.coordinator.lastFocusLine {
            context.coordinator.lastFocusLine = focusLine
            let ranges = Self.lineRanges(in: textView.string as NSString)
            if ranges.indices.contains(focusLine) {
                textView.scrollRangeToVisible(ranges[focusLine])
            } else if let last = ranges.last {
                textView.scrollRangeToVisible(last)
            }
        }
    }

    private func applyHighlights(to textView: NSTextView) {
        guard let layoutManager = textView.layoutManager else { return }
        let string = textView.string as NSString
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: string.length))
        let lines = Self.lineRanges(in: string)
        let tint = highlightColor.withAlphaComponent(0.18)
        for range in highlightedLines {
            let valid = range.clamped(to: 0..<lines.count)
            guard let first = valid.first, let last = valid.last else { continue }
            let span = NSUnionRange(lines[first], lines[last])
            layoutManager.addTemporaryAttribute(.backgroundColor, value: tint, forCharacterRange: span)
        }
    }

    /// Each line's character range, terminator included.
    static func lineRanges(in string: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var location = 0
        while location < string.length {
            let range = string.lineRange(for: NSRange(location: location, length: 0))
            ranges.append(range)
            location = NSMaxRange(range)
        }
        return ranges
    }

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ClaudeReviewTextView
        weak var textView: NSTextView?
        var lastFocusLine: Int?

        /// What the highlighter was built for; it's rebuilt only when this changes.
        struct Style: Equatable {
            let language: Language
            let theme: EditorTheme
            let fontSize: CGFloat
        }
        var style: Style?
        var highlighter: SyntaxHighlighter?

        init(parent: ClaudeReviewTextView) {
            self.parent = parent
        }

        /// Recolours the text. Attributes only; characters, selection and
        /// undo are untouched.
        func recolour() {
            guard let storage = textView?.textStorage, let highlighter else { return }
            highlighter.apply(to: storage, range: NSRange(location: 0, length: storage.length))
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            // Whole-text passes keep block comments right; past this size a
            // keystroke recolours just the lines around the caret.
            if textView.string.utf16.count > 200_000, let storage = textView.textStorage, let highlighter {
                let around = (textView.string as NSString).lineRange(for: textView.selectedRange())
                highlighter.apply(to: storage, range: around)
            } else {
                recolour()
            }
            parent.text = textView.string
        }
    }
}
