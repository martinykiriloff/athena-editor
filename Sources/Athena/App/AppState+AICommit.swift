// AppState+AICommit.swift
// Athena — Source Control ✨: Claude writes the commit message from the
// staged diff, with the user's own Claude account.
// Swift 6, strict concurrency.

import Foundation

@MainActor
extension AppState {

    /// Writes a commit message for what's staged into the message box.
    /// Clicking again while it works stops it.
    func generateCommitMessage() {
        if isGeneratingCommitMessage {
            commitMessageTask?.cancel()
            commitMessageTask = nil
            isGeneratingCommitMessage = false
            statusMessage = "Stopped writing the commit message"
            return
        }
        guard let root = workspace?.rootURL else { return }
        guard !gitStatus.staged.isEmpty else {
            statusMessage = "Stage changes first: the message is written from what's staged."
            return
        }
        isGeneratingCommitMessage = true
        statusMessage = "Claude is writing the commit message…"
        let git = gitService
        let cli = claudeCLICommandService
        let account = activeClaudeAccount
        let launch = claudeLaunchSettings
        commitMessageTask = Task { [weak self] in
            do {
                let diff = try await git.stagedDiff(at: root)
                guard !diff.isEmpty else { throw ClaudeCLICommandError.failed("Nothing is staged.") }
                let request = CommitMessagePrompt(diff: diff, recentSubjects: await git.recentSubjects(at: root))
                let answer = try await cli.ask(request.prompt, system: CommitMessagePrompt.system,
                                               input: request.input, in: root, account: account, launch: launch)
                guard !Task.isCancelled, let self else { return }
                let message = CommitMessagePrompt.cleaned(answer)
                guard !message.isEmpty else { throw ClaudeCLICommandError.failed("Claude's answer was empty.") }
                self.commitMessage = message
                self.statusMessage = request.wasCut
                    ? "Commit message written from the first part of a long diff — check it"
                    : "Commit message written by Claude"
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.statusMessage = "Couldn't write the commit message: " + Self.commitMessageErrorText(error)
            }
            self?.isGeneratingCommitMessage = false
            self?.commitMessageTask = nil
        }
    }

    nonisolated static func commitMessageErrorText(_ error: Error) -> String {
        switch error {
        case ClaudeCLICommandError.binaryNotFound: return "Claude Code isn't installed."
        case ClaudeCLICommandError.failed(let message): return message
        default: return error.localizedDescription
        }
    }
}
