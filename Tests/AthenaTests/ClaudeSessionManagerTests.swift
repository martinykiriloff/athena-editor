// ClaudeSessionManagerTests.swift
// Athena — the session manager: groups, archive, unread, status, filter.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude session manager")
@MainActor
struct ClaudeSessionManagerTests {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ id: String, _ title: String, daysAgo: Double) -> ClaudeStoredSession {
        ClaudeStoredSession(id: id, cwd: "/w", title: title, modifiedAt: now.addingTimeInterval(-daysAgo * 86_400))
    }

    @Test func groupsHoldEachSessionOnce() {
        var library = ClaudeSessionLibrary()
        let a = library.newGroup(named: "Checkout", with: "s1")
        let b = library.newGroup(named: "Release")
        library.add("s1", to: b)
        #expect(library.group(of: "s1")?.id == b, "moving a session takes it out of its old group")
        #expect(library.groups.first { $0.id == a }?.sessionIds.isEmpty == true)
        library.renameGroup(b, to: "Release 1.2")
        #expect(library.group(of: "s1")?.name == "Release 1.2")
        library.deleteGroup(b)
        #expect(library.group(of: "s1") == nil, "its sessions stay, ungrouped")
    }

    /// Inactive past the limit → archived, unless open or unread.
    @Test func autoArchiveSparesOpenAndUnread() {
        var library = ClaudeSessionLibrary()
        library.unread = ["unread"]
        let sessions = [session("old", "Old", daysAgo: 30), session("open", "Open", daysAgo: 30),
                        session("unread", "Unread", daysAgo: 30), session("recent", "Recent", daysAgo: 2)]
        library.autoArchive(sessions, afterDays: 14, keeping: ["open"], now: now)
        #expect(Set(library.archived.keys) == ["old"])
        var off = ClaudeSessionLibrary()
        off.autoArchive(sessions, afterDays: 0, keeping: [], now: now)
        #expect(off.archived.isEmpty, "0 days turns it off")
    }

    @Test func statusAndFilter() {
        let state = AppState()
        state.claudeEventTask = Task {}
        state.claudeRecentSessions = [session("s1", "Fix checkout", daysAgo: 1), session("s2", "Dark mode", daysAgo: 1),
                                      session("s3", "Old thing", daysAgo: 40)]
        state.claudeSessionLibrary.archive("s3")
        state.claudeSessionLibrary.unread = ["s2"]
        state.claudeLastSessionId = "s1"
        state.claudeIsStreaming = true

        #expect(state.claudeStatus(of: state.claudeRecentSessions[0]) == .running)
        #expect(state.claudeStatus(of: state.claudeRecentSessions[1]) == .unread)
        #expect(state.claudeStatus(of: state.claudeRecentSessions[2]) == .archived)
        #expect(state.claudeVisibleSessions(search: "", status: nil).map(\.id) == ["s1", "s2"], "archived hidden by default")
        #expect(state.claudeVisibleSessions(search: "", status: .archived).map(\.id) == ["s3"])
        #expect(state.claudeVisibleSessions(search: "dark", status: nil).map(\.id) == ["s2"])
    }

    /// A session already open in a tab switches to it instead of resuming again.
    @Test func openingAnOpenSessionSwitchesToItsTab() {
        let state = AppState()
        state.claudeEventTask = Task {}
        let first = state.claudeActiveConversation
        first.claudeLastSessionId = "s1"
        let second = ClaudeConversation()
        second.claudeEventTask = Task {}
        state.claudeConversations.append(second)
        state.activeClaudeConversationId = second.id
        state.claudeSessionLibrary.unread = ["s1"]
        state.openClaudeStoredSession(session("s1", "Fix", daysAgo: 1))
        #expect(state.claudeActiveConversation === first)
        #expect(state.claudeConversations.count == 2)
        #expect(!state.claudeSessionLibrary.unread.contains("s1"), "opening marks it read")
    }

    @Test func libraryPersists() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "athena-sessions-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let service = ClaudeSessionLibraryService(file: file)
        var library = ClaudeSessionLibrary()
        library.newGroup(named: "G", with: "s1")
        library.archive("s2", at: now)
        try await service.save(library)
        #expect(await service.load() == library)
    }
}
