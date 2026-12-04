// ClaudeReplyActionsTests.swift
// Athena — Copy response, /copy, ratings, bookmarks and export state.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude reply actions")
@MainActor
struct ClaudeReplyActionsTests {

    private let sessionId = "11111111-2222-3333-4444-555555555555"

    /// A state with a finished conversation, without launching the CLI, and
    /// bookmarks kept in a throwaway folder.
    private func makeState() -> (AppState, URL) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "athena-bookmarks-\(UUID().uuidString)")
        let state = AppState()
        state.claudeEventTask = Task {}
        state.claudeBookmarkService = ClaudeBookmarkService(directory: dir)
        state.claudeLastSessionId = sessionId
        state.claudeTimeline = [
            .init(id: "u1", kind: .user(text: "Hi", attachments: [], contexts: []), messageUuid: "m-u1"),
            .init(id: "a1", kind: .assistant(text: "First reply", isStreaming: false), messageUuid: "m-a1"),
            .init(id: "s1", kind: .assistant(text: "from a subagent", isStreaming: false), parentToolUseId: "toolu_1"),
            .init(id: "a2", kind: .assistant(text: "Second\nreply", isStreaming: false), messageUuid: "m-a2"),
        ]
        return (state, dir)
    }

    private func waitFor(_ condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3))
        while !condition(), clock.now < deadline {
            try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(20)))
        }
    }

    // MARK: Copy

    /// Replies newest first; subagent rows don't count.
    @Test func repliesAreMainLoopNewestFirst() {
        let (state, _) = makeState()
        #expect(state.claudeReplies.map(\.id) == ["a2", "a1"])
    }

    /// `/copy`'s answers, word for word the extension's.
    @Test func copyOutcomes() {
        let replies = ["Second\nreply", "First reply"]
        #expect(AppState.claudeCopyOutcome(argument: "", replies: replies).text == "Second\nreply")
        #expect(AppState.claudeCopyOutcome(argument: "", replies: replies).notice
                == "Copied to clipboard (12 characters, 2 lines)")
        #expect(AppState.claudeCopyOutcome(argument: "2", replies: replies).text == "First reply")
        #expect(AppState.claudeCopyOutcome(argument: "2", replies: replies).notice
                == "Copied to clipboard (11 characters, 1 line)")
        #expect(AppState.claudeCopyOutcome(argument: "3", replies: replies).notice
                == "Only 2 assistant messages available to copy")
        #expect(AppState.claudeCopyOutcome(argument: "0", replies: replies).notice
                == "Usage: /copy [N] where N is 1 (latest), 2, 3, … Got: 0")
        #expect(AppState.claudeCopyOutcome(argument: "", replies: []).notice == "No assistant message to copy")
    }

    // MARK: Ratings

    @Test func ratingTogglesAndBadOpensTheForm() {
        let (state, _) = makeState()
        state.rateClaudeReply("a1", .positive)
        #expect(state.claudeRatings["m-a1"] == .positive)
        #expect(!state.claudeFeedbackFormOpen)

        state.rateClaudeReply("a1", .positive)
        #expect(state.claudeRatings["m-a1"] == nil, "the same thumb again clears it")

        state.rateClaudeReply("a1", .negative)
        #expect(state.claudeRatings["m-a1"] == .negative)
        #expect(state.claudeFeedbackFormOpen)
    }

    /// Feedback off: a bad rating says so instead of opening a form.
    @Test func feedbackOffSaysWhy() {
        let (state, _) = makeState()
        state.claudeFeedbackMode = .disabled
        state.rateClaudeReply("a2", .negative)
        #expect(!state.claudeFeedbackFormOpen)
        guard case .notice(let text, _) = state.claudeTimeline.last?.kind else { Issue.record("no notice"); return }
        #expect(text == AppState.claudeFeedbackOffNotice)
    }

    @Test func ratingsFollowTheSessionSwitches() {
        let (state, _) = makeState()
        #expect(!state.claudeRatingsAvailable, "no session yet")
        var info = ClaudeSessionInfo()
        state.claudeSessionInfo = info
        #expect(state.claudeRatingsAvailable)
        info.analyticsDisabled = true
        state.claudeSessionInfo = info
        #expect(!state.claudeRatingsAvailable)
    }

    // MARK: Bookmarks

    /// Bookmarks persist per session and survive a reload.
    @Test func bookmarksPersistPerSession() async throws {
        let (state, dir) = makeState()
        defer { try? FileManager.default.removeItem(at: dir) }

        state.toggleClaudeBookmark("a2")
        await waitFor { state.isClaudeBookmarked("m-a2") }
        state.toggleClaudeBookmark("a1")
        await waitFor { state.claudeBookmarks.count == 2 }
        #expect(state.claudeBookmarkedReplies.map(\.id) == ["a2", "a1"], "in the order they were bookmarked")

        let reread = await ClaudeBookmarkService(directory: dir).bookmarks(sessionId: sessionId)
        #expect(reread.map(\.uuid) == ["m-a2", "m-a1"])

        state.toggleClaudeBookmark("a2")
        await waitFor { !state.isClaudeBookmarked("m-a2") }
        #expect(state.claudeBookmarks.map(\.uuid) == ["m-a1"])
    }

    @Test func emptyBookmarksRemoveTheirFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "athena-bookmarks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = ClaudeBookmarkService(directory: dir)
        _ = try await service.setBookmarked(true, uuid: "x", sessionId: sessionId)
        let file = dir.appending(path: "\(sessionId).json")
        #expect(FileManager.default.fileExists(atPath: file.path))
        _ = try await service.setBookmarked(false, uuid: "x", sessionId: sessionId)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    /// A session id that isn't a UUID could name a path; it's refused.
    @Test func refusesNonUuidSessionIds() async {
        let service = ClaudeBookmarkService(directory: FileManager.default.temporaryDirectory)
        await #expect(throws: (any Error).self) {
            try await service.setBookmarked(true, uuid: "x", sessionId: "../../etc")
        }
    }

    /// A reply learns its uuid when the CLI stores it.
    @Test func storedTextGivesTheRowItsUuid() {
        let state = AppState()
        state.claudeEventTask = Task {}
        state.apply(.textUpdated(blockId: "msg_1#0", text: "OK", parentToolUseId: nil))
        state.apply(.assistantTextStored(blockId: "msg_1#0", uuid: "u-1"))
        #expect(state.claudeTimeline.first?.messageUuid == "u-1")
        #expect(state.claudeTimeline.first?.timestamp != nil)
    }

    @Test func snippetDropsMarkdown() {
        #expect(ClaudeBookmarksPane.snippet("## Plan\n\n- **Read** it\n- more\n- even more") == "Plan Read it")
        #expect(ClaudeBookmarksPane.snippet("```swift\nlet x\n```\n1. `run` [docs](https://x.y)") == "let x run docs")
    }

    // MARK: Rewind to…

    /// Prompts with a checkpoint, newest first.
    @Test func rewindTargetsAreCheckpointedPromptsNewestFirst() {
        let (state, _) = makeState()
        state.claudeTimeline.append(.init(id: "u2", kind: .user(text: "Again", attachments: [], contexts: []), messageUuid: "m-u2"))
        state.claudeTimeline.append(.init(id: "u3", kind: .user(text: "Not stored yet", attachments: [], contexts: [])))
        #expect(state.claudeRewindTargets.map(\.id) == ["u2", "u1"])
    }

    @Test func rewindCommandOpensThePicker() {
        let (state, _) = makeState()
        state.sendClaudeMessage("/rewind")
        #expect(state.claudeRewindPickerOpen)
    }

    @Test func restoreChoicesSayWhatHappens() {
        #expect(ClaudeRestoreChoice.allCases.map(\.label)
                == ["Restore code and conversation", "Restore conversation", "Restore code"])
        #expect(ClaudeRestoreChoice.conversation.detail == "The conversation will be forked. The code will be unchanged.")
    }
}
