// AppState+ClaudeTabs.swift
// Athena — several Claude conversations at once, as the extension's tabs:
// open, switch, close, reopen, rename, mark unread.
// Swift 6, strict concurrency.

import Foundation

extension AppState {

    /// Opens a conversation in a new tab, with its own CLI process, and
    /// shows it. Resumes `sessionId` when given.
    @discardableResult
    func openClaudeConversationTab(resuming sessionId: String? = nil) -> ClaudeConversation {
        let current = claudeActiveConversation
        let conversation = ClaudeConversation()
        // A new tab starts like the one you're in: same model and mode
        // settings as a fresh session gets.
        conversation.claudeModel = current.claudeModel
        conversation.claudeModels = current.claudeModels
        conversation.claudePermissionMode = claudeInitialPermissionMode
        claudeConversations.append(conversation)
        activeClaudeConversationId = conversation.id
        withClaudeConversation(conversation) { startClaudeSession(resuming: sessionId) }
        return conversation
    }

    /// Shows a tab; its "finished while you were away" mark clears.
    func selectClaudeConversation(_ id: UUID) {
        guard let conversation = claudeConversations.first(where: { $0.id == id }) else { return }
        activeClaudeConversationId = id
        conversation.hasUnseenCompletion = false
    }

    /// Closes a tab and stops its CLI. The last tab is replaced by a fresh one.
    func closeClaudeConversation(_ id: UUID) {
        guard let index = claudeConversations.firstIndex(where: { $0.id == id }) else { return }
        let conversation = claudeConversations[index]
        if let sessionId = conversation.claudeLastSessionId, !conversation.claudeTimeline.isEmpty {
            claudeClosedSessionIds.append(sessionId)
            claudeLastClosedWasConversation = true
        }
        conversation.claudeEventTask?.cancel()
        conversation.claudeEventTask = nil
        conversation.claudeSessionGeneration += 1
        let service = conversation.service
        Task { await service.stop() }

        claudeConversations.remove(at: index)
        if claudeConversations.isEmpty {
            let fresh = ClaudeConversation()
            fresh.claudeModel = conversation.claudeModel
            fresh.claudeModels = conversation.claudeModels
            fresh.claudePermissionMode = claudeInitialPermissionMode
            claudeConversations = [fresh]
        }
        if activeClaudeConversationId == id {
            let next = claudeConversations[min(index, claudeConversations.count - 1)]
            selectClaudeConversation(next.id)
        }
    }

    /// ⌘⇧T after closing a Claude tab: that conversation again, resumed.
    func reopenClosedClaudeConversation() {
        guard let sessionId = claudeClosedSessionIds.popLast() else { return }
        claudeLastClosedWasConversation = !claudeClosedSessionIds.isEmpty
        showClaudePanel = true
        let conversation = openClaudeConversationTab(resuming: sessionId)
        conversation.claudeLastSessionId = sessionId
        Task {
            if !claudeRecentSessions.contains(where: { $0.id == sessionId }) { await loadClaudeRecentSessions(limit: 500) }
            guard let session = claudeRecentSessions.first(where: { $0.id == sessionId }) else { return }
            withClaudeConversation(conversation) { loadClaudeHistory(of: session) }
        }
    }

    /// Names a tab; saved as the session's title too (`rename_session`).
    func renameClaudeConversation(_ id: UUID, to title: String) {
        guard let conversation = claudeConversations.first(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        conversation.customTitle = trimmed.isEmpty ? nil : trimmed
        guard !trimmed.isEmpty, let sessionId = conversation.claudeLastSessionId else { return }
        let service = conversation.service
        Task { try? await service.renameSession(sessionId, title: trimmed) }
    }

    func markClaudeConversationUnread(_ id: UUID) {
        claudeConversations.first { $0.id == id }?.hasUnseenCompletion = true
    }

    /// Ends every conversation (another project opened): one fresh tab stays.
    func resetClaudeConversations() {
        for conversation in claudeConversations where conversation !== claudeActiveConversation {
            conversation.claudeEventTask?.cancel()
            conversation.claudeSessionGeneration += 1
            let service = conversation.service
            Task { await service.stop() }
        }
        claudeConversations = [claudeActiveConversation]
        claudeClosedSessionIds = []
        claudeLastClosedWasConversation = false
    }

    /// Something in any tab waits for you (the activity bar's blue dot).
    var claudeAnyNeedsInput: Bool { claudeConversations.contains { $0.needsInput } }
}

// MARK: - Restore after relaunch

extension AppState {

    /// Reopens the Claude tabs a snapshot held, each on its own session with
    /// its history. A tab whose turn was running starts at once and may
    /// continue that turn — at most twice per session until a turn
    /// completes, as the extension allows.
    func restoreClaudeTabs(_ tabs: [ClaudeTabState], activeIndex: Int?) async {
        guard claudeConversations.allSatisfy({ $0.claudeTimeline.isEmpty }) else { return }
        let savedReruns: [String: Int] = await settingsService.value(for: "claudeContinueReruns", default: [:])
        var reruns = savedReruns
        if claudeRecentSessions.isEmpty { await loadClaudeRecentSessions(limit: 500) }

        var restored: [ClaudeConversation] = []
        for (index, state) in tabs.enumerated() where !state.sessionId.isEmpty {
            let conversation: ClaudeConversation
            if index == 0, let first = claudeConversations.first {
                conversation = first
            } else {
                conversation = ClaudeConversation()
                conversation.claudeModel = claudeActiveConversation.claudeModel
                conversation.claudeModels = claudeActiveConversation.claudeModels
                conversation.claudePermissionMode = claudeInitialPermissionMode
                claudeConversations.append(conversation)
            }
            conversation.customTitle = state.customTitle
            conversation.claudeLastSessionId = state.sessionId
            conversation.claudeRestoredSessionId = state.sessionId
            if let dir = state.workingDirectory {
                guard FileManager.default.fileExists(atPath: dir) else { continue }
                conversation.workingDirectory = URL(fileURLWithPath: dir)
            }

            // Started first: a start supersedes a history load begun before it.
            let continuing = state.wasRunning && claudeContinueAfterReload && (reruns[state.sessionId] ?? 0) < 2
            if continuing { reruns[state.sessionId, default: 0] += 1 }
            if state.wasRunning {
                withClaudeConversation(conversation) {
                    startClaudeSession(resuming: state.sessionId, continuingInterruptedTurn: continuing)
                }
            }
            // A worktree tab's session isn't among the root's; its id and
            // folder are all the history load needs.
            let session = claudeRecentSessions.first { $0.id == state.sessionId }
                ?? state.workingDirectory.map { ClaudeStoredSession(id: state.sessionId, cwd: $0, title: state.customTitle ?? "",
                                                                    modifiedAt: .now) }
            if let session {
                withClaudeConversation(conversation) { loadClaudeHistory(of: session) }
            }
            restored.append(conversation)
        }
        if let activeIndex, restored.indices.contains(activeIndex) {
            activeClaudeConversationId = restored[activeIndex].id
        }
        if reruns != savedReruns { try? await settingsService.setValue(reruns, for: "claudeContinueReruns") }
    }

    /// A finished turn resets the session's rerun allowance.
    func claudeTurnCompleted(in sessionId: String) {
        let settings = settingsService
        Task {
            var reruns: [String: Int] = await settings.value(for: "claudeContinueReruns", default: [:])
            guard reruns.removeValue(forKey: sessionId) != nil else { return }
            try? await settings.setValue(reruns, for: "claudeContinueReruns")
        }
    }
}
