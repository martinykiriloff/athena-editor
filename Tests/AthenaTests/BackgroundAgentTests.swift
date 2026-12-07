// BackgroundAgentTests.swift
// Athena — background agents: names and messages, the records kept in the
// git dir, and the git work on a real throwaway repository (changes, diff,
// commit, merge, push to a local "origin", discard). The live suite runs a
// real agent end to end.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@discardableResult
private func git(_ args: [String], in dir: URL) throws -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = args
    p.currentDirectoryURL = dir
    let out = Pipe()
    p.standardOutput = out
    p.standardError = Pipe()
    try p.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

/// A repository with one commit on `main`, a bare `origin` it can push to,
/// and its own identity (no signing), so nothing depends on the user's
/// git config.
private func makeRepository() throws -> (repo: URL, origin: URL, cleanup: () -> Void) {
    let base = FileManager.default.temporaryDirectory
        .appendingPathComponent("athena-agents-\(UUID().uuidString)").resolvingSymlinksInPath()
    let repo = base.appendingPathComponent("repo"), origin = base.appendingPathComponent("origin.git")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    try git(["init", "-q", "--bare", origin.path], in: base)
    try git(["init", "-q", "-b", "main"], in: repo)
    for (key, value) in [("user.email", "test@example.com"), ("user.name", "Test"), ("commit.gpgsign", "false")] {
        try git(["config", key, value], in: repo)
    }
    try "one\ntwo\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
    try ".claude/\n".write(to: repo.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
    try git(["add", "."], in: repo)
    try git(["commit", "-qm", "first"], in: repo)
    try git(["remote", "add", "origin", origin.path], in: repo)
    try git(["push", "-q", "-u", "origin", "main"], in: repo)
    return (repo, origin, { try? FileManager.default.removeItem(at: base) })
}

// MARK: - Text

@Suite("Background agent text")
struct BackgroundAgentTextTests {

    @Test func namesComeFromTheTask() {
        #expect(BackgroundAgentText.name(for: "Add pagination to the orders API", suffix: "ab12") == "agent-add-pagination-to-the-ab12")
        #expect(BackgroundAgentText.name(for: "!!!", suffix: "ab12") == "agent-ab12")
        let name = BackgroundAgentText.name(for: "Fix it")
        #expect(ClaudeWorktreeService.validate(name) == nil)
        #expect(ClaudeWorktreeService.validate(BackgroundAgentText.name(for: String(repeating: "verylongword ", count: 10))) == nil)
        #expect(ClaudeWorktreeService.validate(BackgroundAgentText.name(for: "Ünïcode café — done?")) == nil)
        #expect(BackgroundAgentText.name(for: "Ünïcode café — done?", suffix: "ab12") == "agent-unicode-cafe-done-ab12")
        #expect(BackgroundAgentText.name(for: "Поправи входа", suffix: "ab12") == "agent-ab12")
    }

    @Test func titleIsTheFirstLineCut() {
        #expect(BackgroundAgentText.title(for: "Fix login\nmore detail") == "Fix login")
        #expect(BackgroundAgentText.title(for: String(repeating: "x", count: 100)).count == 72)
    }

    @Test func firstMessageCarriesTheTaskAndTheRules() {
        let message = BackgroundAgentText.firstMessage(task: "Fix login", branch: "worktree-agent-fix-login-ab12")
        #expect(message.hasPrefix("Fix login\n\n"))
        #expect(message.contains("worktree-agent-fix-login-ab12"))
        #expect(message.contains("Don't commit, push or open pull requests"))
    }
}

// MARK: - Git work

@Suite("Background agent git", .serialized)
struct BackgroundAgentGitTests {

    private func startAgent(in repo: URL, name: String = "agent-test-0001") async throws -> BackgroundAgentRecord {
        let worktree = try await ClaudeWorktreeService().create(name: name, from: repo)
        let service = BackgroundAgentService()
        let record = BackgroundAgentRecord(
            name: name, task: "Test task", branch: "worktree-\(name)", worktree: worktree, repository: repo,
            baseCommit: try await service.headCommit(at: worktree), startedAt: Date(timeIntervalSince1970: 1_000),
            permissionMode: "acceptEdits", sessionId: nil, outcome: nil)
        try await service.save(record)
        return record
    }

    @Test func recordsLiveInTheGitDirAndSurviveAReload() async throws {
        let (repo, _, cleanup) = try makeRepository()
        defer { cleanup() }
        let record = try await startAgent(in: repo)
        let service = BackgroundAgentService()
        let folder = try #require(await service.recordsDirectory(for: repo))
        #expect(folder.path.hasSuffix(".git/athena-agents"))
        // The same folder from inside the worktree.
        #expect(await service.recordsDirectory(for: record.worktree) == folder)
        #expect(await service.repositoryRoot(of: record.worktree)?.standardizedFileURL == repo.standardizedFileURL)
        #expect(await service.load(for: repo) == [record])
        #expect(try git(["status", "--porcelain"], in: repo).isEmpty, "nothing lands in the checkout")

        var updated = record
        updated.sessionId = "abc"
        updated.outcome = .pullRequest(URL(string: "https://github.com/o/r/pull/7")!)
        try await service.save(updated)
        #expect(await service.load(for: record.worktree) == [updated])
    }

    @Test func aRecordWhoseWorktreeIsGoneIsDropped() async throws {
        let (repo, _, cleanup) = try makeRepository()
        defer { cleanup() }
        let record = try await startAgent(in: repo)
        try git(["worktree", "remove", "--force", record.worktree.path], in: repo)
        #expect(await BackgroundAgentService().load(for: repo).isEmpty)
    }

    @Test func changesDiffCommitAndMerge() async throws {
        let (repo, _, cleanup) = try makeRepository()
        defer { cleanup() }
        let record = try await startAgent(in: repo)
        let service = BackgroundAgentService()
        #expect(try await service.changes(of: record).isEmpty)
        #expect(try await service.hasUncommittedChanges(in: record) == false)

        try "one\nTWO\n".write(to: record.worktree.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "new\n".write(to: record.worktree.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        let changes = try await service.changes(of: record)
        #expect(changes == [BackgroundAgentChange(path: "a.txt", status: "M"), BackgroundAgentChange(path: "b.txt", status: "??")])
        let diff = try await service.diff(of: changes[0], in: record)
        #expect(diff.contains("-two") && diff.contains("+TWO"))

        let staged = try await service.stageAll(in: record)
        #expect(staged.contains("+TWO") && staged.contains("+new"))
        let hash = try await service.commit(record, message: "Agent work")
        #expect(!hash.isEmpty)
        #expect(try await service.hasUncommittedChanges(in: record) == false)
        #expect(try await service.commitCount(of: record) == 1)
        #expect(await service.lastSubject(of: record) == "Agent work")
        // Committed changes still count against the base.
        #expect(try await service.changes(of: record).map(\.path) == ["a.txt", "b.txt"])

        let target = try await service.merge(record)
        #expect(target == "main")
        #expect(try String(contentsOf: repo.appendingPathComponent("b.txt"), encoding: .utf8) == "new\n")
        #expect(try git(["log", "-1", "--format=%P"], in: repo).split(separator: " ").count == 2, "a merge commit")
    }

    @Test func aConflictingMergeIsUndone() async throws {
        let (repo, _, cleanup) = try makeRepository()
        defer { cleanup() }
        let record = try await startAgent(in: repo)
        let service = BackgroundAgentService()
        try "agent\n".write(to: record.worktree.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        _ = try await service.stageAll(in: record)
        _ = try await service.commit(record, message: "agent")
        try "mine\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try git(["commit", "-qam", "mine"], in: repo)

        await #expect(throws: BackgroundAgentError.self) { try await service.merge(record) }
        #expect(try String(contentsOf: repo.appendingPathComponent("a.txt"), encoding: .utf8) == "mine\n")
        #expect(try git(["status", "--porcelain"], in: repo).isEmpty, "the merge was aborted")
    }

    @Test func pushSendsTheBranchToOrigin() async throws {
        let (repo, origin, cleanup) = try makeRepository()
        defer { cleanup() }
        let record = try await startAgent(in: repo)
        let service = BackgroundAgentService()
        try "x\n".write(to: record.worktree.appendingPathComponent("c.txt"), atomically: true, encoding: .utf8)
        _ = try await service.stageAll(in: record)
        _ = try await service.commit(record, message: "c")
        try await service.push(record)
        #expect(try git(["branch", "--list", record.branch], in: origin).contains(record.branch))
    }

    @Test func discardRemovesWorktreeBranchAndRecord() async throws {
        let (repo, _, cleanup) = try makeRepository()
        defer { cleanup() }
        let record = try await startAgent(in: repo)
        try "dirty\n".write(to: record.worktree.appendingPathComponent("d.txt"), atomically: true, encoding: .utf8)
        let service = BackgroundAgentService()
        try await service.discard(record)
        #expect(!FileManager.default.fileExists(atPath: record.worktree.path))
        #expect(try git(["branch", "--list", record.branch], in: repo).isEmpty)
        #expect(await service.load(for: repo).isEmpty)
        #expect(try git(["worktree", "list"], in: repo).split(separator: "\n").count == 1)
    }

    @Test func notARepository() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-repo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let service = BackgroundAgentService()
        #expect(await service.recordsDirectory(for: dir) == nil)
        #expect(await service.repositoryRoot(of: dir) == nil)
        #expect(await service.load(for: dir).isEmpty)
    }
}

// MARK: - Status

@Suite("Background agent status")
@MainActor
struct BackgroundAgentStatusTests {

    @Test func statusFollowsTheTab() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agent-status-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let state = AppState(settingsService: SettingsService(directory: dir))
        let record = BackgroundAgentRecord(
            name: "agent-x-0001", task: "t", branch: "worktree-agent-x-0001", worktree: dir, repository: dir,
            baseCommit: "abc", startedAt: .now, permissionMode: "acceptEdits", sessionId: nil, outcome: nil)
        #expect(state.backgroundAgentStatus(record) == .stopped)

        let conversation = ClaudeConversation()
        state.claudeConversations.append(conversation)
        state.backgroundAgentConversations[record.name] = conversation.id
        #expect(state.backgroundAgentStatus(record) == .starting)
        conversation.claudeIsStreaming = true
        #expect(state.backgroundAgentStatus(record) == .working)
        conversation.claudeIsStreaming = false
        conversation.claudeTimeline.append(.init(id: "r", kind: .assistant(text: "Done.", isStreaming: false), timestamp: .now))
        #expect(state.backgroundAgentStatus(record) == .ready)
    }

    @Test func modesOfferBypassOnlyWhenAllowed() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("agent-modes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let state = AppState(settingsService: SettingsService(directory: dir))
        state.claudeAllowBypassPermissions = false
        #expect(!state.backgroundAgentModes.contains(.bypassPermissions))
        state.claudeAllowBypassPermissions = true
        #expect(state.backgroundAgentModes.last == .bypassPermissions)
        #expect(state.backgroundAgentModes.first == .acceptEdits)
    }
}

// MARK: - Live

/// A real agent, end to end, on Haiku: it writes a file in its worktree,
/// Athena commits it (Claude writes the message), merges it into main, and
/// discards the agent. `ATHENA_SKIP_LIVE_CLAUDE_TESTS=1` turns it off.
@Suite(
    "Background agent (live)",
    .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["ATHENA_SKIP_LIVE_CLAUDE_TESTS"] == nil)
)
@MainActor
struct BackgroundAgentLiveTests {

    private func waitFor(_ what: String, timeout: Duration = .seconds(180), _ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() {
            guard clock.now < deadline else {
                Issue.record("timed out waiting for \(what)")
                throw CancellationError()
            }
            try await clock.sleep(until: clock.now.advanced(by: .milliseconds(200)))
        }
    }

    @Test func anAgentWorksInItsWorktreeAndItsResultIsMerged() async throws {
        guard ClaudeAgentService.resolveBinary("claude", extraPaths: ClaudeAgentService.searchPaths) != nil else { return }
        let (repo, _, cleanup) = try makeRepository()
        defer { cleanup() }
        let state = AppState()
        state.claudeChromeAutoConnect = false
        state.workspace = WorkspaceModel(rootURL: repo)
        state.trust.state = .trusted
        state.claudeModel = .haiku
        let before = state.activeClaudeConversationId

        state.startBackgroundAgent(task: "Create a file named hello.txt containing exactly the word hello. Do nothing else.",
                                   mode: .acceptEdits)
        try await waitFor("the agent to start") { !state.backgroundAgents.isEmpty }
        let record = try #require(state.backgroundAgents.first)
        #expect(state.activeClaudeConversationId == before, "the agent runs in the background")
        #expect(state.backgroundAgentError == nil)
        defer {
            for conversation in state.claudeConversations { state.closeClaudeConversation(conversation.id) }
        }

        try await waitFor("the agent to finish") {
            let status = state.backgroundAgentStatus(record)
            return status == .ready || status == .needsInput
        }
        #expect(state.backgroundAgentStatus(record) == .ready)
        let written = try String(contentsOf: record.worktree.appendingPathComponent("hello.txt"), encoding: .utf8)
        #expect(written.trimmingCharacters(in: .whitespacesAndNewlines) == "hello")
        #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("hello.txt").path), "the checkout is untouched")

        await state.refreshBackgroundAgentChanges(record)
        #expect(state.backgroundAgentChanges[record.name]?.map(\.path) == ["hello.txt"])

        await state.mergeBackgroundAgent(record)
        #expect(state.backgroundAgentMessages[record.name] == "Merged \(record.branch) into main.")
        #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("hello.txt").path))
        if case .merged(let target)? = state.backgroundAgents.first?.outcome { #expect(target == "main") } else {
            Issue.record("no merged outcome: \(String(describing: state.backgroundAgents.first?.outcome))")
        }

        await state.discardBackgroundAgent(record)
        #expect(state.backgroundAgents.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: record.worktree.path))
        #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("hello.txt").path), "merged work stays")
    }
}
