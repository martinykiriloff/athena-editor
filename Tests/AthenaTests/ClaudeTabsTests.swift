// ClaudeTabsTests.swift
// Athena — several Claude conversations at once.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude conversation tabs")
@MainActor
struct ClaudeTabsTests {

    /// A state whose tabs won't launch the CLI (no workspace binary needed:
    /// the services are never started in these tests).
    private func makeState() -> AppState {
        let state = AppState()
        state.claudeEventTask = Task {}
        return state
    }

    /// Adds a tab without starting its CLI.
    private func addTab(_ state: AppState) -> ClaudeConversation {
        let conversation = ClaudeConversation()
        conversation.claudeEventTask = Task {}
        state.claudeConversations.append(conversation)
        state.activeClaudeConversationId = conversation.id
        return conversation
    }

    @Test func eachTabHasItsOwnConversationAndProcess() {
        let state = makeState()
        let first = state.claudeActiveConversation
        state.claudeTimeline = [.init(id: "a", kind: .user(text: "first", attachments: [], contexts: []))]
        let second = addTab(state)
        #expect(state.claudeTimeline.isEmpty, "the new tab starts empty")
        #expect(first.service !== second.service)
        #expect(first.title == "first")
        #expect(second.title == "New conversation")
        state.selectClaudeConversation(first.id)
        #expect(state.claudeTimeline.count == 1)
    }

    /// A background tab's events land in that tab, not the one on screen.
    @Test func backgroundEventsStayInTheirTab() {
        let state = makeState()
        let background = state.claudeActiveConversation
        let visible = addTab(state)
        state.withClaudeConversation(background) {
            state.apply(.textUpdated(blockId: "m#0", text: "from the background", parentToolUseId: nil))
        }
        #expect(visible.claudeTimeline.isEmpty)
        #expect(background.claudeTimeline.count == 1)
    }

    /// A turn finishing out of sight marks its tab; looking clears it.
    @Test func finishingInTheBackgroundMarksTheTab() {
        let state = makeState()
        let background = state.claudeActiveConversation
        let visible = addTab(state)
        state.withClaudeConversation(background) { state.apply(.turnResult(ClaudeTurnResult())) }
        #expect(background.hasUnseenCompletion)
        #expect(!visible.hasUnseenCompletion)
        state.selectClaudeConversation(background.id)
        #expect(!background.hasUnseenCompletion)
    }

    @Test func closingPicksANeighbourAndRemembersTheSession() {
        let state = makeState()
        let first = state.claudeActiveConversation
        let second = addTab(state)
        second.claudeLastSessionId = "11111111-1111-1111-1111-111111111111"
        second.claudeTimeline = [.init(id: "u", kind: .user(text: "hi", attachments: [], contexts: []))]
        state.closeClaudeConversation(second.id)
        #expect(state.claudeConversations.map(\.id) == [first.id])
        #expect(state.claudeActiveConversation === first)
        #expect(state.claudeClosedSessionIds == ["11111111-1111-1111-1111-111111111111"])
        #expect(state.claudeLastClosedWasConversation, "⌘⇧T reopens it")
        state.closeTab(UUID())
        #expect(!state.claudeLastClosedWasConversation, "closing an editor tab takes ⌘⇧T back")
    }

    @Test func closingTheLastTabLeavesAFreshOne() {
        let state = makeState()
        let only = state.claudeActiveConversation
        state.closeClaudeConversation(only.id)
        #expect(state.claudeConversations.count == 1)
        #expect(state.claudeActiveConversation !== only)
    }

    @Test func renameAndMarkUnread() {
        let state = makeState()
        let tab = state.claudeActiveConversation
        state.renameClaudeConversation(tab.id, to: "  Checkout bug ")
        #expect(tab.title == "Checkout bug")
        state.markClaudeConversationUnread(tab.id)
        #expect(tab.hasUnseenCompletion)
    }

    @Test func anyTabWaitingLightsTheActivityBar() {
        let state = makeState()
        let background = state.claudeActiveConversation
        _ = addTab(state)
        #expect(!state.claudeAnyNeedsInput)
        background.claudePendingPermissions = [ClaudePermissionRequest(
            id: "r", toolUseId: nil, toolName: "Bash", displayName: "Bash", input: .object([:]), reason: nil, suggestions: [])]
        #expect(state.claudeAnyNeedsInput)
    }

    @Test func menuSeparatesClearFromNew() {
        let state = makeState()
        state.claudeTimeline = [.init(id: "u", kind: .user(text: "hi", attachments: [], contexts: []))]
        state.performClaudeMenuAction(.clearConversation)
        #expect(state.claudeConversations.count == 1)
        #expect(state.claudeTimeline.isEmpty)
    }
}
