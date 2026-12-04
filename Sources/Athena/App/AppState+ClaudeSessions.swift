// AppState+ClaudeSessions.swift
// Athena — the session manager: every conversation of this project, with
// status, search, status filter, groups, archive and unread marks.
// Swift 6, strict concurrency.

import Foundation

extension AppState {

    /// Opens the manager: reloads the sessions and the library, and
    /// archives the inactive ones (`archiveInactiveSessions`).
    func openClaudeSessionManager() {
        claudeSessionManagerOpen = true
        Task {
            await loadClaudeRecentSessions(limit: 500)
            var library = await claudeSessionLibraryService.load()
            library.autoArchive(claudeRecentSessions, afterDays: claudeArchiveInactiveDays, keeping: claudeOpenSessionIds)
            claudeSessionLibrary = library
            persistClaudeSessionLibrary()
        }
    }

    /// Sessions open in a tab.
    var claudeOpenSessionIds: Set<String> {
        Set(claudeConversations.compactMap(\.claudeLastSessionId))
    }

    func claudeConversation(forSession id: String) -> ClaudeConversation? {
        claudeConversations.first { $0.claudeLastSessionId == id }
    }

    func claudeStatus(of session: ClaudeStoredSession) -> ClaudeSessionStatus {
        if let conversation = claudeConversation(forSession: session.id) {
            if conversation.needsInput { return .needsInput }
            if conversation.claudeIsStreaming { return .running }
            if conversation.hasUnseenCompletion { return .unread }
        }
        if claudeSessionLibrary.unread.contains(session.id) { return .unread }
        if claudeSessionLibrary.isArchived(session.id) { return .archived }
        return .idle
    }

    /// Shows a session: its tab if open, otherwise resumed. Marks it read.
    func openClaudeStoredSession(_ session: ClaudeStoredSession) {
        claudeSessionLibrary.unread.remove(session.id)
        persistClaudeSessionLibrary()
        claudeSessionManagerOpen = false
        if let conversation = claudeConversation(forSession: session.id) {
            selectClaudeConversation(conversation.id)
        } else {
            resumeClaudeSession(session)
        }
    }

    func setClaudeSession(_ id: String, unread: Bool) {
        if unread { claudeSessionLibrary.unread.insert(id) } else { claudeSessionLibrary.unread.remove(id) }
        claudeConversation(forSession: id)?.hasUnseenCompletion = unread
        persistClaudeSessionLibrary()
    }

    func setClaudeSession(_ id: String, archived: Bool) {
        if archived { claudeSessionLibrary.archive(id) } else { claudeSessionLibrary.unarchive(id) }
        persistClaudeSessionLibrary()
    }

    func editClaudeSessionLibrary(_ change: (inout ClaudeSessionLibrary) -> Void) {
        change(&claudeSessionLibrary)
        persistClaudeSessionLibrary()
    }

    func persistClaudeSessionLibrary() {
        let library = claudeSessionLibrary
        let service = claudeSessionLibraryService
        Task { try? await service.save(library) }
    }

    /// The manager's list: search and status filter applied, archived ones
    /// only when that's the filter.
    func claudeVisibleSessions(search: String, status: ClaudeSessionStatus?) -> [ClaudeStoredSession] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        return claudeRecentSessions.filter { session in
            let current = claudeStatus(of: session)
            if let status { guard current == status else { return false } }
            else if current == .archived { return false }
            return needle.isEmpty || session.displayTitle.lowercased().contains(needle)
        }
    }
}
