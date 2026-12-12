// ClaudeExtensionToolRowTests.swift
// Athena — tool rows and turns drawn as the Claude Code extension draws them.
// Swift 6, strict concurrency.

import Foundation
import Testing
@testable import Athena

@Suite("Claude tool rows as the extension draws them")
struct ClaudeExtensionToolRowTests {

    private func call(_ name: String, _ input: [String: JSONValue], status: ClaudeToolStatus = .success,
                      result: String = "", isError: Bool = false) -> ClaudeToolCall {
        var call = ClaudeToolCall(id: "t1", name: name)
        call.input = .object(input)
        call.status = status
        call.resultText = result
        call.isError = isError
        return call
    }

    @Test func bashShowsDescriptionCommandAndOutput() {
        let p = ClaudeToolPresentation(call("Bash", ["command": .string("ls"), "description": .string("List files")],
                                            result: "a\nb"))
        #expect(p.name == "Bash")
        #expect(p.secondary == "List files")
        #expect(p.secondaryStyle == .plain)
        #expect(p.body == .grid([
            .init(kind: .input, text: "ls", copyable: true),
            .init(kind: .output, text: "a\nb", filled: true),
        ]))
    }

    @Test func readShowsTheFileAndOnlyAnError() {
        let ok = ClaudeToolPresentation(call("Read", ["file_path": .string("/p/math.js")], result: "1\tx"))
        #expect(ok.secondary == "math.js")
        #expect(ok.secondaryStyle == .file(path: "/p/math.js"))
        #expect(ok.body == .none)

        let failed = ClaudeToolPresentation(call("Read", ["file_path": .string("/p/math.js")], status: .failed,
                                                 result: "<tool_use_error>File does not exist.</tool_use_error>",
                                                 isError: true))
        #expect(failed.body == .grid([.init(kind: .error, text: "File does not exist.")]))
        #expect(ClaudeToolPresentation.dot(for: call("Read", [:], status: .failed)) == .failure)
    }

    @Test func readRangeSuffix() {
        let p = ClaudeToolPresentation(call("Read", ["file_path": .string("a.js"), "offset": .number(10), "limit": .number(5)]))
        #expect(p.suffix == " (lines 10-14)")
    }

    @Test func editAndWriteSummaries() {
        let edit = ClaudeToolPresentation(call("Edit", ["file_path": .string("m.js"), "old_string": .string("a"),
                                                        "new_string": .string("a\nb\nc")]))
        #expect(edit.secondaryLine == "Added 2 lines")
        #expect(edit.body == .none)
        #expect(ClaudeToolPresentation.editSummary(old: "a\nb", new: "a") == "Removed 1 line")
        #expect(ClaudeToolPresentation.editSummary(old: "a", new: "b") == "Modified")
        let write = ClaudeToolPresentation(call("Write", ["file_path": .string("n.js"), "content": .string("x\ny")]))
        #expect(write.secondaryLine == "2 lines")
    }

    @Test func searchCounts() {
        #expect(ClaudeToolPresentation(call("Glob", ["pattern": .string("*.js")], result: "a.js\nb.js")).secondaryLine == "Found 2 files")
        #expect(ClaudeToolPresentation(call("Glob", ["pattern": .string("*.js")], result: "No files found")).secondaryLine == "No files found")
        let grep = ClaudeToolPresentation(call("Grep", ["pattern": .string("x"), "glob": .string("*.ts")], result: "1"))
        #expect(grep.secondary == "\"x\" (glob: *.ts)")
        #expect(grep.secondaryLine == "1 line of output")
    }

    @Test func mcpToolsAreNamedByServer() {
        let p = ClaudeToolPresentation(call("mcp__claude_ai_Gmail__search_threads", ["query": .string("invoice")]))
        #expect(p.name == "Claude AI Gmail [search_threads]")
        #expect(p.secondary == "invoice")
    }

    @Test func toolSearchIsHidden() {
        #expect(ClaudeToolPresentation(call("ToolSearch", ["query": .string("x")])).isHidden)
    }
}

@Suite("Claude timeline turns and rail")
struct ClaudeTimelineTurnsTests {

    private func item(_ id: String, _ kind: ClaudeTimelineItem.Kind) -> ClaudeTimelineItem {
        ClaudeTimelineItem(id: id, kind: kind)
    }

    @Test func turnsStartAtEachPromptAndDropCostRows() {
        let items = [
            item("n", .notice(text: "hi", level: .info)),
            item("u1", .user(text: "a", attachments: [], contexts: [])),
            item("a1", .assistant(text: "b", isStreaming: false)),
            item("s1", .summary(ClaudeTurnResult())),
            item("u2", .user(text: "c", attachments: [], contexts: [])),
        ]
        let turns = ClaudeTimelineTurns.turns(items)
        #expect(turns.map(\.user?.id) == [nil, "u1", "u2"])
        #expect(turns.map { $0.items.map(\.id) } == [["n"], ["a1"], []])
    }

    @Test func railRunsBreakAtNonRailRows() {
        let items = [
            item("t", .thinking(text: "", isStreaming: false)),
            item("a", .assistant(text: "x", isStreaming: false)),
            item("n", .notice(text: "idle", level: .info)),
            item("b", .assistant(text: "y", isStreaming: false)),
        ]
        let rail = ClaudeTimelineTurns.railPositions(items)
        #expect(rail["t"] == .init(isFirst: true, isLast: false))
        #expect(rail["a"] == .init(isFirst: false, isLast: true))
        #expect(rail["b"] == .init(isFirst: true, isLast: true))
        #expect(rail["n"] == nil)
    }
}

@Suite("Claude prompt cache clock")
struct ClaudePromptCacheTests {

    private let usage: JSONValue = .object([
        "input_tokens": .number(10),
        "cache_read_input_tokens": .number(50_000),
        "cache_creation_input_tokens": .number(7_000),
        "cache_creation": .object(["ephemeral_5m_input_tokens": .number(7_000)]),
    ])

    @Test func warmThenColdWithTheResumeNote() {
        let sent = Date(timeIntervalSince1970: 1_000_000)
        let record = ClaudePromptCacheRecord.recording(nil, messageId: "m1", requestAt: sent,
                                                       receivedAt: nil, timestamp: sent.addingTimeInterval(4), usage: usage)
        #expect(record?.anchorAt == sent)
        #expect(record?.ttl == .fiveMinutes)
        #expect(record?.recacheTokens == 57_010)

        let warm = ClaudePromptCacheWindow(record, now: sent.addingTimeInterval(61))
        #expect(warm == .warm(minutesLeft: 4))
        #expect(warm.badge == "4m")
        #expect(warm.resumeNote == nil)

        let cold = ClaudePromptCacheWindow(record, now: sent.addingTimeInterval(19 * 3600 + 33 * 60))
        #expect(cold.status == "Prompt cache likely expired (idle 19h 33m).")
        #expect(cold.resumeNote == "Idle 19h 33m. The prompt cache has likely expired, so your next message will re-cache about 57k tokens.")
    }

    @Test func compactionMakesItCold() {
        let record = ClaudePromptCacheRecord().compacted(at: Date(timeIntervalSince1970: 0))
        #expect(ClaudePromptCacheWindow(record, now: Date(timeIntervalSince1970: 60)).resumeNote
                == "The conversation was compacted, so your next message will re-cache it.")
        #expect(ClaudePromptCacheWindow(nil, now: .now) == .unknown)
    }
}

// MARK: - Model pill names

@Suite("Claude model pill names")
struct ClaudeModelPillNameTests {
    @Test func servedModelIdsReadAsTheExtensionNamesThem() {
        #expect(ClaudeModelOption.friendlyName(forModelId: "claude-sonnet-5-5") == "Sonnet 5.5")
        #expect(ClaudeModelOption.friendlyName(forModelId: "claude-opus-5-5[1m]") == "Opus 5.5 (1M)")
        #expect(ClaudeModelOption.friendlyName(forModelId: "claude-haiku-4-5-20251001") == "Haiku 4.5")
        #expect(ClaudeModelOption.friendlyName(forModelId: "us.anthropic.claude-fable-5-2") == "Fable 5.2")
        #expect(ClaudeModelOption.friendlyName(forModelId: "claude-opus-4-20250514") == "Opus 4")
        #expect(ClaudeModelOption.friendlyName(forModelId: "claude-3-5-sonnet-20241022") == nil)
        #expect(ClaudeModelOption.friendlyName(forModelId: "gpt-4") == nil)
    }
}

// MARK: - Transcript titles

@Suite("Claude transcript titles")
struct ClaudeTranscriptTitleTests {
    private func history(_ lines: [String]) -> ClaudeSessionStore.History {
        ClaudeSessionStore.history(fromTranscript: Data(lines.joined(separator: "\n").utf8), workspaceRoot: nil)
    }

    private let turn = [
        #"{"parentUuid":null,"type":"user","message":{"role":"user","content":"Add subtract"},"uuid":"u1","timestamp":"2026-11-02T20:00:00.000Z"}"#,
        #"{"parentUuid":"u1","type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Done."}]},"uuid":"a1","timestamp":"2026-11-02T20:00:05.000Z"}"#,
    ]

    /// The latest generated title wins; the user's own beats it.
    @Test func theCLIsTitlesNameTheConversation() {
        let generated = history(turn + [
            #"{"type":"ai-title","aiTitle":"Add subtract","sessionId":"s"}"#,
            #"{"type":"ai-title","aiTitle":"Add subtract and multiply","sessionId":"s"}"#,
        ])
        #expect(generated.title.best == "Add subtract and multiply")
        #expect(generated.title.custom == nil)

        let renamed = history(turn + [
            #"{"type":"custom-title","customTitle":"Math helpers","sessionId":"s"}"#,
            #"{"type":"ai-title","aiTitle":"Add subtract and multiply","sessionId":"s"}"#,
        ])
        #expect(renamed.title.best == "Math helpers")
        #expect(history(turn).title.best == nil)
    }
}
