// ClaudeTimelineTurns.swift
// Athena — the conversation grouped as the extension lays it out: turns under
// a sticky prompt, and the dot-and-line rail through Claude's work.
// Swift 6, strict concurrency.

import Foundation

// MARK: - ClaudeTimelineTurns

enum ClaudeTimelineTurns {

    /// One prompt and everything after it until the next. The prompt is the
    /// turn's sticky header; a conversation can open without one (a resumed
    /// session's first rows, a notice before the first prompt).
    struct Turn: Identifiable, Equatable, Sendable {
        let id: String
        let user: ClaudeTimelineItem?
        let items: [ClaudeTimelineItem]
    }

    /// Where a row sits on the rail: the line starts at the first dot of a
    /// run and ends at the last; a run of one has no line.
    struct RailPosition: Equatable, Sendable {
        var isFirst: Bool
        var isLast: Bool
    }

    /// Rows the extension draws nothing for: per-turn cost lines (it has
    /// none) and hidden tools (ToolSearch).
    static func isShown(_ item: ClaudeTimelineItem) -> Bool {
        switch item.kind {
        case .summary: return false
        case .tool(let call): return !ClaudeToolPresentation(call).isHidden
        default: return true
        }
    }

    /// `.timelineMessage`: Claude's text, thinking and tool calls.
    static func isOnRail(_ item: ClaudeTimelineItem) -> Bool {
        switch item.kind {
        case .assistant, .thinking, .tool: return true
        default: return false
        }
    }

    static func turns(_ items: [ClaudeTimelineItem]) -> [Turn] {
        var turns: [Turn] = []
        var user: ClaudeTimelineItem?
        var rows: [ClaudeTimelineItem] = []
        var started = false

        func close() {
            guard started else { return }
            turns.append(Turn(id: user?.id ?? "turn:" + (rows.first?.id ?? "\(turns.count)"), user: user, items: rows))
        }

        for item in items where isShown(item) {
            if case .user = item.kind {
                close()
                user = item
                rows = []
                started = true
            } else {
                rows.append(item)
                started = true
            }
        }
        close()
        return turns
    }

    /// Each rail row's place in its run of adjacent rail rows.
    static func railPositions(_ items: [ClaudeTimelineItem]) -> [String: RailPosition] {
        let shown = items.filter(isShown)
        var positions: [String: RailPosition] = [:]
        for (index, item) in shown.enumerated() where isOnRail(item) {
            let previous = index > 0 && isOnRail(shown[index - 1])
            let next = index + 1 < shown.count && isOnRail(shown[index + 1])
            positions[item.id] = RailPosition(isFirst: !previous, isLast: !next)
        }
        return positions
    }

    /// The dot's colour: tools by outcome, text and thinking grey, thinking
    /// still being written blinking.
    static func dot(for item: ClaudeTimelineItem) -> ClaudeToolPresentation.Dot {
        switch item.kind {
        case .tool(let call): return ClaudeToolPresentation.dot(for: call)
        case .thinking(_, let isStreaming): return isStreaming ? .progress : .neutral
        default: return .neutral
        }
    }
}
