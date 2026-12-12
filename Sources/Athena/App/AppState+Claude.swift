// AppState+Claude.swift
// Athena — drives the Claude agent session and assembles its timeline.
// Swift 6, strict concurrency.

import Foundation
@preconcurrency import AppKit

@MainActor
extension AppState {

    // MARK: - Session lifecycle

    /// True once a session process is up and its `init` frame has arrived.
    var claudeSessionIsLive: Bool { claudeSessionInfo != nil }

    /// Starts (or restarts) the agent process. Safe to call repeatedly — an
    /// existing session is torn down first.
    ///
    /// - Parameter resuming: a prior CLI session id to continue instead of
    ///   starting a fresh conversation.
    func startClaudeSession(resuming sessionId: String? = nil, forkingAt forkPoint: String? = nil,
                            continuingInterruptedTurn: Bool = false) {
        claudeEventTask?.cancel()
        claudeEventTask = nil
        claudePromptSuggestion = nil

        let config = ClaudeAgentConfig(
            account: activeClaudeAccount,
            workingDirectory: claudeTarget.workingDirectory ?? workspace?.rootURL
                ?? FileManager.default.homeDirectoryForCurrentUser,
            additionalDirectories: [],
            model: claudeModel,
            permissionMode: claudePermissionMode,
            resumeSessionId: sessionId,
            forkSession: forkPoint != nil,
            resumeAtMessageId: forkPoint,
            // The panel answers every hook_callback (AppState+ClaudeIDEHooks).
            registerIDEHooks: true,
            launch: claudeLaunchSettings,
            continueInterruptedTurn: continuingInterruptedTurn
        )
        let thinkingEnabled = claudeThinkingEnabled

        claudeSessionGeneration += 1
        let generation = claudeSessionGeneration

        claudeStatus = "Starting…"
        // Events land in this conversation, whichever tab is on screen.
        let conversation = claudeTarget
        let service = conversation.service
        claudeEventTask = Task { [weak self] in
            guard let self else { return }
            do {
                let stream = try await service.start(config: config)
                if !thinkingEnabled {
                    Task { try? await service.setThinking(enabled: false) }
                }
                for await event in stream {
                    // A newer session already owns this conversation's state.
                    guard generation == conversation.claudeSessionGeneration else { return }
                    self.withClaudeConversation(conversation) { self.apply(event) }
                }
            } catch {
                guard generation == conversation.claudeSessionGeneration else { return }
                self.withClaudeConversation(conversation) {
                    self.appendClaudeNotice(Self.claudeLaunchFailureText(error), level: .error)
                }
            }

            // The process exited. Clearing the task handle is what lets the
            // next message relaunch the agent instead of writing into a pipe
            // that is no longer there.
            guard generation == conversation.claudeSessionGeneration else { return }
            conversation.claudeEventTask = nil
            conversation.claudeIsStreaming = false
            conversation.claudeStatus = ""
            conversation.claudeSessionInfo = nil
        }
    }

    /// Clears the conversation and starts a fresh agent for it.
    ///
    /// The teardown deliberately does not stop the service itself: `start`
    /// stops the previous process as its own first step, and issuing a
    /// separate stop from here would race it — two unordered detached tasks,
    /// with a stop landing after the start and killing the new session.
    func newClaudeConversation(resuming sessionId: String? = nil) {
        clearClaudeConversation()
        startClaudeSession(resuming: sessionId)
    }

    /// Tears the session down and clears everything the panel shows.
    func resetClaudeSession() {
        clearClaudeConversation()
        let service = claudeAgentService
        Task { await service.stop() }
    }

    /// The conversation and its history belong to one project: the agent
    /// runs in the workspace root, and the history menu lists that root's
    /// sessions. Opening a different folder ends both.
    func claudeWorkspaceWillChange(to url: URL) {
        // Compare resolved paths: an open panel's directory URL may carry a
        // trailing slash or a symlinked prefix (/tmp → /private/tmp) and
        // still be the same project.
        func resolved(_ u: URL) -> String { u.standardizedFileURL.resolvingSymlinksInPath().path }
        guard workspace.map({ resolved($0.rootURL) }) != resolved(url) else { return }
        // "Open worktree": the tab running there carries on, now at the root.
        if let dir = claudeActiveConversation.workingDirectory, resolved(dir) == resolved(url) {
            resetClaudeConversations()
            claudeActiveConversation.workingDirectory = nil
            claudeRecentSessions = []
            return
        }
        resetClaudeConversations()
        resetClaudeSession()
        claudeRecentSessions = []
    }

    /// Drops all conversation state without touching the child process.
    private func clearClaudeConversation() {
        claudeEventTask?.cancel()
        claudeEventTask = nil
        // Anything still in flight for the old conversation (its event
        // stream, a history load) checks this and stands down.
        claudeSessionGeneration += 1

        claudeTimeline = []
        claudePendingPermissions = []
        claudeQueuedMessages = []
        claudePendingAttachments = []
        claudePendingContexts = []
        claudeBlockIndex = [:]
        claudeToolIndex = [:]
        claudeSessionInfo = nil
        claudeSlashCommands = []
        claudeSessionCostUSD = 0
        claudeSessionTokens = 0
        claudeIsStreaming = false
        claudeStatus = ""
        claudeIsLoadingHistory = false
        claudeContextUsage = nil
        claudeLastAssistantUuid = nil
        claudeAwaitingReplay = []
        claudeNextTurnNotes = []
        claudeLastSessionId = nil
        claudeEditReview = nil
        claudeRatings = [:]
        claudeBookmarks = []
        claudeShowBookmarks = false
        claudeExport = nil
        claudeFeedbackFormOpen = false
        claudeExpandedFolds = []
        claudeCLIStatus = nil
        claudeAgentTasks = []
        claudeSideThread = []
        claudeSideQuestionOpen = false
        claudeTarget.claudeRestoredSessionId = nil
    }

    /// The conversation to resume when a message arrives with no process
    /// running — `nil` when the panel is empty and a fresh start is right.
    var claudeResumableSessionId: String? {
        claudeTimeline.isEmpty ? claudeTarget.claudeRestoredSessionId : claudeLastSessionId
    }

    /// Switches the active Claude account. Each account is a separate CLI
    /// config root with its own login, so the session restarts from scratch.
    func switchClaudeAccount(_ account: ClaudeAccount) {
        guard account != activeClaudeAccount else { return }
        activeClaudeAccount = account
        newClaudeConversation()
        // The other root may be signed out: ask again.
        claudeLoginTask?.cancel()
        claudeLoginStep = nil
        claudeAuthStatus = nil
        refreshClaudeAuthStatus()
    }

    /// Switches models mid-conversation — no restart, matching the CLI's
    /// `/model` behaviour.
    func setClaudeModel(_ model: ClaudeModelOption) {
        guard model != claudeModel else { return }
        claudeModel = model
        let service = claudeAgentService
        Task { await service.setModel(model) }
        appendClaudeNotice("Model set to \(model.name).", level: .info)
    }

    /// Switches permission mode mid-conversation, like the CLI's Shift+Tab.
    /// A mode the CLI refuses (Auto on a plan without it) is rolled back.
    func setClaudePermissionMode(_ mode: ClaudePermissionMode) {
        guard mode != claudePermissionMode else { return }
        let previous = claudePermissionMode
        claudePermissionMode = mode
        appendClaudeNotice("Permission mode: \(mode.title).", level: mode.isDangerous ? .warning : .info)

        let service = claudeAgentService
        let generation = claudeSessionGeneration
        let conversation = claudeTarget
        Task { [weak self] in
            do {
                try await service.setPermissionMode(mode)
            } catch ClaudeAgentError.notRunning {
                // No session yet: the next launch passes the mode itself.
            } catch {
                guard let self else { return }
                self.withClaudeConversation(conversation) {
                    guard generation == self.claudeSessionGeneration, self.claudePermissionMode == mode else { return }
                    self.claudePermissionMode = previous
                    self.appendClaudeNotice(
                        "Couldn't switch to \(mode.title): \(Self.claudeRequestFailureText(error))",
                        level: .error
                    )
                }
            }
        }
    }

    /// Shift+Tab: the next of the modes on offer, as in the extension.
    func cycleClaudePermissionMode() {
        let cycle = claudeAvailablePermissionModes
        let index = cycle.firstIndex(of: claudePermissionMode) ?? -1
        setClaudePermissionMode(cycle[(index + 1) % cycle.count])
    }

    /// The modes the picker and Shift+Tab offer right now.
    var claudeAvailablePermissionModes: [ClaudePermissionMode] {
        ClaudePermissionMode.available(
            current: claudePermissionMode,
            autoAvailable: claudeCurrentModel?.supportsAutoMode,
            bypassAllowed: claudeAllowBypassPermissions
        )
    }

    /// The selected model as the CLI describes it, once it has.
    var claudeCurrentModel: ClaudeModelOption? {
        claudeModels.first { $0.id == claudeModel.id }
    }

    /// The model pill's name: for Default, the model the CLI is serving
    /// ("Sonnet 5.5"), as the extension shows it; otherwise the choice's name.
    var claudeModelPillName: String {
        if claudeModel.alias == nil, let served = claudeSessionInfo?.model,
           let name = ClaudeModelOption.friendlyName(forModelId: served) {
            return name
        }
        return claudeModel.name
    }

    /// The effort levels the current model takes; empty when it takes none.
    var claudeEffortLevels: [String] { claudeCurrentModel?.effortLevels ?? [] }

    /// Sets how hard the model tries (`apply_flag_settings`); rolls back if
    /// the CLI refuses.
    func setClaudeEffort(_ level: String) {
        guard level != claudeEffortLevel else { return }
        let previous = claudeEffortLevel
        claudeEffortLevel = level
        let service = claudeAgentService
        let generation = claudeSessionGeneration
        let conversation = claudeTarget
        Task { [weak self] in
            do {
                // As the extension: saved in the user's settings, then
                // applied to this session.
                do {
                    try await service.updateSettings(source: "userSettings", ["effortLevel": level])
                } catch ClaudeAgentError.requestFailed(let message)
                            where message.contains("unsupported source") || message.contains("Unsupported control request") {
                    // An older CLI: the session flag below still applies it.
                }
                try await service.applyFlagSettings(["effortLevel": level])
            } catch ClaudeAgentError.notRunning {
                // Applied when the session starts.
            } catch {
                guard let self else { return }
                self.withClaudeConversation(conversation) {
                    guard generation == self.claudeSessionGeneration else { return }
                    self.claudeEffortLevel = previous
                    self.appendClaudeNotice("Couldn't set effort: \(Self.claudeRequestFailureText(error))", level: .error)
                }
            }
        }
    }

    /// Picks an output style for this project (saved to its local
    /// settings, as the extension does); rolls back if refused.
    func setClaudeOutputStyle(_ style: String) {
        guard style != claudeOutputStyle else { return }
        let previous = claudeOutputStyle
        claudeOutputStyle = style
        let service = claudeAgentService
        let generation = claudeSessionGeneration
        let conversation = claudeTarget
        Task { [weak self] in
            do {
                try await service.updateSettings(source: "localSettings", ["outputStyle": style])
            } catch {
                guard let self else { return }
                self.withClaudeConversation(conversation) {
                    guard generation == self.claudeSessionGeneration else { return }
                    self.claudeOutputStyle = previous
                    self.appendClaudeNotice("Failed to set output style: \(Self.claudeRequestFailureText(error))", level: .error)
                }
            }
        }
    }

    /// The command menu's Effort entry: the next level.
    func cycleClaudeEffort() {
        let levels = claudeEffortLevels
        guard !levels.isEmpty else { return }
        let index = claudeEffortLevel.flatMap { levels.firstIndex(of: $0) } ?? -1
        setClaudeEffort(levels[(index + 1) % levels.count])
    }

    /// Turns extended thinking off or back on for this session.
    func setClaudeThinking(_ enabled: Bool) {
        guard enabled != claudeThinkingEnabled else { return }
        claudeThinkingEnabled = enabled
        let service = claudeAgentService
        Task { try? await service.setThinking(enabled: enabled) }
        appendClaudeNotice(enabled ? "Thinking on." : "Thinking off.", level: .info)
    }

    /// Asks the agent how full the context window is.
    func refreshClaudeContextUsage() {
        let service = claudeAgentService
        let generation = claudeSessionGeneration
        let conversation = claudeTarget
        Task {
            guard let usage = try? await service.contextUsage() else { return }
            guard generation == conversation.claudeSessionGeneration else { return }
            conversation.claudeContextUsage = usage
        }
    }

    /// Loads the resumable conversations for this workspace, for the panel's
    /// history menu.
    func loadClaudeRecentSessions(limit: Int = 40) async {
        guard let root = workspace?.rootURL else {
            claudeRecentSessions = []
            return
        }
        let account = activeClaudeAccount
        let sessions = await claudeSessionStore.recentSessions(workspace: root, account: account, limit: limit)
        // The project or account changed while reading: this list is stale.
        guard workspace?.rootURL == root, activeClaudeAccount == account else { return }
        claudeRecentSessions = sessions
    }

    /// Reopens a past conversation: the agent resumes it by id, and the
    /// panel shows its earlier turns read from the CLI's transcript — in
    /// the streaming protocol `--resume` restores the model's context but
    /// sends none of the old messages back.
    func resumeClaudeSession(_ session: ClaudeStoredSession) {
        // Only this project's conversations: the CLI looks a session up under
        // the agent's working directory, which is the workspace root.
        guard let root = workspace?.rootURL, session.cwd == root.path else {
            appendClaudeNotice("“\(session.displayTitle)” belongs to another project.", level: .warning)
            return
        }
        // An empty tab takes it; otherwise it opens in a tab of its own.
        if claudeTimeline.isEmpty && !claudeIsStreaming {
            newClaudeConversation(resuming: session.id)
        } else {
            openClaudeConversationTab(resuming: session.id)
        }
        loadClaudeHistory(of: session)
    }

    /// Reads a resumed conversation's earlier turns into the conversation in
    /// `claudeTarget`.
    func loadClaudeHistory(of session: ClaudeStoredSession) {
        guard let root = claudeTarget.workingDirectory ?? workspace?.rootURL else { return }
        let generation = claudeSessionGeneration
        let store = claudeSessionStore
        let account = activeClaudeAccount
        claudeIsLoadingHistory = true

        let conversation = claudeTarget
        Task { [weak self] in
            let history = await store.history(sessionId: session.id, workspace: root, account: account)
            guard let self else { return }
            self.withClaudeConversation(conversation) { self.restoreClaudeHistory(history, of: session, generation: generation) }
        }
    }

    /// Puts a reopened conversation's earlier turns before anything that
    /// arrived while they loaded.
    private func restoreClaudeHistory(_ history: ClaudeSessionStore.History, of session: ClaudeStoredSession, generation: Int) {
            // Another conversation took over meanwhile.
            guard generation == claudeSessionGeneration else { return }
            self.claudeIsLoadingHistory = false

            var restored: [ClaudeTimelineItem] = []
            if history.omitted > 0 {
                restored.append(.init(
                    id: UUID().uuidString,
                    kind: .notice(text: "\(history.omitted) earlier entries aren't shown.", level: .info)
                ))
            }
            restored += history.items
            if self.claudeLastAssistantUuid == nil {
                self.claudeLastAssistantUuid = history.lastAssistantUuid
            }
            if self.claudeLastSessionId == nil { self.claudeLastSessionId = session.id }
            self.reloadClaudeBookmarks()
            if self.claudePromptCache == nil { self.claudePromptCache = history.promptCache }
            // The CLI's title for it, as the extension's header shows.
            if self.claudeTarget.customTitle == nil {
                if let custom = history.title.custom {
                    self.claudeTarget.customTitle = custom
                } else if let generated = history.title.generated {
                    self.claudeTarget.generatedTitle = generated
                }
            }
            if history.items.isEmpty {
                restored.append(.init(
                    id: UUID().uuidString,
                    kind: .notice(text: "Resumed “\(session.displayTitle)”. Its earlier messages couldn't be read.",
                                  level: .warning)
                ))
            } else if let note = ClaudePromptCacheWindow(history.promptCache, now: Date()).resumeNote {
                // The extension's note on resuming a conversation gone cold.
                restored.append(.init(id: UUID().uuidString, kind: .notice(text: note, level: .info)))
            }
            // Anything that arrived while loading (a message sent right
            // away, a launch error) stays after the restored history.
            self.claudeTimeline = restored + self.claudeTimeline
    }

    // MARK: - Sending

    /// Sends a turn, starting the session first if it isn't up yet. A message
    /// typed mid-turn is queued and flushed when the agent goes idle.
    ///
    /// `fromComposer: false` is a message Athena writes (a usage fix): it
    /// leaves the composer's attachments and chips for the user's own next
    /// message and carries no editor selection, as the extension sends it.
    func sendClaudeMessage(_ text: String, fromComposer: Bool = true) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let attachments = fromComposer ? claudePendingAttachments : []
        let contexts = fromComposer ? claudePendingContexts : []
        guard !trimmed.isEmpty || !attachments.isEmpty || !contexts.isEmpty else { return }
        // The request the next response answers, for the prompt-cache clock.
        claudePromptCacheRequestAt = max(claudePromptCacheRequestAt ?? Date(), Date())
        if !claudeFirstRunBypassed {
            claudeFirstRunBypassed = true
            persistSetting(true, for: "claudeFirstRunBypassed")
        }
        if attachments.isEmpty, contexts.isEmpty, handleLocalClaudeCommand(trimmed) { return }
        let ideContext = fromComposer ? claudeIDEContextNote() : nil
        if fromComposer { recordClaudePromptForSuggestions(trimmed) }

        if claudeSessionInfo == nil && claudeEventTask == nil {
            startClaudeSession(resuming: claudeResumableSessionId)
        }

        claudePromptSuggestion = nil
        if fromComposer {
            claudePendingAttachments = []
            claudePendingContexts = []
            completeClaudeMilestones(ClaudeMilestone.completed(
                bySendingWithSelection: contexts.contains { $0.kind == .selection } || claudeAutoContext?.lineRange != nil,
                mode: claudePermissionMode))
        }

        let isFirstPrompt = !claudeTimeline.contains { if case .user = $0.kind { return true }; return false }
        appendClaudeItem(.init(
            id: UUID().uuidString,
            kind: .user(text: trimmed, attachments: attachments, contexts: contexts),
            timestamp: .now
        ))
        // The tab's name, as the extension names it, unless you named it.
        if isFirstPrompt, !trimmed.isEmpty, claudeTarget.customTitle == nil {
            let conversation = claudeTarget
            let titleService = claudeAgentService
            Task {
                if let title = try? await titleService.generateSessionTitle(from: trimmed), !title.isEmpty {
                    conversation.generatedTitle = title
                }
            }
        }

        var payload = claudePromptPayload(text: trimmed, attachments: attachments, contexts: contexts)
        if let ideContext {
            payload = ideContext + "\n\n" + payload
        }
        if !claudeNextTurnNotes.isEmpty {
            payload = claudeNextTurnNotes.joined(separator: "\n") + "\n\n" + payload
            claudeNextTurnNotes = []
        }
        // "@browser": Claude in Chrome connects for this turn, as in the
        // extension (claude.ai sign-in only).
        let wantsBrowser = claudeAuthMethodLabel == "Claude AI" && ClaudeChromeDialog.mentionsBrowser(trimmed)
        if wantsBrowser {
            payload = "<browser_instruction>\(ClaudeChromeDialog.browserInstruction)</browser_instruction>\n\n" + payload
        }
        if let itemId = claudeTimeline.last?.id {
            claudeAwaitingReplay.append(ClaudeAwaitingReplay(itemId: itemId, payload: payload))
        }
        let replayItemId = claudeTimeline.last?.id

        // "@codebase": the best-matching code from the local index goes
        // before the message.
        let wantsCodebase = fromComposer && CodebaseQuery.mentionsCodebase(trimmed) && workspace != nil

        guard !claudeIsStreaming else {
            claudeQueuedMessages.append(payload)
            if wantsBrowser { Task { await connectClaudeChrome(bySetting: false) } }
            if wantsCodebase {
                // Added in place once found; a queue flushed before then
                // sends the message without it.
                let queued = payload
                let conversation = claudeTarget
                Task {
                    guard let note = await codebaseContextNote(forMessage: trimmed),
                          let index = conversation.claudeQueuedMessages.firstIndex(of: queued) else { return }
                    conversation.claudeQueuedMessages[index] = note + "\n\n" + queued
                    Self.updateAwaitingReplay(in: conversation, itemId: replayItemId, payload: note + "\n\n" + queued)
                }
            }
            return
        }

        claudeIsStreaming = true
        claudeStatus = wantsCodebase ? "Searching the codebase…" : "Thinking…"
        let service = claudeAgentService
        let basePayload = payload
        let conversation = claudeTarget
        if wantsCodebase {
            conversation.codebaseLookupPending = true
            conversation.codebaseLookupStopped = false
        }
        Task {
            var payload = basePayload
            if wantsCodebase {
                let note = await codebaseContextNote(forMessage: trimmed)
                conversation.codebaseLookupPending = false
                if conversation.codebaseLookupStopped {
                    // Stop was pressed while searching: nothing was sent.
                    conversation.codebaseLookupStopped = false
                    conversation.claudeIsStreaming = false
                    conversation.claudeStatus = ""
                    return
                }
                if let note {
                    payload = note + "\n\n" + payload
                    Self.updateAwaitingReplay(in: conversation, itemId: replayItemId, payload: payload)
                }
                if conversation.claudeStatus == "Searching the codebase…" { conversation.claudeStatus = "Thinking…" }
            }
            // Connected before the turn, so its tools are there for it.
            if wantsBrowser { await connectClaudeChrome(bySetting: false) }
            await service.send(text: payload)
        }
    }

    /// The text the CLI will echo for a timeline item changed (@codebase
    /// added its code): match the echo against the new text.
    static func updateAwaitingReplay(in conversation: ClaudeConversation, itemId: String?, payload: String) {
        guard let itemId,
              let index = conversation.claudeAwaitingReplay.firstIndex(where: { $0.itemId == itemId }) else { return }
        conversation.claudeAwaitingReplay[index] = ClaudeAwaitingReplay(itemId: itemId, payload: payload)
    }

    /// Commands the panel handles itself rather than the CLI: `/clear` must
    /// clear what the panel shows too, and `/plan` is a mode switch.
    private func handleLocalClaudeCommand(_ text: String) -> Bool {
        guard text.hasPrefix("/") else { return false }
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""

        switch parts[0] {
        case "/clear":
            newClaudeConversation()
            return true
        case "/new":
            openClaudeConversationTab()
            return true
        case "/login":
            showClaudeLogin()
            return true
        case "/logout":
            signOutOfClaude()
            return true
        case "/btw":
            claudeSideQuestionOpen = true
            if !argument.isEmpty { askClaudeSideQuestion(argument) }
            return true
        case "/rewind":
            claudeRewindPickerOpen = true
            return true
        case "/copy":
            Task { await copyClaudeResponse(argument) }
            return true
        case "/export":
            exportClaudeConversation()
            return true
        case "/feedback", "/bug":
            openClaudeFeedbackForm()
            return true
        case "/plan":
            setClaudePermissionMode(.plan)
            // `/plan <task>` switches and starts planning it, as in VS Code.
            if !argument.isEmpty { sendClaudeMessage(argument) }
            return true
        default:
            return false
        }
    }

    // MARK: - Editor context

    /// What the editor would add to the next message on its own: the
    /// selection if there is one, else the open file — unless the user
    /// removed it or attached the same thing explicitly.
    var claudeAutoContext: ClaudeContextRef? {
        let candidate: ClaudeContextRef? = {
            if claudeAttachSelection, let selection = claudeEditorSelection { return selection }
            if claudeAttachOpenFile { return focusedTabContextRef() }
            return nil
        }()
        guard let candidate, candidate != claudeDismissedAutoContext,
              !claudePendingContexts.contains(candidate) else { return nil }
        return candidate
    }

    /// The auto context as the CLI's own IDE tags — the same wrappers the
    /// VS Code extension sends, which transcripts and Athena's history view
    /// already treat as injected rather than typed.
    func claudeIDEContextNote() -> String? {
        guard let ref = claudeAutoContext else { return nil }
        if let lines = ref.lineRange {
            let text = claudeSelectedText(in: ref.url, lines: lines) ?? ""
            return "<ide_selection>The user selected the lines \(lines.lowerBound) to \(lines.upperBound) "
                + "from \(ref.url.path):\n\(text)\n\nThis may or may not be related to the current task."
                + "</ide_selection>"
        }
        return "<ide_opened_file>The user opened the file \(ref.url.path) in the IDE. "
            + "This may or may not be related to the current task.</ide_opened_file>"
    }

    /// The selected lines' text from the open tab (unsaved edits included).
    private func claudeSelectedText(in url: URL, lines: ClosedRange<Int>) -> String? {
        let content = openTabs.first { $0.fileURL == url }?.content
            ?? (try? String(contentsOf: url, encoding: .utf8))
        guard let content else { return nil }
        let all = content.components(separatedBy: "\n")
        let lower = max(1, lines.lowerBound), upper = min(all.count, lines.upperBound)
        guard lower <= upper else { return nil }
        return all[(lower - 1)...(upper - 1)].joined(separator: "\n")
    }

    /// The X on the auto-context chip.
    func dismissClaudeAutoContext() {
        claudeDismissedAutoContext = claudeAutoContext
    }

    /// The latest top-level `TodoWrite` list while any of it is unfinished —
    /// pinned above the composer, as VS Code keeps the to-do list in view.
    var claudeActiveTodos: [ClaudeTodoItem] {
        for item in claudeTimeline.reversed() {
            guard let call = item.toolCall, call.name == "TodoWrite", call.parentToolUseId == nil else { continue }
            guard case .todos(let todos) = call.detail, todos.contains(where: { !$0.isDone }) else { return [] }
            return todos
        }
        return []
    }

    /// Saves an image on the clipboard as a PNG attachment.
    @discardableResult
    func attachClaudeClipboardImage(from pasteboard: NSPasteboard = .general) -> Bool {
        guard let image = NSImage(pasteboard: pasteboard),
              let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { return false }
        let directory = FileManager.default.temporaryDirectory.appending(path: "athena-claude-images")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "pasted-\(UUID().uuidString.prefix(8)).png")
        guard (try? png.write(to: url)) != nil else { return false }
        addClaudeAttachments([url])
        return true
    }

    /// ⌘V in Claude's input: copied files (from Finder) and a bare image (a
    /// screenshot) become attachments. Anything carrying text is left to the
    /// field to paste as text. Returns whether the paste was taken.
    func pasteIntoClaudeComposer(from pasteboard: NSPasteboard = .general) -> Bool {
        let files = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        if !files.isEmpty {
            addClaudeAttachments(files)
            return true
        }
        guard !(pasteboard.types ?? []).contains(.string) else { return false }
        return attachClaudeClipboardImage(from: pasteboard)
    }

    /// Claude's text field has the keyboard (not the editor, not the review).
    var claudeComposerHasKeyFocus: Bool {
        claudeInputFocused && showClaudePanel
            && !(NSApp?.keyWindow?.firstResponder is AthenaTextView)
    }

    /// Interrupts the running turn and drops anything queued behind it.
    func interruptClaude() {
        claudeQueuedMessages = []
        if claudeTarget.codebaseLookupPending {
            // The turn hasn't been sent yet: just don't send it.
            claudeTarget.codebaseLookupStopped = true
            claudeStatus = "Interrupting…"
            return
        }
        let service = claudeAgentService
        Task { await service.interrupt() }
        claudeStatus = "Interrupting…"
    }

    /// Answers a permission prompt and removes it from the queue.
    func resolveClaudePermission(_ request: ClaudePermissionRequest, decision: ClaudePermissionDecision) {
        claudePendingPermissions.removeAll { $0.id == request.id }
        claudePlanComments[request.id] = nil
        removeClaudeItem(id: claudePermissionItemId(request.id))

        // Reflect the outcome on the tool row so the transcript reads correctly.
        if let toolUseId = request.toolUseId {
            updateClaudeToolCall(id: toolUseId) { call in
                switch decision {
                case .allowOnce, .allowAlways: call.status = .running
                case .allowEdited(let input), .allowEditedAlways(let input, _):
                    call.status = .running
                    call.input = input
                case .deny, .stop:             call.status = .denied
                }
            }
        }

        switch decision {
        case .allowAlways(let suggestions), .allowEditedAlways(_, let suggestions):
            // The CLI applies a `setMode` rule itself; the picker follows.
            if let mode = suggestions.lazy.compactMap(request.mode(of:)).first { claudePermissionMode = mode }
        default:
            break
        }

        // Answered here or in the review: either way the review is done.
        if claudeEditReview?.requestId == request.id {
            claudeEditReview = nil
            openNextClaudeEditReview()
        }

        let service = claudeAgentService
        Task { await service.respond(to: request, decision: decision) }
    }

    /// The permission card's answer. An edit whose side-by-side review is
    /// open is accepted as the review now stands, so changes made there
    /// aren't lost.
    func answerClaudePermissionCard(_ request: ClaudePermissionRequest, decision: ClaudePermissionDecision) {
        if claudeEditReview?.requestId == request.id {
            switch decision {
            case .allowOnce:
                acceptClaudeEditReview(alwaysAllow: [])
                return
            case .allowAlways(let suggestions):
                acceptClaudeEditReview(alwaysAllow: suggestions)
                return
            default:
                break
            }
        }
        resolveClaudePermission(request, decision: decision)
    }

    /// Answers `ExitPlanMode`. Approval carries a `setMode` rule — the same
    /// one the CLI offers — so leaving plan mode and entering the chosen mode
    /// happen atomically with the approval, before Claude's first edit.
    func resolveClaudePlan(_ request: ClaudePermissionRequest, decision: ClaudePlanDecision) {
        switch decision {
        case .keepPlanning(let feedback, let comments):
            let message = Self.claudeKeepPlanningMessage(feedback: feedback, comments: comments)
            // Nothing typed and nothing commented: the turn stops, as in the extension.
            let quiet = feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && comments.isEmpty
            resolveClaudePermission(request, decision: quiet ? .stop(message: message) : .deny(message: message))

        case .approve(let mode, let comments):
            let setMode = ClaudePermissionSuggestion(
                id: -1,
                label: mode.title,
                raw: .object([
                    "type": .string("setMode"),
                    "mode": .string(mode.cliValue),
                    "destination": .string("session"),
                ])
            )
            let withEdits = claudePlanWithEdits(request)
            let approved = withEdits.replacingInput(Self.claudePlanApprovalInput(withEdits.input, comments: comments))
            resolveClaudePermission(approved, decision: .allowAlways(suggestions: [setMode]))
        }
    }

    /// What an approval sends: the plan, and — as in the extension — any
    /// comments as `userFeedback` lines and `userComments`.
    nonisolated static func claudePlanApprovalInput(_ input: JSONValue, comments: [ClaudePlanComment]) -> JSONValue {
        guard !comments.isEmpty, var object = input.objectValue else { return input }
        object["userFeedback"] = .string(comments.map(\.feedbackLine).joined(separator: "\n"))
        object["userComments"] = .array(comments.map {
            .object(["id": .string($0.id), "selectedText": .string($0.selectedText), "comment": .string($0.comment)])
        })
        return .object(object)
    }

    /// The extension's "keep planning" messages, word for word.
    nonisolated static func claudeKeepPlanningMessage(feedback: String, comments: [ClaudePlanComment]) -> String {
        let rejected = ClaudePermissionDecision.rejectedPrefix
        let stayed = ClaudePermissionDecision.keepPlanning
        let typed = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
        let head = typed.isEmpty ? stayed : "\(rejected) \(typed)"
        guard !comments.isEmpty else { return head }
        return "\(head)\n\nComments on the plan:\n" + comments.map(\.feedbackLine).joined(separator: "\n")
    }

    /// The plan request with any edits the user made to the plan file in the
    /// editor (saved or not), which are what they're actually approving.
    private func claudePlanWithEdits(_ request: ClaudePermissionRequest) -> ClaudePermissionRequest {
        guard let plan = request.plan, let path = plan.filePath else { return request }
        let edited = openTabs.first { $0.fileURL?.path == path }?.content
            ?? (try? String(contentsOfFile: path, encoding: .utf8))
        guard let edited, edited != plan.text, var object = request.input.objectValue else { return request }
        object["plan"] = .string(edited)
        return request.replacingInput(.object(object))
    }

    // MARK: - Checkpoints

    /// The user row `itemId` and its index, when it can anchor a checkpoint.
    private func claudeUserRow(_ itemId: String) -> (index: Int, item: ClaudeTimelineItem)? {
        guard let index = claudeTimeline.firstIndex(where: { $0.id == itemId }),
              case .user = claudeTimeline[index].kind else { return nil }
        return (index, claudeTimeline[index])
    }

    /// What rewinding code to before `itemId` would change, without changing it.
    func previewClaudeRewind(_ itemId: String) async -> Result<ClaudeRewindResult, any Error> {
        guard let uuid = claudeUserRow(itemId)?.item.messageUuid else {
            return .failure(ClaudeAgentError.requestFailed("This message has no checkpoint."))
        }
        do {
            return .success(try await claudeAgentService.rewindFiles(toBefore: uuid, dryRun: true))
        } catch {
            return .failure(error)
        }
    }

    /// Restores every file Claude changed since `itemId` was sent, keeping the
    /// conversation. Open tabs showing those files are reloaded.
    @discardableResult
    func rewindClaudeCode(toBefore itemId: String) async -> Bool {
        guard let uuid = claudeUserRow(itemId)?.item.messageUuid else { return false }
        // Notices go to this conversation even if another tab is shown by then.
        let conversation = claudeTarget
        let service = claudeAgentService
        func note(_ text: String, _ level: ClaudeNoticeLevel) {
            withClaudeConversation(conversation) { appendClaudeNotice(text, level: level) }
        }
        do {
            // The dry run names the files; the real reply doesn't.
            let preview = try await service.rewindFiles(toBefore: uuid, dryRun: true)
            guard preview.canRewind else {
                note("Failed to rewind code: \(preview.error ?? "No file checkpoint found")", .error)
                return false
            }
            let result = try await service.rewindFiles(toBefore: uuid, dryRun: false)
            guard result.canRewind else {
                note("Failed to rewind code: \(result.error ?? "No file checkpoint found")", .error)
                return false
            }
            withClaudeConversation(conversation) {
                claudeTouchedPaths.formUnion(preview.filesChanged)
                reloadClaudeTouchedTabs()
            }
            note("Code rewind successful", .info)
            return true
        } catch {
            note("Failed to rewind code: \(Self.claudeRequestFailureText(error))", .error)
            return false
        }
    }

    /// "Rewind to…" / the rewind dialog's choice: fork the conversation,
    /// rewind the code, or both.
    func restoreClaude(to itemId: String, _ choice: ClaudeRestoreChoice) async {
        switch choice {
        case .both:         await forkClaudeConversation(from: itemId, rewindingCode: true)
        case .conversation: await forkClaudeConversation(from: itemId, rewindingCode: false)
        case .code:         await rewindClaudeCode(toBefore: itemId)
        }
    }

    /// Prompts you can rewind to, newest first: those with a checkpoint.
    var claudeRewindTargets: [ClaudeTimelineItem] {
        claudeTimeline.reversed().filter { item in
            guard case .user = item.kind, !item.isFromSubagent else { return false }
            return item.messageUuid != nil
        }
    }

    /// Starts a new branch of the conversation just before `itemId`: earlier
    /// turns stay, that turn returns to the composer to be re-asked, and the
    /// original conversation is left untouched (`--fork-session`).
    func forkClaudeConversation(from itemId: String, rewindingCode: Bool) async {
        guard let row = claudeUserRow(itemId) else { return }
        let conversation = claudeTarget
        if rewindingCode {
            guard await rewindClaudeCode(toBefore: itemId) else { return }
        }
        withClaudeConversation(conversation) { forkClaudeConversation(at: row) }
    }

    private func forkClaudeConversation(at row: (index: Int, item: ClaudeTimelineItem)) {
        let kept = Array(claudeTimeline[..<row.index]).filter {
            if case .permission = $0.kind { return false }
            return true
        }
        let sessionId = claudeLastSessionId
        let forkPoint = row.item.forkPointUuid

        if let sessionId, let forkPoint {
            clearClaudeConversation()
            claudeTimeline = kept
            claudeLastAssistantUuid = forkPoint
            startClaudeSession(resuming: sessionId, forkingAt: forkPoint)
            appendClaudeNotice("Forked the conversation. The original is still in history.", level: .info)
        } else {
            // Nothing before the first turn: the fork is a fresh conversation.
            newClaudeConversation()
        }

        if case .user(let text, let attachments, let contexts) = row.item.kind {
            claudePendingAttachments = attachments
            claudePendingContexts = contexts
            claudeComposerDraft = text
        }
    }

    // MARK: - Edit review

    /// Opens the side-by-side review for an edit prompt. Edits that can't be
    /// expanded against the file as it is now keep the plain prompt only.
    func openClaudeEditReview(for request: ClaudePermissionRequest) {
        guard request.previewCall.isMutating, let path = request.previewCall.filePath else { return }
        let exists = FileManager.default.fileExists(atPath: path)
        let content = exists ? try? String(contentsOfFile: path, encoding: .utf8) : nil
        // A file that exists but isn't UTF-8 text can't be shown as a diff.
        if exists && content == nil { return }
        guard let review = ClaudeEditReview(request: request, currentContent: content) else { return }
        claudeEditReview = review
    }

    /// Hides the review; the prompt stays answerable in the panel.
    func closeClaudeEditReview() {
        claudeEditReview = nil
    }

    /// The next pending edit prompt, reviewed as soon as the current one is
    /// answered — parallel edits queue up like VS Code's diff tabs.
    private func openNextClaudeEditReview() {
        guard claudeEditReview == nil,
              let next = claudePendingPermissions.first(where: { $0.previewCall.isMutating })
        else { return }
        openClaudeEditReview(for: next)
    }

    /// Accepts the reviewed edit as it now stands. A proposal the user changed
    /// is sent as the tool's new input, and Claude is told on the next turn
    /// so it doesn't assume its own version landed.
    func acceptClaudeEditReview(alwaysAllow suggestions: [ClaudePermissionSuggestion]) {
        guard let review = claudeEditReview,
              let request = claudePendingPermissions.first(where: { $0.id == review.requestId })
        else {
            claudeEditReview = nil
            return
        }

        if review.rejectsEverything {
            resolveClaudePermission(request, decision: .deny(message: "The user reverted every change in this edit."))
            return
        }
        guard review.isModified else {
            resolveClaudePermission(request, decision: suggestions.isEmpty ? .allowOnce : .allowAlways(suggestions: suggestions))
            return
        }

        let input = review.updatedInput(from: request.input)
        let path = ClaudeToolCall.shortPath(review.filePath)
        claudeNextTurnNotes.append(
            "(Note: I changed your proposed edit to \(path) before accepting it, so the file "
            + "holds my version rather than yours. Re-read it before editing it again.)"
        )
        if !suggestions.isEmpty {
            resolveClaudePermission(request.replacingInput(input), decision: .allowAlways(suggestions: suggestions))
        } else {
            resolveClaudePermission(request, decision: .allowEdited(input: input))
        }
    }

    func rejectClaudeEditReview(message: String?) {
        guard let review = claudeEditReview,
              let request = claudePendingPermissions.first(where: { $0.id == review.requestId })
        else {
            claudeEditReview = nil
            return
        }
        resolveClaudePermission(request, decision: .denied(saying: message))
    }

    // MARK: - Context attachments

    /// Stages files for the next message — the paperclip button and
    /// drag-and-drop both funnel through here. De-dupes by path.
    func addClaudeAttachments(_ urls: [URL]) {
        for url in urls where !claudePendingAttachments.contains(where: { $0.url == url }) {
            claudePendingAttachments.append(ClaudeAttachment(url: url))
        }
    }

    func removeClaudeAttachment(_ id: UUID) {
        claudePendingAttachments.removeAll { $0.id == id }
    }

    /// Attaches a workspace file (or a range within one) as an `@` mention.
    func addClaudeContext(_ ref: ClaudeContextRef) {
        guard !claudePendingContexts.contains(ref) else { return }
        claudePendingContexts.append(ref)
    }

    func removeClaudeContext(_ id: String) {
        claudePendingContexts.removeAll { $0.id == id }
    }

    /// Attaches the focused editor's file, or its selection when there is one.
    func attachFocusedEditorContext() {
        guard let ref = claudeEditorSelection ?? focusedTabContextRef() else { return }
        addClaudeContext(ref)
        showClaudePanel = true
    }

    /// The focused tab as a whole-file context reference.
    func focusedTabContextRef() -> ClaudeContextRef? {
        guard let url = focusedTab?.fileURL else { return nil }
        return ClaudeContextRef(url: url, lineRange: nil, kind: .file)
    }

    /// Called by the editor as the selection changes so the panel can offer
    /// "add selection" without reaching into the text view itself.
    func setClaudeEditorSelection(url: URL?, startLine: Int, endLine: Int) {
        // Selection changes fire on every caret move, so only write when the
        // value actually differs — an unconditional assignment would
        // invalidate the panel on every keystroke in the editor.
        guard let url, endLine >= startLine else {
            if claudeEditorSelection != nil { claudeEditorSelection = nil }
            return
        }
        let ref = ClaudeContextRef(url: url, lineRange: startLine...endLine, kind: .selection)
        guard ref != claudeEditorSelection else { return }
        claudeEditorSelection = ref
    }

    /// Builds the text actually sent to the agent: `@path` mentions first (the
    /// CLI resolves and reads those itself), then the user's prose, then any
    /// attached files as absolute paths.
    func claudePromptPayload(
        text: String,
        attachments: [ClaudeAttachment],
        contexts: [ClaudeContextRef]
    ) -> String {
        var parts: [String] = []

        if !contexts.isEmpty {
            let root = workspace?.rootURL
            parts.append(contexts.map { $0.promptFragment(relativeTo: root) }.joined(separator: " "))
        }
        if !text.isEmpty {
            parts.append(text)
        }
        if !attachments.isEmpty {
            let lines = attachments.map { "- \($0.url.path)" }.joined(separator: "\n")
            var block = "Attached files:\n\(lines)"
            if attachments.contains(where: \.isVideo) {
                block += "\n\nUse ffmpeg/ffprobe to inspect the attached video file(s) — "
                    + "e.g. `ffmpeg -i <path> -vf fps=1 frame_%04d.png` to extract frames."
            }
            parts.append(block)
        }
        return parts.joined(separator: "\n\n")
    }

    // MARK: - Event application

    /// Folds one agent event into the timeline.
    func apply(_ event: ClaudeAgentEvent) {
        switch event {

        case .sessionInit(let info):
            claudeSessionInfo = info
            claudeLastSessionId = info.sessionId.isEmpty ? claudeLastSessionId : info.sessionId
            reloadClaudeBookmarks()
            refreshClaudeTimeSettings()
            if let pending = claudePendingGroupForNewSession, pending.conversation == claudeTarget.id,
               !info.sessionId.isEmpty {
                claudePendingGroupForNewSession = nil
                editClaudeSessionLibrary { $0.add(info.sessionId, to: pending.group) }
            }
            claudeStatus = ""
            // The CLI may start in another mode than asked (settings, policy).
            if let mode = ClaudePermissionMode(cliValue: info.permissionMode), mode != claudePermissionMode {
                claudePermissionMode = mode
            }
            refreshClaudeContextUsage()

        case .controlResponse(let requestId, let payload):
            guard requestId == "initialize" else { return }
            claudeSlashCommands = ClaudeStreamDecoder.slashCommands(fromInitializePayload: payload)
            claudeAccountInfo = ClaudeAccountInfo(json: payload["account"])
            claudeOutputStyles = (payload["available_output_styles"]?.arrayValue ?? []).compactMap(\.stringValue)
            claudeOutputStyle = payload["output_style"]?.stringValue
            claudeUserOutputStylesDir = payload["user_output_styles_dir"]?.stringValue
            connectClaudeChromeAtStartupIfEnabled()
            let models = ClaudeModelOption.list(fromInitialize: payload)
            if !models.isEmpty { claudeModels = models }
            if let kind = payload["feedback_mode"]?["kind"]?.stringValue {
                claudeFeedbackMode = ClaudeFeedbackMode(rawValue: kind) ?? .post
            }

        case .controlError(let requestId, let message):
            // Awaited requests report their own failures; this is the rest.
            guard requestId != "initialize" else { return }
            appendClaudeNotice(message, level: .error)

        case .userMessageAcknowledged(let uuid, let text):
            guard let match = claudeAwaitingReplay.firstIndex(where: { $0.payload == text }) else { return }
            let itemId = claudeAwaitingReplay.remove(at: match).itemId
            guard let index = claudeTimeline.firstIndex(where: { $0.id == itemId }) else { return }
            claudeTimeline[index].messageUuid = uuid
            claudeTimeline[index].forkPointUuid = claudeLastAssistantUuid

        case .hookCallback(let requestId, let callbackId, let input):
            handleClaudeHook(requestId: requestId, callbackId: callbackId, input: input)

        case .compacted(let trigger, let preTokens):
            claudePromptCache = (claudePromptCache ?? ClaudePromptCacheRecord()).compacted(at: Date())
            appendClaudeItem(.init(id: UUID().uuidString,
                                   kind: .compaction(trigger: trigger, freedTokens: preTokens, summary: nil)))

        case .promptSuggestion(let text):
            claudePromptSuggestion = text

        case .thinkingTokens(let estimate):
            claudeThinkingTokenEstimate = estimate

        case .promptCacheUsage(let messageId, let usage):
            if let updated = ClaudePromptCacheRecord.recording(
                claudePromptCache, messageId: messageId, requestAt: claudePromptCacheRequestAt,
                receivedAt: Date(), timestamp: nil, usage: usage
            ) {
                if updated.messageId != claudePromptCache?.messageId { claudePromptCacheRequestAt = nil }
                claudePromptCache = updated
            }

        case .compactSummary(let text):
            if let index = claudeTimeline.lastIndex(where: { if case .compaction = $0.kind { return true }; return false }),
               case .compaction(let trigger, let freed, _) = claudeTimeline[index].kind {
                claudeTimeline[index].kind = .compaction(trigger: trigger, freedTokens: freed, summary: text)
            }

        case .taskFrame(let subtype, let frame):
            ClaudeAgentTasks.apply(subtype, frame, to: &claudeAgentTasks)

        case .assistantMessageStored(let uuid):
            claudeLastAssistantUuid = uuid

        case .assistantTextStored(let blockId, let uuid):
            guard let itemId = claudeBlockIndex[blockId],
                  let index = claudeTimeline.firstIndex(where: { $0.id == itemId }) else { return }
            claudeTimeline[index].messageUuid = uuid

        case .textUpdated(let blockId, let text, let parent):
            noteClaudeTurnRunning()
            upsertClaudeTextBlock(blockId: blockId, text: text, parent: parent, isThinking: false)

        case .thinkingUpdated(let blockId, let text, let parent):
            noteClaudeTurnRunning()
            upsertClaudeTextBlock(blockId: blockId, text: text, parent: parent, isThinking: true)

        case .blockFinished(let blockId):
            guard let itemId = claudeBlockIndex[blockId],
                  let index = claudeTimeline.firstIndex(where: { $0.id == itemId }) else { return }
            switch claudeTimeline[index].kind {
            case .assistant(let text, _): claudeTimeline[index].kind = .assistant(text: text, isStreaming: false)
            case .thinking(let text, let wasStreaming):
                claudeTimeline[index].kind = .thinking(text: text, isStreaming: false)
                if wasStreaming, let started = claudeTimeline[index].timestamp {
                    claudeTimeline[index].thinkingMillis = Int(Date().timeIntervalSince(started) * 1000)
                }
                claudeThinkingTokenEstimate = nil
            default: break
            }

        case .toolStarted(let id, let name, let parent):
            noteClaudeTurnRunning()
            guard claudeToolIndex[id] == nil else { return }
            let itemId = "tool:\(id)"
            claudeToolIndex[id] = itemId
            appendClaudeItem(.init(
                id: itemId,
                kind: .tool(ClaudeToolCall(id: id, name: name, parentToolUseId: parent)),
                parentToolUseId: parent
            ))
            claudeStatus = ""

        case .toolInputUpdated(let id, let input):
            // A tool can be announced by an `assistant` snapshot before any
            // partial frame arrives; create the row on first sight either way.
            if claudeToolIndex[id] == nil {
                let itemId = "tool:\(id)"
                claudeToolIndex[id] = itemId
                appendClaudeItem(.init(id: itemId, kind: .tool(ClaudeToolCall(id: id, name: "Tool"))))
            }
            updateClaudeToolCall(id: id) { call in
                call.input = input
                if call.status == .pending { call.status = .running }
            }

        case .toolResult(let id, let text, let isError):
            updateClaudeToolCall(id: id) { call in
                call.resultText = text
                call.isError = isError
                // A denial already set `.denied`; don't overwrite that nuance.
                if call.status != .denied { call.status = isError ? .failed : .success }
                call.finishedAt = Date()
            }
            noteClaudeFileWrite(toolId: id)
            if !isError, let call = claudeTimeline.compactMap(\.toolCall).last(where: { $0.id == id }) {
                completeClaudeMilestones(ClaudeMilestone.completed(byTool: call.name, filePath: call.filePath))
            }

        case .permissionRequest(let request):
            claudePendingPermissions.append(request)
            if let toolUseId = request.toolUseId {
                updateClaudeToolCall(id: toolUseId) { $0.status = .awaitingPermission }
            }
            appendClaudeItem(.init(id: claudePermissionItemId(request.id), kind: .permission(request)))
            claudeStatus = "Waiting for your approval"
            // Edits are reviewed as a diff over the editor, as in VS Code.
            if claudeEditReview == nil { openClaudeEditReview(for: request) }

        case .permissionDenied(let toolUseId, let reason):
            updateClaudeToolCall(id: toolUseId) { call in
                call.status = .denied
                if call.resultText.isEmpty { call.resultText = reason }
                call.finishedAt = Date()
            }

        case .status(let status):
            claudeCLIStatus = status.isEmpty ? nil : status
            if !status.isEmpty { claudeStatus = Self.claudeStatusLabel(status) }

        case .notice(let text, let level):
            appendClaudeNotice(text, level: level)

        case .turnResult(let result):
            finishClaudeTurn(result)
            if let sessionId = claudeLastSessionId { claudeTurnCompleted(in: sessionId) }
        }
    }

    /// A turn the CLI began itself — a cut-off turn it continues after a
    /// relaunch — shows as running (working indicator, Stop) like one you
    /// sent. Its result ends it as usual.
    private func noteClaudeTurnRunning() {
        guard !claudeIsStreaming else { return }
        claudeIsStreaming = true
    }

    // MARK: - Timeline helpers

    private func claudePermissionItemId(_ requestId: String) -> String { "permission:\(requestId)" }

    private func appendClaudeItem(_ item: ClaudeTimelineItem) {
        claudeTimeline.append(item)
    }

    private func removeClaudeItem(id: String) {
        claudeTimeline.removeAll { $0.id == id }
    }

    func appendClaudeNotice(_ text: String, level: ClaudeNoticeLevel) {
        appendClaudeItem(.init(id: UUID().uuidString, kind: .notice(text: text, level: level)))
    }

    /// A notice in `conversation`, whichever tab is on screen.
    func appendClaudeNotice(_ text: String, level: ClaudeNoticeLevel, in conversation: ClaudeConversation) {
        withClaudeConversation(conversation) { appendClaudeNotice(text, level: level) }
    }

    /// Creates or updates the timeline row backing one streaming text block.
    private func upsertClaudeTextBlock(blockId: String, text: String, parent: String?, isThinking: Bool) {
        let kind: ClaudeTimelineItem.Kind = isThinking
            ? .thinking(text: text, isStreaming: true)
            : .assistant(text: text, isStreaming: true)

        if let itemId = claudeBlockIndex[blockId],
           let index = claudeTimeline.firstIndex(where: { $0.id == itemId }) {
            claudeTimeline[index].kind = kind
            return
        }

        let itemId = "block:\(blockId)"
        claudeBlockIndex[blockId] = itemId
        appendClaudeItem(.init(id: itemId, kind: kind, parentToolUseId: parent, timestamp: .now))
        claudeStatus = ""
    }

    /// Mutates a tool row in place, keyed by its `tool_use` id.
    private func updateClaudeToolCall(id: String, _ mutate: (inout ClaudeToolCall) -> Void) {
        guard let itemId = claudeToolIndex[id],
              let index = claudeTimeline.firstIndex(where: { $0.id == itemId }),
              case .tool(var call) = claudeTimeline[index].kind
        else { return }
        mutate(&call)
        claudeTimeline[index].kind = .tool(call)
    }

    /// Closes out a turn: records cost, marks streaming blocks final, and
    /// releases the next queued message.
    private func finishClaudeTurn(_ result: ClaudeTurnResult) {
        claudeCLIStatus = nil
        // Finished in a tab you weren't looking at.
        if claudeTarget !== claudeActiveConversation { claudeTarget.hasUnseenCompletion = true }
        claudeSessionCostUSD += result.costUSD
        claudeSessionTokens  += result.outputTokens + result.inputTokens

        for index in claudeTimeline.indices {
            switch claudeTimeline[index].kind {
            case .assistant(let text, true): claudeTimeline[index].kind = .assistant(text: text, isStreaming: false)
            case .thinking(let text, true):  claudeTimeline[index].kind = .thinking(text: text, isStreaming: false)
            default: break
            }
        }

        if result.isError, !result.text.isEmpty {
            appendClaudeNotice(result.text, level: .error)
        }
        // A turn that did real work gets a cost/timing rule under it; a bare
        // one-line answer does not need the furniture.
        if result.costUSD > 0 || result.durationMs > 1500 {
            appendClaudeItem(.init(id: "summary:\(UUID().uuidString)", kind: .summary(result)))
        }

        claudeIsStreaming = false
        claudeStatus = ""
        reloadClaudeTouchedTabs()
        refreshClaudeContextUsage()
        if !showClaudePanel { claudeFinishedWhileHidden = true }

        guard !claudeQueuedMessages.isEmpty else { return }
        let next = claudeQueuedMessages.removeFirst()
        claudeIsStreaming = true
        claudeStatus = "Thinking…"
        let service = claudeAgentService
        Task { await service.send(text: next) }
    }

    // MARK: - Editor sync

    /// Files the agent wrote during this turn, so open tabs can be refreshed.
    private func noteClaudeFileWrite(toolId id: String) {
        guard let itemId = claudeToolIndex[id],
              let index = claudeTimeline.firstIndex(where: { $0.id == itemId }),
              case .tool(let call) = claudeTimeline[index].kind,
              call.isMutating, call.status == .success,
              let path = call.filePath
        else { return }
        claudeTouchedPaths.insert(path)
    }

    /// Reloads any open tab the agent edited, so the editor never shows stale
    /// text after a turn. Tabs with unsaved edits are left alone — the
    /// existing external-change banner handles that conflict.
    private func reloadClaudeTouchedTabs() {
        let paths = claudeTouchedPaths
        claudeTouchedPaths = []
        guard !paths.isEmpty else { return }

        for path in paths {
            guard let index = openTabs.firstIndex(where: { $0.fileURL?.path == path }) else { continue }
            guard !openTabs[index].isDirty else {
                openTabs[index].externallyModified = true
                continue
            }
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            openTabs[index].content = text
        }
    }

    // MARK: - Formatting

    /// Maps the CLI's terse status codes to panel-facing text.
    static func claudeStatusLabel(_ status: String) -> String {
        switch status {
        case "requesting":  return "Thinking…"
        case "compacting":  return "Compacting context…"
        case "tool_use":    return "Running tools…"
        default:            return status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func claudeRequestFailureText(_ error: Error) -> String {
        switch error {
        case ClaudeAgentError.requestFailed(let message): return message
        case ClaudeAgentError.requestTimedOut:           return "the agent didn't answer."
        case ClaudeAgentError.notRunning:                return "the agent isn't running."
        default:                                         return error.localizedDescription
        }
    }

    static func claudeLaunchFailureText(_ error: Error) -> String {
        switch error {
        case ClaudeAgentError.binaryNotFound(let name):
            return "Couldn't find the `\(name)` CLI. Install Claude Code with "
                + "`curl -fsSL https://claude.ai/install.sh | bash`, then try again."
        case ClaudeAgentError.launchFailed(let reason):
            return "Couldn't start the Claude agent: \(reason)"
        default:
            return "Couldn't start the Claude agent: \(error.localizedDescription)"
        }
    }
}

// MARK: - @-mention files

extension AppState {

    /// Lists the workspace for @-mentions when the files, the root or the
    /// setting changed since the last list.
    func refreshClaudeMentionIndex() {
        guard let root = workspace?.rootURL else {
            claudeMentionIndex = quickOpenIndex
            return
        }
        let respect = claudeRespectGitIgnore
        let key = "\(root.path)|\(respect)|\(quickOpenIndexVersion)"
        guard key != claudeMentionIndexKey else { return }
        claudeMentionIndexKey = key
        if claudeMentionIndex.isEmpty { claudeMentionIndex = quickOpenIndex }
        let service = claudeMentionFileService
        claudeMentionIndexTask?.cancel()
        claudeMentionIndexTask = Task {
            let paths = await service.list(root: root, respectGitIgnore: respect)
            guard !Task.isCancelled, claudeMentionIndexKey == key else { return }
            let entries = await Task.detached(priority: .utility) {
                paths.map { ClaudeMentionFileService.entries($0, root: root) }
            }.value
            guard !Task.isCancelled, claudeMentionIndexKey == key else { return }
            claudeMentionIndex = entries ?? quickOpenIndex
        }
    }
}

// MARK: - Tool output

extension AppState {
    /// The extension's `fileOpener.openContent`: a tool's full input or
    /// output in a new editor tab, for text too long for its timeline box.
    func openClaudeContent(_ text: String, title: String) {
        var tab = TabModel(title: title)
        tab.content = text
        let side = focusedGroup
        var groupTabs = tabs(in: side)
        groupTabs.append(tab)
        setTabs(groupTabs, in: side)
        setActiveTabId(tab.id, in: side)
    }
}
