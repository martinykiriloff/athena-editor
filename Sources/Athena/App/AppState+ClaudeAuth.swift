// AppState+ClaudeAuth.swift
// Athena — signing the CLI in and out from the panel, as the extension does:
// claude_authenticate, then the browser (or a pasted code), then auth status.
// Swift 6, strict concurrency.

@preconcurrency import AppKit

extension AppState {

    // MARK: - Status

    /// Asks the CLI who it is signed in as. Signed out, the sign-in screen
    /// shows — unless `disableLoginPrompt` is on.
    func refreshClaudeAuthStatus() {
        let account = activeClaudeAccount
        let launch = claudeLaunchSettings
        let directory = workspace?.rootURL
        let service = claudeCLICommandService
        Task {
            guard let output = try? await service.run(["auth", "status", "--json"], in: directory,
                                                       account: account, launch: launch),
                  let json = Self.jsonOutput(output),
                  let status = ClaudeAuthStatus(json: json)
            else { return }
            claudeAuthStatus = status
            if !status.loggedIn, !claudeDisableLoginPrompt, claudeLoginStep == nil {
                claudeLoginStep = .choosing
            }
        }
    }

    // MARK: - Sign in

    /// "Switch account" — the sign-in screen, on request.
    func showClaudeLogin() {
        claudeLoginError = nil
        claudeLoginStep = .choosing
        showClaudePanel = true
    }

    /// Starts the browser sign-in on the active tab's CLI (started for it
    /// when it isn't running), opens the browser, and waits.
    func startClaudeLogin(_ method: ClaudeLoginMethod) {
        claudeLoginTask?.cancel()
        claudeLoginError = nil
        claudeLoginStep = .startingBrowser
        if claudeEventTask == nil { startClaudeSession(resuming: claudeResumableSessionId) }
        let service = claudeAgentService
        claudeLoginTask = Task {
            do {
                let urls = try await Self.retryingUntilRunning { try await service.authenticate(withClaudeAi: method == .claudeAi) }
                guard !Task.isCancelled else { return }
                claudeLoginStep = .continueInBrowser(url: urls.manualURL)
                if let url = URL(string: urls.automaticURL) { NSWorkspace.shared.open(url) }
                try await service.waitForSignIn()
                guard !Task.isCancelled else { return }
                claudeLoginStep = .signingIn
                await finishClaudeLogin()
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                claudeLoginError = Self.claudeErrorText(error)
                claudeLoginStep = .choosing
            }
        }
    }

    /// The code the sign-in page shows, pasted: "code#state".
    func submitClaudeLoginCode(_ pasted: String) {
        guard let (code, state) = Self.splitSignInCode(pasted) else { return }
        let service = claudeAgentService
        claudeLoginStep = .signingIn
        Task {
            do {
                try await service.submitSignInCode(code, state: state)
            } catch {
                claudeLoginError = Self.claudeErrorText(error)
            }
        }
    }

    /// "Back": stop waiting for the browser.
    func cancelClaudeLogin() {
        claudeLoginTask?.cancel()
        claudeLoginTask = nil
        claudeLoginError = nil
        claudeLoginStep = .choosing
    }

    /// Closes the sign-in screen (only offered while signed in).
    func dismissClaudeLogin() {
        claudeLoginTask?.cancel()
        claudeLoginTask = nil
        claudeLoginStep = nil
        claudeLoginError = nil
    }

    /// Reads the new account, then restarts idle tabs so every CLI uses it —
    /// the extension restarts its sessions at the next turn boundary.
    private func finishClaudeLogin() async {
        let output = try? await claudeCLICommandService.run(["auth", "status", "--json"], in: workspace?.rootURL,
                                                            account: activeClaudeAccount, launch: claudeLaunchSettings)
        guard let status = output.flatMap(Self.jsonOutput).flatMap(ClaudeAuthStatus.init(json:)), status.loggedIn else {
            claudeLoginError = "Failed to retrieve auth status after login"
            claudeLoginStep = .choosing
            return
        }
        claudeAuthStatus = status
        claudeLoginStep = nil
        claudeLoginTask = nil
        for conversation in claudeConversations where !conversation.claudeIsStreaming {
            withClaudeConversation(conversation) { startClaudeSession(resuming: claudeResumableSessionId) }
        }
    }

    // MARK: - Sign out

    /// `claude auth logout`, then the sign-in screen.
    func signOutOfClaude() {
        let account = activeClaudeAccount
        let launch = claudeLaunchSettings
        let service = claudeCLICommandService
        Task {
            do {
                try await service.run(["auth", "logout"], in: nil, account: account, launch: launch)
                appendClaudeNotice("Successfully logged out from Claude", level: .info)
            } catch {
                appendClaudeNotice("Failed to logout completely. Some credentials may remain.", level: .error)
            }
            claudeAuthStatus = nil
            refreshClaudeAuthStatus()
        }
    }

    // MARK: - Helpers

    /// A command's JSON reply: the whole output (`auth status --json` is
    /// pretty-printed), else its last line after progress text.
    nonisolated static func jsonOutput(_ output: String) -> JSONValue? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if let whole = try? JSONDecoder().decode(JSONValue.self, from: Data(trimmed.utf8)) { return whole }
        return lastJSONLine(output)
    }

    /// "code#state" as the sign-in page shows it, split as the extension
    /// does: no "#" means no state.
    nonisolated static func splitSignInCode(_ pasted: String) -> (code: String, state: String)? {
        let text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard let hash = text.firstIndex(of: "#") else { return (text, "") }
        return (String(text[..<hash]), String(text[text.index(after: hash)...]))
    }

    /// A just-started CLI answers control requests once it has read its
    /// input; until then the request reports "not running".
    private static func retryingUntilRunning<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
        let clock = ContinuousClock()
        for _ in 0..<50 {
            do { return try await body() } catch ClaudeAgentError.notRunning {
                try await clock.sleep(until: clock.now + .milliseconds(100))
            }
        }
        return try await body()
    }

    nonisolated static func claudeErrorText(_ error: Error) -> String {
        switch error {
        case ClaudeAgentError.requestFailed(let message): return message
        case ClaudeAgentError.requestTimedOut: return "Claude Code didn't answer. Try again."
        case ClaudeAgentError.notRunning: return "Claude Code isn't running."
        case ClaudeAgentError.binaryNotFound(let name): return "\(name) wasn't found. Install Claude Code."
        default: return error.localizedDescription
        }
    }
}
