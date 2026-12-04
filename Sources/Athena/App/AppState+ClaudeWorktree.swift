// AppState+ClaudeWorktree.swift
// Athena — "Claude: Create Worktree": a git worktree and a Claude tab that
// works in it, with the extension's "This session is in worktree" banner.
// Swift 6, strict concurrency.

import Foundation

extension AppState {

    func showClaudeWorktreeDialog() {
        claudeWorktreeError = nil
        claudeWorktreeDialogOpen = true
        showClaudePanel = true
    }

    /// Makes the worktree, then opens a tab whose CLI runs there.
    func createClaudeWorktree(named name: String) {
        guard let root = workspace?.rootURL else {
            claudeWorktreeError = "Not inside a git repository"
            return
        }
        claudeWorktreeCreating = true
        claudeWorktreeError = nil
        let service = claudeWorktreeService
        Task {
            defer { claudeWorktreeCreating = false }
            do {
                let path = try await service.create(name: name, from: root)
                claudeWorktreeDialogOpen = false
                openClaudeConversationTab(in: path)
            } catch let error as ClaudeWorktreeError {
                claudeWorktreeError = error.message
            } catch {
                claudeWorktreeError = "Failed to create worktree: \(error.localizedDescription)"
            }
        }
    }

    /// A new tab working in `directory`.
    @discardableResult
    func openClaudeConversationTab(in directory: URL) -> ClaudeConversation {
        let current = claudeActiveConversation
        let conversation = ClaudeConversation()
        conversation.claudeModel = current.claudeModel
        conversation.claudeModels = current.claudeModels
        conversation.claudePermissionMode = claudeInitialPermissionMode
        conversation.workingDirectory = directory
        claudeConversations.append(conversation)
        activeClaudeConversationId = conversation.id
        withClaudeConversation(conversation) { startClaudeSession() }
        return conversation
    }

    /// "Open worktree": the worktree becomes the workspace; this tab keeps
    /// running in it.
    func openClaudeWorktree() {
        guard let dir = claudeActiveConversation.workingDirectory else { return }
        Task { await openWorkspace(dir) }
    }
}
