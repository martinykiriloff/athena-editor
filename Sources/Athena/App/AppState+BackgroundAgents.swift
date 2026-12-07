// AppState+BackgroundAgents.swift
// Athena — background agents: start one on a task (a worktree, a branch and
// a Claude tab that works there without taking focus), follow it, review
// what it changed, then commit, merge, push with a pull request, or discard.
// Swift 6, strict concurrency.

import AppKit
import Foundation

@MainActor
extension AppState {

    // MARK: - Start

    func showBackgroundAgentDialog() {
        backgroundAgentError = nil
        backgroundAgentDialogOpen = true
        showClaudePanel = true
    }

    func showBackgroundAgents() {
        backgroundAgentsOpen = true
        showClaudePanel = true
        Task { await loadBackgroundAgents() }
    }

    /// The permission modes an agent can start in.
    var backgroundAgentModes: [ClaudePermissionMode] {
        var modes: [ClaudePermissionMode] = [.acceptEdits, .auto, .normal]
        if claudeAllowBypassPermissions { modes.append(.bypassPermissions) }
        return modes
    }

    /// Makes the agent's worktree and branch, records it, and starts its
    /// Claude tab on the task — in the background: the tab you're in stays.
    func startBackgroundAgent(task: String, mode: ClaudePermissionMode) {
        let task = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty, !backgroundAgentStarting else { return }
        guard let root = workspace?.rootURL else {
            backgroundAgentError = "Open a folder first."
            return
        }
        backgroundAgentStarting = true
        backgroundAgentError = nil
        let worktrees = claudeWorktreeService
        let agents = backgroundAgentService
        Task {
            defer { backgroundAgentStarting = false }
            do {
                guard let repository = await agents.repositoryRoot(of: root) else { throw BackgroundAgentError.notARepository }
                let name = BackgroundAgentText.name(for: task)
                let worktree = try await worktrees.create(name: name, from: repository)
                let record = BackgroundAgentRecord(
                    name: name, task: task, branch: "worktree-\(name)", worktree: worktree, repository: repository,
                    baseCommit: try await agents.headCommit(at: worktree), startedAt: .now,
                    permissionMode: mode.rawValue, sessionId: nil, outcome: nil)
                try await agents.save(record)
                backgroundAgents.append(record)
                launchBackgroundAgentTab(record, mode: mode, firstMessage: BackgroundAgentText.firstMessage(task: task, branch: record.branch))
                backgroundAgentDialogOpen = false
                backgroundAgentsOpen = true
                statusMessage = "Background agent started on \(record.branch)"
            } catch let error as ClaudeWorktreeError {
                backgroundAgentError = error.message
            } catch let error as BackgroundAgentError {
                backgroundAgentError = error.message
            } catch {
                backgroundAgentError = error.localizedDescription
            }
        }
    }

    /// A Claude tab working in the agent's worktree, not selected. Sends
    /// `firstMessage`, or resumes the agent's session when there's none.
    @discardableResult
    private func launchBackgroundAgentTab(_ record: BackgroundAgentRecord, mode: ClaudePermissionMode,
                                          firstMessage: String?) -> ClaudeConversation {
        let current = claudeActiveConversation
        let conversation = ClaudeConversation()
        conversation.claudeModel = current.claudeModel
        conversation.claudeModels = current.claudeModels
        conversation.claudePermissionMode = mode
        conversation.workingDirectory = record.worktree
        conversation.customTitle = "Agent: " + BackgroundAgentText.title(for: record.task)
        claudeConversations.append(conversation)
        backgroundAgentConversations[record.name] = conversation.id
        withClaudeConversation(conversation) {
            if let firstMessage {
                sendClaudeMessage(firstMessage, fromComposer: false)
            } else {
                startClaudeSession(resuming: record.sessionId)
                conversation.claudeLastSessionId = record.sessionId
            }
        }
        return conversation
    }

    // MARK: - Status

    /// The agent's Claude tab, while one runs it.
    func backgroundAgentConversation(_ record: BackgroundAgentRecord) -> ClaudeConversation? {
        guard let id = backgroundAgentConversations[record.name] else { return nil }
        return claudeConversations.first { $0.id == id }
    }

    func backgroundAgentStatus(_ record: BackgroundAgentRecord) -> BackgroundAgentStatus {
        guard let conversation = backgroundAgentConversation(record) else { return .stopped }
        if !conversation.claudePendingPermissions.isEmpty { return .needsInput }
        if conversation.claudeIsStreaming { return .working }
        let replied = conversation.claudeTimeline.contains {
            if case .assistant(let text, false) = $0.kind { return !text.isEmpty && !$0.isFromSubagent }
            return false
        }
        return replied ? .ready : .starting
    }

    /// The agents of the open repository, from their records; running ones
    /// keep their tabs. Session ids seen since are saved.
    func loadBackgroundAgents() async {
        guard let root = workspace?.rootURL else {
            backgroundAgents = []
            return
        }
        let agents = backgroundAgentService
        var loaded = await agents.load(for: root)
        for index in loaded.indices {
            if let live = backgroundAgents.first(where: { $0.name == loaded[index].name }) {
                loaded[index].sessionId = live.sessionId ?? loaded[index].sessionId
                loaded[index].outcome = live.outcome ?? loaded[index].outcome
            }
        }
        backgroundAgents = loaded
        await rememberBackgroundAgentSessions()
    }

    /// Saves each running agent's session id, so it can be continued after
    /// Athena restarts.
    func rememberBackgroundAgentSessions() async {
        for index in backgroundAgents.indices {
            guard let sessionId = backgroundAgentConversation(backgroundAgents[index])?.claudeLastSessionId,
                  backgroundAgents[index].sessionId != sessionId else { continue }
            backgroundAgents[index].sessionId = sessionId
            try? await backgroundAgentService.save(backgroundAgents[index])
        }
    }

    // MARK: - Open and review

    /// Shows the agent's tab; a stopped agent is continued in a new one.
    func openBackgroundAgent(_ record: BackgroundAgentRecord) {
        showClaudePanel = true
        backgroundAgentsOpen = false
        if let conversation = backgroundAgentConversation(record) {
            selectClaudeConversation(conversation.id)
            return
        }
        let mode = ClaudePermissionMode(rawValue: record.permissionMode) ?? .acceptEdits
        let conversation = launchBackgroundAgentTab(record, mode: mode, firstMessage: nil)
        selectClaudeConversation(conversation.id)
    }

    func refreshBackgroundAgentChanges(_ record: BackgroundAgentRecord) async {
        do {
            backgroundAgentChanges[record.name] = try await backgroundAgentService.changes(of: record)
        } catch let error as BackgroundAgentError {
            backgroundAgentMessages[record.name] = error.message
        } catch {
            backgroundAgentMessages[record.name] = error.localizedDescription
        }
    }

    /// One changed file against where the agent started, in the diff viewer.
    func showBackgroundAgentDiff(_ record: BackgroundAgentRecord, _ change: BackgroundAgentChange) async {
        backgroundAgentsOpen = false
        diffViewerChange       = GitFileChange(path: record.worktree.appendingPathComponent(change.path).path, status: change.status)
        diffViewerCommit       = nil
        diffViewerStaged       = false
        diffViewerParsedDiff   = .empty
        diffViewerErrorMessage = nil
        diffViewerIsLoading    = true
        defer { diffViewerIsLoading = false }
        if change.status == "??" {
            do {
                diffViewerParsedDiff = .wholeFileAsAdded(try await fileService.readFile(record.worktree.appendingPathComponent(change.path)))
            } catch {
                diffViewerErrorMessage = "Unable to read file — it may be binary."
            }
            return
        }
        do {
            diffViewerParsedDiff = UnifiedDiffParser.parse(try await backgroundAgentService.diff(of: change, in: record))
        } catch let error as BackgroundAgentError {
            diffViewerErrorMessage = "Git error: \(error.message)"
        } catch {
            diffViewerErrorMessage = "Git error: \(error.localizedDescription)"
        }
    }

    // MARK: - Finish

    /// Commits everything the agent changed, with a message Claude writes
    /// from the diff (the task's first line if it can't).
    func commitBackgroundAgent(_ record: BackgroundAgentRecord) async {
        await runBackgroundAgentAction(record, "Committing…") {
            guard let hash = try await self.commitIfNeeded(record) else { return "Nothing to commit." }
            return "Committed \(hash) on \(record.branch)."
        }
    }

    /// Merges the agent's branch into the main checkout's current branch,
    /// committing its open changes first.
    func mergeBackgroundAgent(_ record: BackgroundAgentRecord) async {
        await runBackgroundAgentAction(record, "Merging…") {
            _ = try await self.commitIfNeeded(record)
            guard try await self.backgroundAgentService.commitCount(of: record) > 0 else { return "Nothing to merge." }
            let target = try await self.backgroundAgentService.merge(record)
            self.setBackgroundAgentOutcome(record, .merged(into: target))
            await self.refreshGitStatus()
            return "Merged \(record.branch) into \(target)."
        }
    }

    /// Pushes the agent's branch and, with the GitHub CLI, opens a pull
    /// request, committing open changes first.
    func pushBackgroundAgent(_ record: BackgroundAgentRecord) async {
        await runBackgroundAgentAction(record, "Pushing…") {
            _ = try await self.commitIfNeeded(record)
            guard try await self.backgroundAgentService.commitCount(of: record) > 0 else { return "Nothing to push." }
            try await self.backgroundAgentService.push(record)
            self.setBackgroundAgentOutcome(record, .pushed)
            if self.gitExtras.ghPath == nil { await self.detectGitHubCLI() }
            guard let gh = self.gitExtras.ghPath else {
                return "Pushed \(record.branch). Install the GitHub CLI (gh) to open a pull request from here."
            }
            self.backgroundAgentBusy[record.name] = "Opening the pull request…"
            let title = await self.backgroundAgentService.lastSubject(of: record) ?? BackgroundAgentText.title(for: record.task)
            let link = try await self.githubService.createPullRequest(
                gh: gh, at: record.worktree, branch: record.branch, title: title,
                body: BackgroundAgentText.pullRequestBody(task: record.task))
            self.setBackgroundAgentOutcome(record, .pullRequest(link))
            NSWorkspace.shared.open(link)
            return "Opened \(link.absoluteString)"
        }
    }

    /// Stops the agent, removes its worktree and branch, and forgets it.
    func discardBackgroundAgent(_ record: BackgroundAgentRecord) async {
        if let conversation = backgroundAgentConversation(record) {
            closeClaudeConversation(conversation.id)
        }
        backgroundAgentConversations[record.name] = nil
        await runBackgroundAgentAction(record, "Discarding…") {
            try await self.backgroundAgentService.discard(record)
            self.backgroundAgents.removeAll { $0.name == record.name }
            self.backgroundAgentChanges[record.name] = nil
            return nil
        }
        backgroundAgentMessages[record.name] = nil
    }

    // MARK: - Private helpers

    /// Runs one git action for an agent, with its busy label, and shows
    /// the result (or the error) under the agent.
    private func runBackgroundAgentAction(_ record: BackgroundAgentRecord, _ label: String,
                                          _ body: @escaping @MainActor () async throws -> String?) async {
        guard backgroundAgentBusy[record.name] == nil else { return }
        backgroundAgentBusy[record.name] = label
        backgroundAgentMessages[record.name] = nil
        defer { backgroundAgentBusy[record.name] = nil }
        do {
            let message = try await body()
            backgroundAgentMessages[record.name] = message
            if backgroundAgents.contains(where: { $0.name == record.name }) {
                await refreshBackgroundAgentChanges(record)
            }
        } catch let error as BackgroundAgentError {
            backgroundAgentMessages[record.name] = error.message
        } catch {
            backgroundAgentMessages[record.name] = error.localizedDescription
        }
    }

    /// Commits open changes; returns the short hash, or nil when there was
    /// nothing to commit.
    private func commitIfNeeded(_ record: BackgroundAgentRecord) async throws -> String? {
        let agents = backgroundAgentService
        guard try await agents.hasUncommittedChanges(in: record) else { return nil }
        let diff = try await agents.stageAll(in: record)
        guard !diff.isEmpty else { return nil }
        backgroundAgentBusy[record.name] = "Writing the commit message…"
        var message = BackgroundAgentText.title(for: record.task)
        let request = CommitMessagePrompt(diff: diff, recentSubjects: await gitService.recentSubjects(at: record.worktree))
        if let answer = try? await claudeCLICommandService.ask(
            request.prompt, system: CommitMessagePrompt.system, input: request.input,
            in: record.worktree, account: activeClaudeAccount, launch: claudeLaunchSettings) {
            let cleaned = CommitMessagePrompt.cleaned(answer)
            if !cleaned.isEmpty { message = cleaned }
        }
        backgroundAgentBusy[record.name] = "Committing…"
        let hash = try await agents.commit(record, message: message)
        setBackgroundAgentOutcome(record, .committed(hash))
        return hash
    }

    private func setBackgroundAgentOutcome(_ record: BackgroundAgentRecord, _ outcome: BackgroundAgentRecord.Outcome) {
        guard let index = backgroundAgents.firstIndex(where: { $0.name == record.name }) else { return }
        backgroundAgents[index].outcome = outcome
        let saved = backgroundAgents[index]
        let agents = backgroundAgentService
        Task { try? await agents.save(saved) }
    }
}
