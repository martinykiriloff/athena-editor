// ClaudeCLICommandService.swift
// Athena — one-shot `claude …` commands the panel runs, like `claude mcp add`.
// Swift 6, strict concurrency.

import Foundation

enum ClaudeCLICommandError: Error, Sendable, Equatable {
    case binaryNotFound
    case failed(String)
}

/// Runs the CLI for configuration the control protocol doesn't carry —
/// adding and removing MCP servers, as the extension does.
actor ClaudeCLICommandService {

    /// Runs `claude <arguments>` in `directory` for `account`, feeding it
    /// `input` on stdin. Returns its output; throws the CLI's own message on
    /// failure, with `secrets` blanked out.
    @discardableResult
    func run(_ arguments: [String], in directory: URL?, account: ClaudeAccount,
             launch: ClaudeLaunchSettings = ClaudeLaunchSettings(),
             secrets: [String] = [], input: Data? = nil) async throws -> String {
        let binary = ClaudeAgentService.resolveBinary(account.binaryName, extraPaths: ClaudeAgentService.searchPaths)
        guard let command = launch.command(binary: binary, arguments: arguments) else {
            throw ClaudeCLICommandError.binaryNotFound
        }
        var environment = ProcessInfo.processInfo.environment
        launch.apply(to: &environment)
        if let config = account.configDirectory { environment["CLAUDE_CONFIG_DIR"] = config }
        environment = ClaudeAgentService.withoutParentSession(environment)

        ClaudeLog.shared.info("Running " + Self.redact(ClaudeLog.commandLine(command.executable, command.arguments),
                                                       secrets: secrets))
        let (status, output) = await Self.execute(binary: command.executable, arguments: command.arguments,
                                                  directory: directory, environment: environment, input: input)
        guard status != 0 else { return output }
        ClaudeLog.shared.error("Exited with status \(status): " + Self.redact(output, secrets: secrets))
        var message = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.hasPrefix("Error:") { message = String(message.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
        throw ClaudeCLICommandError.failed(Self.redact(message.isEmpty ? "Claude Code exited with code \(status)" : message,
                                                       secrets: secrets))
    }

    /// Blanks out every secret (≥ 4 characters) that appears in `text`.
    static func redact(_ text: String, secrets: [String]) -> String {
        secrets.filter { $0.count >= 4 }.sorted { $0.count > $1.count }.reduce(text) {
            $0.replacingOccurrences(of: $1, with: "<redacted>")
        }
    }

    /// Runs to exit. The termination handler is installed before `run()`
    /// (a handler set after a fast exit never fires) and output is drained
    /// concurrently — `waitUntilExit()` on a background queue was seen never
    /// returning after the child had exited.
    private static func execute(binary: String, arguments: [String], directory: URL?,
                                environment: [String: String], input: Data?) async -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.environment = environment
        if let directory { process.currentDirectoryURL = directory }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let stdin = Pipe()
        process.standardInput = input == nil ? FileHandle.nullDevice : stdin

        let termination = AsyncStream<Int32> { continuation in
            process.terminationHandler = { finished in
                continuation.yield(finished.terminationStatus)
                continuation.finish()
            }
        }
        do { try process.run() } catch {
            return (-1, error.localizedDescription)
        }
        if let input {
            // Small JSON requests: written whole, then closed.
            try? stdin.fileHandleForWriting.write(contentsOf: input)
            try? stdin.fileHandleForWriting.close()
        }
        let handle = output.fileHandleForReading
        let data = await withCheckedContinuation { (continuation: CheckedContinuation<Data, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: handle.readDataToEndOfFile())
            }
        }
        return (await ProcessCapture.exitStatus(termination), String(decoding: data, as: UTF8.self))
    }

    /// `claude <subcommand> --json` with `request` on stdin — how the
    /// extension edits permission rules, hooks, memory and sandbox settings.
    /// Returns the reply: the last line of output that parses as JSON.
    func edit(_ subcommand: String, request input: Data, in directory: URL?,
              account: ClaudeAccount, launch: ClaudeLaunchSettings = ClaudeLaunchSettings()) async throws -> JSONValue? {
        let output = try await run([subcommand, "--json"], in: directory, account: account, launch: launch, input: input)
        for line in output.split(separator: "\n").reversed() {
            if let reply = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)) { return reply }
        }
        return nil
    }

    // MARK: - One-shot prompts

    /// Asks Claude one thing and returns its answer: `claude -p` with no
    /// tools, no MCP servers, no hooks and no saved session, `input` on
    /// stdin after `prompt`. For small jobs like a commit message.
    func ask(_ prompt: String, system: String, input: Data?, model: String = "haiku",
             in directory: URL?, account: ClaudeAccount,
             launch: ClaudeLaunchSettings = ClaudeLaunchSettings()) async throws -> String {
        let arguments = ["-p", "--model", model, "--tools", "", "--strict-mcp-config",
                         "--no-session-persistence", "--settings", #"{"disableAllHooks":true}"#,
                         "--output-format", "json", "--system-prompt", system, prompt]
        let output = try await run(arguments, in: directory, account: account, launch: launch, input: input)
        return try Self.answer(from: output)
    }

    /// The `result` of `--output-format json`, from output that may carry
    /// warnings before it. Throws the CLI's message when it reports an error.
    static func answer(from output: String) throws -> String {
        for line in output.split(separator: "\n").reversed() {
            guard let reply = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)),
                  reply["type"]?.stringValue == "result" else { continue }
            let text = reply["result"]?.stringValue ?? ""
            if reply["is_error"]?.boolValue == true {
                throw ClaudeCLICommandError.failed(text.isEmpty ? "Claude couldn't answer." : text)
            }
            return text
        }
        throw ClaudeCLICommandError.failed("Claude Code gave no answer.")
    }
}
