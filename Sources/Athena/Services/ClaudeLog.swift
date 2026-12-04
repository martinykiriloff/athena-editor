// ClaudeLog.swift
// Athena — what the Claude processes did: launches, exits, stderr, refused
// requests. "Claude: Show Logs" shows it, as the extension's output channel.
// Swift 6, strict concurrency.

import Foundation

/// A bounded, thread-safe log. Written from actors and from pipe handlers
/// on arbitrary threads, so it is a locked buffer rather than an actor.
final class ClaudeLog: @unchecked Sendable {
    static let shared = ClaudeLog()

    enum Level: String, Sendable { case info, warning, error }

    private let lock = NSLock()
    private var lines: [String] = []
    private let limit: Int
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    init(limit: Int = 5000) { self.limit = limit }

    func info(_ message: String)    { append(.info, message) }
    func warning(_ message: String) { append(.warning, message) }
    func error(_ message: String)   { append(.error, message) }

    /// One line per line of `message`, each stamped.
    func append(_ level: Level, _ message: String) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let stamp = formatter.string(from: Date())
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            lines.append("\(stamp) [\(level.rawValue)] \(line)")
        }
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return lines.count
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        lines.removeAll()
    }

    /// A command line as a shell would read it, for the log.
    static func commandLine(_ executable: String, _ arguments: [String]) -> String {
        ([executable] + arguments).map { arg in
            arg.isEmpty || arg.contains(where: { " \"'$\\`".contains($0) }) ? "'" + arg.replacingOccurrences(of: "'", with: "'\\''") + "'" : arg
        }.joined(separator: " ")
    }
}
