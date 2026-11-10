// ClaudePanelFlowTests.swift
// Athena — the Claude panel's flows driven through AppState against the real CLI.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

/// What the user does in the panel, end to end: these go through `AppState`
/// exactly as the views do, with a real `claude` child process behind it.
@Suite(
    "Claude panel flows (live)",
    .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["ATHENA_SKIP_LIVE_CLAUDE_TESTS"] == nil)
)
@MainActor
struct ClaudePanelFlowTests {

    private var binaryAvailable: Bool {
        ClaudeAgentService.resolveBinary("claude", extraPaths: ClaudeAgentService.searchPaths) != nil
    }

    /// A workspace with `a.txt` and a state pointed at it, on Haiku.
    private func makeWorkspace() throws -> (AppState, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "athena-claude-flow-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "one\ntwo\nthree\n".write(to: dir.appending(path: "a.txt"), atomically: true, encoding: .utf8)

        let state = AppState()
        state.workspace = WorkspaceModel(rootURL: dir)
        state.trust.state = .trusted
        state.claudeModel = .haiku
        state.claudePermissionMode = .normal
        return (state, dir)
    }

    /// Polls until `condition` holds; a hung CLI fails the test, not the suite.
    private func waitFor(_ what: String, timeout: Duration = .seconds(150), _ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() {
            guard clock.now < deadline else {
                Issue.record("timed out waiting for \(what)")
                throw CancellationError()
            }
            try await clock.sleep(until: clock.now.advanced(by: .milliseconds(100)))
        }
    }

    /// Manual mode: the edit prompt opens the side-by-side review; the user
    /// changes the proposal and accepts; what lands on disk is the user's
    /// version, and Claude is told about it on the next turn.
    @Test func reviewedEditWritesTheUsersVersion() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        let file = dir.appending(path: "a.txt")

        state.sendClaudeMessage("Use the Edit tool to replace the line 'two' with '2' in a.txt. Make no other change.")
        try await waitFor("the edit review") { state.claudeEditReview != nil }

        let review = try #require(state.claudeEditReview)
        #expect(review.filePath.hasSuffix("/a.txt"))
        #expect(review.proposal == "one\n2\nthree\n")

        state.claudeEditReview?.proposal = "one\nTWO, as the user wants it\nthree\n"
        state.acceptClaudeEditReview(alwaysAllow: nil)
        #expect(state.claudeEditReview == nil)
        #expect(state.claudePendingPermissions.isEmpty)

        try await waitFor("the turn to finish") { !state.claudeIsStreaming }
        #expect(try String(contentsOf: file, encoding: .utf8) == "one\nTWO, as the user wants it\nthree\n")
        #expect(state.claudeNextTurnNotes.contains { $0.contains("a.txt") })

        // The sent turn was echoed back and matched to its row.
        let userRow = state.claudeTimeline.first { if case .user = $0.kind { return true }; return false }
        #expect(userRow?.messageUuid != nil)
        #expect(userRow?.forkPointUuid == nil, "the first turn has nothing before it to fork at")
    }
}
