// AppState+ClaudeChrome.swift
// Athena — Claude in Chrome, as the extension runs it: the dialog read from
// the session, "Enabled by default" changed with `claude
// edit-chrome-settings --json`, and the session connected by adding the
// `claude-in-chrome` MCP server (`claude --claude-in-chrome-mcp`).
// Swift 6, strict concurrency.

@preconcurrency import AppKit

extension AppState {

    /// How many times a change is re-read before saying it hasn't shown.
    static let claudeChromeRereads = 5

    // MARK: - Dialog

    func openClaudeChrome() {
        claudeChromeOpen = true
        claudeChromeError = nil
        claudeChromeNotice = nil
        claudeChromeInstallHint = false
        claudeChromeBrowsers = nil
        claudeChromeBrowserError = nil
        claudeChromeBrowserNotice = nil
        Task { await reloadClaudeChrome() }
    }

    /// Reads the dialog again, and the browsers once it's connected.
    func reloadClaudeChrome() async {
        do {
            let dialog = try await claudeAgentService.chromeDialog()
            claudeChrome = dialog
            if dialog.installed { claudeChromeInstallHint = false }
            if dialog.connected { await reloadClaudeChromeBrowsers() } else { claudeChromeBrowsers = nil }
        } catch {
            claudeChromeError = ClaudeChromeDialog.errorText(Self.claudeRequestFailureText(error))
        }
    }

    func reloadClaudeChromeBrowsers() async {
        do {
            claudeChromeBrowsers = try await claudeAgentService.chromeBrowsers()
            claudeChromeBrowserError = nil
        } catch {
            claudeChromeBrowserError = ClaudeChromeDialog.errorText(Self.claudeRequestFailureText(error))
        }
    }

    /// Install, permissions, reconnect: the CLI's links, in the browser.
    /// Reconnecting is followed by a fresh read.
    func openClaudeChromeLink(_ url: URL?, installing: Bool = false, reconnecting: Bool = false) {
        guard let url else { return }
        if installing { claudeChromeInstallHint = true }
        NSWorkspace.shared.open(url)
        if reconnecting { Task { await reloadClaudeChrome() } }
    }

    func selectClaudeChromeBrowser(_ browser: ClaudeChromeBrowser) {
        guard claudeChromeSwitchingTo == nil, !browser.current else { return }
        claudeChromeSwitchingTo = browser.deviceId
        claudeChromeBrowserError = nil
        claudeChromeBrowserNotice = nil
        Task {
            defer { claudeChromeSwitchingTo = nil }
            do {
                let name = try await claudeAgentService.selectChromeBrowser(browser.deviceId)
                claudeChromeBrowsers = claudeChromeBrowsers?.map { var b = $0; b.current = b.deviceId == browser.deviceId; return b }
                claudeChromeBrowserNotice = "Now using browser \"\(name ?? browser.name)\" for Chrome actions."
                await reloadClaudeChrome()
            } catch {
                claudeChromeBrowserError = "Couldn't switch browser: \(ClaudeChromeDialog.errorText(Self.claudeRequestFailureText(error)))"
            }
        }
    }

    // MARK: - Enabled by default

    /// Saves the setting, waits for the session to see it, then connects or
    /// disconnects this session to match — as the extension does.
    func setClaudeChromeEnabledByDefault(_ enabled: Bool) {
        guard !claudeChromeSaving, claudeChrome != nil else { return }
        claudeChromeSaving = true
        claudeChromeError = nil
        claudeChromeNotice = nil
        claudeChrome?.enabledByDefault = enabled
        Task {
            defer { claudeChromeSaving = false }
            do {
                let input = try JSONEncoder().encode(JSONValue.object(["enabledByDefault": .bool(enabled)]))
                _ = try await claudeCLICommandService.edit("edit-chrome-settings", request: input,
                                                           in: claudeTarget.workingDirectory ?? workspace?.rootURL,
                                                           account: activeClaudeAccount, launch: claudeLaunchSettings)
            } catch {
                claudeChromeError = Self.claudeMCPFailureText(error)
                await reloadClaudeChrome()
                return
            }
            var dialog = try? await claudeAgentService.chromeDialog()
            var reads = 0
            while dialog?.enabledByDefault != enabled, reads < Self.claudeChromeRereads {
                let clock = ContinuousClock()
                try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(300)))
                dialog = try? await claudeAgentService.chromeDialog()
                reads += 1
            }
            if let dialog { claudeChrome = dialog }
            guard let dialog, dialog.enabledByDefault == enabled else {
                claudeChromeNotice = "Saved, but this session still shows the previous value. It may not have picked the change up yet; reopen this dialog to check."
                return
            }
            if enabled {
                if dialog.atStartup { await connectClaudeChrome(bySetting: true) }
            } else {
                await disconnectClaudeChrome()
            }
            await reloadClaudeChrome()
        }
    }

    // MARK: - This session

    /// As a session starts: connect when "Enabled by default" says so.
    func connectClaudeChromeAtStartupIfEnabled() {
        guard claudeChromeAutoConnect, claudeAuthMethodLabel == "Claude AI" else { return }
        let service = claudeAgentService
        let generation = claudeSessionGeneration
        Task {
            guard let dialog = try? await service.chromeDialog(), generation == claudeSessionGeneration,
                  dialog.unavailableReason == nil, dialog.enabledByDefault, dialog.atStartup, !dialog.connected
            else { return }
            await connectClaudeChrome(bySetting: true)
        }
    }

    /// Adds the Chrome server to this session.
    func connectClaudeChrome(bySetting: Bool) async {
        guard let binary = ClaudeAgentService.resolveBinary(activeClaudeAccount.binaryName, extraPaths: ClaudeAgentService.searchPaths),
              let command = claudeLaunchSettings.command(binary: binary, arguments: ["--claude-in-chrome-mcp"])
        else {
            ClaudeLog.shared.warning("Claude in Chrome not connected: the claude binary wasn't found")
            return
        }
        do {
            // By the setting its tools ask first; asked for with @browser
            // that override is lifted.
            try await claudeAgentService.setMCPPermissionModeOverride(ClaudeChromeDialog.serverName,
                                                                     mode: bySetting ? "default" : nil)
            try await claudeAgentService.setChromeMCPServer(command)
        } catch {
            ClaudeLog.shared.warning("Claude in Chrome did not connect: \(Self.claudeRequestFailureText(error))")
        }
    }

    func disconnectClaudeChrome() async {
        do {
            try await claudeAgentService.setChromeMCPServer(nil)
        } catch {
            ClaudeLog.shared.warning("Claude in Chrome did not disconnect: \(Self.claudeRequestFailureText(error))")
        }
    }
}
