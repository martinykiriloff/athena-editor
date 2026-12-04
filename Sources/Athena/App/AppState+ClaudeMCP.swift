// AppState+ClaudeMCP.swift
// Athena — the MCP servers dialog: status, enable/disable, reconnect,
// sign in, add and remove — the extension's actions, over the same requests.
// Swift 6, strict concurrency.

@preconcurrency import AppKit

extension AppState {

    /// Opens the dialog (on `server`'s row, when given) and refreshes it.
    func openClaudeMCPDialog(focusing server: String? = nil) {
        claudeMCPFocus = server
        claudeMCPDialogOpen = true
        refreshClaudeMCPServers()
    }

    func refreshClaudeMCPServers() {
        let service = claudeAgentService
        let conversation = claudeTarget
        Task { [weak self] in
            do {
                let servers = try await service.mcpServers()
                conversation.claudeMCPServers = servers
                self?.claudeMCPError = nil
            } catch {
                self?.claudeMCPError = "Failed to load MCP servers: \(Self.claudeRequestFailureText(error))"
            }
        }
    }

    /// Runs one server action, marking the row busy, then refreshes.
    private func claudeMCPAction(_ server: String, _ label: String,
                                 _ work: @escaping @Sendable () async throws -> Void) {
        claudeMCPBusy[server] = label
        Task { [weak self] in
            do {
                try await work()
            } catch {
                self?.claudeMCPError = "\(label) failed: \(Self.claudeMCPFailureText(error))"
            }
            self?.claudeMCPBusy[server] = nil
            self?.refreshClaudeMCPServers()
        }
    }

    func setClaudeMCPServer(_ server: String, enabled: Bool) {
        let service = claudeAgentService
        claudeMCPAction(server, enabled ? "Enabling…" : "Disabling…") { try await service.mcpToggle(server, enabled: enabled) }
    }

    func reconnectClaudeMCPServer(_ server: String) {
        let service = claudeAgentService
        claudeMCPAction(server, "Reconnecting…") { try await service.mcpReconnect(server) }
    }

    /// Sign-in: claude.ai connectors on claude.ai; OAuth servers through the
    /// CLI, which hands back the page to open.
    func authenticateClaudeMCPServer(_ server: ClaudeMCPServer) {
        if server.configType == "claudeai-proxy" {
            NSWorkspace.shared.open(URL(string: "https://claude.ai/customize/connectors")!)
            claudeMCPAwaitingAuth = server.name
            return
        }
        let service = claudeAgentService
        let name = server.name
        claudeMCPBusy[name] = "Authenticating…"
        Task { [weak self] in
            do {
                let result = try await service.mcpAuthenticate(name)
                if let page = result.authUrl.flatMap(URL.init(string:)) { NSWorkspace.shared.open(page) }
                self?.claudeMCPAwaitingAuth = name
            } catch {
                self?.claudeMCPError = "Authentication failed: \(Self.claudeRequestFailureText(error))"
            }
            self?.claudeMCPBusy[name] = nil
            self?.refreshClaudeMCPServers()
        }
    }

    /// The browser's address after sign-in, when its page couldn't reach back.
    func submitClaudeMCPCallback(_ server: String, url: String) {
        let service = claudeAgentService
        claudeMCPAction(server, "Completing…") { try await service.mcpSubmitCallback(server, url: url) }
        claudeMCPAwaitingAuth = nil
    }

    func clearClaudeMCPAuth(_ server: String) {
        let service = claudeAgentService
        claudeMCPAction(server, "Clearing…") { try await service.mcpClearAuth(server) }
    }

    /// `claude mcp add …` in the project, then reconnects the session's servers.
    func addClaudeMCPServer(_ draft: ClaudeMCPServerDraft) async -> String? {
        if let problem = draft.problem { return problem }
        let secrets = draft.pairs.compactMap { pair -> String? in
            let separator: Character = draft.transport == .stdio ? "=" : ":"
            guard let index = pair.firstIndex(of: separator) else { return nil }
            return pair[pair.index(after: index)...].trimmingCharacters(in: .whitespaces)
        } + [draft.target]
        do {
            try await claudeCLICommandService.run(draft.addArguments, in: workspace?.rootURL,
                                                  account: activeClaudeAccount, launch: claudeLaunchSettings, secrets: secrets)
        } catch {
            return Self.claudeMCPFailureText(error)
        }
        // The running session picks the new server up on reconnect.
        try? await claudeAgentService.mcpReconnect(draft.name)
        refreshClaudeMCPServers()
        return nil
    }

    /// `claude mcp remove --scope … -- name`.
    func removeClaudeMCPServer(_ server: ClaudeMCPServer) {
        guard let scope = server.scope, server.isRemovable else { return }
        let commands = claudeCLICommandService
        let root = workspace?.rootURL
        let account = activeClaudeAccount
        claudeMCPAction(server.name, "Removing…") {
            try await commands.run(["mcp", "remove", "--scope", scope, "--", server.name], in: root, account: account)
        }
    }

    static func claudeMCPFailureText(_ error: Error) -> String {
        switch error {
        case ClaudeCLICommandError.binaryNotFound: return "Claude Code couldn't be found."
        case ClaudeCLICommandError.failed(let message): return message
        default: return claudeRequestFailureText(error)
        }
    }
}
