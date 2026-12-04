// AppState+ClaudeResponses.swift
// Athena — what you can do with Claude's replies: copy, rate, bookmark, export.
// Swift 6, strict concurrency.

@preconcurrency import AppKit

extension AppState {

    // MARK: - Replies

    /// Finished main-loop replies, newest first — what Copy response and
    /// `/copy N` choose from (the extension's rule: no subagent rows, no
    /// reply still streaming).
    var claudeReplies: [ClaudeTimelineItem] {
        claudeTimeline.reversed().filter { item in
            guard case .assistant(let text, let streaming) = item.kind else { return false }
            return !streaming && !item.isFromSubagent && !text.isEmpty
        }
    }

    func claudeReplyText(_ item: ClaudeTimelineItem) -> String? {
        if case .assistant(let text, _) = item.kind { return text }
        return nil
    }

    // MARK: - Copy

    /// The Copy response button.
    func copyClaudeReply(_ itemId: String) {
        guard let item = claudeTimeline.first(where: { $0.id == itemId }),
              let text = claudeReplyText(item) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// `/copy [N]`: copies the Nth-latest reply (1 = latest), waiting for a
    /// reply still being written. Notices match the extension's.
    func copyClaudeResponse(_ argument: String) async {
        let conversation = claudeTarget
        if conversation.claudeIsStreaming {
            appendClaudeNotice("Copying once the reply finishes", level: .info)
            let generation = conversation.claudeSessionGeneration
            let clock = ContinuousClock()
            while conversation.claudeIsStreaming {
                try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(100)))
                guard generation == conversation.claudeSessionGeneration else { return }
            }
        }
        withClaudeConversation(conversation) {
            let outcome = Self.claudeCopyOutcome(argument: argument, replies: claudeReplies.compactMap(claudeReplyText))
            if let text = outcome.text {
                NSPasteboard.general.clearContents()
                if !NSPasteboard.general.setString(text, forType: .string) {
                    appendClaudeNotice("Could not copy to clipboard", level: .info)
                    return
                }
            }
            appendClaudeNotice(outcome.notice, level: .info)
        }
    }

    /// What `/copy` copies and says, given the replies newest first.
    nonisolated static func claudeCopyOutcome(argument: String, replies: [String]) -> (text: String?, notice: String) {
        guard !replies.isEmpty else { return (nil, "No assistant message to copy") }
        var index = 0
        let trimmed = argument.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty {
            guard let n = Int(trimmed), n >= 1 else {
                return (nil, "Usage: /copy [N] where N is 1 (latest), 2, 3, … Got: \(trimmed)")
            }
            guard n <= replies.count else {
                return (nil, "Only \(replies.count) assistant \(replies.count == 1 ? "message" : "messages") available to copy")
            }
            index = n - 1
        }
        let text = replies[index]
        let lines = text.components(separatedBy: "\n").count
        return (text, "Copied to clipboard (\(text.count) characters, \(lines) \(lines == 1 ? "line" : "lines"))")
    }

    // MARK: - Ratings and feedback

    /// Thumbs show unless this session's telemetry or product feedback is off.
    var claudeRatingsAvailable: Bool {
        guard let info = claudeSessionInfo else { return false }
        return !info.analyticsDisabled && !info.productFeedbackDisabled
    }

    /// Feedback can't be sent at all (policy or environment).
    var claudeFeedbackDisabled: Bool {
        claudeSessionInfo?.productFeedbackDisabled == true || claudeFeedbackMode == .disabled
    }

    static let claudeFeedbackOffNotice =
        "Feedback is turned off by your organization's policy or this environment's settings."

    /// Good / bad on one reply; the same thumb again clears it. A bad
    /// rating opens the feedback form, as in the extension.
    func rateClaudeReply(_ itemId: String, _ rating: ClaudeRating) {
        guard let item = claudeTimeline.first(where: { $0.id == itemId }), let uuid = item.messageUuid else { return }
        let clearing = claudeRatings[uuid] == rating
        claudeRatings[uuid] = clearing ? nil : rating
        let service = claudeAgentService
        Task { try? await service.rateMessage(uuid: uuid, rating: rating, cleared: clearing) }
        if rating == .negative && !clearing { openClaudeFeedbackForm() }
    }

    func openClaudeFeedbackForm() {
        guard !claudeFeedbackDisabled else {
            appendClaudeNotice(Self.claudeFeedbackOffNotice, level: .info)
            return
        }
        claudeFeedbackFormOpen = true
    }

    /// Sends the form (or, in bundle mode, saves the report locally).
    func submitClaudeFeedback(_ text: String) {
        claudeFeedbackFormOpen = false
        let saveLocally = claudeFeedbackMode == .bundle
        let service = claudeAgentService
        let conversation = claudeTarget
        Task { [weak self] in
            do {
                let result = try await service.submitFeedback(text, saveLocally: saveLocally)
                if let path = result.bundlePath {
                    self?.appendClaudeNotice("Report saved to \(path)", level: .info, in: conversation)
                } else {
                    self?.appendClaudeNotice("Thanks for the feedback!", level: .info, in: conversation)
                }
            } catch {
                self?.appendClaudeNotice(
                    "Couldn't send your feedback: \(Self.claudeRequestFailureText(error))", level: .error, in: conversation
                )
            }
        }
    }

    // MARK: - Bookmarks

    func isClaudeBookmarked(_ uuid: String?) -> Bool {
        guard let uuid else { return false }
        return claudeBookmarks.contains { $0.uuid == uuid }
    }

    /// Bookmarked replies on screen, in the order they were bookmarked.
    var claudeBookmarkedReplies: [ClaudeTimelineItem] {
        claudeBookmarks.compactMap { mark in claudeTimeline.first { $0.messageUuid == mark.uuid } }
    }

    func reloadClaudeBookmarks() {
        guard let sessionId = claudeLastSessionId else { claudeBookmarks = []; return }
        let service = claudeBookmarkService
        let generation = claudeSessionGeneration
        let conversation = claudeTarget
        Task {
            let marks = await service.bookmarks(sessionId: sessionId)
            guard generation == conversation.claudeSessionGeneration else { return }
            conversation.claudeBookmarks = marks
        }
    }

    func toggleClaudeBookmark(_ itemId: String) {
        guard let uuid = claudeTimeline.first(where: { $0.id == itemId })?.messageUuid else { return }
        guard let sessionId = claudeLastSessionId else {
            appendClaudeNotice(
                "This bookmark can't be saved because this conversation's history can't be found.", level: .error
            )
            return
        }
        let add = !isClaudeBookmarked(uuid)
        let service = claudeBookmarkService
        let generation = claudeSessionGeneration
        let conversation = claudeTarget
        Task { [weak self] in
            do {
                let marks = try await service.setBookmarked(add, uuid: uuid, sessionId: sessionId)
                guard generation == conversation.claudeSessionGeneration else { return }
                conversation.claudeBookmarks = marks
            } catch {
                self?.appendClaudeNotice("This bookmark couldn't be written to disk.", level: .error, in: conversation)
            }
        }
    }

    // MARK: - Export

    /// Asks the CLI for the conversation as text and opens the export dialog.
    func exportClaudeConversation() {
        let service = claudeAgentService
        let conversation = claudeTarget
        Task { [weak self] in
            do {
                let export = try await service.exportConversation()
                self?.claudeExport = export
            } catch ClaudeAgentError.notRunning {
                self?.appendClaudeNotice("Start the conversation before exporting it.", level: .info, in: conversation)
            } catch {
                self?.appendClaudeNotice(
                    "Couldn't export the conversation: \(Self.claudeRequestFailureText(error))", level: .error, in: conversation
                )
            }
        }
    }

    func copyClaudeExport() -> Bool {
        guard let export = claudeExport else { return false }
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(export.text, forType: .string)
    }

    /// Saves the export where the user picks, under the CLI's file name.
    func saveClaudeExport() {
        guard let export = claudeExport else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = export.defaultFilename
        panel.directoryURL = workspace?.rootURL
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try export.text.write(to: url, atomically: true, encoding: .utf8)
            claudeExport = nil
            appendClaudeNotice("Conversation saved to \(url.lastPathComponent).", level: .info)
        } catch {
            appendClaudeNotice("Couldn't save the conversation: \(error.localizedDescription)", level: .error)
        }
    }
}
