// ClaudeUsageAttributionTests.swift
// Athena — Account & Usage's "What's contributing" breakdown, read from
// `get_usage` as claude 2.1.337 sends it, and its Fix.
// Swift 6, strict concurrency.

import Foundation
import Testing
@testable import Athena

@Suite("Claude usage attribution")
struct ClaudeUsageAttributionTests {

    private func usage(_ json: String) throws -> ClaudeUsage {
        ClaudeUsage(json: try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
    }

    /// Trimmed from a live `get_usage` answer.
    private let live = #"""
    {"rate_limits_available":true,"subscription_type":"max","behaviors":{
      "day":{"recommendations":[
          {"key":"long_context","pct":90,"title":"Start fresh when you switch tasks","detail":"run /clear"},
          {"key":"always_on_context","pct":17,"title":"Turn off skills you don't use","detail":"17k tokens per request"}],
        "fix":{"keys":["always_on_context"],"messages":["Fix what /usage flagged.\nFind the skills I have not used in the last month and turn them off in my settings."]},
        "request_count":2362,"session_count":470,
        "behaviors":[{"key":"long_context","pct":90,"count":1314},{"key":"always_on_context","pct":17,"count":2354}],
        "agents":[],"skills":[{"name":"claude-api","pct":1}],"plugins":[],
        "mcp_servers":[{"name":"claude-in-chrome","pct":3.6}],
        "models":[{"name":"claude-opus-5-5","pct":95}]},
      "week":{"behaviors":[{"key":"cron","pct":42,"count":2},{"key":"cache_miss","pct":4,"count":9}],
        "agents":[],"skills":[],"plugins":[],"mcp_servers":[]}}}
    """#

    @Test func readsTheLiveShape() throws {
        let behaviors = try #require(try usage(live).behaviors)
        let day = behaviors.day
        #expect(day.recommendations.map(\.key) == ["long_context", "always_on_context"])
        #expect(day.recommendations[0].title == "Start fresh when you switch tasks")
        #expect(day.recommendations[0].detail == "run /clear")
        #expect(day.recommendations[1].pct == 17)
        #expect(day.fix?.keys == ["always_on_context"])
        #expect(day.fix?.messages.count == 1)
        #expect(day.skills == [.init(name: "claude-api", pct: 1)])
        #expect(day.mcpServers == [.init(name: "claude-in-chrome", pct: 3.6)])
        #expect(day.hasShares && day.hasContent)
    }

    /// Without `recommendations`, habits from 10% up are flagged under the
    /// extension's titles.
    @Test func flagsHabitsWhenNoRecommendationsAreSent() throws {
        let week = try #require(try usage(live).behaviors).week
        #expect(week.recommendations == [.init(key: "cron", pct: 42, title: "Stop sessions you no longer need", detail: nil)])
        #expect(week.fix == nil)
        #expect(!week.hasShares)
    }

    @Test func noBreakdownWithoutBothWindows() throws {
        #expect(try usage(#"{"rate_limits_available":false}"#).behaviors == nil)
        #expect(try usage(#"{"behaviors":{"day":{}}}"#).behaviors == nil)
        let empty = try #require(try usage(#"{"behaviors":{"day":{},"week":{"fix":{"keys":[],"messages":[]}}}}"#).behaviors)
        #expect(!empty.day.hasContent && !empty.week.hasContent)
        #expect(empty.week.fix == nil)
    }

    @Test func fixLabels() {
        #expect(ClaudeUsage.Attribution.fixLabel(fixing: 1, flagged: 4) == "Fix 1 of 4")
        #expect(ClaudeUsage.Attribution.fixLabel(fixing: 1, flagged: 1) == "Fix this")
        #expect(ClaudeUsage.Attribution.fixLabel(fixing: 2, flagged: 2) == "Fix both")
        #expect(ClaudeUsage.Attribution.fixLabel(fixing: 3, flagged: 3) == "Fix all 3")
    }

    @Test func groupsShowTheLargestEight() {
        let shares = (1...11).map { ClaudeUsage.Attribution.Share(name: "s\($0)", pct: Double($0)) }
        let top = ClaudeUsage.Attribution.top(shares)
        #expect(top.shown.map(\.name) == ["s11", "s10", "s9", "s8", "s7", "s6", "s5", "s4"])
        #expect(top.more == 3)
    }

    /// A fix's prompt leaves the composer's chips for the user's own next
    /// message and isn't learnt as the user's writing.
    @MainActor @Test func aWrittenMessageLeavesTheComposerAlone() {
        let state = AppState()
        state.claudeEventTask = Task {}
        state.claudePromptHistory = []
        let chip = ClaudeContextRef(url: URL(fileURLWithPath: "/tmp/a.swift"), lineRange: nil, kind: .file)
        state.addClaudeContext(chip)
        state.sendClaudeMessage("Find the skills I have not used", fromComposer: false)
        #expect(state.claudePendingContexts == [chip])
        if case .user(let text, _, let contexts)? = state.claudeTimeline.last?.kind {
            #expect(text == "Find the skills I have not used")
            #expect(contexts.isEmpty)
        } else {
            Issue.record("no user message")
        }
        state.resetClaudeSession()
    }
}
