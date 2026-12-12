// ClaudeChromeTests.swift
// Athena — Claude in Chrome: the dialog read as claude 2.1.337 sends it,
// the extension's words for each state, and where it shows in the menu.
// Swift 6, strict concurrency.

import Foundation
import Testing
@testable import Athena

@Suite("Claude in Chrome")
struct ClaudeChromeTests {

    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    /// A live `get_chrome_dialog` answer.
    @Test func readsTheDialog() throws {
        let dialog = ClaudeChromeDialog(json: try json(#"""
        {"allowed":true,"subscriber":true,"wsl":false,"installed":true,"connected":false,"enabled_by_default":true,
         "at_startup":true,"urls":{"install":"https://claude.ai/chrome","reconnect":"https://clau.de/chrome/reconnect",
         "permissions":"https://clau.de/chrome/permissions"}}
        """#))
        #expect(dialog.installed && !dialog.connected && dialog.enabledByDefault && dialog.atStartup)
        #expect(dialog.pairedBrowser == nil)
        #expect(dialog.installURL?.absoluteString == "https://claude.ai/chrome")
        #expect(dialog.reconnectURL?.absoluteString == "https://clau.de/chrome/reconnect")
        #expect(dialog.unavailableReason == nil)
    }

    @Test func whyItCantBeUsed() throws {
        #expect(ClaudeChromeDialog(json: try json(#"{"allowed":false,"subscriber":true}"#)).unavailableReason
            == "Claude in Chrome is turned off by your organization.")
        #expect(ClaudeChromeDialog(json: try json(#"{"allowed":true,"wsl":true,"subscriber":true}"#)).unavailableReason
            == "Claude in Chrome is not supported in WSL at this time.")
        #expect(ClaudeChromeDialog(json: try json(#"{"allowed":true,"subscriber":false}"#)).unavailableReason
            == "Claude in Chrome requires a claude.ai subscription.")
    }

    @Test func onlyWebLinksAreOpened() throws {
        let dialog = ClaudeChromeDialog(json: try json(#"{"urls":{"install":"file:///etc/passwd","reconnect":"javascript:x"}}"#))
        #expect(dialog.installURL == nil && dialog.reconnectURL == nil)
    }

    @Test func cloudSessionsAreExplained() {
        #expect(ClaudeChromeDialog.errorText("get_chrome_browsers is not available in a cloud-hosted session")
            == "Claude in Chrome can't be set up from here while this session runs in the cloud.")
        #expect(ClaudeChromeDialog.errorText("Claude in Chrome is not connected in this session")
            == "Claude in Chrome is not connected in this session")
    }

    @Test func browsers() throws {
        let list = ClaudeChromeBrowser.list(try json(#"""
        {"browsers":[{"device_id":"d1","name":"Work Chrome","os_platform":"macOS","current":true},
                     {"device_id":"d2","name":"Home","current":false},{"name":"no id"}]}
        """#))
        #expect(list.map(\.deviceId) == ["d1", "d2"])
        #expect(list[0].current && !list[1].current)
        #expect(list[1].osPlatform == nil)
        #expect(ClaudeChromeBrowser.heading(for: []).hasPrefix("No browsers are connected."))
        #expect(ClaudeChromeBrowser.heading(for: [list[0]]) == "One browser is connected:")
        #expect(ClaudeChromeBrowser.heading(for: list) == "Choose which browser to use (2 connected):")
    }

    @Test func menuEntryOnlyWithAClaudeAISignIn() {
        func labels(_ available: Bool) -> [String] {
            ClaudeCommandMenu.items(thinkingOn: false, focusViewOn: false, cliCommands: [], chromeAvailable: available).map(\.label)
        }
        #expect(!labels(false).contains("Claude in Chrome"))
        let shown = labels(true)
        let chrome = try? #require(shown.firstIndex(of: "Claude in Chrome"))
        // Last in Customize, as in the extension.
        #expect(chrome == shown.firstIndex(of: "Open Claude in Terminal").map { $0 + 1 })
    }

    @Test func browserMentions() {
        #expect(ClaudeChromeDialog.mentionsBrowser("@browser open the staging site"))
        #expect(ClaudeChromeDialog.mentionsBrowser("check it in @browser"))
        #expect(!ClaudeChromeDialog.mentionsBrowser("@browser:12:3:https://x"))
        #expect(!ClaudeChromeDialog.mentionsBrowser("@browsers are fun"))
        #expect(!ClaudeChromeDialog.mentionsBrowser("no mention"))
    }

    /// A prompt with @browser carries the browser instruction; others don't.
    /// (No CLI runs here, so nothing reaches a real browser.)
    @MainActor @Test func browserPromptCarriesTheInstruction() {
        let state = AppState()
        state.claudeEventTask = Task {}
        state.claudeChromeAutoConnect = false
        state.claudePromptHistory = []
        state.claudeTimeline = [.init(id: "n", kind: .notice(text: "x", level: .info))]
        state.sendClaudeMessage("@browser open the staging site")
        #expect(state.claudeAwaitingReplay.last?.payload.hasPrefix("<browser_instruction>") == true)
        state.claudeIsStreaming = false
        state.sendClaudeMessage("plain prompt")
        #expect(state.claudeAwaitingReplay.last?.payload.contains("browser_instruction") == false)
        state.resetClaudeSession()
    }
}
