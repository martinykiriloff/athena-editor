// AICommitMessageTests.swift
// Athena — Source Control ✨: the prompt Claude gets, how its answer is
// tidied, reading the CLI's JSON reply, the git helpers, and (live) the
// whole flow on a throwaway repository.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

// MARK: - Helpers

private func makeRepo() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("athena-aicommit-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try git(["init", "-q"], in: dir)
    return dir
}

@discardableResult
private func git(_ args: [String], in dir: URL) throws -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = ["-c", "user.email=test@example.com", "-c", "user.name=Test", "-c", "commit.gpgsign=false"] + args
    p.currentDirectoryURL = dir
    let out = Pipe()
    p.standardOutput = out
    p.standardError = Pipe()
    try p.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

// MARK: - Offline

@Suite("AI commit message")
struct AICommitMessageTests {

    @Test func thePromptCarriesTheRepoStyleAndTheDiffGoesOnStdin() {
        let request = CommitMessagePrompt(diff: "diff --git a/x b/x\n+hello\n",
                                          recentSubjects: ["feat(ui): add tabs", "fix(git): stage hunks"])
        #expect(request.prompt.contains("- feat(ui): add tabs\n- fix(git): stage hunks"))
        #expect(!request.prompt.contains("+hello"))
        #expect(String(decoding: request.input, as: UTF8.self) == "diff --git a/x b/x\n+hello\n")
        #expect(!request.wasCut)
        #expect(CommitMessagePrompt.system.contains("72"))
    }

    @Test func aLongDiffIsCutAndClaudeIsTold() {
        let diff = String(repeating: "+line\n", count: 20_000)
        let request = CommitMessagePrompt(diff: diff, recentSubjects: [])
        #expect(request.wasCut)
        #expect(request.input.count == CommitMessagePrompt.diffLimit)
        #expect(request.prompt.contains("was cut"))
        #expect(!request.prompt.contains("Recent commit subjects"))
    }

    @Test func answersAreTidiedIntoAMessage() {
        #expect(CommitMessagePrompt.cleaned("\n\nAdd tax to totals  \n\n") == "Add tax to totals")
        #expect(CommitMessagePrompt.cleaned("```\nAdd tax\n\nBody line\n```") == "Add tax\n\nBody line")
        #expect(CommitMessagePrompt.cleaned("Here you go:\n```text\nAdd tax\n```\n") == "Add tax")
        #expect(CommitMessagePrompt.cleaned("\"Add tax to totals\"") == "Add tax to totals")
        #expect(CommitMessagePrompt.cleaned("“Add tax”") == "Add tax")
        // Quotes inside a message are kept.
        #expect(CommitMessagePrompt.cleaned("Rename \"total\" helper") == "Rename \"total\" helper")
        #expect(CommitMessagePrompt.cleaned("Fix it\r\n\r\nBecause\r\n") == "Fix it\n\nBecause")
    }

    @Test func theCLIsJSONAnswerIsRead() throws {
        let ok = #"{"type":"result","subtype":"success","is_error":false,"result":"Add tax to totals"}"#
        #expect(try ClaudeCLICommandService.answer(from: "Warning: something odd\n" + ok + "\n") == "Add tax to totals")
        let failed = #"{"type":"result","subtype":"success","is_error":true,"result":"Not logged in · Please run /login"}"#
        #expect(throws: ClaudeCLICommandError.failed("Not logged in · Please run /login")) {
            try ClaudeCLICommandService.answer(from: failed)
        }
        #expect(throws: ClaudeCLICommandError.failed("Claude Code gave no answer.")) {
            try ClaudeCLICommandService.answer(from: "command not found\n")
        }
    }

    @Test func gitGivesTheStagedDiffAndRecentSubjects() async throws {
        let repo = try makeRepo()
        defer { try? FileManager.default.removeItem(at: repo) }
        let service = GitService()
        #expect(await service.recentSubjects(at: repo).isEmpty)  // no commits yet

        try "one\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try git(["add", "."], in: repo)
        try git(["commit", "-qm", "first"], in: repo)
        try git(["commit", "-q", "--allow-empty", "-m", "second"], in: repo)
        #expect(await service.recentSubjects(at: repo) == ["second", "first"])

        try "one\ntwo\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "unstaged\n".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        try git(["add", "a.txt"], in: repo)
        let diff = try await service.stagedDiff(at: repo)
        #expect(diff.contains("+two"))
        #expect(!diff.contains("b.txt"))
    }

    @MainActor
    @Test func nothingStagedAsksToStageFirst() async throws {
        let repo = try makeRepo()
        defer { try? FileManager.default.removeItem(at: repo) }
        let state = AppState(settingsService: SettingsService(directory: repo.appendingPathComponent(".settings")))
        state.workspace = WorkspaceModel(rootURL: repo)
        await state.refreshGitStatus()
        state.generateCommitMessage()
        #expect(!state.isGeneratingCommitMessage)
        #expect(state.statusMessage.contains("Stage changes first"))
    }
}

// MARK: - Live

/// Real `claude -p` on Haiku with the signed-in CLI, like the other live
/// suites; `ATHENA_SKIP_LIVE_CLAUDE_TESTS=1` turns it off.
@Suite(
    "AI commit message (live)",
    .enabled(if: ProcessInfo.processInfo.environment["ATHENA_SKIP_LIVE_CLAUDE_TESTS"] == nil)
)
@MainActor
struct AICommitMessageLiveTests {

    @Test func claudeWritesTheMessageIntoTheBox() async throws {
        guard ClaudeAgentService.resolveBinary("claude", extraPaths: ClaudeAgentService.searchPaths) != nil else { return }
        let repo = try makeRepo()
        defer { try? FileManager.default.removeItem(at: repo) }
        try "export const total = (items) => items.reduce((s, i) => s + i.price, 0)\n"
            .write(to: repo.appendingPathComponent("cart.js"), atomically: true, encoding: .utf8)
        try git(["add", "."], in: repo)
        try git(["commit", "-qm", "feat(cart): add total"], in: repo)
        try "export const total = (items, tax = 0) => items.reduce((s, i) => s + i.price * i.qty, 0) * (1 + tax)\n"
            .write(to: repo.appendingPathComponent("cart.js"), atomically: true, encoding: .utf8)
        try git(["add", "."], in: repo)

        let state = AppState(settingsService: SettingsService(directory: repo.appendingPathComponent(".settings")))
        state.workspace = WorkspaceModel(rootURL: repo)
        await state.refreshGitStatus()
        state.generateCommitMessage()
        #expect(state.isGeneratingCommitMessage)

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(90))
        while state.isGeneratingCommitMessage, clock.now < deadline {
            try await clock.sleep(until: clock.now.advanced(by: .milliseconds(100)))
        }
        #expect(!state.isGeneratingCommitMessage)
        #expect(state.statusMessage == "Commit message written by Claude", "status: \(state.statusMessage)")
        let message = state.commitMessage
        #expect(!message.isEmpty)
        #expect(!message.hasPrefix("```") && !message.hasPrefix("\""))
        #expect((message.components(separatedBy: "\n").first ?? "").count <= 100)
    }
}
