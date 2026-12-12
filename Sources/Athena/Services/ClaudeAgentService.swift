// ClaudeAgentService.swift
// Athena — a long-lived `claude` CLI agent session over the stream-json protocol.
// Swift 6, strict concurrency.

import Foundation

// MARK: - Configuration

/// Everything needed to launch one agent session.
struct ClaudeAgentConfig: Sendable {
    var account: ClaudeAccount = .personal
    var workingDirectory: URL?
    /// Extra roots the agent may touch (`--add-dir`).
    var additionalDirectories: [URL] = []
    var model: ClaudeModelOption = .auto
    var permissionMode: ClaudePermissionMode = .normal
    /// Resume an earlier conversation instead of starting fresh.
    var resumeSessionId: String?
    /// With `resumeSessionId`: continue under a new session id, leaving the
    /// original conversation untouched (`--fork-session`).
    var forkSession: Bool = false
    /// With `resumeSessionId`: drop everything after this message
    /// (`--resume-session-at`) — the fork point of "fork from here".
    var resumeAtMessageId: String?
    /// Register the editor hooks (autosave, diagnostics). Only a session
    /// whose events someone answers may: the CLI waits for each
    /// `hook_callback` reply.
    var registerIDEHooks: Bool = false
    /// Extra environment and the process wrapper (settings).
    var launch = ClaudeLaunchSettings()
    /// With `resumeSessionId`: let the CLI continue a turn the last process
    /// didn't finish (the extension's continueAfterReload).
    var continueInterruptedTurn = false
}

// MARK: - Errors

enum ClaudeAgentError: Error, Sendable {
    case binaryNotFound(String)
    case launchFailed(String)
    case notRunning
    /// The CLI answered a control request with an error.
    case requestFailed(String)
    /// The CLI did not answer a control request in time.
    case requestTimedOut(String)
}

// MARK: - ClaudeAgentService

/// Owns one `claude --print --input-format stream-json` child process for the
/// lifetime of a conversation.
///
/// Unlike a one-shot `--print` invocation, the process stays alive across
/// turns, so the CLI keeps its own conversation state, its tool loop, its
/// session id and its permission bookkeeping — which is what makes tool-call
/// streaming, mid-turn permission prompts and interrupts possible at all.
actor ClaudeAgentService {

    // MARK: State

    private var process: Process?
    private var stdinHandle: FileHandle?
    private var decoder = ClaudeStreamDecoder()
    private var continuation: AsyncStream<ClaudeAgentEvent>.Continuation?
    private var pumpTask: Task<Void, Never>?
    private var stderrBuffer = ""
    private var controlRequestCounter = 0
    /// Bumped on every `start`. The pump task carries the generation it was
    /// created for: cancelling a task does not stop its `AsyncStream` from
    /// draining, so without this a torn-down session's pump could finish and
    /// clear the state of the session that replaced it.
    private var generation = 0

    /// True between a successful `start(...)` and the process exiting.
    private(set) var isRunning = false

    /// Control requests awaiting their `control_response`, by request id.
    private var pendingRequests: [String: CheckedContinuation<JSONValue, Error>] = [:]

    // MARK: - Lifecycle

    /// Launches the agent and returns the event stream for its whole lifetime.
    /// The stream finishes when the process exits or `stop()` is called.
    func start(config: ClaudeAgentConfig) throws -> AsyncStream<ClaudeAgentEvent> {
        stop()

        let extraPaths = Self.searchPaths
        let binary = Self.resolveBinary(config.account.binaryName, extraPaths: extraPaths)
        guard let command = config.launch.command(binary: binary, arguments: Self.arguments(for: config)) else {
            throw ClaudeAgentError.binaryNotFound(config.account.binaryName)
        }

        let process = Process()
        let inPipe  = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()

        process.executableURL  = URL(fileURLWithPath: command.executable)
        process.arguments      = command.arguments
        process.standardInput  = inPipe
        process.standardOutput = outPipe
        process.standardError  = errPipe
        process.environment    = Self.environment(for: config, extraPaths: extraPaths)
        if let cwd = config.workingDirectory {
            process.currentDirectoryURL = cwd
        }

        // Raw stdout lines are handed to a consumer task rather than decoded
        // in the readability handler: the decoder is actor state, and the
        // handler fires on an arbitrary Dispatch thread.
        let (lines, lineContinuation) = AsyncStream<String>.makeStream(bufferingPolicy: .unbounded)
        let splitter = LineSplitter { lineContinuation.yield($0) }

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                splitter.flush()
                lineContinuation.finish()
                handle.readabilityHandler = nil
                return
            }
            splitter.consume(data)
        }

        let stderrSink = ErrorSink()
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            if let text = String(data: data, encoding: .utf8) {
                stderrSink.append(text)
                ClaudeLog.shared.warning("[stderr] " + text)
            }
        }

        let (events, eventContinuation) = AsyncStream<ClaudeAgentEvent>.makeStream(bufferingPolicy: .unbounded)

        ClaudeLog.shared.info("Launching Claude: " + ClaudeLog.commandLine(command.executable, command.arguments)
                              + " (in \(config.workingDirectory?.path ?? FileManager.default.currentDirectoryPath))")
        let names = config.launch.environmentVariables.map(\.name).filter { !$0.isEmpty }
        if !names.isEmpty { ClaudeLog.shared.info("With environment variables: " + names.joined(separator: ", ")) }
        do {
            try process.run()
        } catch {
            lineContinuation.finish()
            eventContinuation.finish()
            ClaudeLog.shared.error("Claude didn't start: \(error.localizedDescription)")
            throw ClaudeAgentError.launchFailed(error.localizedDescription)
        }
        ClaudeLog.shared.info("Claude started (pid \(process.processIdentifier))")

        generation += 1
        let generation = self.generation

        self.process      = process
        self.stdinHandle  = inPipe.fileHandleForWriting
        self.continuation = eventContinuation
        self.decoder      = ClaudeStreamDecoder()
        self.stderrBuffer = ""
        self.isRunning    = true

        // Terminating the child closes stdout, which finishes `lines`, which
        // ends the pump task below — so exit is observed through one path.
        process.terminationHandler = { _ in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            splitter.flush()
            lineContinuation.finish()
        }

        pumpTask = Task { [weak self] in
            for await line in lines {
                await self?.handle(line: line, generation: generation)
            }
            await self?.finish(stderr: stderrSink.text, generation: generation)
        }

        // The SDK handshake: the CLI answers with the live command catalogue
        // (skills, plugins, project commands) for this machine.
        sendControlRequest(subtype: "initialize", fields: config.registerIDEHooks ? ["hooks": Self.ideHooks] : [:],
                           requestId: "initialize")

        return events
    }

    /// Terminates the child process and finishes the event stream.
    func stop() {
        failPendingRequests(ClaudeAgentError.notRunning)
        pumpTask?.cancel()
        pumpTask = nil
        if let process, process.isRunning {
            process.terminate()
        }
        try? stdinHandle?.close()
        process       = nil
        stdinHandle   = nil
        isRunning     = false
        continuation?.finish()
        continuation  = nil
    }

    // MARK: - Sending

    /// Queues a user turn. The CLI accepts input at any time; a message sent
    /// mid-turn is picked up once the current turn ends.
    func send(text: String) {
        let message: [String: Any] = [
            "type": "user",
            "message": ["role": "user", "content": [["type": "text", "text": text]]],
        ]
        write(message)
    }

    /// Answers a `can_use_tool` control request.
    func respond(to request: ClaudePermissionRequest, decision: ClaudePermissionDecision) {
        var payload: [String: Any]

        switch decision {
        case .allowOnce:
            payload = [
                "behavior": "allow",
                "updatedInput": request.input.foundationObject,
                "decisionClassification": "user_temporary",
            ]

        case .allowAlways(let suggestions):
            payload = [
                "behavior": "allow",
                "updatedInput": request.input.foundationObject,
                "updatedPermissions": suggestions.map(\.raw.foundationObject),
                "decisionClassification": "user_permanent",
            ]

        case .allowEditedAlways(let input, let suggestions):
            payload = [
                "behavior": "allow",
                "updatedInput": input.foundationObject,
                "updatedPermissions": suggestions.map(\.raw.foundationObject),
                "decisionClassification": "user_permanent",
            ]

        case .allowEdited(let input):
            payload = [
                "behavior": "allow",
                "updatedInput": input.foundationObject,
                "decisionClassification": "user_temporary",
            ]

        case .stop(let message):
            payload = [
                "behavior": "deny",
                "message": message,
                "interrupt": true,
                "decisionClassification": "user_reject",
            ]

        case .deny(let message):
            payload = [
                "behavior": "deny",
                "message": message ?? ClaudePermissionDecision.rejectedAndStop,
                // A bare No stops the turn, as in the extension.
                "interrupt": message == nil,
                "decisionClassification": "user_reject",
            ]
        }

        write([
            "type": "control_response",
            "response": [
                "subtype": "success",
                "request_id": request.id,
                "response": payload,
            ],
        ])
    }

    /// The extension's IDE hooks: remember diagnostics before an edit, save
    /// an open file before Claude reads or writes it, report new diagnostics
    /// after an edit. Each fires a `hook_callback` the panel answers.
    static var ideHooks: [String: Any] { [
        "PreToolUse": [
            ["matcher": "Edit|Write|MultiEdit", "hookCallbackIds": [IDEHook.baseline]],
            ["matcher": "Edit|Write|Read", "hookCallbackIds": [IDEHook.autosave]],
        ],
        "PostToolUse": [
            ["matcher": "Edit|Write|MultiEdit", "hookCallbackIds": [IDEHook.diagnostics]],
        ],
    ] }

    enum IDEHook {
        static let baseline = "athena_diagnostics_baseline"
        static let autosave = "athena_autosave"
        static let diagnostics = "athena_diagnostics"
    }

    /// Answers a `hook_callback`.
    func respondToHook(_ requestId: String, output: JSONValue) {
        write([
            "type": "control_response",
            "response": ["subtype": "success", "request_id": requestId, "response": output.foundationObject],
        ])
    }

    /// Interrupts the running turn — the CLI's Escape.
    func interrupt() {
        sendControlRequest(subtype: "interrupt", fields: [:])
    }

    /// Switches models without restarting the conversation.
    func setModel(_ model: ClaudeModelOption) {
        sendControlRequest(subtype: "set_model", fields: ["model": model.alias as Any? ?? NSNull()])
    }

    /// Switches permission mode without restarting the conversation.
    /// Throws when the CLI refuses the mode (e.g. Auto isn't available).
    func setPermissionMode(_ mode: ClaudePermissionMode) async throws {
        _ = try await request(subtype: "set_permission_mode", fields: ["mode": mode.cliValue])
    }

    /// Turns extended thinking off (`0`) or back to the model default (`nil`).
    func setThinking(enabled: Bool) async throws {
        _ = try await request(
            subtype: "set_max_thinking_tokens",
            fields: ["max_thinking_tokens": enabled ? NSNull() : 0]
        )
    }

    /// How full the context window is right now.
    func contextUsage() async throws -> ClaudeContextUsage? {
        ClaudeContextUsage(json: try await request(subtype: "get_context_usage", fields: [:]))
    }

    /// Restores files to their state before the user message `uuid`. With
    /// `dryRun`, only reports what would change.
    func rewindFiles(toBefore uuid: String, dryRun: Bool) async throws -> ClaudeRewindResult {
        let response = try await request(
            subtype: "rewind_files",
            fields: ["user_message_id": uuid, "dry_run": dryRun]
        )
        return ClaudeRewindResult(json: response)
    }

    // MARK: - Settings

    /// Writes settings to one of the CLI's settings files ("userSettings",
    /// "localSettings"), as the extension's pickers do.
    func updateSettings(source: String, _ settings: [String: Any]) async throws {
        _ = try await request(subtype: "update_settings", fields: ["source": source, "settings": settings])
    }

    /// Applies session settings (effort level, fast mode…) the way the
    /// extension does: `apply_flag_settings`.
    func applyFlagSettings(_ settings: [String: Any]) async throws {
        _ = try await request(subtype: "apply_flag_settings", fields: ["settings": settings])
    }

    /// The CLI's settings: `effective` (merged) and where each came from.
    func settings() async throws -> JSONValue {
        try await request(subtype: "get_settings", fields: [:])
    }

    /// Version, session, account, model and server details.
    func status() async throws -> [ClaudeStatusSection] {
        ClaudeStatusSection.sections(from: try await request(subtype: "get_status", fields: [:]))
    }

    /// Re-reads the output-style folders (a style saved mid-session is
    /// otherwise unseen until the next one) and returns the style names.
    func reloadOutputStyles() async throws -> [String] {
        let payload = try await request(subtype: "reload_output_styles", fields: [:])
        return (payload["available_output_styles"]?.arrayValue ?? []).compactMap(\.stringValue)
    }

    /// Plan limits and this session's totals.
    func usage() async throws -> ClaudeUsage {
        ClaudeUsage(json: try await request(subtype: "get_usage", fields: [:]))
    }

    // MARK: - Permission rules

    func permissionRules() async throws -> ClaudePermissionRules {
        ClaudePermissionRules(json: try await request(subtype: "list_permission_rules", fields: [:]))
    }

    /// A short title for a conversation from its first prompt.
    func generateSessionTitle(from description: String) async throws -> String? {
        try await request(subtype: "generate_session_title", fields: ["description": description])["title"]?.stringValue
    }

    /// Titles the session (`rename_session`), as the extension's tab rename.
    func renameSession(_ sessionId: String, title: String) async throws {
        _ = try await request(subtype: "rename_session", fields: ["title": title, "source": "host", "session_id": sessionId])
    }

    // MARK: - Agents, background tasks, side questions

    /// A quick question that doesn't interrupt the conversation.
    /// `history` is the side thread so far.
    func sideQuestion(_ question: String, history: [(question: String, response: String)]) async throws -> String? {
        var fields: [String: Any] = ["question": question]
        if !history.isEmpty {
            fields["history"] = history.map { ["question": $0.question, "response": $0.response] }
        }
        let response = try await request(subtype: "side_question", fields: fields)
        if let error = response["error"]?.stringValue { throw ClaudeAgentError.requestFailed(error) }
        return response["response"]?.stringValue
    }

    /// "Run in background" for a running call; false when it couldn't move.
    func runInBackground(toolUseId: String) async throws -> Bool {
        try await request(subtype: "background_tasks", fields: ["tool_use_id": toolUseId])["backgrounded"]?.boolValue ?? true
    }

    func stopTask(_ taskId: String) async throws {
        _ = try await request(subtype: "stop_task", fields: ["task_id": taskId])
    }

    func taskOutput(_ taskId: String) async throws -> (output: String, truncated: Bool) {
        let response = try await request(subtype: "get_task_output", fields: ["task_id": taskId])
        return (response["output"]?.stringValue ?? "", response["truncated"]?.boolValue ?? false)
    }

    // MARK: - Customize dialogs

    func hooksListing() async throws -> ClaudeHooksListing {
        ClaudeHooksListing(json: try await request(subtype: "get_hooks_listing", fields: [:]))
    }

    func memoryDialog() async throws -> ClaudeMemoryDialog {
        ClaudeMemoryDialog(json: try await request(subtype: "get_memory_dialog", fields: [:]))
    }

    func skills() async throws -> [ClaudeSkill] {
        let response = try await request(subtype: "get_skills_dialog", fields: [:])
        return (response["skills"]?.arrayValue ?? []).map(ClaudeSkill.init(json:))
    }

    func sandboxDialog() async throws -> JSONValue {
        try await request(subtype: "get_sandbox_dialog", fields: [:])
    }

    // MARK: Claude in Chrome

    func chromeDialog() async throws -> ClaudeChromeDialog {
        ClaudeChromeDialog(json: try await request(subtype: "get_chrome_dialog", fields: [:]))
    }

    /// Fails unless Claude in Chrome is connected in this session.
    func chromeBrowsers() async throws -> [ClaudeChromeBrowser] {
        ClaudeChromeBrowser.list(try await request(subtype: "get_chrome_browsers", fields: [:]))
    }

    /// Returns the chosen browser's name, when the CLI knows it.
    func selectChromeBrowser(_ deviceId: String) async throws -> String? {
        try await request(subtype: "select_chrome_browser", fields: ["device_id": deviceId])["name"]?.stringValue
    }

    /// Sets the MCP servers this session was given at run time (not those
    /// from config files): Claude in Chrome's (`claude
    /// --claude-in-chrome-mcp`), or none. Athena adds no other.
    func setChromeMCPServer(_ command: (executable: String, arguments: [String])?) async throws {
        var servers: [String: Any] = [:]
        if let command {
            servers[ClaudeChromeDialog.serverName] = ["type": "stdio", "command": command.executable, "args": command.arguments]
        }
        _ = try await request(subtype: "mcp_set_servers", fields: ["servers": servers])
    }

    /// `mode` nil lifts the override.
    func setMCPPermissionModeOverride(_ server: String, mode: String?) async throws {
        _ = try await request(subtype: "set_mcp_permission_mode_override",
                              fields: ["serverName": server, "mode": mode ?? NSNull()])
    }

    // MARK: - Sign-in

    /// Starts the CLI's browser sign-in (`claude_authenticate`): the URL to
    /// show for copying, and the one to open.
    func authenticate(withClaudeAi: Bool) async throws -> (manualURL: String, automaticURL: String) {
        let reply = try await request(subtype: "claude_authenticate", fields: ["loginWithClaudeAi": withClaudeAi])
        guard let manual = reply["manualUrl"]?.stringValue, let automatic = reply["automaticUrl"]?.stringValue else {
            throw ClaudeAgentError.requestFailed("Claude Code didn't return a sign-in address.")
        }
        return (manual, automatic)
    }

    /// Returns once the browser sign-in finishes (`claude_oauth_wait_for_completion`);
    /// no time limit. Cancelling the task stops waiting, as the extension's
    /// Back does — the CLI is not told.
    func waitForSignIn() async throws {
        let requestId = nextRequestId()
        try await withTaskCancellationHandler {
            _ = try await request(subtype: "claude_oauth_wait_for_completion", fields: [:],
                                  requestId: requestId, timeout: nil)
        } onCancel: {
            Task { await self.failRequest(requestId, CancellationError()) }
        }
    }

    /// A code pasted from the sign-in page (`claude_oauth_callback`).
    func submitSignInCode(_ code: String, state: String) async throws {
        _ = try await request(subtype: "claude_oauth_callback", fields: ["authorizationCode": code, "state": state])
    }

    /// Picks up plugin changes in the running session.
    func reloadPlugins() async throws {
        _ = try await request(subtype: "reload_plugins", fields: [:])
    }

    // MARK: - MCP servers

    func mcpServers() async throws -> [ClaudeMCPServer] {
        let response = try await request(subtype: "mcp_status", fields: [:])
        return (response["mcpServers"]?.arrayValue ?? []).map(ClaudeMCPServer.init(json:))
    }

    func mcpToggle(_ name: String, enabled: Bool) async throws {
        _ = try await request(subtype: "mcp_toggle", fields: ["serverName": name, "enabled": enabled])
    }

    func mcpReconnect(_ name: String) async throws {
        _ = try await request(subtype: "mcp_reconnect", fields: ["serverName": name])
    }

    /// Starts an OAuth sign-in; returns the page to open in the browser.
    func mcpAuthenticate(_ name: String) async throws -> (authUrl: String?, requiresUserAction: Bool) {
        let response = try await request(subtype: "mcp_authenticate", fields: ["serverName": name])
        if let error = response["error"]?.stringValue { throw ClaudeAgentError.requestFailed(error) }
        return (response["authUrl"]?.stringValue, response["requiresUserAction"]?.boolValue ?? false)
    }

    /// The browser's redirect URL, when its page couldn't reach the CLI.
    func mcpSubmitCallback(_ name: String, url: String) async throws {
        let response = try await request(subtype: "mcp_oauth_callback_url", fields: ["serverName": name, "callbackUrl": url])
        if let error = response["error"]?.stringValue { throw ClaudeAgentError.requestFailed(error) }
    }

    func mcpClearAuth(_ name: String) async throws {
        let response = try await request(subtype: "mcp_clear_auth", fields: ["serverName": name])
        if let error = response["error"]?.stringValue { throw ClaudeAgentError.requestFailed(error) }
    }

    // MARK: - Feedback and export

    /// Rates one reply (`surface` is where the thumbs were: "assistant_text").
    /// Rating it again with the same sentiment clears it (`cleared`).
    func rateMessage(uuid: String, rating: ClaudeRating, cleared: Bool) async throws {
        _ = try await request(subtype: "message_rated", fields: [
            "messageUuid": uuid, "sentiment": rating.rawValue, "surface": "assistant_text", "cleared": cleared,
        ])
    }

    /// Sends feedback text from the IDE. Returns the CLI's feedback id, or
    /// the local bundle path when feedback is saved locally.
    func submitFeedback(_ description: String, saveLocally: Bool) async throws -> (id: String?, bundlePath: String?) {
        let response = try await request(subtype: "submit_feedback", fields: [
            "description": description, "surface": "ide", "save_locally": saveLocally,
        ])
        if let reason = response["unavailable_reason"]?.stringValue ?? response["failure_reason"]?.stringValue {
            throw ClaudeAgentError.requestFailed(reason)
        }
        return (response["feedback_id"]?.stringValue, response["bundle_path"]?.stringValue)
    }

    /// The conversation as plain text, with the CLI's suggested file name.
    func exportConversation() async throws -> ClaudeConversationExport {
        let response = try await request(subtype: "export_conversation", fields: [:])
        return ClaudeConversationExport(
            text: response["text"]?.stringValue ?? "",
            defaultFilename: response["default_filename"]?.stringValue ?? "conversation.txt"
        )
    }

    // MARK: - Private: request/response

    /// How long a control request may go unanswered — a CLI too old to know
    /// the subtype may never reply at all.
    private static let requestTimeout: Duration = .seconds(20)

    /// Sends a control request and waits for its `control_response`.
    private func request(subtype: String, fields: [String: Any]) async throws -> JSONValue {
        try await request(subtype: subtype, fields: fields, requestId: nextRequestId(), timeout: Self.requestTimeout)
    }

    private func nextRequestId() -> String {
        controlRequestCounter += 1
        return "athena-req-\(controlRequestCounter)"
    }

    /// `timeout: nil` waits as long as the CLI takes (a browser sign-in).
    private func request(subtype: String, fields: [String: Any], requestId: String,
                         timeout limit: Duration?) async throws -> JSONValue {
        guard stdinHandle != nil else { throw ClaudeAgentError.notRunning }

        let timeout = Task { [weak self] in
            guard let limit else { return }
            let clock = ContinuousClock()
            try? await clock.sleep(until: clock.now + limit)
            guard !Task.isCancelled else { return }
            await self?.failRequest(requestId, ClaudeAgentError.requestTimedOut(subtype))
        }
        defer { timeout.cancel() }

        // The continuation is registered before the write, both inside this
        // one actor turn, so a fast reply can't arrive unregistered.
        return try await withCheckedThrowingContinuation { continuation in
            pendingRequests[requestId] = continuation
            sendControlRequest(subtype: subtype, fields: fields, requestId: requestId)
        }
    }

    private func failRequest(_ requestId: String, _ error: Error) {
        if !(error is CancellationError) {
            ClaudeLog.shared.warning("Control request \(requestId) failed: \(error)")
        }
        pendingRequests.removeValue(forKey: requestId)?.resume(throwing: error)
    }

    private func failPendingRequests(_ error: Error) {
        let pending = pendingRequests
        pendingRequests = [:]
        for continuation in pending.values { continuation.resume(throwing: error) }
    }

    /// Routes a control reply to the request awaiting it. Returns `false` for
    /// replies nobody is awaiting (e.g. `initialize`), which go to the panel.
    private func resolvePendingRequest(_ event: ClaudeAgentEvent) -> Bool {
        switch event {
        case .controlResponse(let requestId, let payload):
            guard let continuation = pendingRequests.removeValue(forKey: requestId) else { return false }
            continuation.resume(returning: payload)
            return true
        case .controlError(let requestId, let message):
            ClaudeLog.shared.warning("Claude refused control request \(requestId): \(message)")
            guard let continuation = pendingRequests.removeValue(forKey: requestId) else { return false }
            continuation.resume(throwing: ClaudeAgentError.requestFailed(message))
            return true
        default:
            return false
        }
    }

    // MARK: - Private: stream handling

    private func handle(line: String, generation: Int) {
        guard generation == self.generation else { return }
        let events = decoder.decode(line: line)
        guard !events.isEmpty else { return }
        for event in events where !resolvePendingRequest(event) {
            continuation?.yield(event)
        }
    }

    /// Called once the child's stdout closes. Surfaces stderr only when the
    /// exit looks abnormal, so a clean shutdown stays silent.
    private func finish(stderr: String, generation: Int) {
        guard generation == self.generation else { return }
        let status = process?.terminationStatus ?? 0
        ClaudeLog.shared.append(status == 0 ? .info : .error, "Claude exited (status \(status))")
        isRunning = false
        failPendingRequests(ClaudeAgentError.notRunning)

        if status != 0 {
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = trimmed.isEmpty
                ? "The Claude agent exited unexpectedly (status \(status))."
                : trimmed
            continuation?.yield(.notice(text: text, level: .error))
        }

        continuation?.finish()
        continuation = nil
        process      = nil
        try? stdinHandle?.close()
        stdinHandle  = nil
    }

    // MARK: - Private: writing

    private func sendControlRequest(subtype: String, fields: [String: Any], requestId: String? = nil) {
        controlRequestCounter += 1
        var request: [String: Any] = ["subtype": subtype]
        for (key, value) in fields { request[key] = value }

        write([
            "type": "control_request",
            "request_id": requestId ?? "athena-\(controlRequestCounter)",
            "request": request,
        ])
    }

    private func write(_ object: [String: Any]) {
        guard let handle = stdinHandle,
              var data = try? JSONSerialization.data(withJSONObject: object)
        else { return }
        data.append(0x0A)   // newline-delimited JSON

        // SIGPIPE is ignored process-wide (AthenaApp.init), so a write to a
        // dead child surfaces as a thrown EPIPE rather than killing the app.
        do {
            try handle.write(contentsOf: data)
        } catch {
            isRunning = false
            failPendingRequests(ClaudeAgentError.notRunning)
            continuation?.yield(.notice(text: "Lost connection to the Claude agent.", level: .error))
        }
    }

    // MARK: - Private: launch details

    /// Common install locations — apps launched from Finder inherit a stripped
    /// PATH that omits every one of them. `/opt/homebrew` (native arm64)
    /// precedes `/usr/local` (Intel Homebrew prefix, runs under Rosetta).
    static let searchPaths: [String] = [
        "\(NSHomeDirectory())/.local/bin",
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "\(NSHomeDirectory())/.npm-global/bin",
        "\(NSHomeDirectory())/.bun/bin",
    ]

    static func resolveBinary(_ name: String, extraPaths: [String]) -> String? {
        if name.hasPrefix("/") {
            return FileManager.default.isExecutableFile(atPath: name) ? name : nil
        }
        let fm = FileManager.default
        let pathDirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":")
        for dir in extraPaths + pathDirs where !dir.isEmpty {
            let candidate = "\(dir)/\(name)"
            if fm.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    static func arguments(for config: ClaudeAgentConfig) -> [String] {
        var args = [
            "--print",
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--verbose",
            "--include-partial-messages",
            // Headless sessions get empty (signature-only) thinking blocks
            // unless a display mode is requested explicitly.
            "--thinking-display", "summarized",
            // Route permission prompts to us rather than auto-denying them.
            "--permission-prompts", "host",
            "--permission-prompt-tool", "stdio",
            "--permission-mode", config.permissionMode.cliValue,
            // Echo each user turn with its transcript uuid — the handle
            // `rewind_files` and `--resume-session-at` take.
            "--replay-user-messages",
            // A predicted next prompt after each turn; the CLI's own
            // `promptSuggestionEnabled: false` setting turns it off.
            "--prompt-suggestions",
        ]

        if let alias = config.model.alias {
            args += ["--model", alias]
        }
        if let resume = config.resumeSessionId, !resume.isEmpty {
            args += ["--resume", resume]
            if config.forkSession { args.append("--fork-session") }
            if let at = config.resumeAtMessageId, !at.isEmpty {
                args += ["--resume-session-at", at]
            }
        }
        let extraDirs = config.additionalDirectories.map(\.path)
        if !extraDirs.isEmpty {
            args += ["--add-dir"] + extraDirs
        }
        return args
    }

    static func environment(for config: ClaudeAgentConfig, extraPaths: [String]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let basePath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = (extraPaths + [basePath]).joined(separator: ":")

        // Identify Athena in the CLI's telemetry/user-agent surface.
        env["CLAUDE_CODE_ENTRYPOINT"] = "athena"
        // SDK sessions only snapshot files before edits when asked; those
        // snapshots are what "Rewind code to here" restores.
        env["CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING"] = "1"
        // Questions may carry a markdown preview per option, as the
        // extension asks for (toolConfig.askUserQuestion.previewFormat).
        env["CLAUDE_CODE_QUESTION_PREVIEW_FORMAT"] = "markdown"
        // Only the extension's own reruns resume a turn, never a stray
        // variable from the environment.
        for key in env.keys where key.uppercased().hasPrefix("CLAUDE_CODE_RESUME_") { env[key] = nil }
        if config.continueInterruptedTurn, config.resumeSessionId != nil {
            env["CLAUDE_CODE_RESUME_INTERRUPTED_TURN"] = "1"
            env["CLAUDE_CODE_RESUME_INTERRUPTED_TURN_MAX_AGE_MS"] = "3600000"
        }
        // The user's variables win over Athena's, as in the extension. The
        // "work" account is a second CLI config root (as the `claude-work`
        // shell function does), and it wins over theirs.
        config.launch.apply(to: &env)
        if let configDir = config.account.configDirectory {
            env["CLAUDE_CONFIG_DIR"] = configDir
        }
        return withoutParentSession(env)
    }

    /// Drops what would make the CLI think it runs inside another Claude
    /// Code session (Athena launched from one, e.g. from its terminal): it
    /// then refuses settings edits and nests telemetry traces. The same four
    /// variables the extension removes for every CLI it starts.
    static func withoutParentSession(_ environment: [String: String]) -> [String: String] {
        var env = environment
        for name in ["CLAUDECODE", "CLAUDE_CODE_CHILD_SESSION", "TRACEPARENT", "TRACESTATE"] {
            env.removeValue(forKey: name)
        }
        return env
    }
}

// MARK: - LineSplitter

/// Reassembles NDJSON lines from arbitrarily chunked pipe reads.
///
/// `readabilityHandler` delivers whatever bytes happen to be available, which
/// routinely splits a JSON line in half — and agent frames are frequently
/// larger than the pipe buffer, so this is the common case, not an edge one.
private final class LineSplitter: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    private let emit: @Sendable (String) -> Void

    init(emit: @escaping @Sendable (String) -> Void) {
        self.emit = emit
    }

    func consume(_ data: Data) {
        var completed: [String] = []
        lock.lock()
        buffer.append(data)
        while let index = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<index]
            buffer.removeSubrange(buffer.startIndex...index)
            if let line = String(data: lineData, encoding: .utf8) { completed.append(line) }
        }
        lock.unlock()
        for line in completed { emit(line) }
    }

    /// Emits any trailing bytes not terminated by a newline.
    func flush() {
        lock.lock()
        let remainder = buffer
        buffer = Data()
        lock.unlock()
        guard !remainder.isEmpty, let line = String(data: remainder, encoding: .utf8) else { return }
        emit(line)
    }
}

// MARK: - ErrorSink

/// Thread-safe stderr accumulator — the handler fires on a Dispatch thread
/// while the actor reads it at termination.
private final class ErrorSink: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = ""

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return storage
    }

    func append(_ chunk: String) {
        lock.lock(); defer { lock.unlock() }
        // Keep the tail only — a chatty agent must not grow this unbounded.
        storage += chunk
        if storage.count > 8_000 { storage = String(storage.suffix(8_000)) }
    }
}
