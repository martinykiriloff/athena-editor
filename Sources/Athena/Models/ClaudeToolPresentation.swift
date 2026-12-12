// ClaudeToolPresentation.swift
// Athena — how the Claude Code extension draws each tool call in the timeline.
// Swift 6, strict concurrency.

import Foundation

// MARK: - ClaudeToolPresentation

/// One tool call as the extension's webview renders it (its tool classes in
/// `webview/index.js`): a bold name, a secondary part (a file link, a
/// monospaced argument or plain grey text), an optional grey line beneath
/// ("Added 8 lines"), and an IN/OUT body.
struct ClaudeToolPresentation: Equatable, Sendable {

    enum SecondaryStyle: Equatable, Sendable {
        /// A file name in the link colour, monospaced; opens the file.
        case file(path: String)
        /// A monospaced argument at 0.85em (`toolNameTextSecondary`).
        case code
        /// Grey body text (`toolNameTextSecondaryPlaintext`): Bash's description.
        case plain
    }

    /// One row of the IN/OUT grid.
    struct BodyRow: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case input, output, error }
        let kind: Kind
        let text: String
        /// Bash's command row carries a copy button.
        var copyable = false
        /// A successful result sits on the code-block background.
        var filled = false
        var label: String { kind == .input ? "IN" : "OUT" }
    }

    enum Body: Equatable, Sendable {
        case none
        case grid([BodyRow])
        /// Plain text across the box at half opacity ("Fetched from …").
        case plainText(String)
        case todos([ClaudeTodoItem])
    }

    /// Bold part ("Read", "Bash", "Agent:").
    var name: String
    var secondary: String?
    var secondaryStyle: SecondaryStyle = .code
    /// Plain text after the secondary part: " (lines 1-20)".
    var suffix: String?
    /// The grey line under the header.
    var secondaryLine: String?
    var body: Body = .none
    /// The extension draws nothing for these (ToolSearch).
    var isHidden = false

    // MARK: Dot

    enum Dot: Equatable, Sendable { case neutral, progress, success, failure, warning }

    /// `qre`: green once answered, red on an error or a call that ended
    /// without a result, blinking while it runs.
    static func dot(for call: ClaudeToolCall) -> Dot {
        switch call.status {
        case .success: return .success
        case .failed, .denied: return .failure
        case .pending, .running, .awaitingPermission: return .progress
        }
    }
}

// MARK: - Building

extension ClaudeToolPresentation {

    init(_ call: ClaudeToolCall) {
        let input = call.input
        let hasResult = call.status.isTerminal
        let isError = call.isError || call.status == .failed || call.status == .denied
        let result = call.resultText
        let fileName = { (path: String?) -> String? in
            guard let path, !path.isEmpty else { return nil }
            return path.split(separator: "/").last.map(String.init) ?? path
        }

        self.init(name: call.name)

        switch call.name {
        case "Bash", "PowerShell", "BashOutput", "TaskOutput":
            name = call.name
            let command = input["command"]?.stringValue ?? ""
            secondary = input["description"]?.stringValue ?? Self.commandSummary(command)
            secondaryStyle = .plain
            if call.name == "Bash" || call.name == "PowerShell" {
                var rows = [BodyRow(kind: .input, text: command, copyable: true)]
                if hasResult, let out = Self.output(result, isError: isError) { rows.append(out) }
                body = .grid(rows)
            } else if hasResult, let out = Self.output(result, isError: isError) {
                body = .grid([out])
            }
            if secondary?.isEmpty == true { secondary = nil }

        case "Read":
            name = "Read"
            if let path = input["file_path"]?.stringValue, let file = fileName(path) {
                secondary = file
                secondaryStyle = .file(path: path)
                let offset = input["offset"]?.intValue
                let limit = input["limit"]?.intValue
                if let offset, let limit {
                    suffix = " (lines \(offset)-\(offset + limit - 1))"
                } else if let offset {
                    suffix = " (from line \(offset))"
                }
            }
            if hasResult, isError, let out = Self.output(result, isError: true) { body = .grid([out]) }

        case "Edit", "MultiEdit":
            name = call.name
            fileHeader(input["file_path"]?.stringValue, fileName)
            if isError && hasResult {
                secondaryLine = "Edit failed"
                if let out = Self.output(result, isError: true) { body = .grid([out]) }
            } else if call.name == "Edit" {
                secondaryLine = Self.editSummary(old: input["old_string"]?.stringValue ?? "",
                                                 new: input["new_string"]?.stringValue ?? "")
            } else {
                let edits = input["edits"]?.arrayValue ?? []
                secondaryLine = Self.editSummary(
                    old: edits.compactMap { $0["old_string"]?.stringValue }.joined(separator: "\n"),
                    new: edits.compactMap { $0["new_string"]?.stringValue }.joined(separator: "\n"))
            }

        case "Write":
            name = "Write"
            fileHeader(input["file_path"]?.stringValue, fileName)
            if isError && hasResult {
                secondaryLine = "Write failed"
                if let out = Self.output(result, isError: true) { body = .grid([out]) }
            } else if let content = input["content"]?.stringValue {
                let lines = content.components(separatedBy: "\n").count
                secondaryLine = "\(lines) line\(lines == 1 ? "" : "s")"
            } else {
                secondaryLine = "Write succeeded"
            }

        case "NotebookEdit":
            name = "Edit Notebook Cell"
            if let path = input["notebook_path"]?.stringValue, let file = fileName(path) {
                let cell = input["cell_id"]?.stringValue.map { ":" + $0 } ?? ""
                secondary = file + cell
                secondaryStyle = .file(path: path)
            }
            secondaryLine = hasResult ? (isError ? "Failed" : "Success") : "Pending"

        case "Glob":
            name = "Glob"
            secondary = "pattern: \"\(input["pattern"]?.stringValue ?? "")\""
            if hasResult {
                if isError {
                    if let out = Self.output(result, isError: true) { body = .grid([out]) }
                } else {
                    let lines = Self.resultLines(result)
                    let count = lines == ["No files found"] ? 0 : lines.count
                    secondaryLine = count == 0 ? "No files found" : count == 1 ? "Found 1 file" : "Found \(count) files"
                }
            }

        case "Grep":
            name = "Grep"
            var scope: [String] = []
            if let path = input["path"]?.stringValue { scope.append("in \(path)") }
            if let glob = input["glob"]?.stringValue { scope.append("glob: \(glob)") }
            if let type = input["type"]?.stringValue { scope.append("type: \(type)") }
            secondary = "\"\(input["pattern"]?.stringValue ?? "")\""
                + (scope.isEmpty ? "" : " (\(scope.joined(separator: ", ")))")
            if hasResult {
                if isError {
                    if let out = Self.output(result, isError: true) { body = .grid([out]) }
                } else {
                    let count = Self.resultLines(result).count
                    secondaryLine = count == 0 ? "No matches found" : count == 1 ? "1 line of output" : "\(count) lines of output"
                }
            }

        case "Task", "Agent":
            name = "Agent:"
            secondary = input["description"]?.stringValue
            var rows: [BodyRow] = []
            if let prompt = input["prompt"]?.stringValue, !prompt.isEmpty {
                rows.append(BodyRow(kind: .input, text: prompt))
            }
            if hasResult, isError, let out = Self.output(result, isError: true) { rows.append(out) }
            if !rows.isEmpty { body = .grid(rows) }

        case "TodoWrite":
            name = "Update Todos"
            if case .todos(let items) = call.detail { body = .todos(items) }

        case "WebFetch":
            name = "Web Fetch"
            secondary = input["url"]?.stringValue
            if hasResult {
                if isError {
                    if let out = Self.output(result, isError: true) { body = .grid([out]) }
                } else if let url = input["url"]?.stringValue {
                    body = .plainText("Fetched from \(url)")
                }
            }

        case "WebSearch":
            name = "Web Search"
            secondary = input["query"]?.stringValue
            if hasResult, let out = Self.output(result, isError: isError) { body = .grid([out]) }
            var domains: [String] = []
            if let allowed = input["allowed_domains"]?.arrayValue?.compactMap(\.stringValue), !allowed.isEmpty {
                domains.append("Allowed: \(allowed.joined(separator: ", "))")
            }
            if let blocked = input["blocked_domains"]?.arrayValue?.compactMap(\.stringValue), !blocked.isEmpty {
                domains.append("Blocked: \(blocked.joined(separator: ", "))")
            }
            if !domains.isEmpty { secondaryLine = domains.joined(separator: " · ") }

        case "Skill":
            name = (input["skill"]?.stringValue ?? "").replacingOccurrences(of: "^/", with: "", options: .regularExpression)
            secondary = " skill"
            if hasResult, isError, let out = Self.output(result, isError: true) { body = .grid([out]) }

        case "ToolSearch":
            name = "Search tools"
            secondary = "\"\(input["query"]?.stringValue ?? "…")\""
            isHidden = true

        case "AskUserQuestion":
            let count = input["questions"]?.arrayValue?.count ?? 1
            name = count == 1 ? "Question" : "Questions"

        case "ExitPlanMode":
            if let path = input["planFilePath"]?.stringValue, let file = fileName(path) {
                name = "Claude’s Plan"
                secondary = file
                secondaryStyle = .file(path: path)
            } else {
                name = input["plan"]?.stringValue == nil ? "Plan Mode" : "Claude’s Plan"
            }
            if hasResult { secondaryLine = isError ? "Stayed in plan mode" : "User approved the plan" }

        case "SandboxNetworkAccess":
            name = "Network Access"
            secondary = input["host"]?.stringValue

        default:
            if call.name.hasPrefix("mcp__") {
                // lb: "Server Name [tool]" and the first telling argument.
                name = "\(Self.humanizedServerName(call.name)) [\(Self.mcpToolName(call.name))]"
                secondary = Self.mcpSummary(input)
                if hasResult, let out = Self.output(result, isError: isError) { body = .grid([out]) }
            } else {
                // wt: the input as pretty JSON, then the result.
                var rows: [BodyRow] = []
                if let object = input.objectValue, !object.isEmpty {
                    rows.append(BodyRow(kind: .input, text: input.prettyJSON))
                }
                if hasResult, let out = Self.output(result, isError: isError) { rows.append(out) }
                if !rows.isEmpty { body = .grid(rows) }
            }
        }
    }

    private mutating func fileHeader(_ path: String?, _ fileName: (String?) -> String?) {
        guard let path, let file = fileName(path) else {
            suffix = " file"
            return
        }
        secondary = file
        secondaryStyle = .file(path: path)
    }

    // MARK: Helpers

    /// The OUT row for a result; nil when there is nothing to show.
    static func output(_ text: String, isError: Bool) -> BodyRow? {
        let trimmed = stripToolUseError(text)
        guard !trimmed.isEmpty else { return nil }
        return BodyRow(kind: isError ? .error : .output, text: trimmed, filled: !isError)
    }

    /// `<tool_use_error>…</tool_use_error>` → its message.
    static func stripToolUseError(_ text: String) -> String {
        var out = text
        for tag in ["<tool_use_error>", "</tool_use_error>"] {
            out = out.replacingOccurrences(of: tag, with: "")
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `kLe`: "Added 3 lines", "Removed 1 line" or "Modified".
    static func editSummary(old: String, new: String) -> String {
        let oldCount = old.components(separatedBy: "\n").count
        let newCount = new.components(separatedBy: "\n").count
        let added = max(0, newCount - oldCount)
        let removed = max(0, oldCount - newCount)
        if added > 0 { return "Added \(added) line\(added == 1 ? "" : "s")" }
        if removed > 0 { return "Removed \(removed) line\(removed == 1 ? "" : "s")" }
        return "Modified"
    }

    /// The non-empty lines of a search result, without the partial-search note.
    static func resultLines(_ text: String) -> [String] {
        let note = "The search stopped before it finished, most likely at its time limit, so these results are incomplete: more matches may exist. Search a more specific path or pattern."
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix(note) { body = String(body.dropFirst(note.count)) }
        return body.components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    /// A command without a description: its first line, shortened.
    static func commandSummary(_ command: String) -> String {
        let first = command.components(separatedBy: "\n").first ?? command
        return first.count > 60 ? String(first.prefix(60)) + "…" : first
    }

    /// `uP(lP(name))`: "mcp__claude_ai_Gmail__search" → "Claude Ai Gmail".
    static func humanizedServerName(_ name: String) -> String {
        let server = name.dropFirst(5).components(separatedBy: "__").first ?? ""
        let known = ["Github": "GitHub", "Pubmed": "PubMed", "Ai": "AI"]
        return server.components(separatedBy: "_")
            .map { word -> String in
                let cased = word.prefix(1).uppercased() + word.dropFirst().lowercased()
                return known[cased] ?? cased
            }
            .joined(separator: " ")
    }

    static func mcpToolName(_ name: String) -> String {
        name.dropFirst(5).components(separatedBy: "__").dropFirst().joined(separator: "__")
    }

    /// `hIe`: the first of a few telling arguments, shortened.
    static func mcpSummary(_ input: JSONValue) -> String? {
        for key in ["query", "message", "channel", "repo", "url", "path", "title", "search", "text"] {
            guard let value = input[key]?.stringValue, !value.isEmpty else { continue }
            if key == "channel" { return "#\(value)" }
            if key == "url" {
                if let host = URL(string: value)?.host { return host }
                return value.count > 30 ? String(value.prefix(30)) + "…" : value
            }
            return value.count > 40 ? String(value.prefix(40)) + "…" : value
        }
        return nil
    }
}
