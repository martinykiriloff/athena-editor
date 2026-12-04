// ClaudeCustomizeTests.swift
// Athena — Hooks, Memory and Slash commands, as the CLI lists them.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude customize dialogs")
struct ClaudeCustomizeTests {

    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    /// `get_hooks_listing` as claude 2.1.336 answers it.
    @Test func readsHooks() throws {
        let listing = ClaudeHooksListing(json: try json(#"""
        {"events":[{"name":"PreToolUse","summary":"Before tool execution","supportsMatcher":true,"hookCount":1}],
         "hooks":[{"event":"PreToolUse","matcher":"Edit|Write","source":"userSettings","sourceLabel":"User settings (~/.claude/settings.json)","type":"command","displayText":"/x/hook.sh","commandText":"/x/hook.sh","contentLabel":"Command","editable":{"matcher":"Edit|Write","config":{"type":"command","command":"/x/hook.sh"}}}],
         "eventCatalog":[{"name":"PreToolUse","summary":"Before tool execution","supportsMatcher":true},{"name":"Stop","summary":"When Claude stops","supportsMatcher":false}],
         "policy":{"disabledByPolicy":false,"managedOnly":false,"pluginOnly":false,"allDisabled":false,"policyHookCount":0}}
        """#))
        #expect(listing.hooks.count == 1)
        #expect(listing.hooks[0].editable?["config"]?["command"]?.stringValue == "/x/hook.sh")
        #expect(listing.events.map(\.name) == ["PreToolUse", "Stop"])
        #expect(listing.events[1].supportsMatcher == false)
    }

    @Test func readsMemory() throws {
        let memory = ClaudeMemoryDialog(json: try json(#"""
        {"files":[{"kind":"user","path":"/u/CLAUDE.md","label":"User instructions","description":"Saved in ~/.claude/CLAUDE.md","exists":true},
                  {"kind":"project","path":"/p/CLAUDE.md","label":"Project instructions","description":"Saved in ./CLAUDE.md","exists":false}],
         "folders":[{"kind":"auto","path":"/u/memory/","label":"Open auto-memory folder","description":""}],
         "memories":[],"auto_memory":{"enabled":true,"toggleable":true,"status":"on"},
         "auto_dream":{"shown":false,"enabled":false,"toggleable":false,"status":"off","detail":"can't be turned on here"}}
        """#))
        #expect(memory.files.map(\.exists) == [true, false])
        #expect(memory.folders.first?.label == "Open auto-memory folder")
        #expect(memory.autoMemory.enabled && memory.autoMemory.toggleable)
        #expect(memory.autoDream.detail == "can't be turned on here")
    }

    @Test func skillStatesCycleWithTheExtensionsWords() throws {
        let skill = ClaudeSkill(json: try json(#"{"name":"anthropic-skills:aistro","display_name":"aistro","description":"Astrology","source":"claude.ai sync","tokens":280,"state":"on","advertised":true,"handles":{"unqualified_name":"aistro","aliases":["aistro"]}}"#))
        #expect(skill.displayName == "aistro")
        #expect(skill.handles?["unqualified_name"]?.stringValue == "aistro")
        #expect(ClaudeSkill.nextState(after: "on") == "name-only")
        #expect(ClaudeSkill.nextState(after: "off") == "on")
        #expect(ClaudeSkill.stateLabel("user-invocable-only") == "User only")
        #expect(ClaudeSkill.stateDetail("user-invocable-only") == "Yours to invoke; Claude does not see it")
    }

    @Test func menuOffersTheDialogs() {
        let labels = ClaudeCommandMenu.items(thinkingOn: true, focusViewOn: false, cliCommands: []).map(\.label)
        for label in ["Hooks", "Slash commands", "Memory", "Instructions"] { #expect(labels.contains(label), "\(label)") }
    }
}
