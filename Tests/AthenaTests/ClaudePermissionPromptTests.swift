// ClaudePermissionPromptTests.swift
// Athena — the permission card's wording and what its answers send, against the extension 2.1.332.
// Swift 6, strict concurrency.

import Foundation
import Testing
@testable import Athena

@Suite("Claude permission prompt")
struct ClaudePermissionPromptTests {

    private func json(_ text: String) -> JSONValue {
        try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private func request(_ tool: String, _ input: String, suggestions: String = "[]", reason: String? = nil) -> ClaudePermissionRequest {
        ClaudePermissionRequest(
            id: "r", toolUseId: "t", toolName: tool, displayName: tool, input: json(input), reason: reason,
            suggestions: (json(suggestions).arrayValue ?? []).enumerated().map {
                ClaudePermissionSuggestion(id: $0.offset, label: "", raw: $0.element)
            }
        )
    }

    private func label(_ parts: [ClaudeSaveLabelPart], _ destination: ClaudePermissionDestination = .localSettings) -> String {
        parts.map {
            switch $0 {
            case .text(let text): return text
            case .grant(let label, _): return label
            case .destination: return destination.label
            }
        }.joined()
    }

    @Test func titlesPerTool() {
        #expect(ClaudePermissionPrompt(request: request("Bash", #"{"command":"npm test"}"#)).title == "Allow this bash command?")
        #expect(ClaudePermissionPrompt(request: request("PowerShell", #"{"command":"dir"}"#)).title == "Allow this PowerShell command?")
        #expect(ClaudePermissionPrompt(request: request("Edit", #"{"file_path":"/a/math.js"}"#)).title == "Make this edit to math.js?")
        #expect(ClaudePermissionPrompt(request: request("Write", #"{"file_path":"/a/notes.md"}"#)).title == "Allow write to notes.md?")
        #expect(ClaudePermissionPrompt(request: request("Read", #"{"file_path":"/a/b.txt"}"#)).title == "Allow reading from b.txt?")
        #expect(ClaudePermissionPrompt(request: request("Glob", #"{"pattern":"*"}"#)).title == "Allow this glob command")
        #expect(ClaudePermissionPrompt(request: request("Grep", #"{"pattern":"x","path":"src"}"#)).title == "Allow grep in src?")
        #expect(ClaudePermissionPrompt(request: request("WebFetch", #"{"url":"https://e.com"}"#)).title == "Allow fetching this URL?")
        #expect(ClaudePermissionPrompt(request: request("WebSearch", #"{"query":"swift"}"#)).title == "Allow searching for this query?")
        #expect(ClaudePermissionPrompt(request: request("Skill", #"{"skill":"/deploy"}"#)).title == "Use skill /deploy?")
        let other = ClaudePermissionPrompt(request: request("mcp__x__y", #"{"a":1}"#))
        #expect(other.title == "Do you want to proceed with mcp__x__y?")
        #expect(other.showsDetails)
    }

    @Test func bashShowsCommandAndDescription() {
        let prompt = ClaudePermissionPrompt(request: request("Bash", #"{"command":"npm test -- --watch=false","description":"Run the test suite"}"#))
        #expect(prompt.inputs == ["npm test -- --watch=false"])
        #expect(prompt.descriptions == ["Run the test suite"])
        #expect(prompt.editsCommand)
    }

    @Test func saveOptionWording() {
        let rule = request("Bash", "{}", suggestions: #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"npm test:*"}],"behavior":"allow","destination":"localSettings"}]"#)
        #expect(label(rule.saveLabel) == "Yes, allow npm test for this project (just you)")

        let two = request("Bash", "{}", suggestions: #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"ls:*"},{"toolName":"Bash","ruleContent":"a very long rule content here"}],"behavior":"allow","destination":"localSettings"}]"#)
        #expect(label(two.saveLabel, .session) == "Yes, allow ls and a very long rule … for this session")

        let three = request("Bash", "{}", suggestions: #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"a:*"},{"toolName":"Bash","ruleContent":"b:*"},{"toolName":"Read"}],"behavior":"allow","destination":"userSettings"}]"#)
        #expect(label(three.saveLabel, .userSettings) == "Yes, allow a and 2 more for all projects")

        let mode = request("Edit", "{}", suggestions: #"[{"type":"setMode","mode":"acceptEdits","destination":"session"}]"#)
        #expect(label(mode.saveLabel) == "Yes, allow all edits this session")
        #expect(!mode.saveLabel.contains(.destination))

        let directory = request("Read", "{}", suggestions: #"[{"type":"addDirectories","directories":["/Users/me/other"],"destination":"session"}]"#)
        #expect(label(directory.saveLabel, .session) == "Yes, allow access to other/ for this session")

        #expect(label(request("Bash", "{}").saveLabel) == "Yes, and don't ask again")
    }

    @Test func savedSuggestionsTakeTheChosenDestination() {
        let both = request("Bash", "{}", suggestions: #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"ls:*"}],"behavior":"allow","destination":"localSettings"},{"type":"setMode","mode":"acceptEdits","destination":"session"}]"#)
        let saved = both.savedSuggestions(destination: .userSettings)
        // A mode change is dropped when there are rules to save.
        #expect(saved.count == 1)
        #expect(saved[0].raw["destination"]?.stringValue == "userSettings")

        let mode = request("Edit", "{}", suggestions: #"[{"type":"setMode","mode":"acceptEdits","destination":"session"}]"#)
        #expect(mode.savedSuggestions(destination: .projectSettings)[0].raw["destination"]?.stringValue == "session")
    }

    @Test func destinationCycleAndDefault() {
        #expect(ClaudePermissionDestination.localSettings.stepped(1) == .userSettings)
        #expect(ClaudePermissionDestination.session.stepped(1) == .localSettings)
        #expect(ClaudePermissionDestination.localSettings.stepped(-1) == .session)
        let suggested = request("Bash", "{}", suggestions: #"[{"type":"addRules","rules":[],"destination":"localSettings"},{"type":"addRules","rules":[],"destination":"projectSettings"}]"#)
        #expect(ClaudePermissionDestination.initial(stored: nil, suggestions: suggested.suggestions) == .projectSettings)
        #expect(ClaudePermissionDestination.initial(stored: "userSettings", suggestions: suggested.suggestions) == .userSettings)
        #expect(ClaudePermissionDestination.initial(stored: "bogus", suggestions: []) == .session)
    }

    @Test func denialTexts() {
        #expect(ClaudePermissionDecision.denied(saying: "  ") == .deny(message: nil))
        #expect(ClaudePermissionDecision.denied(saying: "use yarn") == .deny(message: ClaudePermissionDecision.rejectedPrefix + " use yarn"))
    }
}
