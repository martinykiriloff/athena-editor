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
        // Never reach the user's real browser from a test session.
        state.claudeChromeAutoConnect = false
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

    private func userRows(_ state: AppState) -> [ClaudeTimelineItem] {
        state.claudeTimeline.filter { if case .user = $0.kind { return true }; return false }
    }

    private func lastAssistantText(_ state: AppState) -> String {
        state.claudeTimeline.reversed().lazy.compactMap { item -> String? in
            if case .assistant(let text, _) = item.kind { return text }
            return nil
        }.first ?? ""
    }

    /// "Rewind code to here" restores what Claude changed in that turn and
    /// keeps the conversation.
    @Test func rewindRestoresFilesAndKeepsTheConversation() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        let file = dir.appending(path: "a.txt")
        state.claudePermissionMode = .acceptEdits

        state.sendClaudeMessage("Use the Edit tool to replace the line 'two' with '2' in a.txt. Make no other change.")
        try await waitFor("the edit turn") { !state.claudeIsStreaming && state.claudeSessionInfo != nil }
        #expect(try String(contentsOf: file, encoding: .utf8) == "one\n2\nthree\n")

        let row = try #require(userRows(state).first)
        let preview = try await state.previewClaudeRewind(row.id).get()
        #expect(preview.canRewind)
        #expect(preview.filesChanged.contains { $0.hasSuffix("/a.txt") })

        let timelineBefore = state.claudeTimeline.count
        #expect(await state.rewindClaudeCode(toBefore: row.id))
        #expect(try String(contentsOf: file, encoding: .utf8) == "one\ntwo\nthree\n")
        #expect(state.claudeTimeline.count == timelineBefore + 1, "only the outcome notice is added")
    }

    /// "Fork conversation from here" keeps the earlier turns, hands the
    /// forked turn back to the composer, and the agent no longer knows the
    /// later turns.
    @Test func forkDropsLaterTurnsFromTheAgentsMemory() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }

        state.sendClaudeMessage("Remember the word APPLE. Reply with just OK.")
        try await waitFor("turn 1") { !state.claudeIsStreaming && state.claudeSessionInfo != nil }
        state.sendClaudeMessage("Remember the word BANANA. Reply with just OK.")
        try await waitFor("turn 2") { !state.claudeIsStreaming }
        let original = try #require(state.claudeLastSessionId)

        let second = try #require(userRows(state).last)
        #expect(second.forkPointUuid != nil)
        await state.forkClaudeConversation(from: second.id, rewindingCode: false)

        #expect(state.claudeComposerDraft == "Remember the word BANANA. Reply with just OK.")
        #expect(userRows(state).count == 1, "the forked turn leaves the timeline")

        state.sendClaudeMessage("Which words did I ask you to remember? Reply with just the words, nothing else.")
        try await waitFor("the forked turn") { !state.claudeIsStreaming && state.claudeSessionInfo != nil }
        let answer = lastAssistantText(state).uppercased()
        #expect(answer.contains("APPLE"), "got: \(answer)")
        #expect(!answer.contains("BANANA"), "got: \(answer)")
        #expect(state.claudeLastSessionId != original, "a fork continues under a new session id")
    }

    /// A real reply gets its transcript uuid (what ratings and bookmarks
    /// refer to), can be bookmarked, and the conversation exports as text.
    @Test func replyGetsItsUuidAndTheConversationExports() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        let bookmarks = dir.appending(path: "bookmarks")
        state.claudeBookmarkService = ClaudeBookmarkService(directory: bookmarks)
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }

        state.sendClaudeMessage("Reply with just the word PINEAPPLE.")
        try await waitFor("the reply") { !state.claudeIsStreaming && state.claudeSessionInfo != nil }
        let reply = try #require(state.claudeReplies.first)
        #expect(reply.messageUuid != nil, "the reply carries its transcript uuid")

        state.toggleClaudeBookmark(reply.id)
        try await waitFor("the bookmark") { state.isClaudeBookmarked(reply.messageUuid) }

        state.exportClaudeConversation()
        try await waitFor("the export") { state.claudeExport != nil }
        let export = try #require(state.claudeExport)
        #expect(export.text.contains("PINEAPPLE"))
        #expect(export.defaultFilename.hasSuffix(".txt"))

        // The tab is named by the CLI from the first prompt.
        try await waitFor("the generated title", timeout: .seconds(60)) { state.claudeActiveConversation.generatedTitle != nil }
        #expect(state.claudeActiveConversation.title == state.claudeActiveConversation.generatedTitle)
    }

    /// @codebase: the matching code from the local index goes before the
    /// message, and the CLI's echo of that longer text still finds the
    /// user's row (rewind and fork need its uuid).
    @Test func codebaseMentionAddsTheMatchingCode() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        try "export function computeLateFeeSurcharge(invoice) {\n  return invoice.daysOverdue * 0.5\n}\n"
            .write(to: dir.appending(path: "billing.ts"), atomically: true, encoding: .utf8)
        try "export const palette = ['red', 'green']\n"
            .write(to: dir.appending(path: "colors.ts"), atomically: true, encoding: .utf8)

        let message = "@codebase Which function computes the late fee for an overdue invoice? Reply with just its name."
        let note = try #require(await state.codebaseContextNote(forMessage: message))
        #expect(note.contains("billing.ts (lines 1-3)"))

        state.sendClaudeMessage(message)
        #expect(state.claudeStatus == "Searching the codebase…")
        try await waitFor("the reply") { !state.claudeIsStreaming && state.claudeSessionInfo != nil }
        let reply = try #require(state.claudeReplies.first)
        #expect(state.claudeReplyText(reply)?.contains("computeLateFeeSurcharge") == true)
        let userRow = state.claudeTimeline.first { if case .user = $0.kind { return true }; return false }
        #expect(userRow?.messageUuid != nil, "the echo of the longer payload matched the row")
    }

    /// Stop while @codebase is still searching: nothing is sent.
    @Test func stopDuringTheCodebaseLookupSendsNothing() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        state.sendClaudeMessage("@codebase where is the first line of a.txt read? Reply with just OK.")
        #expect(state.claudeIsStreaming)
        state.interruptClaude()
        try await waitFor("the stop") { !state.claudeIsStreaming }
        #expect(state.claudeStatus == "")
        let clock = ContinuousClock()
        try await clock.sleep(until: clock.now.advanced(by: .seconds(4)))
        #expect(state.claudeReplies.isEmpty, "no turn ran")
        #expect(!state.claudeIsStreaming)
    }

    /// Status and Account & usage come from the running CLI — no prompt,
    /// so no tokens.
    @Test func statusAndUsageComeFromTheCLI() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        state.startClaudeSession()
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(60))
        var sections: [ClaudeStatusSection] = []
        while sections.isEmpty, clock.now < deadline {
            sections = (try? await state.claudeAgentService.status()) ?? []
            if sections.isEmpty { try await clock.sleep(until: clock.now.advanced(by: .milliseconds(300))) }
        }
        #expect(sections.contains { $0.rows.contains { $0.label == "Version" } })
        let usage = try await state.claudeAgentService.usage()
        #expect(usage.session != nil)
    }

    /// Effort goes to the CLI with apply_flag_settings, as in the extension.
    @Test func effortReachesTheCLI() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        state.startClaudeSession()
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(60))
        while (try? await state.claudeAgentService.status()) == nil, clock.now < deadline {
            try await clock.sleep(until: clock.now.advanced(by: .milliseconds(300)))
        }
        try await state.claudeAgentService.applyFlagSettings(["effortLevel": "low"])
        let settings = try await state.claudeAgentService.settings()
        #expect(settings["applied"]?["effort"]?.stringValue == "low")
    }

    /// The MCP list comes from the running CLI; `claude mcp …` runs and
    /// reports the CLI's own error. Read-only: nothing is added.
    @Test func mcpServersAndCommands() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        state.startClaudeSession()
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(60))
        var servers: [ClaudeMCPServer]?
        while servers == nil, clock.now < deadline {
            servers = try? await state.claudeAgentService.mcpServers()
            if servers == nil { try await clock.sleep(until: clock.now.advanced(by: .milliseconds(300))) }
        }
        #expect(servers != nil)

        do {
            try await state.claudeCLICommandService.run(["mcp", "get", "athena-no-such-server-\(UUID().uuidString)"],
                                                        in: dir, account: state.activeClaudeAccount)
            Issue.record("expected the CLI to refuse an unknown server")
        } catch ClaudeCLICommandError.failed(let message) {
            #expect(!message.isEmpty)
        }
    }

    /// A rule added to the project's local settings shows up in the
    /// session's list and can be removed again. Writes only inside the
    /// temporary project.
    @Test func permissionRuleRoundTrip() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        state.startClaudeSession()
        let rule = "Bash(echo athena-\(UUID().uuidString.prefix(8)))"
        let problem = await state.addClaudePermissionRule(rule, behavior: "allow", destination: "localSettings")
        #expect(problem == nil, "\(problem ?? "")")
        let local = try String(contentsOf: dir.appending(path: ".claude/settings.local.json"), encoding: .utf8)
        #expect(local.contains("athena-"))

        func listed() async -> Bool {
            ((try? await state.claudeAgentService.permissionRules())?.rules ?? []).contains { $0.rule == rule }
        }
        let clock = ContinuousClock()
        var deadline = clock.now.advanced(by: .seconds(30))
        while await !listed(), clock.now < deadline { try await clock.sleep(until: clock.now.advanced(by: .milliseconds(300))) }
        #expect(await listed(), "the session lists the new rule")

        let added = try #require(try await state.claudeAgentService.permissionRules().rules.first { $0.rule == rule })
        state.removeClaudePermissionRule(added)
        deadline = clock.now.advanced(by: .seconds(30))
        while await listed(), clock.now < deadline { try await clock.sleep(until: clock.now.advanced(by: .milliseconds(300))) }
        #expect(await !listed(), "and drops it once removed")
    }

    /// A command hook added to the project's local settings is listed by
    /// the session and removed again. Writes only inside the temporary project.
    @Test func hookRoundTrip() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        state.startClaudeSession()
        let command = "echo athena-hook-\(UUID().uuidString.prefix(8))"
        let problem = await state.addClaudeHook(event: "Stop", matcher: "", command: command, source: "localSettings")
        #expect(problem == nil, "\(problem ?? "")")

        func find() async -> ClaudeHooksListing.Hook? {
            (try? await state.claudeAgentService.hooksListing())?.hooks.first { $0.displayText.contains(command) }
        }
        let clock = ContinuousClock()
        var deadline = clock.now.advanced(by: .seconds(30))
        while await find() == nil, clock.now < deadline { try await clock.sleep(until: clock.now.advanced(by: .milliseconds(300))) }
        let hook = try #require(await find(), "the session lists the new hook")

        state.removeClaudeHook(hook)
        deadline = clock.now.advanced(by: .seconds(30))
        while await find() != nil, clock.now < deadline { try await clock.sleep(until: clock.now.advanced(by: .milliseconds(300))) }
        #expect(await find() == nil, "and drops it once removed")

        let memory = try await state.claudeAgentService.memoryDialog()
        #expect(memory.files.contains { $0.kind == "project" })
        #expect(!(try await state.claudeAgentService.skills()).isEmpty)
    }

    /// Two tabs, two CLIs, prompted at once: each answer lands in its own tab.
    @Test func twoTabsRunAtOnce() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            for conversation in state.claudeConversations { state.closeClaudeConversation(conversation.id) }
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        let first = state.claudeActiveConversation
        state.sendClaudeMessage("Reply with just the word APPLE.")
        let second = state.openClaudeConversationTab()
        state.sendClaudeMessage("Reply with just the word BANANA.")

        func reply(_ conversation: ClaudeConversation) -> String {
            conversation.claudeTimeline.compactMap { item -> String? in
                if case .assistant(let text, false) = item.kind { return text }
                return nil
            }.joined()
        }
        try await waitFor("both replies") {
            !first.claudeIsStreaming && !second.claudeIsStreaming && !reply(first).isEmpty && !reply(second).isEmpty
        }
        #expect(reply(first).uppercased().contains("APPLE") && !reply(first).uppercased().contains("BANANA"))
        #expect(reply(second).uppercased().contains("BANANA") && !reply(second).uppercased().contains("APPLE"))
        #expect(first.claudeLastSessionId != second.claudeLastSessionId)
    }

    /// /btw gets an answer from the CLI and leaves the conversation alone.
    @Test func sideQuestionAnswers() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        state.sendClaudeMessage("Reply with just OK.")
        try await waitFor("the first turn") { !state.claudeIsStreaming && state.claudeSessionInfo != nil }
        let before = state.claudeTimeline.count
        state.sendClaudeMessage("/btw What is 6 times 7? Reply with just the number.")
        try await waitFor("the side answer") { state.claudeSideThread.first?.isPending == false }
        let exchange = try #require(state.claudeSideThread.first)
        #expect(exchange.answer?.contains("42") == true, "got \(exchange.answer ?? exchange.error ?? "nothing")")
        #expect(state.claudeTimeline.count == before)
    }

    /// The autosave hook end to end: Claude reads a file that has unsaved
    /// edits in the editor and sees the edits.
    @Test func claudeReadsWhatTheEditorShows() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        let file = dir.appending(path: "a.txt")
        await state.openFile(file)
        let index = try #require(state.openTabs.firstIndex { $0.fileURL == file })
        state.openTabs[index].content = "MANGO\n"
        state.openTabs[index].isDirty = true
        state.claudePermissionMode = .acceptEdits

        state.sendClaudeMessage("Use the Read tool on a.txt and reply with just its contents.")
        try await waitFor("the reply") { !state.claudeIsStreaming && state.claudeSessionInfo != nil }
        #expect(lastAssistantText(state).uppercased().contains("MANGO"), "got: \(lastAssistantText(state))")
        #expect(try String(contentsOf: file, encoding: .utf8) == "MANGO\n")
    }

    /// Sandbox from the session and the plugin catalog from the CLI — read only.
    @Test func sandboxAndPluginsLoad() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer {
            state.resetClaudeSession()
            try? FileManager.default.removeItem(at: dir)
        }
        state.startClaudeSession()
        state.openClaudeSandbox()
        state.openClaudePlugins()
        try await waitFor("the sandbox settings", timeout: .seconds(120)) { state.claudeSandbox != nil || state.claudeSandboxError != nil }
        #expect(state.claudeSandbox != nil, "\(state.claudeSandboxError ?? "")")
        try await waitFor("the plugin catalog", timeout: .seconds(120)) {
            !state.claudePluginCatalog.available.isEmpty || state.claudePluginsError != nil
        }
        #expect(state.claudePluginsError == nil, "\(state.claudePluginsError ?? "")")
    }

    /// Who the CLI is signed in as — `claude auth status --json`, read only.
    @Test func authStatusLoads() async throws {
        try #require(binaryAvailable, "claude CLI not installed")
        let (state, dir) = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }
        state.refreshClaudeAuthStatus()
        try await waitFor("the auth status", timeout: .seconds(30)) { state.claudeAuthStatus != nil }
        if state.claudeAuthStatus?.loggedIn == true {
            #expect(state.claudeLoginStep == nil)
        } else {
            #expect(state.claudeLoginStep == .choosing)
        }
    }
}
