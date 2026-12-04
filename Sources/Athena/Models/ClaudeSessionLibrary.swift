// ClaudeSessionLibrary.swift
// Athena — what the session manager remembers about past conversations:
// groups, archived and unread sessions. Pure; persisted by
// ClaudeSessionLibraryService.
// Swift 6, strict concurrency.

import Foundation

struct ClaudeSessionLibrary: Codable, Sendable, Equatable {
    struct Group: Codable, Sendable, Equatable, Identifiable {
        let id: UUID
        var name: String
        var sessionIds: [String]
    }

    var groups: [Group] = []
    /// Session id → when it was archived.
    var archived: [String: Date] = [:]
    var unread: Set<String> = []

    // MARK: Groups

    /// "New group from session": a group holding it, named after it.
    @discardableResult
    mutating func newGroup(named name: String, with sessionId: String? = nil) -> UUID {
        let id = UUID()
        if let sessionId { removeFromGroups(sessionId) }
        groups.append(Group(id: id, name: name, sessionIds: sessionId.map { [$0] } ?? []))
        return id
    }

    mutating func renameGroup(_ id: UUID, to name: String) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[index].name = name
    }

    /// Its sessions stay, ungrouped.
    mutating func deleteGroup(_ id: UUID) {
        groups.removeAll { $0.id == id }
    }

    /// A session lives in one group at most.
    mutating func add(_ sessionId: String, to groupId: UUID) {
        removeFromGroups(sessionId)
        guard let index = groups.firstIndex(where: { $0.id == groupId }) else { return }
        groups[index].sessionIds.append(sessionId)
    }

    mutating func removeFromGroups(_ sessionId: String) {
        for index in groups.indices { groups[index].sessionIds.removeAll { $0 == sessionId } }
    }

    func group(of sessionId: String) -> Group? {
        groups.first { $0.sessionIds.contains(sessionId) }
    }

    // MARK: Archive and unread

    mutating func archive(_ sessionId: String, at date: Date = .now) { archived[sessionId] = date }
    mutating func unarchive(_ sessionId: String) { archived[sessionId] = nil }
    func isArchived(_ sessionId: String) -> Bool { archived[sessionId] != nil }

    /// The extension's rule: archive after `days` without activity, but
    /// never a session that's open, running, waiting for input or unread.
    mutating func autoArchive(_ sessions: [ClaudeStoredSession], afterDays days: Int,
                              keeping open: Set<String>, now: Date = .now) {
        guard days > 0 else { return }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        for session in sessions where session.modifiedAt < cutoff
            && !open.contains(session.id) && !unread.contains(session.id) && archived[session.id] == nil {
            archived[session.id] = now
        }
    }
}

/// How a session is doing, for its dot and the status filter.
enum ClaudeSessionStatus: String, CaseIterable, Sendable, Identifiable {
    case running, needsInput, unread, idle, archived
    var id: String { rawValue }

    var label: String {
        switch self {
        case .running:    return "Running"
        case .needsInput: return "Needs input"
        case .unread:     return "Unread"
        case .idle:       return "Idle"
        case .archived:   return "Archived"
        }
    }
}
