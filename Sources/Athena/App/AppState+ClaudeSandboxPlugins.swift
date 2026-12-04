// AppState+ClaudeSandboxPlugins.swift
// Athena — the Sandbox and Plugins dialogs: read from the session and the
// CLI, changed with `claude edit-sandbox-settings --json` and
// `claude plugin …`, as the extension does.
// Swift 6, strict concurrency.

import Foundation

extension AppState {

    // MARK: Sandbox

    func openClaudeSandbox() {
        claudeSandboxOpen = true
        claudeSandboxError = nil
        refreshClaudeSandbox()
    }

    func refreshClaudeSandbox() {
        let service = claudeAgentService
        Task { [weak self] in
            do {
                self?.claudeSandbox = ClaudeSandboxDialog(json: try await service.sandboxDialog())
            } catch {
                self?.claudeSandboxError = "Couldn't load the sandbox settings: \(Self.claudeRequestFailureText(error))"
            }
        }
    }

    /// `mode`, `allowUnsandboxedCommands` or `excludeCommand`.
    func editClaudeSandbox(_ edit: JSONValue) {
        Task {
            do {
                let input = try JSONEncoder().encode(edit)
                _ = try await claudeCLICommandService.edit("edit-sandbox-settings", request: input,
                                                           in: workspace?.rootURL, account: activeClaudeAccount, launch: claudeLaunchSettings)
                let clock = ContinuousClock()
                try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(400)))
                refreshClaudeSandbox()
            } catch {
                claudeSandboxError = Self.claudeMCPFailureText(error)
            }
        }
    }

    // MARK: Plugins

    func openClaudePlugins() {
        claudePluginsOpen = true
        claudePluginsError = nil
        claudeMarketplaceError = nil
        refreshClaudePlugins()
        refreshClaudeMarketplaces()
    }

    // MARK: Marketplaces

    func refreshClaudeMarketplaces() {
        Task {
            guard let output = try? await claudeCLICommandService.run(
                ["plugin", "marketplace", "list", "--json"], in: workspace?.rootURL,
                account: activeClaudeAccount, launch: claudeLaunchSettings)
            else { return }
            claudeMarketplaces = ClaudeMarketplace.list(Self.jsonOutput(output))
        }
    }

    /// `claude plugin marketplace add <source>`: a GitHub owner/repo, a git
    /// URL, a URL or path to a marketplace.json, or a folder.
    func addClaudeMarketplace(_ source: String) {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        runClaudeMarketplaceCommand(["add", trimmed], busyKey: "", label: "Adding…",
                                    failure: "This marketplace wasn't added. Check that it's a GitHub owner/repo, a git URL, a URL or path to a marketplace.json file, or a folder that exists.")
    }

    func refreshClaudeMarketplace(_ name: String) {
        runClaudeMarketplaceCommand(["update", name], busyKey: name, label: "Refreshing…",
                                    failure: "Something went wrong refreshing this marketplace.")
    }

    func removeClaudeMarketplace(_ name: String) {
        runClaudeMarketplaceCommand(["remove", name], busyKey: name, label: "Removing…",
                                    failure: "Something went wrong removing this marketplace.")
    }

    private func runClaudeMarketplaceCommand(_ args: [String], busyKey: String, label: String, failure: String) {
        claudeMarketplaceBusy[busyKey] = label
        claudeMarketplaceError = nil
        Task {
            defer { claudeMarketplaceBusy[busyKey] = nil }
            do {
                try await claudeCLICommandService.run(["plugin", "marketplace"] + args, in: workspace?.rootURL,
                                                      account: activeClaudeAccount, launch: claudeLaunchSettings)
                refreshClaudeMarketplaces()
                refreshClaudePlugins()
            } catch {
                claudeMarketplaceError = failure + " " + Self.claudeMCPFailureText(error)
            }
        }
    }

    func refreshClaudePlugins() {
        Task {
            do {
                let output = try await claudeCLICommandService.run(["plugin", "list", "--json", "--available"],
                                                                   in: workspace?.rootURL, account: activeClaudeAccount, launch: claudeLaunchSettings)
                let json = try JSONDecoder().decode(JSONValue.self, from: Data(output.utf8))
                claudePluginCatalog = ClaudePluginCatalog(json: json)
            } catch {
                claudePluginsError = "Your plugins and marketplaces couldn't be loaded. \(Self.claudeMCPFailureText(error))"
            }
        }
    }

    /// Runs `claude plugin <args> --json`, then reloads the session's
    /// plugins and the list. A marketplace-declared command it wants to run
    /// is shown to you first (`pendingCommand`), as in the extension.
    func runClaudePluginCommand(_ args: [String], busy label: String, pluginId: String) {
        claudePluginBusy[pluginId] = label
        Task {
            defer { claudePluginBusy[pluginId] = nil }
            do {
                let output = try await claudeCLICommandService.run(["plugin"] + args + ["--json"],
                                                                   in: workspace?.rootURL, account: activeClaudeAccount, launch: claudeLaunchSettings)
                if let reply = Self.lastJSONLine(output), let shown = reply["shownCommand"],
                   let sha = shown["sha256"]?.stringValue {
                    claudePluginPendingCommand = ClaudePluginPendingCommand(
                        pluginId: pluginId, args: args, sha256: sha,
                        // The command as the CLI shows it; failing a known
                        // field, everything it reported.
                        command: shown["command"]?.stringValue ?? shown["display"]?.stringValue
                            ?? (try? String(decoding: JSONEncoder().encode(shown), as: UTF8.self)) ?? "")
                    return
                }
                try? await claudeAgentService.reloadPlugins()
                claudePluginsNeedRestart = true
                refreshClaudePlugins()
            } catch {
                claudePluginsError = Self.claudeMCPFailureText(error)
            }
        }
    }

    /// "Run command and install": the same command, accepting exactly the
    /// command that was shown.
    func acceptClaudePluginCommand() {
        guard let pending = claudePluginPendingCommand else { return }
        claudePluginPendingCommand = nil
        runClaudePluginCommand(pending.args + ["--accept-command", pending.sha256], busy: "Installing…", pluginId: pending.pluginId)
    }

    nonisolated static func lastJSONLine(_ output: String) -> JSONValue? {
        for line in output.split(separator: "\n").reversed() {
            if let value = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)), value.objectValue != nil {
                return value
            }
        }
        return nil
    }
}

/// A plugin install waiting on you to accept the command it runs.
struct ClaudePluginPendingCommand: Sendable, Equatable {
    let pluginId: String
    let args: [String]
    let sha256: String
    let command: String
}
