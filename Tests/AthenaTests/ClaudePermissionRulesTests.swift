// ClaudePermissionRulesTests.swift
// Athena — permission rules as list_permission_rules reports them.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude permission rules")
struct ClaudePermissionRulesTests {

    /// Shape from claude 2.1.336.
    @Test func readsRules() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"""
        {"state":{"rules":[
          {"behavior":"allow","source":"userSettings","rule":"Bash(npm test)","description":{"prefix":"The Bash command ","emphasis":"npm test"},"editability":"persistent"},
          {"behavior":"deny","source":"policySettings","rule":"WebFetch","editability":"readonly"}
        ],"workspaceDirectories":["/w"],"originalCwd":"/w","managedOnly":false}}
        """#.utf8))
        let rules = ClaudePermissionRules(json: json)
        #expect(rules.rules.count == 2)
        #expect(rules.rules[0].isEditable)
        #expect(rules.rules[0].prefix == "The Bash command ")
        #expect(rules.rules[0].sourceLabel == "User")
        #expect(rules.rules[1].readOnlyReason == "Managed by enterprise settings.")
        #expect(rules.workspaceDirectories == ["/w"])
    }

    @Test @MainActor func menuOffersPermissions() {
        let items = ClaudeCommandMenu.items(thinkingOn: true, focusViewOn: false, cliCommands: [])
        #expect(items.contains { $0.label == "Permissions" && $0.detail == "View and edit permission rules" })
    }

    /// CLIs Athena starts never think they run inside another session.
    @Test func childEnvironmentDropsParentSession() {
        let env = ClaudeAgentService.withoutParentSession(
            ["CLAUDECODE": "1", "CLAUDE_CODE_CHILD_SESSION": "1", "TRACEPARENT": "x", "TRACESTATE": "y",
             "CLAUDE_CONFIG_DIR": "/c", "PATH": "/bin"])
        #expect(env == ["CLAUDE_CONFIG_DIR": "/c", "PATH": "/bin"])
    }
}
