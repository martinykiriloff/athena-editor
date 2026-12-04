// ClaudeInfoTests.swift
// Athena — Status and Account & usage, parsed from the CLI's replies.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude status and usage")
struct ClaudeInfoTests {

    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    /// `get_status` as claude 2.1.336 answers it.
    @Test func parsesStatusSections() throws {
        let reply = try json(#"{"sections":[{"title":"Session","rows":[{"label":"Version","value":"2.1.336"},{"label":"Session ID","value":"5785b5a5"}]},{"title":"Environment","rows":[{"label":"Model","value":"claude-opus-5-5"}]}]}"#)
        let sections = ClaudeStatusSection.sections(from: reply)
        #expect(sections.map(\.title) == ["Session", "Environment"])
        #expect(sections[0].rows.map(\.label) == ["Version", "Session ID"])
        #expect(sections[1].rows.first?.value == "claude-opus-5-5")
    }

    /// `get_usage` as claude 2.1.336 answers it for a Max plan.
    @Test func parsesPlanLimits() throws {
        let reply = try json(#"{"session":{"total_cost_usd":0,"total_api_duration_ms":0,"total_duration_ms":1353,"total_lines_added":0,"total_lines_removed":0,"model_usage":{}},"subscription_type":"max","rate_limits_available":true,"rate_limits":{"five_hour":{"utilization":9,"resets_at":"2026-12-04T18:40:00.014516+00:00"},"seven_day":{"utilization":17,"resets_at":"2026-12-07T07:00:00.014539+00:00"},"seven_day_sonnet":null,"model_scoped":[{"display_name":"Opus","utilization":40,"resets_at":"2026-12-07T07:00:00Z"}]}}"#)
        let usage = ClaudeUsage(json: reply)
        #expect(usage.rateLimitsAvailable)
        #expect(usage.windows.map(\.label) == ["Session (5hr)", "Weekly (7 day)", "Weekly Opus"])
        #expect(usage.windows.map(\.utilization) == [9, 17, 40])
        #expect(usage.windows[0].resetsAt != nil)
        #expect(usage.session?.durationMs == 1353)
    }

    @Test func resetWording() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(ClaudeUsage.resetText(now.addingTimeInterval(20), now: now) == "soon")
        #expect(ClaudeUsage.resetText(now.addingTimeInterval(34 * 60), now: now) == "in 34m")
        #expect(ClaudeUsage.resetText(now.addingTimeInterval(5 * 3600 + 60), now: now) == "in 5h")
        #expect(ClaudeUsage.resetText(now.addingTimeInterval(50 * 3600), now: now) == "in 2d")
    }

    @Test @MainActor func usageLinkAndAuthLabel() {
        #expect(AppState.claudeUsageURL(subscription: "max").absoluteString == "https://claude.ai/settings/usage")
        #expect(AppState.claudeUsageURL(subscription: "team").absoluteString == "https://claude.ai/admin-settings/usage")
        let state = AppState()
        var info = ClaudeSessionInfo()
        info.apiKeySource = "none"
        state.claudeSessionInfo = info
        #expect(state.claudeAuthMethodLabel == "Claude AI")
        info.apiKeySource = "ANTHROPIC_API_KEY"
        state.claudeSessionInfo = info
        #expect(state.claudeAuthMethodLabel == "API Key")
    }

    @Test @MainActor func menuOffersStatusAndUsage() {
        let labels = ClaudeCommandMenu.items(thinkingOn: true, focusViewOn: false, cliCommands: []).map(\.label)
        #expect(labels.contains("Status"))
        #expect(labels.contains("Account & usage…"))
        let state = AppState()
        state.claudeEventTask = Task {}
        state.performClaudeMenuAction(.status)
        #expect(state.claudeInfoDialog == .status)
    }
}
