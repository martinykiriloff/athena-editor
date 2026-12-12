// ClaudeReplyActions.swift
// Athena — Copy response, bookmark and rating under a reply; the feedback form,
// export dialog and bookmarks pane they lead to.
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - ClaudeReplyRow

/// A reply on the rail: its time at the top right of the row's padding,
/// the text, and Copy / Bookmark (and ratings) underneath on hover.
struct ClaudeReplyRow: View {
    @Environment(AppState.self) private var appState

    let item: ClaudeTimelineItem
    let text: String
    let isStreaming: Bool
    var rail: ClaudeTimelineTurns.RailPosition = .init(isFirst: true, isLast: true)
    var top: CGFloat = 8

    @State private var isHovered = false

    private var stamp: Date? {
        guard appState.claudeShowMessageTimestamps, !item.isFromSubagent, !isStreaming else { return nil }
        return item.timestamp
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AssistantTextRow(text: text, isStreaming: isStreaming, transcriptId: item.id)
            if showsActions {
                ClaudeReplyActions(item: item, isVisible: isHovered || isMarked)
            }
        }
        // `.timelineMessage:has(> [data-message-stamp])`: 24px above, the
        // time 6px from the top at the right.
        .claudeRail(.neutral, rail, top: stamp == nil ? top : 24, bottom: showsActions ? 0 : 8)
        .overlay(alignment: .topTrailing) {
            if let stamp {
                ClaudeMessageStamp(date: stamp).padding(.top, appState.sf(6))
            }
        }
        .onHover { isHovered = $0 }
    }

    private var showsActions: Bool { !isStreaming && !item.isFromSubagent && !text.isEmpty }

    private var isMarked: Bool {
        guard let uuid = item.messageUuid else { return false }
        return appState.claudeRatings[uuid] != nil || appState.isClaudeBookmarked(uuid)
    }
}

// MARK: - ClaudeReplyActions

/// `.assistantActions`: 20px buttons with 14px icons, 2px apart, 16px high.
struct ClaudeReplyActions: View {
    @Environment(AppState.self) private var appState

    let item: ClaudeTimelineItem
    var isVisible = true

    @State private var copied = false

    var body: some View {
        HStack(spacing: appState.sf(2)) {
            action(copied ? nil : .copy, symbol: "checkmark", label: copied ? "Copied" : "Copy response") {
                appState.copyClaudeReply(item.id)
                copied = true
                Task { @MainActor in
                    let clock = ContinuousClock()
                    try? await clock.sleep(until: clock.now.advanced(by: .seconds(1.5)))
                    copied = false
                }
            }
            .opacity(isVisible ? 1 : 0)

            // Both need the reply's transcript uuid, which arrives as the
            // reply finishes.
            if item.messageUuid != nil {
                let bookmarked = appState.isClaudeBookmarked(item.messageUuid)
                action(bookmarked ? nil : .bookmark, symbol: "bookmark.fill",
                       label: bookmarked ? "Remove bookmark" : "Bookmark response", active: bookmarked) {
                    appState.toggleClaudeBookmark(item.id)
                }
                .opacity(isVisible || bookmarked ? 1 : 0)

                if appState.claudeRatingsAvailable {
                    let rating = item.messageUuid.flatMap { appState.claudeRatings[$0] }
                    action(nil, symbol: rating == .positive ? "hand.thumbsup.fill" : "hand.thumbsup",
                           label: "Good response", active: rating == .positive) {
                        appState.rateClaudeReply(item.id, .positive)
                    }
                    .opacity(isVisible || rating != nil ? 1 : 0)
                    action(nil, symbol: rating == .negative ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                           label: "Bad response", active: rating == .negative) {
                        appState.rateClaudeReply(item.id, .negative)
                    }
                    .opacity(isVisible || rating != nil ? 1 : 0)
                    if rating != nil {
                        Text("Thanks for your feedback")
                            .font(.system(size: appState.sf(ClaudeStyle.smallFontSize)))
                            .foregroundStyle(appState.claudeStyle.secondaryForeground)
                            .padding(.leading, appState.sf(4))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(height: appState.sf(16))
    }

    private func action(_ icon: ClaudeIcon?, symbol: String, label: String, active: Bool = false,
                        perform: @escaping () -> Void) -> some View {
        ClaudeReplyActionButton(icon: icon, symbol: symbol, label: label, active: active, perform: perform)
    }
}

/// `.copyResponseButton`: grey, the text colour and a fill on hover.
private struct ClaudeReplyActionButton: View {
    @Environment(AppState.self) private var appState

    let icon: ClaudeIcon?
    let symbol: String
    let label: String
    let active: Bool
    let perform: () -> Void

    @State private var isHovered = false

    var body: some View {
        let style = appState.claudeStyle
        Button(action: perform) {
            Group {
                if let icon {
                    ClaudeIconView(icon: icon, size: appState.sf(14))
                } else {
                    Image(systemName: symbol).font(.system(size: appState.sf(11)))
                }
            }
            .foregroundStyle(active ? ClaudeStyle.claudeOrange : isHovered ? style.foreground : style.secondaryForeground)
            .frame(width: appState.sf(20), height: appState.sf(20))
            .background(isHovered ? style.secondaryBackground : .clear, in: RoundedRectangle(cornerRadius: appState.sf(4)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - ClaudeFeedbackForm

/// "What went wrong?" — after a bad rating, or from /feedback.
struct ClaudeFeedbackForm: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @FocusState private var focused: Bool

    private var savesLocally: Bool { appState.claudeFeedbackMode == .bundle }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What went wrong?").font(.headline)
            TextEditor(text: $text)
                .font(.system(size: 13))
                .frame(minHeight: 90)
                .focused($focused)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Tell us more (optional)")
                            .foregroundStyle(.tertiary)
                            .padding(.top, 1).padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
            Text(savesLocally
                 ? "Nothing is sent. Your feedback, environment info, and the current session transcript are saved on this computer as one file, with known API keys and tokens removed. Send that file to your Anthropic account representative or attach it to your support request."
                 : "This report includes your feedback, environment info, and the current session transcript. We may use these to debug related issues and improve Claude Code.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Skip") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(savesLocally ? "Save report" : "Send feedback") {
                    appState.submitClaudeFeedback(text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 420)
        .onAppear { focused = true }
    }
}

// MARK: - ClaudeExportDialog

/// "Export conversation": copy it as plain text, or save it to a file.
struct ClaudeExportDialog: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var status: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Export conversation").font(.headline)
            Text("Copy the conversation as plain text or save it to a file")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if let status {
                Text(status).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save to file") { appState.saveClaudeExport() }
                Button("Copy to clipboard") {
                    status = appState.copyClaudeExport() ? "Copied to clipboard" : "Could not copy to clipboard"
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 400)
    }
}

// MARK: - ClaudeBookmarksPane

/// The bookmarked replies of this conversation; a click scrolls to one.
struct ClaudeBookmarksPane: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("BOOKMARKS")
                    .font(.system(size: appState.sf(9.5), weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Spacer()
                Button { appState.claudeShowBookmarks = false } label: {
                    Image(systemName: "xmark").font(.system(size: appState.sf(9)))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close bookmarks")
            }
            .padding(.horizontal, appState.sf(12))
            .padding(.vertical, appState.sf(6))

            let replies = appState.claudeBookmarkedReplies
            if replies.isEmpty {
                Text(appState.claudeBookmarks.isEmpty
                     ? "No bookmarks yet. Bookmark a response to find it here."
                     : "Bookmarked responses aren't shown in this conversation.")
                    .font(.system(size: appState.sf(11)))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, appState.sf(12))
                    .padding(.bottom, appState.sf(8))
            } else if replies.count <= 5 {
                list(replies).padding(.bottom, appState.sf(4))
            } else {
                ScrollView { list(replies) }
                    .frame(height: appState.sf(150))
            }
            Divider()
        }
    }

    private func list(_ replies: [ClaudeTimelineItem]) -> some View {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(replies) { reply in
                            Button { appState.claudeScrollTarget = reply.id } label: {
                                HStack(alignment: .top, spacing: appState.sf(6)) {
                                    Image(systemName: "bookmark.fill")
                                        .font(.system(size: appState.sf(9)))
                                        .foregroundStyle(Color.accentColor)
                                    Text(Self.snippet(appState.claudeReplyText(reply) ?? ""))
                                        .font(.system(size: appState.sf(11)))
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, appState.sf(12))
                                .padding(.vertical, appState.sf(4))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
    }

    /// The reply's opening words as plain text: no heading, list or quote
    /// markers, no inline markup, no code fences.
    static func snippet(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { line -> String in
                var rest = Substring(line.trimmingCharacters(in: .whitespaces))
                if rest.hasPrefix("```") { return "" }
                rest = rest.drop { "#>".contains($0) }.drop { $0 == " " }
                if let first = rest.first, "-*+".contains(first), rest.dropFirst().first == " " {
                    rest = rest.dropFirst(2)
                } else if let dot = rest.firstIndex(of: "."), rest[..<dot].allSatisfy(\.isNumber), !rest[..<dot].isEmpty {
                    rest = rest[rest.index(after: dot)...].drop { $0 == " " }
                }
                let plain = (try? AttributedString(
                    markdown: String(rest), options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                )).map { String($0.characters) } ?? String(rest)
                return plain.trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
            .prefix(2)
            .joined(separator: " ")
    }
}
