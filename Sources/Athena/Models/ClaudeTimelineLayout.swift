// ClaudeTimelineLayout.swift
// Athena — how the conversation is laid out: message times, day lines, Focus
// view's folds, and the working spinner's words. Pure; the panel draws it.
// Swift 6, strict concurrency.

import Foundation

// MARK: - Message times

/// The CLI's `timeFormat` setting. Unknown values (including strftime
/// patterns, which Athena doesn't format) read as `.auto`.
enum ClaudeTimeFormat: String, Sendable {
    case auto
    case twelveHour = "12-hour"
    case twentyFourHour = "24-hour"
    case twentyFourHourUTC = "24-hour-utc"

    init(setting: String?) {
        self = setting.flatMap(ClaudeTimeFormat.init(rawValue:)) ?? .auto
    }
}

enum ClaudeMessageTime {

    /// The time beside a message: "4:05 PM", "16:05", or "16:05Z" in UTC.
    static func stamp(_ date: Date, format: ClaudeTimeFormat, timeZone: TimeZone = .current) -> String {
        let zone = format == .twentyFourHourUTC ? TimeZone(identifier: "UTC")! : timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        switch format {
        case .auto, .twelveHour:  formatter.dateFormat = "h:mm a"
        case .twentyFourHour:     formatter.dateFormat = "HH:mm"
        case .twentyFourHourUTC:  formatter.dateFormat = "HH:mm'Z'"
        }
        return formatter.string(from: date)
    }

    /// The full moment, on hover: "2026-12-04 16:05:09 GMT+2".
    static func tooltip(_ date: Date, format: ClaudeTimeFormat, timeZone: TimeZone = .current) -> String {
        let zone = format == .twentyFourHourUTC ? TimeZone(identifier: "UTC")! : timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        switch format {
        case .auto, .twelveHour:  formatter.dateFormat = "yyyy-MM-dd hh:mm:ss a z"
        case .twentyFourHour:     formatter.dateFormat = "yyyy-MM-dd HH:mm:ss z"
        case .twentyFourHourUTC:  formatter.dateFormat = "yyyy-MM-dd HH:mm:ss'Z'"
        }
        return formatter.string(from: date)
    }

    /// The line where the day changes: "Fri, Dec 4", with the year when it
    /// isn't this year's.
    static func dayLine(_ date: Date, now: Date = .now, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        formatter.dateFormat = sameYear ? "EEE, MMM d" : "EEE, MMM d, yyyy"
        return formatter.string(from: date)
    }

    /// Which stamped rows get a day line above them: the first, and each
    /// where the day differs from the previous stamped row's.
    static func dayLines(for items: [ClaudeTimelineItem], now: Date = .now,
                         timeZone: TimeZone = .current) -> [String: String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var lines: [String: String] = [:]
        var previous: Date?
        for item in items where isStamped(item) {
            guard let date = item.timestamp else { continue }
            if previous.map({ !calendar.isDate($0, inSameDayAs: date) }) ?? true {
                lines[item.id] = dayLine(date, now: now, timeZone: timeZone)
            }
            previous = date
        }
        return lines
    }

    /// Your prompts and Claude's main-loop replies carry a time.
    static func isStamped(_ item: ClaudeTimelineItem) -> Bool {
        guard !item.isFromSubagent else { return false }
        switch item.kind {
        case .user: return true
        case .assistant(_, let streaming): return !streaming
        default: return false
        }
    }
}

// MARK: - Focus view

/// A run of activity (tool calls, thinking, interim text) folded into one
/// row in Focus view.
struct ClaudeFold: Sendable, Equatable {
    /// The first folded row's id: stable while the fold grows.
    let key: String
    let itemIds: [String]
    let toolCallCount: Int
    let errorCount: Int
    let thinkingOnly: Bool
    let thinkingStreaming: Bool
    /// How long the folded thinking took, when known.
    var thinkingMillis: Int? = nil
    /// Still happening: the turn is running and nothing follows this fold.
    let isLive: Bool
    /// The tool running now, when live: its CLI name and its label.
    let runningToolName: String?
    let runningToolLabel: String?
    /// A permission prompt for one of the folded calls is waiting.
    let permissionPending: Bool

    /// The extension's fold label: "3 tool calls · 1 failed", "Thinking",
    /// "2 hidden steps".
    var summary: String {
        if toolCallCount > 0 {
            let calls = "\(toolCallCount) \(toolCallCount == 1 ? "tool call" : "tool calls")"
            return errorCount > 0 ? "\(calls) · \(errorCount) failed" : calls
        }
        if thinkingOnly {
            if thinkingStreaming { return "Thinking…" }
            return thinkingMillis.map { "Thought for \(max(1, Int((Double($0) / 1000).rounded())))s" } ?? "Thinking"
        }
        let steps = max(itemIds.count, 1)
        return "\(steps) \(steps == 1 ? "hidden step" : "hidden steps")"
    }

    /// What's happening right now, when live.
    var liveLabel: String? {
        guard isLive else { return nil }
        if let tool = runningToolName {
            if permissionPending { return "Waiting for permission…" }
            if tool == "AskUserQuestion" { return "Waiting for your answer…" }
            return "Running \(runningToolLabel ?? tool)…"
        }
        return thinkingStreaming ? "Thinking…" : nil
    }

    enum State: Sendable { case progress, failure, success }

    var state: State {
        if liveLabel != nil || thinkingStreaming { return .progress }
        return errorCount > 0 ? .failure : .success
    }
}

enum ClaudeFocusEntry: Sendable, Equatable, Identifiable {
    case item(String)
    case fold(ClaudeFold)

    var id: String {
        switch self {
        case .item(let id): return id
        case .fold(let fold): return "fold:\(fold.key)"
        }
    }
}

enum ClaudeFocusLayout {

    /// Focus view: your prompts and Claude's replies stay; each turn's
    /// activity before, between and after them folds into one row per run.
    /// Prompts that need an answer and notices stay visible.
    static func entries(for items: [ClaudeTimelineItem], isStreaming: Bool,
                        pendingToolUseIds: Set<String> = []) -> [ClaudeFocusEntry] {
        // A turn starts at each of your prompts.
        var turns: [[ClaudeTimelineItem]] = []
        for item in items {
            if case .user = item.kind, !item.isFromSubagent || turns.isEmpty {
                turns.append([item])
            } else if turns.isEmpty {
                turns.append([item])
            } else {
                turns[turns.count - 1].append(item)
            }
        }

        var entries: [ClaudeFocusEntry] = []
        for (turnIndex, turn) in turns.enumerated() {
            let turnIsLive = isStreaming && turnIndex == turns.count - 1
            // Claude's reply: the last main-loop text of the turn.
            let replyId = turn.last { item in
                if case .assistant = item.kind { return !item.isFromSubagent }
                return false
            }?.id

            var run: [ClaudeTimelineItem] = []
            func flush(isLast: Bool) {
                guard !run.isEmpty else { return }
                entries.append(.fold(fold(run, isLive: turnIsLive && isLast, pendingToolUseIds: pendingToolUseIds)))
                run = []
            }
            for item in turn {
                if keepsVisible(item, replyId: replyId) {
                    flush(isLast: false)
                    entries.append(.item(item.id))
                } else {
                    run.append(item)
                }
            }
            flush(isLast: true)
        }
        return entries
    }

    private static func keepsVisible(_ item: ClaudeTimelineItem, replyId: String?) -> Bool {
        switch item.kind {
        case .user: return !item.isFromSubagent
        case .assistant: return item.id == replyId
        case .permission, .notice, .summary, .compaction: return true
        case .thinking, .tool: return false
        }
    }

    private static func fold(_ run: [ClaudeTimelineItem], isLive: Bool, pendingToolUseIds: Set<String>) -> ClaudeFold {
        let calls = run.compactMap { item -> ClaudeToolCall? in
            guard !item.isFromSubagent, case .tool(let call) = item.kind else { return nil }
            return call
        }
        let thinking = run.filter { if case .thinking = $0.kind { return true }; return false }
        let streamingThinking = thinking.contains { if case .thinking(_, true) = $0.kind { return true }; return false }
        let running = calls.last { !$0.status.isTerminal }
        return ClaudeFold(
            key: run[0].id,
            itemIds: run.map(\.id),
            toolCallCount: calls.count,
            errorCount: calls.filter { $0.status == .failed || $0.status == .denied }.count,
            thinkingOnly: calls.isEmpty && thinking.count == run.count,
            thinkingStreaming: streamingThinking,
            thinkingMillis: thinking.contains { $0.thinkingMillis != nil }
                ? thinking.reduce(0) { $0 + ($1.thinkingMillis ?? 0) } : nil,
            isLive: isLive,
            runningToolName: isLive ? running?.name : nil,
            runningToolLabel: isLive ? running?.displayName : nil,
            permissionPending: isLive && calls.contains { pendingToolUseIds.contains($0.id) }
        )
    }
}

// MARK: - Spinner

enum ClaudeSpinner {

    /// The glyphs the working indicator cycles through, there and back.
    static let glyphs: [String] = {
        let base = ["·", "✢", "*", "✶", "✻", "✽"]
        return base + base.reversed()
    }()

    /// Shown in place of the animation when motion is reduced.
    static let restingGlyph = "✻"

    static let builtInVerbs = [
        "Accomplishing", "Actioning", "Actualizing", "Baking", "Booping", "Brewing", "Calculating", "Cerebrating",
        "Channeling", "Churning", "Clauding", "Coalescing", "Cogitating", "Computing", "Combobulating", "Concocting",
        "Considering", "Contemplating", "Cooking", "Crafting", "Creating", "Crunching", "Deciphering", "Deliberating",
        "Determining", "Discombobulating", "Doing", "Effecting", "Elucidating", "Enchanting", "Envisioning",
        "Finagling", "Flibbertigibbeting", "Forging", "Forming", "Frolicking", "Generating", "Germinating", "Hatching",
        "Herding", "Honking", "Ideating", "Imagining", "Incubating", "Inferring", "Manifesting", "Marinating",
        "Meandering", "Moseying", "Mulling", "Mustering", "Noodling", "Percolating", "Perusing", "Philosophizing",
        "Pontificating", "Pondering", "Processing", "Puttering", "Puzzling", "Reticulating", "Ruminating",
        "Schlepping", "Shimmying", "Simmering", "Smooshing", "Spelunking", "Spinning", "Stewing", "Sussing",
        "Synthesizing", "Thinking", "Tinkering", "Transmuting", "Unfurling", "Unraveling", "Vibing", "Wandering",
        "Whirring", "Wibbling", "Working", "Wrangling",
    ]

    /// `spinnerVerbs`: "append" adds yours to the built-in words, "replace"
    /// shows only yours; with none listed, the built-in words.
    static func verbs(replacing: Bool, custom: [String]) -> [String] {
        let mine = custom.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if replacing { return mine.isEmpty ? builtInVerbs : mine }
        return builtInVerbs + mine
    }

    /// How long each word stays: 2 s, then 3 s, then 5 s from then on.
    static func dwell(afterChanges count: Int) -> Duration {
        [Duration.seconds(2), .seconds(3)].indices.contains(count) ? [Duration.seconds(2), .seconds(3)][count] : .seconds(5)
    }
}
