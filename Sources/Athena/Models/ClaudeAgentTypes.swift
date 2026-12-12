// ClaudeAgentTypes.swift
// Athena — domain types for the Claude Code agent session (stream-json protocol).
// Swift 6, strict concurrency.

import Foundation

// MARK: - JSONValue

/// A `Sendable`, `Equatable` JSON tree. Tool inputs and permission suggestions
/// arrive as free-form JSON that has to cross an actor boundary and then drive
/// SwiftUI diffing, so `[String: Any]` is not an option.
enum JSONValue: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    // MARK: Codable

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let v = try? c.decode(Bool.self)   { self = .bool(v);   return }
        if let v = try? c.decode(Double.self) { self = .number(v); return }
        if let v = try? c.decode(String.self) { self = .string(v); return }
        if let v = try? c.decode([JSONValue].self) { self = .array(v); return }
        if let v = try? c.decode([String: JSONValue].self) { self = .object(v); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unsupported JSON value")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null:            try c.encodeNil()
        case .bool(let v):     try c.encode(v)
        case .number(let v):   try c.encode(v)
        case .string(let v):   try c.encode(v)
        case .array(let v):    try c.encode(v)
        case .object(let v):   try c.encode(v)
        }
    }

    // MARK: Accessors

    subscript(key: String) -> JSONValue? {
        guard case .object(let dict) = self else { return nil }
        return dict[key]
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var intValue: Int? {
        if case .number(let d) = self { return Int(d) }
        return nil
    }

    var doubleValue: Double? {
        if case .number(let d) = self { return d }
        return nil
    }

    var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    /// Best-effort flattening for display — strings unwrap, everything else
    /// renders as compact JSON.
    var displayText: String {
        switch self {
        case .null:          return ""
        case .bool(let b):   return b ? "true" : "false"
        case .number(let d): return d == d.rounded() ? String(Int(d)) : String(d)
        case .string(let s): return s
        case .array, .object:
            guard let data = try? JSONEncoder().encode(self),
                  let text = String(data: data, encoding: .utf8) else { return "" }
            return text
        }
    }

    /// `JSON.stringify(value, null, 2)`: the extension's IN row for a tool
    /// without its own renderer.
    var prettyJSON: String {
        let object = foundationObject
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else { return displayText }
        // Foundation indents by two spaces and puts " : " between key and value.
        return text.replacingOccurrences(of: "\" : ", with: "\": ")
    }

    /// Foundation representation, for handing back to `JSONSerialization`.
    var foundationObject: Any {
        switch self {
        case .null:          return NSNull()
        case .bool(let b):   return b
        case .number(let d): return d == d.rounded() && abs(d) < 9e15 ? Int(d) : d
        case .string(let s): return s
        case .array(let a):  return a.map(\.foundationObject)
        case .object(let o): return o.mapValues(\.foundationObject)
        }
    }

    /// Builds a value from `JSONSerialization` output.
    init(foundation object: Any) {
        switch object {
        case is NSNull:            self = .null
        case let n as NSNumber:
            // NSNumber erases Bool; CFBooleanGetTypeID distinguishes it.
            if CFGetTypeID(n) == CFBooleanGetTypeID() { self = .bool(n.boolValue) }
            else { self = .number(n.doubleValue) }
        case let s as String:      self = .string(s)
        case let a as [Any]:       self = .array(a.map(JSONValue.init(foundation:)))
        case let d as [String: Any]:
            self = .object(d.mapValues(JSONValue.init(foundation:)))
        default:                   self = .null
        }
    }
}

// MARK: - Permission mode

/// Mirrors the CLI's `--permission-mode`. `normal` is the CLI's `default`,
/// renamed because `default` is a Swift keyword. Declared in the order the
/// VS Code extension lists them in its mode picker.
enum ClaudePermissionMode: String, CaseIterable, Sendable, Identifiable, Codable {
    // The extension's order.
    case dontAsk
    case normal
    case acceptEdits
    case plan
    case auto
    case bypassPermissions

    var id: String { rawValue }

    /// The literal the CLI expects on `--permission-mode` and in the
    /// `set_permission_mode` control request.
    var cliValue: String {
        switch self {
        case .dontAsk:           return "dontAsk"
        case .auto:              return "auto"
        case .normal:            return "default"
        case .acceptEdits:       return "acceptEdits"
        case .plan:              return "plan"
        case .bypassPermissions: return "bypassPermissions"
        }
    }

    /// Maps a mode the CLI reports (`init`, `setMode` suggestions) back.
    init?(cliValue: String) {
        switch cliValue {
        case "dontAsk":                self = .dontAsk
        case "auto":                   self = .auto
        case "default", "manual":      self = .normal
        case "acceptEdits":            self = .acceptEdits
        case "plan":                   self = .plan
        case "bypassPermissions":      self = .bypassPermissions
        default:                       return nil
        }
    }

    var title: String {
        switch self {
        case .dontAsk:           return "Don't ask"
        case .auto:              return "Auto"
        case .normal:            return "Manual"
        case .acceptEdits:       return "Edit automatically"
        case .plan:              return "Plan"
        case .bypassPermissions: return "Bypass permissions"
        }
    }

    var shortTitle: String {
        switch self {
        case .dontAsk:           return "Don't ask"
        case .auto:              return "Auto"
        case .normal:            return "Manual"
        case .acceptEdits:       return "Auto-edit"
        case .plan:              return "Plan"
        case .bypassPermissions: return "Bypass"
        }
    }

    var icon: String {
        switch self {
        case .dontAsk:           return "hand.raised.slash"
        case .auto:              return "wand.and.sparkles"
        case .normal:            return "hand.raised"
        case .acceptEdits:       return "square.and.pencil"
        case .plan:              return "list.bullet.clipboard"
        case .bypassPermissions: return "bolt"
        }
    }

    /// The extension's description, shown under the title in the picker.
    var detail: String {
        switch self {
        case .dontAsk:           return "Claude will deny actions that need approval instead of asking"
        case .normal:            return "Claude will ask for approval before making each edit"
        case .acceptEdits:       return "Claude will edit your selected text or the whole file"
        case .plan:              return "Claude will explore the code and present a plan before editing"
        case .auto:              return "Claude will approve actions that pass a safety check and pause for anything risky"
        case .bypassPermissions: return "Claude will not ask for approval before running potentially dangerous commands"
        }
    }

    /// The modes offered, in order — the extension's rule: Manual, Edit
    /// automatically and Plan always; Don't ask (first) only while it's the
    /// current mode; Auto when available; Bypass only when allowed.
    static func available(current: ClaudePermissionMode, autoAvailable: Bool?, bypassAllowed: Bool) -> [ClaudePermissionMode] {
        var modes: [ClaudePermissionMode] = [.normal, .acceptEdits, .plan]
        if current == .dontAsk { modes.insert(.dontAsk, at: 0) }
        if autoAvailable == true || (autoAvailable == nil && current == .auto) { modes.append(.auto) }
        if bypassAllowed { modes.append(.bypassPermissions) }
        return modes
    }

    /// `bypassPermissions` disables every guardrail — the panel warns on it.
    var isDangerous: Bool { self == .bypassPermissions }
}

// MARK: - Model

struct ClaudeModelOption: Identifiable, Sendable, Equatable, Codable {
    let id: String
    let name: String
    /// Value passed to `--model` / `set_model`; `nil` keeps the CLI default.
    let alias: String?
    /// From the CLI's model list (`initialize` → `models`); nil for the
    /// built-in fallbacks and for settings saved before it was read.
    var summary: String? = nil
    var effortLevels: [String]? = nil
    var supportsFastMode: Bool? = nil
    var supportsAutoMode: Bool? = nil
    /// Thinking can be turned off for it: the menu's Thinking switch.
    var supportsThinkingOff: Bool? = nil

    /// "Sonnet 5.5" for a model id such as `claude-sonnet-5-5`, as the
    /// extension names the model it was served: family and version, " Fast"
    /// and " (1M)" when they apply; nil for ids it can't read (legacy
    /// version-first ids, unknown families, unknown suffixes).
    static func friendlyName(forModelId id: String) -> String? {
        var text = id.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let oneMillion = text.hasSuffix("[1m]")
        if let bracket = text.range(of: #"\[[12]m\]$"#, options: .regularExpression) { text.removeSubrange(bracket) }
        if let slash = text.lastIndex(of: "/") { text = String(text[text.index(after: slash)...]) }
        if let match = text.range(of: #"^(?:[a-z-]+\.)?anthropic\."#, options: .regularExpression) {
            text.removeSubrange(match)
        }
        let pattern = #"^claude-(opus|sonnet|haiku|fable)-(\d+)(?:-(\d{1,2}))?((?:-fast)?(?:-latest)?(?:-v\d{1,3}@\d{8}|[-@]\d{8})?)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: text).map { String(text[$0]) }
        }
        guard let family = group(1), let major = group(2) else { return nil }
        let version = group(3).map { "\(major).\($0)" } ?? major
        let fast = group(4)?.contains("-fast") == true
        return "\(family.prefix(1).uppercased())\(family.dropFirst()) \(version)\(fast ? " Fast" : "")\(oneMillion ? " (1M)" : "")"
    }

    /// The CLI's models, its "default" as Athena's Default.
    static func list(fromInitialize payload: JSONValue) -> [ClaudeModelOption] {
        (payload["models"]?.arrayValue ?? []).compactMap { model in
            guard let value = model["value"]?.stringValue else { return nil }
            let isDefault = value == "default"
            var option = ClaudeModelOption(
                id: isDefault ? "auto" : value,
                name: model["displayName"]?.stringValue ?? value,
                alias: isDefault ? nil : value
            )
            option.summary = model["description"]?.stringValue
            option.effortLevels = model["supportsEffort"]?.boolValue == true
                ? (model["supportedEffortLevels"]?.arrayValue ?? []).compactMap(\.stringValue)
                : nil
            option.supportsFastMode = model["supportsFastMode"]?.boolValue ?? false
            option.supportsAutoMode = model["supportsAutoMode"]?.boolValue ?? false
            option.supportsThinkingOff = model["supportsThinkingOff"]?.boolValue
            return option
        }
    }

    static let auto    = ClaudeModelOption(id: "auto",   name: "Default", alias: nil)
    static let opus    = ClaudeModelOption(id: "opus",   name: "Opus",    alias: "opus")
    static let sonnet  = ClaudeModelOption(id: "sonnet", name: "Sonnet",  alias: "sonnet")
    static let haiku   = ClaudeModelOption(id: "haiku",  name: "Haiku",   alias: "haiku")

    static let all: [ClaudeModelOption] = [.auto, .opus, .sonnet, .haiku]

    /// One-line explanation shown under the name in the model picker.
    var detail: String {
        if let summary { return summary }
        switch id {
        case "opus":   return "Most capable — complex, multi-step work"
        case "sonnet": return "Balanced speed and capability"
        case "haiku":  return "Fastest — quick edits and questions"
        default:       return "Whatever the CLI is configured to use"
        }
    }

    var icon: String {
        switch id {
        case "opus":   return "brain.head.profile"
        case "sonnet": return "bolt"
        case "haiku":  return "hare"
        default:       return "gearshape"
        }
    }

    static func option(id: String) -> ClaudeModelOption {
        all.first { $0.id == id } ?? .auto
    }
}

// MARK: - Tool calls

enum ClaudeToolStatus: String, Sendable, Equatable, Codable {
    /// Input JSON is still streaming in.
    case pending
    /// A `can_use_tool` prompt is on screen for this call.
    case awaitingPermission
    /// Input complete, executing.
    case running
    case success
    case failed
    case denied

    var isTerminal: Bool {
        self == .success || self == .failed || self == .denied
    }
}

/// One `tool_use` block and the `tool_result` that answers it, joined by id.
struct ClaudeToolCall: Identifiable, Sendable, Equatable {
    let id: String
    var name: String
    var input: JSONValue = .object([:])
    var status: ClaudeToolStatus = .pending
    var resultText: String = ""
    var isError: Bool = false
    /// Set when this call was made by a subagent rather than the main loop.
    var parentToolUseId: String?
    var startedAt: Date = Date()
    var finishedAt: Date?

    var duration: TimeInterval? {
        guard let finishedAt else { return nil }
        return finishedAt.timeIntervalSince(startedAt)
    }
}

// MARK: - Tool presentation

/// How a tool call's body renders in the timeline.
enum ClaudeToolDetail: Sendable, Equatable {
    case none
    /// A shell command or code snippet shown monospaced.
    case code(String)
    /// A before/after edit, rendered as a unified diff.
    case diff(old: String, new: String)
    /// `TodoWrite`'s checklist.
    case todos([ClaudeTodoItem])
}

struct ClaudeTodoItem: Identifiable, Sendable, Equatable {
    let id = UUID()
    var content: String
    var status: String

    var isDone: Bool       { status == "completed" }
    var isInProgress: Bool { status == "in_progress" }
}

extension ClaudeToolCall {

    /// Path-like argument this call operates on, if any — drives the header
    /// text and the "open this file" affordance.
    var filePath: String? {
        input["file_path"]?.stringValue
            ?? input["path"]?.stringValue
            ?? input["notebook_path"]?.stringValue
    }

    /// SF Symbol matching the tool's effect, mirroring VS Code's tool glyphs.
    var icon: String {
        switch name {
        case "Read", "NotebookRead":        return "doc.text"
        case "Edit", "MultiEdit", "NotebookEdit": return "pencil.line"
        case "Write":                       return "square.and.pencil"
        case "Bash", "BashOutput":          return "terminal"
        case "KillShell", "KillBash":       return "stop.circle"
        case "Glob":                        return "folder.badge.questionmark"
        case "Grep":                        return "magnifyingglass"
        case "WebFetch":                    return "globe"
        case "WebSearch":                   return "safari"
        case "Task", "Agent":               return "person.2"
        case "TodoWrite":                   return "checklist"
        case "Skill":                       return "sparkles"
        case "AskUserQuestion":             return "questionmark.bubble"
        case "ExitPlanMode":                return "list.bullet.clipboard"
        case "LSP":                         return "chevron.left.forwardslash.chevron.right"
        default:
            return name.hasPrefix("mcp__") ? "puzzlepiece.extension" : "wrench.and.screwdriver"
        }
    }

    /// Short human label — "Read", "Bash", "Search", or the MCP tool's own name.
    var displayName: String {
        switch name {
        case "Grep":      return "Search"
        case "Glob":      return "Find files"
        case "WebFetch":  return "Fetch"
        case "WebSearch": return "Web search"
        case "TodoWrite": return "Update plan"
        case "AskUserQuestion": return "Question"
        case "ExitPlanMode":    return "Plan"
        case "SandboxNetworkAccess": return "Network Access"
        default:
            guard name.hasPrefix("mcp__") else { return name }
            // mcp__server__tool → "tool (server)"
            let parts = name.dropFirst(5).components(separatedBy: "__")
            guard parts.count >= 2 else { return name }
            return "\(parts.dropFirst().joined(separator: "__")) (\(parts[0]))"
        }
    }

    /// One-line argument summary shown beside the tool name.
    var summary: String {
        switch name {
        case "Bash":
            return input["description"]?.stringValue
                ?? Self.firstLine(input["command"]?.stringValue ?? "")
        case "Read", "Write", "Edit", "MultiEdit", "NotebookEdit", "NotebookRead":
            return filePath.map(Self.shortPath) ?? ""
        case "Grep":
            let pattern = input["pattern"]?.stringValue ?? ""
            if let glob = input["glob"]?.stringValue, !glob.isEmpty { return "\(pattern) in \(glob)" }
            return pattern
        case "Glob":
            return input["pattern"]?.stringValue ?? ""
        case "WebFetch":
            return input["url"]?.stringValue ?? ""
        case "WebSearch":
            return input["query"]?.stringValue ?? ""
        case "SandboxNetworkAccess":
            return input["host"]?.stringValue ?? ""
        case "Task", "Agent":
            return input["description"]?.stringValue ?? input["subagent_type"]?.stringValue ?? ""
        case "Skill":
            return input["skill"]?.stringValue ?? ""
        case "TodoWrite":
            return ""
        case "AskUserQuestion":
            return input["questions"]?.arrayValue?.first?["question"]?.stringValue ?? ""
        case "ExitPlanMode":
            let firstLine = (input["plan"]?.stringValue ?? "")
                .components(separatedBy: .newlines)
                .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
            return firstLine.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        default:
            // MCP and unknown tools: show the first scalar argument.
            guard let obj = input.objectValue else { return "" }
            for key in obj.keys.sorted() {
                if let s = obj[key]?.stringValue, !s.isEmpty { return Self.firstLine(s) }
            }
            return ""
        }
    }

    /// The expandable body for this call.
    var detail: ClaudeToolDetail {
        switch name {
        case "Bash":
            return .code(input["command"]?.stringValue ?? "")
        case "Edit":
            return .diff(
                old: input["old_string"]?.stringValue ?? "",
                new: input["new_string"]?.stringValue ?? ""
            )
        case "Write":
            return .code(input["content"]?.stringValue ?? "")
        case "TodoWrite":
            let items = (input["todos"]?.arrayValue ?? []).compactMap { item -> ClaudeTodoItem? in
                guard let content = item["content"]?.stringValue else { return nil }
                return ClaudeTodoItem(content: content, status: item["status"]?.stringValue ?? "pending")
            }
            return .todos(items)
        case "MultiEdit":
            // Render the concatenation of every edit as one diff.
            let edits = input["edits"]?.arrayValue ?? []
            let old = edits.compactMap { $0["old_string"]?.stringValue }.joined(separator: "\n…\n")
            let new = edits.compactMap { $0["new_string"]?.stringValue }.joined(separator: "\n…\n")
            return .diff(old: old, new: new)
        case "Read", "Glob", "Grep", "WebSearch", "TodoRead", "AskUserQuestion", "ExitPlanMode":
            // The question and plan get their own cards; the row stays terse.
            return .none
        default:
            guard let obj = input.objectValue, !obj.isEmpty else { return .none }
            let pretty = obj.keys.sorted()
                .map { "\($0): \(obj[$0]?.displayText ?? "")" }
                .joined(separator: "\n")
            return .code(pretty)
        }
    }

    /// True when the call changed files on disk — those get a diff affordance
    /// and a "review changes" accent in the timeline.
    var isMutating: Bool {
        ["Edit", "MultiEdit", "Write", "NotebookEdit"].contains(name)
    }

    // MARK: Formatting helpers

    static func shortPath(_ path: String) -> String {
        let parts = path.components(separatedBy: "/").filter { !$0.isEmpty }
        return parts.suffix(2).joined(separator: "/")
    }

    static func firstLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).first ?? text
    }
}

// MARK: - Permissions

/// A `can_use_tool` control request awaiting the user's answer.
struct ClaudePermissionRequest: Identifiable, Sendable, Equatable {
    /// The control protocol's `request_id` — the key the response must echo.
    let id: String
    let toolUseId: String?
    let toolName: String
    let displayName: String
    let input: JSONValue
    /// The CLI's explanation ("This command requires approval").
    let reason: String?
    /// Rule updates the CLI offers, powering "always allow" buttons.
    let suggestions: [ClaudePermissionSuggestion]
    /// The CLI's own flag for tools that are questions to the user rather
    /// than actions to approve (`AskUserQuestion`, `ExitPlanMode`).
    var requiresUserInteraction: Bool = false

    /// A synthetic tool call so the prompt can reuse the tool row rendering.
    var previewCall: ClaudeToolCall {
        ClaudeToolCall(id: toolUseId ?? id, name: toolName, input: input, status: .awaitingPermission)
    }

    /// The same request with a different tool input — what the user
    /// actually approved after editing the proposal or the plan.
    func replacingInput(_ input: JSONValue) -> ClaudePermissionRequest {
        ClaudePermissionRequest(
            id: id, toolUseId: toolUseId, toolName: toolName, displayName: displayName,
            input: input, reason: reason, suggestions: suggestions,
            requiresUserInteraction: requiresUserInteraction
        )
    }

    /// `AskUserQuestion`'s questions, answered in the panel instead of approved.
    var questions: [ClaudeQuestion]? {
        guard toolName == "AskUserQuestion" else { return nil }
        let parsed = (input["questions"]?.arrayValue ?? []).compactMap(ClaudeQuestion.init(json:))
        return parsed.isEmpty ? nil : parsed
    }

    /// `ExitPlanMode`'s plan, reviewed in the panel instead of approved.
    var plan: ClaudePlanProposal? {
        guard toolName == "ExitPlanMode" else { return nil }
        return ClaudePlanProposal(
            text: input["plan"]?.stringValue ?? "",
            filePath: input["planFilePath"]?.stringValue
        )
    }

    /// The `setMode` suggestion the CLI attaches to edit prompts — accepting
    /// it switches the session to that mode, so the panel must follow.
    func mode(of suggestion: ClaudePermissionSuggestion) -> ClaudePermissionMode? {
        guard suggestion.raw["type"]?.stringValue == "setMode",
              let mode = suggestion.raw["mode"]?.stringValue else { return nil }
        return ClaudePermissionMode(cliValue: mode)
    }
}

// MARK: - Questions and plans

/// One question from `AskUserQuestion`.
struct ClaudeQuestion: Identifiable, Sendable, Equatable {
    struct Option: Identifiable, Sendable, Equatable {
        let label: String
        let description: String
        /// Markdown shown beside the options while this one is highlighted
        /// (CLAUDE_CODE_QUESTION_PREVIEW_FORMAT=markdown, as the extension sets).
        var preview: String? = nil
        var id: String { label }
    }

    let question: String
    let header: String
    let options: [Option]
    let multiSelect: Bool

    var id: String { question }

    init?(json: JSONValue) {
        guard let question = json["question"]?.stringValue, !question.isEmpty else { return nil }
        self.question = question
        self.header = json["header"]?.stringValue ?? ""
        self.multiSelect = json["multiSelect"]?.boolValue ?? false
        self.options = (json["options"]?.arrayValue ?? []).compactMap { option in
            guard let label = option["label"]?.stringValue else { return nil }
            let preview = option["preview"]?.stringValue
            return Option(label: label, description: option["description"]?.stringValue ?? "",
                          preview: preview?.isEmpty == false ? preview : nil)
        }
    }

    /// The `updatedInput` answering every question: the original input plus
    /// an `answers` map from question text to the chosen label(s). Several
    /// labels for a multi-select question are joined with ", ".
    static func answeredInput(_ input: JSONValue, answers: [String: String]) -> JSONValue {
        var object = input.objectValue ?? [:]
        object["answers"] = .object(answers.mapValues(JSONValue.string))
        return .object(object)
    }
}

/// A comment on a passage of the plan (the extension's plan comments).
struct ClaudePlanComment: Identifiable, Sendable, Equatable {
    let id: String
    let selectedText: String
    let comment: String

    init(id: String = UUID().uuidString, selectedText: String, comment: String) {
        self.id = id
        self.selectedText = selectedText
        self.comment = comment
    }

    /// The extension's line for it: `[Re: "<passage>"] <comment>`.
    var feedbackLine: String { "[Re: \"\(selectedText)\"] \(comment)" }
}

/// The plan `ExitPlanMode` asks the user to approve.
struct ClaudePlanProposal: Sendable, Equatable {
    let text: String
    /// Where the CLI saved the plan (`~/.claude/plans/…`), when it did.
    let filePath: String?
}

struct ClaudePermissionSuggestion: Identifiable, Sendable, Equatable {
    /// Index within the request's suggestion list — stable and unique per request.
    let id: Int
    let label: String
    /// The raw suggestion object, echoed back verbatim in `updatedPermissions`.
    let raw: JSONValue
}

enum ClaudePermissionDecision: Sendable, Equatable {
    case allowOnce
    /// Allow, and save these rules (the CLI's suggestions, sent back as
    /// `updatedPermissions`) so the same call isn't asked about again.
    case allowAlways(suggestions: [ClaudePermissionSuggestion])
    /// Allow with an edited input, and save these rules.
    case allowEditedAlways(input: JSONValue, suggestions: [ClaudePermissionSuggestion])
    /// Allow with the tool input replaced — an edit the user changed before
    /// accepting, or `AskUserQuestion` with its answers filled in.
    case allowEdited(input: JSONValue)
    /// Deny. With no message the extension's "STOP … and wait" text is sent
    /// and the turn is interrupted, as when the user presses No or Esc.
    case deny(message: String?)
    /// Deny with this message and stop the turn — the extension's plain
    /// "No, keep planning".
    case stop(message: String)

    /// The extension's text for keeping on planning with nothing to add.
    static let keepPlanning = "User chose to stay in plan mode and continue planning"

    /// The extension's denial texts, word for word.
    static let rejectedPrefix = "The user doesn't want to proceed with this tool use. The tool use was rejected (eg. if it was a file edit, the new_string was NOT written to the file). The user provided the following reason for the rejection: "
    static let rejectedAndStop = "The user doesn't want to proceed with this tool use. The tool use was rejected (eg. if it was a file edit, the new_string was NOT written to the file). STOP what you are doing and wait for the user to tell you how to proceed."

    /// No with what the user typed in "Tell Claude what to do instead", or
    /// a plain No (which also stops the turn) when they typed nothing.
    static func denied(saying text: String?) -> ClaudePermissionDecision {
        let typed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // The extension joins them with a space after the prefix's own.
        return .deny(message: typed.isEmpty ? nil : "\(rejectedPrefix) \(typed)")
    }
}

// MARK: - Permission prompt wording

/// Where an "always allow" rule is saved — the extension's destinations.
enum ClaudePermissionDestination: String, CaseIterable, Sendable {
    case localSettings, userSettings, projectSettings, session, cliArg

    /// The underlined words in "Yes, allow npm test for this project (just you)".
    var label: String {
        switch self {
        case .localSettings:   return "this project (just you)"
        case .userSettings:    return "all projects"
        case .projectSettings: return "this project (shared)"
        case .session:         return "this session"
        case .cliArg:          return "startup options"
        }
    }

    /// The link's tooltip.
    var hint: String {
        switch self {
        case .localSettings:   return "Saves to .claude/settings.local.json (gitignored)"
        case .userSettings:    return "Saves to ~/.claude/settings.json"
        case .projectSettings: return "Saves to .claude/settings.json (shared with team)"
        case .session:         return "Only for this session (not saved)"
        case .cliArg:          return "From options set when the session started"
        }
    }

    /// The order a click (or ← →) steps through.
    static let cycle: [ClaudePermissionDestination] = [.localSettings, .userSettings, .projectSettings, .session]

    /// The next destination `step` places along the cycle.
    func stepped(_ step: Int) -> ClaudePermissionDestination {
        let cycle = Self.cycle
        guard let index = cycle.firstIndex(of: self) else { return cycle[0] }
        return cycle[((index + step) % cycle.count + cycle.count) % cycle.count]
    }

    /// The UserDefaults key the last choice is kept under (the extension's
    /// localStorage key).
    static let storageKey = "claude-vscode-permission-destination"

    /// The destination a new prompt starts on: the last one chosen, else the
    /// broadest one the CLI suggested, else this session.
    static func initial(stored: String?, suggestions: [ClaudePermissionSuggestion]) -> ClaudePermissionDestination {
        if let stored, let destination = ClaudePermissionDestination(rawValue: stored), cycle.contains(destination) {
            return destination
        }
        let rank: [ClaudePermissionDestination] = [.userSettings, .projectSettings, .localSettings, .session, .cliArg]
        let suggested = suggestions
            .compactMap { $0.raw["destination"]?.stringValue.flatMap(ClaudePermissionDestination.init(rawValue:)) }
            .min { (rank.firstIndex(of: $0) ?? 99) < (rank.firstIndex(of: $1) ?? 99) }
        return suggested ?? .session
    }
}

/// The text of the "2" option, in pieces: plain words, a granted rule or
/// directory (whose tooltip is the full rule), and the destination link.
enum ClaudeSaveLabelPart: Sendable, Equatable {
    case text(String)
    case grant(label: String, full: String)
    case destination
}

extension ClaudePermissionRequest {
    /// The suggestions the "2" option sends: every suggestion, saved to
    /// `destination` — except that a mode change is dropped when there are
    /// rules to save, and keeps its own destination otherwise.
    func savedSuggestions(destination: ClaudePermissionDestination) -> [ClaudePermissionSuggestion] {
        let hasRules = suggestions.contains {
            $0.raw["type"]?.stringValue == "addRules" && !($0.raw["rules"]?.arrayValue ?? []).isEmpty
        }
        return suggestions.compactMap { suggestion in
            let isMode = suggestion.raw["type"]?.stringValue == "setMode"
            if isMode { return hasRules ? nil : suggestion }
            guard var object = suggestion.raw.objectValue else { return suggestion }
            object["destination"] = .string(destination.rawValue)
            return ClaudePermissionSuggestion(id: suggestion.id, label: suggestion.label, raw: .object(object))
        }
    }

    /// The "2" option's wording, as the extension builds it from the
    /// suggestions ("Yes, allow npm test for this project (just you)").
    var saveLabel: [ClaudeSaveLabelPart] {
        let fallback: [ClaudeSaveLabelPart] = [.text("Yes, and don't ask again")]
        guard !suggestions.isEmpty else { return fallback }

        var rules: [(label: String, full: String)] = []
        var directories: [(label: String, full: String)] = []
        var modeChange: String?
        for suggestion in suggestions {
            let raw = suggestion.raw
            switch raw["type"]?.stringValue {
            case "addRules":
                for rule in raw["rules"]?.arrayValue ?? [] {
                    let tool = rule["toolName"]?.stringValue ?? toolName
                    if let content = rule["ruleContent"]?.stringValue, !content.isEmpty {
                        if content.hasSuffix(":*"), content.count > 2 {
                            rules.append((String(content.dropLast(2)), content))
                        } else if content.count > 20 {
                            rules.append((String(content.prefix(17)) + "…", content))
                        } else {
                            rules.append((content, content))
                        }
                    } else {
                        rules.append((tool, tool))
                    }
                }
            case "addDirectories":
                for directory in (raw["directories"]?.arrayValue ?? []).compactMap(\.stringValue) {
                    let name = directory.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? directory
                    directories.append((Self.middleTruncated(name, keep: 32) + "/", directory))
                }
            case "setMode":
                modeChange = raw["mode"]?.stringValue
            default:
                break
            }
        }

        if rules.isEmpty, directories.isEmpty, let modeChange {
            switch modeChange {
            case "acceptEdits": return [.text("Yes, allow all edits this session")]
            case "default":     return [.text("Yes, return to normal mode")]
            default:            return fallback
            }
        }

        let directoryPart: ClaudeSaveLabelPart? = directories.isEmpty ? nil
            : directories.count == 1 ? .grant(label: directories[0].label, full: directories[0].full)
            : .grant(label: "\(directories.count) directories", full: directories.map(\.full).joined(separator: "\n"))
        let destination: [ClaudeSaveLabelPart] = [.text(" for "), .destination]
        let access: [ClaudeSaveLabelPart] = directoryPart.map { [.text(", and access to "), $0] } ?? []

        if let first = rules.first {
            var parts: [ClaudeSaveLabelPart] = [.text("Yes, allow "), .grant(label: first.label, full: first.full)]
            if rules.count == 2 {
                parts += [.text(" and "), .grant(label: rules[1].label, full: rules[1].full)]
            } else if rules.count > 2 {
                parts += [.text(" and "), .grant(label: "\(rules.count - 1) more",
                                                  full: rules.dropFirst().map(\.full).joined(separator: "\n"))]
            }
            return parts + destination + access
        }
        if let directoryPart {
            return [.text("Yes, allow access to "), directoryPart] + destination
                + (modeChange == "acceptEdits" ? [.text(", and all edits this session")] : [])
        }
        return fallback
    }

    /// `text` cut to `keep` characters at each end around an ellipsis.
    private static func middleTruncated(_ text: String, keep: Int) -> String {
        guard text.count > keep * 2 else { return text }
        return String(text.prefix(keep)) + "…" + String(text.suffix(keep))
    }
}

// MARK: - Session metadata

struct ClaudeMCPServerStatus: Identifiable, Sendable, Equatable {
    let name: String
    let status: String
    var id: String { name }

    var isConnected: Bool { status == "connected" }
}

/// The `system`/`init` payload — what the session can actually do.
struct ClaudeSessionInfo: Sendable, Equatable {
    var sessionId: String = ""
    var model: String = ""
    var cwd: String = ""
    var permissionMode: String = "default"
    var tools: [String] = []
    var mcpServers: [ClaudeMCPServerStatus] = []
    var slashCommandNames: [String] = []
    var agents: [String] = []
    var version: String = ""
    /// Where the CLI's credentials came from: `"none"` for a claude.ai
    /// subscription login, otherwise an API key source (env var, helper…).
    var apiKeySource: String = ""
    /// "on" / "off" (`fast_mode_state`).
    var fastModeState: String = "off"
    /// Telemetry is off for this session: no response ratings.
    var analyticsDisabled: Bool = false
    /// Product feedback is off for this session: no ratings, no feedback form.
    var productFeedbackDisabled: Bool = false

    /// Pay-per-token billing. The CLI reports a `total_cost_usd` on every
    /// turn even for subscription logins, where it is only a notional
    /// API-equivalent figure — showing it there reads as a charge.
    var isBilledPerToken: Bool {
        !apiKeySource.isEmpty && apiKeySource != "none"
    }
}

/// A slash command discovered from the live session's `initialize` response —
/// this is the real command list for this machine (skills, plugins, project
/// commands), not a hard-coded one.
struct ClaudeSlashCommand: Identifiable, Sendable, Equatable {
    let name: String
    let description: String
    let argumentHint: String

    var id: String { name }
    var trigger: String { "/" + name }

    /// Plugin commands are namespaced `plugin:command`; group by that prefix.
    var group: String {
        guard let colon = name.firstIndex(of: ":") else { return "Built-in" }
        return String(name[name.startIndex..<colon])
    }
}

// MARK: - Turn result

/// The `result` message closing a turn — cost, tokens and timing.
struct ClaudeTurnResult: Sendable, Equatable {
    var isError: Bool = false
    var subtype: String = ""
    var text: String = ""
    var durationMs: Int = 0
    var costUSD: Double = 0
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var cacheReadTokens: Int = 0
    var cacheCreationTokens: Int = 0
    var numTurns: Int = 0

    /// Everything the model had to read this turn.
    var totalInputTokens: Int { inputTokens + cacheReadTokens + cacheCreationTokens }
}

// MARK: - Context usage

/// The `get_context_usage` answer: how full the context window is.
struct ClaudeContextUsage: Sendable, Equatable {
    struct Category: Identifiable, Sendable, Equatable {
        let name: String
        let tokens: Int
        /// `used`, `deferred`, `buffer` or `free`.
        let kind: String
        var id: String { name }
    }

    var totalTokens: Int
    var maxTokens: Int
    var categories: [Category]

    var fraction: Double {
        maxTokens > 0 ? min(1, Double(totalTokens) / Double(maxTokens)) : 0
    }

    init(totalTokens: Int, maxTokens: Int, categories: [Category] = []) {
        self.totalTokens = totalTokens
        self.maxTokens = maxTokens
        self.categories = categories
    }

    init?(json: JSONValue) {
        guard let total = json["totalTokens"]?.intValue,
              let max = json["maxTokens"]?.intValue else { return nil }
        self.totalTokens = total
        self.maxTokens = max
        self.categories = (json["categories"]?.arrayValue ?? []).compactMap { entry in
            guard let name = entry["name"]?.stringValue else { return nil }
            return Category(
                name: name,
                tokens: entry["tokens"]?.intValue ?? 0,
                kind: entry["kind"]?.stringValue ?? "used"
            )
        }
    }
}

// MARK: - Checkpoints

/// A sent turn waiting for `--replay-user-messages` to report its uuid.
/// Matched by payload text, so a turn the CLI never echoes (it consumed it
/// as a command) can't shift every later uuid onto the wrong row.
struct ClaudeAwaitingReplay: Sendable, Equatable {
    let itemId: String
    let payload: String
}

/// The `rewind_files` answer. A dry run reports what would change.
struct ClaudeRewindResult: Sendable, Equatable {
    var canRewind: Bool
    var error: String?
    var filesChanged: [String]
    var insertions: Int
    var deletions: Int

    init(json: JSONValue) {
        canRewind    = json["canRewind"]?.boolValue ?? false
        error        = json["error"]?.stringValue
        filesChanged = (json["filesChanged"]?.arrayValue ?? []).compactMap(\.stringValue)
        insertions   = json["insertions"]?.intValue ?? 0
        deletions    = json["deletions"]?.intValue ?? 0
    }
}

// MARK: - Context references

/// A workspace file (or a selected range within one) attached to a prompt —
/// Athena's equivalent of VS Code's `@file` chips and "share selection".
struct ClaudeContextRef: Identifiable, Sendable, Equatable, Hashable {
    enum Kind: String, Sendable, Equatable, Hashable {
        case file
        case selection
        case folder
    }

    let url: URL
    var lineRange: ClosedRange<Int>?
    var kind: Kind = .file

    var id: String {
        guard let lineRange else { return "\(kind.rawValue):\(url.path)" }
        return "\(kind.rawValue):\(url.path)#L\(lineRange.lowerBound)-\(lineRange.upperBound)"
    }

    var fileName: String { url.lastPathComponent }

    var label: String {
        guard let lineRange else { return fileName }
        return lineRange.lowerBound == lineRange.upperBound
            ? "\(fileName):\(lineRange.lowerBound)"
            : "\(fileName):\(lineRange.lowerBound)-\(lineRange.upperBound)"
    }

    /// Path relative to `root` when inside it, else the absolute path.
    func path(relativeTo root: URL?) -> String {
        guard let root else { return url.path }
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard url.path.hasPrefix(rootPath) else { return url.path }
        return String(url.path.dropFirst(rootPath.count))
    }

    /// The `@`-mention text the CLI resolves, matching Claude Code's own syntax.
    func promptFragment(relativeTo root: URL?) -> String {
        var p = path(relativeTo: root)
        // A folder goes as "@src/", as the extension mentions directories.
        if kind == .folder, !p.hasSuffix("/") { p += "/" }
        guard let lineRange else { return "@\(p)" }
        return lineRange.lowerBound == lineRange.upperBound
            ? "@\(p)#L\(lineRange.lowerBound)"
            : "@\(p)#L\(lineRange.lowerBound)-\(lineRange.upperBound)"
    }
}

// MARK: - Timeline

enum ClaudeNoticeLevel: String, Sendable, Equatable {
    case info
    case warning
    case error
}

/// One row in the conversation. The panel renders a flat, ordered list of
/// these — user turns, assistant prose, thinking, tool calls, permission
/// prompts and turn summaries all interleaved exactly as they arrived.
struct ClaudeTimelineItem: Identifiable, Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        case user(text: String, attachments: [ClaudeAttachment], contexts: [ClaudeContextRef])
        case assistant(text: String, isStreaming: Bool)
        case thinking(text: String, isStreaming: Bool)
        case tool(ClaudeToolCall)
        case permission(ClaudePermissionRequest)
        case notice(text: String, level: ClaudeNoticeLevel)
        case summary(ClaudeTurnResult)
        /// "Compacted chat · auto · 42k tokens freed", with the summary.
        case compaction(trigger: String, freedTokens: Int, summary: String?)
    }

    let id: String
    var kind: Kind
    /// Non-nil when the row came from a subagent's nested loop.
    var parentToolUseId: String?
    /// The transcript uuid of this message. User rows: what `rewind_files`
    /// takes to restore files to before the turn. Reply rows: what ratings
    /// and bookmarks refer to.
    var messageUuid: String?
    /// For user rows: the last assistant message before this one. Resuming
    /// at it (`--resume-session-at`) forks the conversation from here.
    /// `nil` on the first turn — forking there is a fresh conversation.
    var forkPointUuid: String?
    /// When the message was sent or written, for message timestamps.
    var timestamp: Date?
    /// A finished thinking block's length, for "Thought for 4s".
    var thinkingMillis: Int?

    var isFromSubagent: Bool { parentToolUseId != nil }

    /// The tool call carried by a `.tool` row, for in-place mutation.
    var toolCall: ClaudeToolCall? {
        if case .tool(let call) = kind { return call }
        return nil
    }
}

// MARK: - Response feedback, bookmarks, export

/// A thumbs-up / thumbs-down on one reply (`message_rated`).
enum ClaudeRating: String, Sendable, Codable {
    case positive, negative
}

/// Where feedback goes (`initialize` → `feedback_mode.kind`): sent to
/// Anthropic, saved as a local bundle, or turned off.
enum ClaudeFeedbackMode: String, Sendable {
    case post, bundle, disabled
}

/// One bookmarked reply, by transcript uuid (the extension's format).
struct ClaudeBookmark: Codable, Sendable, Equatable {
    let uuid: String
    let addedAt: Date
}

/// `export_conversation`: the conversation as plain text.
struct ClaudeConversationExport: Sendable, Equatable {
    let text: String
    let defaultFilename: String
}

// MARK: - Checkpoints

/// What a rewind restores (the extension's "What to restore").
enum ClaudeRestoreChoice: String, Sendable, CaseIterable, Identifiable {
    case both, conversation, code
    var id: String { rawValue }

    var label: String {
        switch self {
        case .both:         return "Restore code and conversation"
        case .conversation: return "Restore conversation"
        case .code:         return "Restore code"
        }
    }

    var detail: String {
        switch self {
        case .both:         return "The conversation will be forked."
        case .conversation: return "The conversation will be forked. The code will be unchanged."
        case .code:         return "The conversation will be unchanged."
        }
    }
}

/// The rewind dialog's subject: a prompt, and how it was asked for.
struct ClaudeRewindRequest: Sendable, Equatable, Identifiable {
    enum Mode: Sendable, Equatable {
        /// "Rewind code to here".
        case rewindCode
        /// "Fork conversation and rewind code".
        case forkAndRewind
        /// "Rewind to…": pick what to restore.
        case choose
    }
    let itemId: String
    let mode: Mode
    var id: String { "\(itemId)|\(mode)" }
}

// MARK: - Status, account and usage

/// `get_status`: titled sections of label/value rows.
struct ClaudeStatusSection: Identifiable, Sendable, Equatable {
    struct Row: Identifiable, Sendable, Equatable {
        let label: String
        let value: String
        var id: String { label }
    }
    let title: String
    let rows: [Row]
    var id: String { title }

    static func sections(from json: JSONValue) -> [ClaudeStatusSection] {
        (json["sections"]?.arrayValue ?? []).map { section in
            ClaudeStatusSection(
                title: section["title"]?.stringValue ?? "",
                rows: (section["rows"]?.arrayValue ?? []).compactMap { row in
                    guard let label = row["label"]?.stringValue else { return nil }
                    return Row(label: label, value: row["value"]?.stringValue ?? "")
                }
            )
        }
    }
}

/// The signed-in account, from `initialize`.
struct ClaudeAccountInfo: Sendable, Equatable {
    var email: String?
    var organization: String?
    var subscriptionType: String?
    var apiProvider: String?

    init(json: JSONValue?) {
        email = json?["email"]?.stringValue
        organization = json?["organization"]?.stringValue
        subscriptionType = json?["subscriptionType"]?.stringValue
        apiProvider = json?["apiProvider"]?.stringValue
    }
}

/// `get_usage`: plan limits and this session's totals.
struct ClaudeUsage: Sendable, Equatable {
    struct Window: Sendable, Equatable, Identifiable {
        let label: String
        /// Percent used, 0–100.
        let utilization: Double
        let resetsAt: Date?
        var id: String { label }
    }

    struct ModelUsage: Sendable, Equatable, Identifiable {
        let model: String
        let inputTokens: Int
        let outputTokens: Int
        let cacheReadTokens: Int
        let cacheWriteTokens: Int
        let costUSD: Double
        var id: String { model }
    }

    struct Session: Sendable, Equatable {
        let costUSD: Double
        let apiDurationMs: Int
        let durationMs: Int
        let linesAdded: Int
        let linesRemoved: Int
        let models: [ModelUsage]
    }

    let rateLimitsAvailable: Bool
    let subscriptionType: String?
    let windows: [Window]
    let session: Session?
    /// "What's contributing to your limits usage?", for the last day and
    /// week; nil when the CLI doesn't send it.
    let behaviors: Behaviors?

    struct Behaviors: Sendable, Equatable {
        let day: Attribution
        let week: Attribution
    }

    /// One window of the breakdown: habits that cost the most, an optional
    /// fix Claude can make, and the share each skill, subagent, plugin and
    /// MCP server had.
    struct Attribution: Sendable, Equatable {
        struct Recommendation: Sendable, Equatable, Identifiable {
            let key: String
            let pct: Int
            let title: String
            let detail: String?
            var id: String { key }
        }
        /// Prompts that fix what was flagged, sent into the session.
        struct Fix: Sendable, Equatable {
            let keys: [String]
            let messages: [String]
        }
        struct Share: Sendable, Equatable, Identifiable {
            let name: String
            let pct: Double
            var id: String { name }
        }

        let recommendations: [Recommendation]
        let fix: Fix?
        let skills: [Share]
        let agents: [Share]
        let plugins: [Share]
        let mcpServers: [Share]

        /// A habit is flagged from this share of usage up (older CLIs send
        /// only `behaviors`, not `recommendations`).
        static let flagThreshold = 10.0
        /// Rows shown per group before "… N more".
        static let groupLimit = 8
        /// The extension's titles for flagged habits.
        static let titles: [String: String] = [
            "cache_miss": "Compact before you step away",
            "long_context": "Start fresh when you switch tasks",
            "subagent_heavy": "Give simple subagents a cheaper model",
            "high_parallel": "Run fewer sessions at once",
            "cron": "Stop sessions you no longer need",
            "max_effort": "Save max effort for hard tasks",
            "workflow": "Save workflows for big tasks",
            "always_on_context": "See what fills your context",
            "large_tool_results": "Ask for narrower reads and searches",
        ]

        var hasShares: Bool { !skills.isEmpty || !agents.isEmpty || !plugins.isEmpty || !mcpServers.isEmpty }
        var hasContent: Bool { !recommendations.isEmpty || hasShares }

        init(recommendations: [Recommendation] = [], fix: Fix? = nil, skills: [Share] = [], agents: [Share] = [],
             plugins: [Share] = [], mcpServers: [Share] = []) {
            self.recommendations = recommendations
            self.fix = fix
            self.skills = skills
            self.agents = agents
            self.plugins = plugins
            self.mcpServers = mcpServers
        }

        init(json: JSONValue) {
            if let listed = json["recommendations"]?.arrayValue {
                recommendations = listed.compactMap { item in
                    guard let key = item["key"]?.stringValue else { return nil }
                    return Recommendation(key: key, pct: Int((item["pct"]?.doubleValue ?? 0).rounded()),
                                          title: item["title"]?.stringValue ?? Self.titles[key] ?? key,
                                          detail: item["detail"]?.stringValue)
                }
            } else {
                recommendations = (json["behaviors"]?.arrayValue ?? []).compactMap { item in
                    guard let key = item["key"]?.stringValue, let pct = item["pct"]?.doubleValue,
                          pct >= Self.flagThreshold
                    else { return nil }
                    return Recommendation(key: key, pct: Int(pct.rounded()), title: Self.titles[key] ?? key, detail: nil)
                }
            }
            fix = json["fix"].flatMap { fix in
                let messages = (fix["messages"]?.arrayValue ?? []).compactMap(\.stringValue)
                guard !messages.isEmpty else { return nil }
                return Fix(keys: (fix["keys"]?.arrayValue ?? []).compactMap(\.stringValue), messages: messages)
            }
            func shares(_ name: String) -> [Share] {
                (json[name]?.arrayValue ?? []).compactMap { item in
                    guard let name = item["name"]?.stringValue else { return nil }
                    return Share(name: name, pct: item["pct"]?.doubleValue ?? 0)
                }
            }
            skills = shares("skills")
            agents = shares("agents")
            plugins = shares("plugins")
            mcpServers = shares("mcp_servers")
        }

        /// The Fix button: "Fix this", "Fix both", "Fix all 3", or
        /// "Fix 1 of 4" when the fix covers only some of what was flagged.
        static func fixLabel(fixing: Int, flagged: Int) -> String {
            if fixing < flagged { return "Fix \(fixing) of \(flagged)" }
            switch fixing {
            case 1: return "Fix this"
            case 2: return "Fix both"
            default: return "Fix all \(fixing)"
            }
        }

        /// Largest first, the first `groupLimit`, and how many didn't fit.
        static func top(_ shares: [Share]) -> (shown: [Share], more: Int) {
            let sorted = shares.sorted { $0.pct > $1.pct }
            let shown = Array(sorted.prefix(groupLimit))
            return (shown, sorted.count - shown.count)
        }
    }

    init(json: JSONValue) {
        rateLimitsAvailable = json["rate_limits_available"]?.boolValue ?? false
        subscriptionType = json["subscription_type"]?.stringValue
        windows = Self.windows(json["rate_limits"], subscription: subscriptionType)
        behaviors = json["behaviors"].flatMap { behaviors in
            guard let day = behaviors["day"], let week = behaviors["week"] else { return nil }
            return Behaviors(day: Attribution(json: day), week: Attribution(json: week))
        }
        session = json["session"].map { session in
            Session(
                costUSD: session["total_cost_usd"]?.doubleValue ?? 0,
                apiDurationMs: session["total_api_duration_ms"]?.intValue ?? 0,
                durationMs: session["total_duration_ms"]?.intValue ?? 0,
                linesAdded: session["total_lines_added"]?.intValue ?? 0,
                linesRemoved: session["total_lines_removed"]?.intValue ?? 0,
                models: (session["model_usage"]?.objectValue ?? [:]).map { name, usage in
                    ModelUsage(
                        model: name,
                        inputTokens: usage["inputTokens"]?.intValue ?? 0,
                        outputTokens: usage["outputTokens"]?.intValue ?? 0,
                        cacheReadTokens: usage["cacheReadInputTokens"]?.intValue ?? 0,
                        cacheWriteTokens: usage["cacheCreationInputTokens"]?.intValue ?? 0,
                        costUSD: usage["costUSD"]?.doubleValue ?? 0
                    )
                }.sorted { $0.model < $1.model }
            )
        }
    }

    /// The extension's bars: the 5-hour session, the week, the week's
    /// Sonnet limit on Max/Team plans, and any per-model weekly limits.
    private static func windows(_ limits: JSONValue?, subscription: String?) -> [Window] {
        guard let limits else { return [] }
        func window(_ label: String, _ json: JSONValue?) -> Window? {
            guard let json, let utilization = json["utilization"]?.doubleValue else { return nil }
            return Window(label: label, utilization: utilization,
                          resetsAt: json["resets_at"]?.stringValue.flatMap(Self.parseDate))
        }
        var result = [window("Session (5hr)", limits["five_hour"]), window("Weekly (7 day)", limits["seven_day"])]
        if subscription == nil || subscription == "max" || subscription == "team" {
            result.append(window("Weekly Sonnet", limits["seven_day_sonnet"]))
        }
        for scoped in limits["model_scoped"]?.arrayValue ?? [] {
            result.append(window("Weekly \(scoped["display_name"]?.stringValue ?? "model")", scoped))
        }
        return result.compactMap { $0 }
    }

    static func parseDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return withFraction.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// "soon", "in 34m", "in 5h", "in 2d" — the extension's reset wording.
    static func resetText(_ date: Date, now: Date = .now) -> String {
        let minutes = Int(date.timeIntervalSince(now) / 60)
        if minutes < 1 { return "soon" }
        if minutes < 60 { return "in \(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "in \(hours)h" }
        return "in \(hours / 24)d"
    }
}

/// The panel's read-only dialogs.
enum ClaudeInfoDialog: String, Sendable, Identifiable {
    case status, accountUsage, context
    var id: String { rawValue }
}

// MARK: - MCP servers

/// One MCP server as `mcp_status` reports it.
struct ClaudeMCPServer: Identifiable, Sendable, Equatable {
    let name: String
    /// connected, failed, needs-auth, pending, disabled.
    let status: String
    let transport: String?
    /// local, user, project, dynamic, enterprise…
    let scope: String?
    let source: String?
    let error: String?
    /// The server's config `type` (stdio, http, sse, claudeai-proxy…).
    let configType: String?
    /// Its URL, or its command line.
    let target: String?
    let toolCount: Int
    var id: String { name }

    init(json: JSONValue) {
        name = json["name"]?.stringValue ?? "?"
        status = json["status"]?.stringValue ?? "pending"
        transport = json["transport"]?.stringValue
        scope = json["scope"]?.stringValue
        source = json["source"]?.stringValue
        error = json["error"]?.stringValue
        let config = json["config"]
        configType = config?["type"]?.stringValue
        if let url = config?["url"]?.stringValue {
            target = url
        } else if let command = config?["command"]?.stringValue {
            target = ([command] + (config?["args"]?.arrayValue ?? []).compactMap(\.stringValue)).joined(separator: " ")
        } else {
            target = nil
        }
        toolCount = json["tools"]?.arrayValue?.count ?? 0
    }

    /// The extension's status words and glyphs.
    var statusLabel: String {
        switch status {
        case "connected":  return "Connected"
        case "failed":     return "Failed"
        case "needs-auth": return "Needs Auth"
        case "pending":    return "Connecting…"
        case "disabled":   return "Disabled"
        default:           return status
        }
    }

    var statusGlyph: String {
        switch status {
        case "connected":  return "✓"
        case "failed":     return "✗"
        case "needs-auth": return "⚠"
        case "pending":    return "◐"
        case "disabled":   return "○"
        default:           return "?"
        }
    }

    /// HTTP and SSE servers sign in with OAuth; claude.ai connectors on claude.ai.
    var canAuthenticate: Bool {
        configType == "http" || configType == "sse" || configType == "claudeai-proxy"
    }

    /// Servers from your own settings can be removed here; plugin,
    /// enterprise and session-provided ones can't.
    var isRemovable: Bool { ["local", "user", "project"].contains(scope ?? "") }
}

/// The "Add server" form, as `claude mcp add` takes it.
struct ClaudeMCPServerDraft: Sendable, Equatable {
    enum Transport: String, CaseIterable, Sendable { case stdio, http, sse }
    var name = ""
    var transport: Transport = .stdio
    /// The command (stdio) or URL (http, sse).
    var target = ""
    var arguments: [String] = []
    /// KEY=value (stdio) or Header-Name: value (http, sse).
    var pairs: [String] = []
    /// local, user or project.
    var scope = "local"

    /// `claude mcp add --scope … --transport … [--env|--header …] -- name target args…`
    var addArguments: [String] {
        var args = ["mcp", "add", "--scope", scope, "--transport", transport.rawValue]
        let flag = transport == .stdio ? "--env" : "--header"
        for pair in pairs where !pair.trimmingCharacters(in: .whitespaces).isEmpty { args += [flag, pair] }
        args += ["--", name, target]
        if transport == .stdio { args += arguments.filter { !$0.isEmpty } }
        return args
    }

    /// What's wrong, if anything, before running it.
    var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Enter a name" }
        if target.trimmingCharacters(in: .whitespaces).isEmpty {
            return transport == .stdio ? "Enter a command" : "Enter a URL"
        }
        let bad = pairs.first { pair in
            let trimmed = pair.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return false }
            return transport == .stdio ? !trimmed.contains("=") : !trimmed.contains(":")
        }
        if let bad { return transport == .stdio ? "Not KEY=value: \(bad)" : "Not Header-Name: value: \(bad)" }
        return nil
    }
}

// MARK: - Permission rules

/// `list_permission_rules`: every rule in effect, and where it lives.
struct ClaudePermissionRules: Sendable, Equatable {
    struct Rule: Identifiable, Sendable, Equatable {
        /// allow, ask or deny.
        let behavior: String
        /// userSettings, projectSettings, localSettings, policySettings,
        /// cliArg, session…
        let source: String
        let rule: String
        /// "The Bash command " + emphasis, when the CLI describes it.
        let prefix: String?
        let emphasis: String?
        /// "persistent" when it can be removed here.
        let editability: String
        var id: String { "\(behavior)|\(source)|\(rule)" }

        var isEditable: Bool { editability == "persistent" }

        /// The extension's words for where a rule lives and why it can't
        /// be removed here.
        var sourceLabel: String {
            switch source {
            case "userSettings":    return "User"
            case "projectSettings": return "Project"
            case "localSettings":   return "Local"
            case "policySettings":  return "Managed"
            case "flagSettings":    return "Flag"
            case "cliArg":          return "Startup"
            case "session":         return "Session"
            default:                return source
            }
        }

        var readOnlyReason: String? {
            guard !isEditable else { return nil }
            switch source {
            case "policySettings":  return "Managed by enterprise settings."
            case "flagSettings", "cliArg": return "From a settings file given at startup."
            case "session":         return "Not saved in a settings file."
            default:                return "Read-only."
            }
        }
    }

    let rules: [Rule]
    let workspaceDirectories: [String]
    let managedOnly: Bool

    init(json: JSONValue) {
        let state = json["state"] ?? json
        rules = (state["rules"]?.arrayValue ?? []).compactMap { rule in
            guard let behavior = rule["behavior"]?.stringValue, let text = rule["rule"]?.stringValue else { return nil }
            return Rule(behavior: behavior, source: rule["source"]?.stringValue ?? "",
                        rule: text, prefix: rule["description"]?["prefix"]?.stringValue,
                        emphasis: rule["description"]?["emphasis"]?.stringValue,
                        editability: rule["editability"]?.stringValue ?? "readonly")
        }
        workspaceDirectories = (state["workspaceDirectories"]?.arrayValue ?? []).compactMap(\.stringValue)
        managedOnly = state["managedOnly"]?.boolValue ?? false
    }
}

// MARK: - Hooks, memory, skills (the Customize dialogs)

/// `get_hooks_listing`: hooks in effect, the events they can attach to,
/// and policy switches.
struct ClaudeHooksListing: Sendable, Equatable {
    struct Hook: Identifiable, Sendable, Equatable {
        let event: String
        let matcher: String
        let source: String
        let sourceLabel: String
        let type: String
        let displayText: String
        let disabled: Bool
        /// `{matcher, config}` when it can be edited here.
        let editable: JSONValue?
        var id: String { "\(event)|\(source)|\(matcher)|\(displayText)" }
    }
    struct Event: Identifiable, Sendable, Equatable {
        let name: String
        let summary: String
        let supportsMatcher: Bool
        var id: String { name }
    }

    let hooks: [Hook]
    let events: [Event]
    let allDisabled: Bool
    let managedOnly: Bool

    init(json: JSONValue) {
        let listing = json["listing"] ?? json
        hooks = (listing["hooks"]?.arrayValue ?? []).compactMap { hook in
            guard let event = hook["event"]?.stringValue else { return nil }
            return Hook(event: event, matcher: hook["matcher"]?.stringValue ?? "",
                        source: hook["source"]?.stringValue ?? "", sourceLabel: hook["sourceLabel"]?.stringValue ?? "",
                        type: hook["type"]?.stringValue ?? "command",
                        displayText: hook["displayText"]?.stringValue ?? hook["commandText"]?.stringValue ?? "",
                        disabled: hook["disabled"]?.boolValue ?? false, editable: hook["editable"])
        }
        events = (listing["eventCatalog"]?.arrayValue ?? listing["events"]?.arrayValue ?? []).compactMap { event in
            guard let name = event["name"]?.stringValue else { return nil }
            return Event(name: name, summary: event["summary"]?.stringValue ?? "",
                         supportsMatcher: event["supportsMatcher"]?.boolValue ?? false)
        }
        allDisabled = listing["policy"]?["allDisabled"]?.boolValue ?? false
        managedOnly = listing["policy"]?["managedOnly"]?.boolValue ?? false
    }
}

/// `get_memory_dialog`: instruction files, memory folders, auto-memory.
struct ClaudeMemoryDialog: Sendable, Equatable {
    struct File: Identifiable, Sendable, Equatable {
        let kind: String
        let path: String
        let label: String
        let description: String
        let exists: Bool
        var id: String { path }
    }
    struct Toggle: Sendable, Equatable {
        let shown: Bool
        let enabled: Bool
        let toggleable: Bool
        let detail: String?
    }

    let files: [File]
    let folders: [File]
    let autoMemory: Toggle
    let autoDream: Toggle

    init(json: JSONValue) {
        func file(_ entry: JSONValue) -> File? {
            guard let path = entry["path"]?.stringValue else { return nil }
            return File(kind: entry["kind"]?.stringValue ?? "", path: path, label: entry["label"]?.stringValue ?? path,
                        description: entry["description"]?.stringValue ?? "", exists: entry["exists"]?.boolValue ?? true)
        }
        func toggle(_ entry: JSONValue?, shownByDefault: Bool) -> Toggle {
            Toggle(shown: entry?["shown"]?.boolValue ?? shownByDefault, enabled: entry?["enabled"]?.boolValue ?? false,
                   toggleable: entry?["toggleable"]?.boolValue ?? false, detail: entry?["detail"]?.stringValue)
        }
        files = (json["files"]?.arrayValue ?? []).compactMap(file)
        folders = (json["folders"]?.arrayValue ?? []).compactMap(file)
        autoMemory = toggle(json["auto_memory"], shownByDefault: true)
        autoDream = toggle(json["auto_dream"], shownByDefault: false)
    }
}

/// `get_skills_dialog`: skills and commands, and how each is offered.
struct ClaudeSkill: Identifiable, Sendable, Equatable {
    let name: String
    let displayName: String
    let description: String
    let source: String
    let tokens: Int
    /// on, name-only, user-invocable-only, off.
    let state: String
    /// Why it can't be changed here (plugin, author, policy, flag…).
    let lock: String?
    let handles: JSONValue?
    var id: String { name }

    init(json: JSONValue) {
        name = json["name"]?.stringValue ?? "?"
        displayName = json["display_name"]?.stringValue ?? name
        description = json["description"]?.stringValue ?? ""
        source = json["source"]?.stringValue ?? ""
        tokens = json["tokens"]?.intValue ?? 0
        state = json["state"]?.stringValue ?? "on"
        lock = json["lock"]?.stringValue ?? json["locked"]?.stringValue
        handles = json["handles"]
    }

    static let states = ["on", "name-only", "user-invocable-only", "off"]

    /// The extension's names and descriptions.
    static func stateLabel(_ state: String) -> String {
        ["on": "On", "name-only": "Name only", "user-invocable-only": "User only", "off": "Off"][state] ?? state
    }
    static func stateDetail(_ state: String) -> String {
        ["on": "Listed for Claude, and yours to invoke",
         "name-only": "Listed for Claude by name only, without its description",
         "user-invocable-only": "Yours to invoke; Claude does not see it",
         "off": "Hidden from Claude and from the command list"][state] ?? ""
    }
    static func lockReason(_ lock: String) -> String {
        ["plugin": "Managed with its plugin", "author": "Set in the skill's own file",
         "policy": "Set by a higher-priority configuration", "flag": "Set by a higher-priority configuration",
         "reserved-name": "Settings can't store an entry with this name; rename the skill's folder or file to configure it"][lock] ?? lock
    }
    /// Clicking moves to the next state, as in the extension.
    static func nextState(after state: String) -> String {
        states[((states.firstIndex(of: state) ?? -1) + 1) % states.count]
    }
}

// MARK: - Sandbox

/// `get_sandbox_dialog`: how commands are sandboxed here.
struct ClaudeSandboxDialog: Sendable, Equatable {
    struct Mode: Identifiable, Sendable, Equatable {
        let value: String
        let label: String
        let detail: String
        var id: String { value }
    }
    struct Restriction: Identifiable, Sendable, Equatable {
        let label: String
        let values: [String]
        var id: String { label }
    }

    let supported: Bool
    let locked: Bool
    let mode: String
    let modes: [Mode]
    /// Commands that can't run sandboxed may fall back to running outside.
    let unsandboxedFallback: Bool
    let excludedCommands: [String]
    let restrictions: [Restriction]
    let problems: [String]

    init(json: JSONValue) {
        supported = json["supported"]?.boolValue ?? false
        locked = json["locked"]?.boolValue ?? false
        mode = json["mode"]?.stringValue ?? "disabled"
        unsandboxedFallback = json["unsandboxed_fallback"]?.boolValue ?? false
        excludedCommands = (json["excluded_commands"]?.arrayValue ?? []).compactMap(\.stringValue)
        let autoAllow = json["auto_allow_available"]?.boolValue ?? false
        // The extension's choices, in its words.
        var modes: [Mode] = []
        if autoAllow {
            modes.append(Mode(value: "auto-allow", label: "Sandbox commands, with auto-allow",
                              detail: "Sandboxed commands run without a permission prompt; your ask and deny rules still apply"))
        }
        modes.append(Mode(value: "regular", label: autoAllow ? "Sandbox commands, with regular permissions" : "Sandbox commands",
                          detail: "Commands run inside the sandbox; the usual permission prompts apply"))
        if json["no_sandbox_allowed"]?.boolValue ?? true {
            modes.append(Mode(value: "disabled", label: "No sandbox", detail: "Commands run outside the sandbox"))
        }
        self.modes = modes
        let r = json["restrictions"]
        func list(_ key: String) -> [String] { (r?[key]?.arrayValue ?? []).compactMap(\.stringValue) }
        restrictions = [
            Restriction(label: "Denied reads", values: list("fs_deny_read")),
            Restriction(label: "Allowed within denied reads", values: list("fs_allow_read")),
            Restriction(label: "Allowed writes", values: list("fs_allow_write")),
            Restriction(label: "Denied within allowed writes", values: list("fs_deny_write")),
            Restriction(label: "Allowed domains", values: list("network_allowed_domains")),
            Restriction(label: "Denied domains", values: list("network_denied_domains")),
            Restriction(label: "Allowed Unix sockets", values: list("unix_sockets")),
        ].filter { !$0.values.isEmpty }
        problems = ((json["dependencies"]?["errors"]?.arrayValue ?? []) + (json["dependencies"]?["warnings"]?.arrayValue ?? []))
            .compactMap { $0.stringValue ?? $0["message"]?.stringValue }
    }
}

// MARK: - Plugins

/// `claude plugin list --json --available`.
struct ClaudePluginCatalog: Sendable, Equatable {
    struct Installed: Identifiable, Sendable, Equatable {
        let id: String
        let version: String
        let scope: String
        let enabled: Bool
    }
    struct Available: Identifiable, Sendable, Equatable {
        let id: String
        let name: String
        let description: String
        let marketplace: String
    }

    var installed: [Installed] = []
    var available: [Available] = []

    init() {}

    init(json: JSONValue) {
        installed = (json["installed"]?.arrayValue ?? []).compactMap { plugin in
            guard let id = plugin["id"]?.stringValue else { return nil }
            return Installed(id: id, version: plugin["version"]?.stringValue ?? "", scope: plugin["scope"]?.stringValue ?? "user",
                             enabled: plugin["enabled"]?.boolValue ?? true)
        }
        available = (json["available"]?.arrayValue ?? []).compactMap { plugin in
            guard let id = plugin["pluginId"]?.stringValue else { return nil }
            return Available(id: id, name: plugin["name"]?.stringValue ?? id,
                             description: plugin["description"]?.stringValue ?? "",
                             marketplace: plugin["marketplaceName"]?.stringValue ?? "")
        }
    }
}

// MARK: - Launch settings

/// One `name=value` the CLI is started with (VS Code's
/// `claudeCode.environmentVariables`).
struct ClaudeEnvironmentVariable: Codable, Sendable, Equatable, Hashable {
    var name: String
    var value: String
}

/// How every Claude process is started: extra environment and an optional
/// wrapper executable (VS Code's `environmentVariables` and
/// `claudeProcessWrapper`).
struct ClaudeLaunchSettings: Sendable, Equatable {
    var environmentVariables: [ClaudeEnvironmentVariable] = []
    /// Started as `wrapper <claude> <arguments…>`; empty for none.
    var processWrapper: String = ""

    /// The user's variables over `environment`, as the extension sets them:
    /// nameless entries are skipped, and `CLAUDE_CONFIG_DIR` counts only as
    /// an absolute path.
    func apply(to environment: inout [String: String]) {
        for variable in environmentVariables {
            let name = variable.name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            if name == "CLAUDE_CONFIG_DIR" {
                let path = (variable.value as NSString).expandingTildeInPath
                if path.hasPrefix("/") { environment[name] = path }
                continue
            }
            environment[name] = variable.value
        }
    }

    /// The executable and arguments that run `claude arguments` — through
    /// the wrapper when one is set. Nil when there is nothing to run.
    func command(binary: String?, arguments: [String]) -> (executable: String, arguments: [String])? {
        let wrapper = (processWrapper.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        if !wrapper.isEmpty {
            return (wrapper, (binary.map { [$0] } ?? []) + arguments)
        }
        guard let binary else { return nil }
        return (binary, arguments)
    }
}

// MARK: - Sign-in

/// `claude auth status --json`: who the CLI is signed in as.
struct ClaudeAuthStatus: Sendable, Equatable {
    var loggedIn: Bool
    var authMethod: String?
    var email: String?
    var orgName: String?
    var subscriptionType: String?

    init(loggedIn: Bool, authMethod: String? = nil, email: String? = nil,
         orgName: String? = nil, subscriptionType: String? = nil) {
        self.loggedIn = loggedIn
        self.authMethod = authMethod
        self.email = email
        self.orgName = orgName
        self.subscriptionType = subscriptionType
    }

    init?(json: JSONValue) {
        guard let loggedIn = json["loggedIn"]?.boolValue else { return nil }
        self.init(loggedIn: loggedIn,
                  authMethod: json["authMethod"]?.stringValue,
                  email: json["email"]?.stringValue,
                  orgName: json["orgName"]?.stringValue,
                  subscriptionType: json["subscriptionType"]?.stringValue)
    }
}

/// Where the panel's sign-in screen is: choosing how, waiting for the
/// browser (with the address to copy), or finishing.
enum ClaudeLoginStep: Sendable, Equatable {
    case choosing
    case startingBrowser
    case continueInBrowser(url: String)
    case signingIn
}

enum ClaudeLoginMethod: Sendable, Equatable {
    case claudeAi, console
}

// MARK: - Plugin marketplaces

/// One row of `claude plugin marketplace list --json`.
struct ClaudeMarketplace: Identifiable, Sendable, Equatable {
    var name: String
    /// Where it comes from: "anthropics/claude-plugins-official", a URL, a path.
    var location: String
    var id: String { name }

    init(name: String, location: String) {
        self.name = name
        self.location = location
    }

    init?(json: JSONValue) {
        guard let name = json["name"]?.stringValue else { return nil }
        let location = json["repo"]?.stringValue ?? json["url"]?.stringValue
            ?? json["path"]?.stringValue ?? json["installLocation"]?.stringValue ?? ""
        self.init(name: name, location: location)
    }

    static func list(_ json: JSONValue?) -> [ClaudeMarketplace] {
        (json?.arrayValue ?? []).compactMap(ClaudeMarketplace.init(json:))
    }
}

// MARK: - Permission prompt content

/// What the permission card says about a request — each tool's own
/// wording in the extension ("Allow this bash command?", "Make this edit to
/// math.js?"), else "Do you want to proceed with <tool>?" and its input.
struct ClaudePermissionPrompt: Sendable, Equatable {
    /// The bold title, with `path` set in the monospaced font between
    /// `lead` and `tail`.
    var lead: String
    var path: String? = nil
    var tail: String = ""
    /// Monospaced lines: the command, URL, query or host.
    var inputs: [String] = []
    /// The command can be edited before it is approved (Bash, PowerShell).
    var editsCommand = false
    /// The Skill tool's line under the title.
    var note: String? = nil
    /// Secondary lines: the command's description, a skill's arguments.
    var descriptions: [String] = []
    /// No wording of its own: the input is shown as JSON under "Details".
    var showsDetails = false

    /// The title as plain text.
    var title: String { lead + (path.map { " " + $0 } ?? "") + tail }

    init(lead: String, path: String? = nil, tail: String = "") {
        self.lead = lead
        self.path = path
        self.tail = tail
    }

    init(request: ClaudePermissionRequest, skillDescription: (String) -> String? = { _ in nil }) {
        let input = request.input
        let fileName = (input["file_path"]?.stringValue ?? "").split(separator: "/").last.map(String.init) ?? ""
        let path = input["path"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }

        switch request.toolName {
        case "Bash", "PowerShell":
            self.init(lead: "Allow this \(request.toolName == "Bash" ? "bash" : "PowerShell") command?")
            inputs = [input["command"]?.stringValue ?? ""]
            editsCommand = true
            if let description = input["description"]?.stringValue, !description.isEmpty {
                descriptions = [description]
            }
        case "Read":
            self.init(lead: "Allow reading from", path: fileName, tail: "?")
        case "Write":
            self.init(lead: "Allow write to", path: fileName, tail: "?")
        case "Edit":
            self.init(lead: "Make this edit to", path: fileName, tail: "?")
        case "Glob":
            self = path.map { Self(lead: "Allow glob search in", path: $0, tail: "?") } ?? Self(lead: "Allow this glob command")
        case "Grep":
            self = path.map { Self(lead: "Allow grep in", path: $0, tail: "?") } ?? Self(lead: "Allow this grep command")
        case "Search":
            self = path.map { Self(lead: "Allow searching in", path: $0, tail: "?") } ?? Self(lead: "Allow this search")
        case "WebFetch":
            self.init(lead: "Allow fetching this URL?")
            inputs = [input["url"]?.stringValue ?? ""]
        case "WebSearch":
            self.init(lead: "Allow searching for this query?")
            inputs = [input["query"]?.stringValue ?? ""]
            var domains: [String] = []
            if let allowed = input["allowed_domains"]?.arrayValue?.compactMap(\.stringValue), !allowed.isEmpty {
                domains.append("Allowed: " + allowed.joined(separator: ", "))
            }
            if let blocked = input["blocked_domains"]?.arrayValue?.compactMap(\.stringValue), !blocked.isEmpty {
                domains.append("Blocked: " + blocked.joined(separator: ", "))
            }
            if !domains.isEmpty { inputs.append(domains.joined(separator: " · ")) }
        case "SandboxNetworkAccess":
            self.init(lead: "Allow network connection to this host?")
            inputs = [input["host"]?.stringValue ?? ""]
        case "Skill":
            let name = (input["skill"]?.stringValue ?? "").replacingOccurrences(of: "^/", with: "", options: .regularExpression)
            self.init(lead: "Use skill", path: "/" + name, tail: "?")
            note = "Claude may use instructions, code, or files from this skill."
            if request.reason == nil, let description = skillDescription(name), !description.isEmpty {
                descriptions.append(description)
            }
            if let args = input["args"]?.stringValue, !args.isEmpty {
                descriptions.append("Arguments: " + args)
            }
        default:
            self.init(lead: "Do you want to proceed with", path: nil, tail: "")
            self.tail = " \(request.toolName)?"
            showsDetails = !(input.objectValue ?? [:]).isEmpty
        }
    }
}
