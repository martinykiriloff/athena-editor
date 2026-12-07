// AppState+InlineEdit.swift
// Athena — ⌘K "Edit with Claude": ask for a change to the selection, see
// it as a diff, refine it, accept or reject it.
// Swift 6, strict concurrency.

import Foundation

@MainActor
extension AppState {

    /// The editor of `tabId` reported ⌘K with this selection: open the bar.
    /// A second ⌘K while an edit is open for the same tab keeps that edit.
    func beginInlineEdit(tabId: UUID, target: InlineEditTarget) {
        if let open = inlineEdit, open.tabId == tabId, open.phase != .asking || open.target == target {
            inlineEditFocusRequest += 1
            return
        }
        inlineEditTask?.cancel()
        inlineEditTask = nil
        inlineEdit = InlineEditSession(tabId: tabId, target: target)
        inlineEditFocusRequest += 1
    }

    /// Sends an instruction: the first one, or a follow-up refining the
    /// proposal. An empty instruction accepts a ready proposal.
    func submitInlineEdit(_ instruction: String) {
        guard var session = inlineEdit, !session.isWorking else { return }
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            if session.phase == .ready { acceptInlineEdit() }
            return
        }
        let request = InlineEditPrompt(target: session.target, instruction: text,
                                       current: session.current, earlier: session.instructions)
        session.phase = .working
        inlineEdit = session
        let sessionId = session.id
        let original = session.current
        let cli = claudeCLICommandService
        let root = workspace?.rootURL
        let account = activeClaudeAccount
        let launch = claudeLaunchSettings
        inlineEditTask?.cancel()
        inlineEditTask = Task { [weak self] in
            let outcome: Result<String, Error>
            do {
                let answer = try await cli.ask(request.prompt, system: InlineEditPrompt.system,
                                               input: request.input, model: "sonnet",
                                               in: root, account: account, launch: launch)
                outcome = .success(InlineEditPrompt.replacement(from: answer, replacing: original))
            } catch {
                outcome = .failure(error)
            }
            guard !Task.isCancelled, let self, var current = self.inlineEdit, current.id == sessionId else { return }
            switch outcome {
            case .success(let replacement):
                current.proposal = replacement
                current.instructions.append(text)
                current.phase = .ready
            case .failure(let error):
                current.phase = .failed(Self.commitMessageErrorText(error))
            }
            self.inlineEdit = current
            self.inlineEditTask = nil
        }
    }

    /// Stops a request in flight; an earlier proposal stays.
    func stopInlineEdit() {
        guard var session = inlineEdit, session.isWorking else { return }
        inlineEditTask?.cancel()
        inlineEditTask = nil
        session.phase = session.proposal == nil ? .asking : .ready
        inlineEdit = session
    }

    /// Puts the proposal into the editor as one undoable change.
    func acceptInlineEdit() {
        guard let session = inlineEdit, session.phase == .ready, let proposal = session.proposal else { return }
        inlineEditApplyResult = nil
        postEditorCommand(.applyInlineEdit(InlineEditApplication(
            tabId: session.tabId, location: session.target.location,
            expected: session.target.selectedText, preceding: session.target.precedingText,
            replacement: proposal)))
        // The editor answers synchronously through `inlineEditApplied`.
        switch inlineEditApplyResult {
        case true?:
            inlineEdit = nil
            statusMessage = "Applied Claude's edit — ⌘Z undoes it"
            postEditorCommand(.focusEditor)
        case false?:
            var failed = session
            failed.phase = .failed("The code changed where the edit was meant to go, so it wasn't applied.")
            inlineEdit = failed
        case nil:
            var failed = session
            failed.phase = .failed("The file's editor isn't open, so the edit wasn't applied.")
            inlineEdit = failed
        }
        inlineEditApplyResult = nil
    }

    /// The editor's answer to `applyInlineEdit`.
    func inlineEditApplied(_ applied: Bool) {
        inlineEditApplyResult = applied
    }

    /// Closes the bar, leaving the code as it is.
    func rejectInlineEdit() {
        inlineEditTask?.cancel()
        inlineEditTask = nil
        guard inlineEdit != nil else { return }
        inlineEdit = nil
        postEditorCommand(.focusEditor)
    }
}
