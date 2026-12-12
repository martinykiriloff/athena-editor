// AppState+ClaudeMenu.swift
// Athena — what the Claude command menu ("/") offers and does.
// Swift 6, strict concurrency.

@preconcurrency import AppKit

extension AppState {

    /// The command menu's entries right now.
    var claudeCommandMenuItems: [ClaudeMenuItem] {
        ClaudeCommandMenu.items(
            thinkingOn: claudeThinkingEnabled,
            focusViewOn: claudeFocusView,
            cliCommands: claudeSlashCommands,
            effortLevel: claudeEffortLevel,
            effortAvailable: !claudeEffortLevels.isEmpty,
            fastModeAvailable: claudeCurrentModel?.supportsFastMode == true,
            mcpServers: claudeMCPServers.isEmpty
                ? (claudeSessionInfo?.mcpServers.map(\.name) ?? [])
                : claudeMCPServers.map(\.name),
            signedIn: claudeAuthStatus?.loggedIn == true,
            chromeAvailable: claudeAuthStatus?.loggedIn == true && claudeAuthMethodLabel == "Claude AI",
            thinkingAvailable: claudeCurrentModel?.supportsThinkingOff != false
        )
    }

    /// Runs a menu action that needs no view of its own. Returns `false`
    /// for those the panel handles (pickers, file dialogs, Settings).
    @discardableResult
    func performClaudeMenuAction(_ action: ClaudeMenuAction) -> Bool {
        switch action {
        case .rewind:               claudeRewindPickerOpen = true
        case .exportConversation:   exportClaudeConversation()
        case .bookmarks:            claudeShowBookmarks.toggle()
        case .clearConversation:    newClaudeConversation()
        case .newConversation:      openClaudeConversationTab()
        case .thinking:             setClaudeThinking(!claudeThinkingEnabled)
        case .focusView:            setClaudeFocusView(!claudeFocusView)
        case .switchAccount:        showClaudeLogin()
        case .signOut:              signOutOfClaude()
        case .instructions:         openClaudeCustomize(.memory)
        case .hooks:                openClaudeCustomize(.hooks)
        case .memory:               openClaudeCustomize(.memory)
        case .slashCommands:        openClaudeCustomize(.skills)
        case .sandbox:              openClaudeSandbox()
        case .chrome:               openClaudeChrome()
        case .plugins:              openClaudePlugins()
        case .openInTerminal:       openClaudeInTerminal()
        case .helpDocs:             NSWorkspace.shared.open(Self.claudeHelpURL)
        case .status:               claudeInfoDialog = .status
        case .outputStyles:         claudeOutputStylePickerOpen = true
        case .mcpServers:           openClaudeMCPDialog()
        case .permissions:          openClaudePermissionsDialog()
        case .mcpServer(let name):  openClaudeMCPDialog(focusing: name)
        case .accountUsage:         claudeInfoDialog = .accountUsage
        case .effort:               cycleClaudeEffort()
        case .fastMode:             sendClaudeMessage("/fast")
        case .feedback:             openClaudeFeedbackForm()
        case .sideQuestion:         claudeSideQuestionOpen = true
        case .attachFile, .mentionFile, .switchModel, .resumeConversation, .generalConfig:
            return false
        }
        return true
    }

    static let claudeHelpURL = URL(string: "https://code.claude.com/docs/en/vs-code")!

    /// "Instructions": the project's CLAUDE.md in the editor, created empty
    /// when there isn't one yet.
    func openClaudeInstructions() {
        guard let root = workspace?.rootURL else {
            appendClaudeNotice("Open a folder to edit its CLAUDE.md.", level: .info)
            return
        }
        let file = root.appending(path: "CLAUDE.md")
        if !FileManager.default.fileExists(atPath: file.path) {
            guard FileManager.default.createFile(atPath: file.path, contents: Data()) else {
                appendClaudeNotice("Couldn't create CLAUDE.md in \(root.lastPathComponent).", level: .error)
                return
            }
        }
        Task { await openFile(file) }
    }

    /// "Open Claude in Terminal": the CLI in a new terminal tab, for this
    /// account, in the project folder.
    func openClaudeInTerminal() {
        let account = activeClaudeAccount
        var command = TerminalSession.shellQuoted(account.binaryName)
        if let config = account.configDirectory {
            command = "CLAUDE_CONFIG_DIR=\(TerminalSession.shellQuoted(config)) " + command
        }
        newTerminalSession(running: command)
        activeBottomPanel = .terminal
        showBottomPanel = true
    }

    /// Where "Manage usage on claude.ai" goes: the admin page for team and
    /// enterprise plans.
    static func claudeUsageURL(subscription: String?) -> URL {
        let admin = subscription == "team" || subscription == "enterprise"
        return URL(string: admin ? "https://claude.ai/admin-settings/usage" : "https://claude.ai/settings/usage")!
    }

    /// Account & usage's "Auth method".
    var claudeAuthMethodLabel: String {
        if let provider = claudeAccountInfo.apiProvider, provider != "firstParty" { return provider }
        switch claudeSessionInfo?.apiKeySource {
        case nil, "", "none": return "Claude AI"
        default:              return "API Key"
        }
    }

    /// Compacts the conversation now (the CLI's `/compact`).
    func compactClaudeConversation() {
        sendClaudeMessage("/compact")
    }
}

// MARK: - Usage fix

extension AppState {

    /// Account & Usage → "Fix…": asks for usage again so a fix the CLI has
    /// since withdrawn isn't sent, then sends its prompts into the session
    /// (queued behind a running turn), as the extension does.
    func applyClaudeUsageFix(_ fix: ClaudeUsage.Attribution.Fix) async {
        claudeInfoDialog = nil
        let usage = try? await claudeAgentService.usage()
        guard let behaviors = usage?.behaviors, behaviors.day.fix != nil || behaviors.week.fix != nil else {
            appendClaudeNotice("The usage fix wasn’t fully sent. Open usage and try again.", level: .warning)
            return
        }
        for message in fix.messages {
            sendClaudeMessage(message, fromComposer: false)
        }
    }
}

// MARK: - Output style builder

extension AppState {

    /// The folder this project's styles go in, where Claude runs.
    var claudeOutputStyleProjectRoot: URL? { claudeTarget.workingDirectory ?? workspace?.rootURL }

    /// The user's styles folder: the CLI's own answer, except through a
    /// process wrapper (which may run the CLI elsewhere) — then this Mac's.
    var claudeUserOutputStylesDirectory: URL {
        ClaudeOutputStyleService.userDirectory(
            reported: claudeProcessWrapper.isEmpty ? claudeUserOutputStylesDir : nil,
            configHome: activeClaudeAccount.configDirectory)
    }

    /// Saves a built style, has the CLI re-read its styles, and — when the
    /// CLI lists it — switches to it if asked and shows the style menu.
    func saveClaudeOutputStyle(_ draft: ClaudeOutputStyleDraft, level: ClaudeOutputStyleDraft.Level,
                               replace: Bool, switchNow: Bool) async -> ClaudeOutputStyleDraft.SaveOutcome {
        guard let root = claudeOutputStyleProjectRoot else { return .failed("Open a folder first.") }
        let result: ClaudeOutputStyleService.SaveResult
        do {
            result = try await claudeOutputStyleService.save(draft, level: level, projectRoot: root,
                                                             userDirectory: claudeUserOutputStylesDirectory, replace: replace)
        } catch let error as ClaudeOutputStyleError {
            return .failed(error.message)
        } catch {
            return .failed(error.localizedDescription)
        }
        guard case .saved(let file) = result else { return .exists }

        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let styles: [String]
        do {
            styles = try await claudeAgentService.reloadOutputStyles()
        } catch {
            ClaudeLog.shared.warning("Output style saved at \(file.path) but the CLI could not reload its style list: \(Self.claudeRequestFailureText(error))")
            return .savedWithoutReload
        }
        claudeOutputStyles = styles
        guard styles.contains(name) else { return .savedWithoutReload }
        if switchNow { setClaudeOutputStyle(name) }
        claudeOutputStyleBuilderOpen = false
        claudeOutputStylePickerOpen = true
        return .saved
    }
}
