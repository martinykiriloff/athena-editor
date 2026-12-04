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

    /// Runs `claude <arguments>` in `directory` for `account`. Throws the
    /// CLI's own message on failure, with `secrets` blanked out.
    func run(_ arguments: [String], in directory: URL?, account: ClaudeAccount,
             secrets: [String] = []) async throws {
        guard let binary = ClaudeAgentService.resolveBinary(account.binaryName, extraPaths: ClaudeAgentService.searchPaths) else {
            throw ClaudeCLICommandError.binaryNotFound
        }
        var environment = ProcessInfo.processInfo.environment
        if let config = account.configDirectory { environment["CLAUDE_CONFIG_DIR"] = config }

        let (status, output) = await Self.execute(binary: binary, arguments: arguments,
                                                  directory: directory, environment: environment)
        guard status != 0 else { return }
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

    private static func execute(binary: String, arguments: [String], directory: URL?,
                                environment: [String: String]) async -> (Int32, String) {
        await withCheckedContinuation { (continuation: CheckedContinuation<(Int32, String), Never>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = arguments
            process.environment = environment
            if let directory { process.currentDirectoryURL = directory }
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch {
                continuation.resume(returning: (-1, error.localizedDescription))
                return
            }
            // Drain before waiting so a full pipe can't stall the child.
            DispatchQueue.global().async {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }
}
