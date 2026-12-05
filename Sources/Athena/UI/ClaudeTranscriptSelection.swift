// ClaudeTranscriptSelection.swift
// Athena — one selection across the conversation's messages, as a browser
// selects across the extension's webview: drag from one message into the
// next and ⌘C copies all of it, in order.
// Swift 6, strict concurrency.

@preconcurrency import AppKit

/// Each message is its own text view, so a drag would stop at its edge.
/// This holds where a drag began and where it is now, as (message, offset),
/// and tells every message on screen what part of it is selected. Messages
/// scrolled away (the timeline is lazy) are copied from the conversation.
@MainActor
final class ClaudeTranscriptSelection {

    struct Point: Equatable {
        let id: String
        let offset: Int
    }

    /// The conversation's items, in order (set by the panel).
    var items: () -> [ClaudeTimelineItem] = { [] }

    private(set) var anchor: Point?
    private(set) var focus: Point?
    private var views: [String: WeakMessageView] = [:]

    private struct WeakMessageView {
        weak var view: MessageTextView?
    }

    // MARK: - Messages on screen

    func register(_ view: MessageTextView, id: String) {
        views[id] = WeakMessageView(view: view)
        if anchor != nil { apply(to: view, id: id, order: order()) }
    }

    func unregister(_ view: MessageTextView, id: String) {
        if views[id]?.view === view { views[id] = nil }
    }

    func view(for id: String) -> MessageTextView? { views[id]?.view }

    // MARK: - Dragging

    func begin(_ point: Point) {
        anchor = point
        focus = point
        applyAll()
    }

    func extend(to point: Point) {
        guard anchor != nil, point != focus else { return }
        focus = point
        applyAll()
    }

    func clear() {
        guard anchor != nil else { return }
        anchor = nil
        focus = nil
        for (id, entry) in views {
            guard let view = entry.view else { views[id] = nil; continue }
            view.setSelectedRange(NSRange(location: 0, length: 0))
        }
    }

    /// The selection reaches past one message.
    var spansMessages: Bool {
        guard let anchor, let focus else { return false }
        return anchor.id != focus.id
    }

    // MARK: - What is selected

    /// Where each message sits in the conversation.
    private func order() -> [String: Int] {
        var order: [String: Int] = [:]
        for (index, item) in items().enumerated() where order[item.id] == nil { order[item.id] = index }
        return order
    }

    /// Start and end, earlier first.
    private func bounds(_ order: [String: Int]) -> (start: (order: Int, offset: Int), end: (order: Int, offset: Int))? {
        guard let anchor, let focus, let a = order[anchor.id], let f = order[focus.id] else { return nil }
        let first = (order: a, offset: anchor.offset), second = (order: f, offset: focus.offset)
        return (a, anchor.offset) <= (f, focus.offset) ? (first, second) : (second, first)
    }

    /// The part of the message at `position` (whose text is `length` long)
    /// the selection covers, or nil when it covers none of it.
    static func range(at position: Int, length: Int,
                      start: (order: Int, offset: Int), end: (order: Int, offset: Int)) -> NSRange? {
        guard position >= start.order, position <= end.order else { return nil }
        let low = position == start.order ? min(max(start.offset, 0), length) : 0
        let high = position == end.order ? min(max(end.offset, 0), length) : length
        return high > low ? NSRange(location: low, length: high - low) : nil
    }

    private func applyAll() {
        let order = order()
        for (id, entry) in views {
            guard let view = entry.view else { views[id] = nil; continue }
            apply(to: view, id: id, order: order)
        }
    }

    private func apply(to view: MessageTextView, id: String, order: [String: Int]) {
        let length = (view.string as NSString).length
        guard let bounds = bounds(order), let position = order[id],
              let range = Self.range(at: position, length: length, start: bounds.start, end: bounds.end)
        else {
            // The caret where the drag began, else nothing.
            let caret = (anchor?.id == id) ? min(anchor?.offset ?? 0, length) : 0
            view.setSelectedRange(NSRange(location: caret, length: 0))
            return
        }
        view.setSelectedRange(range)
    }

    /// What ⌘C copies when the selection spans messages: each message's
    /// selected text, in order, a blank line between. Nil within one
    /// message (its own copy does that).
    func copiedText() -> String? {
        guard spansMessages else { return nil }
        let items = items()
        var order: [String: Int] = [:]
        for (index, item) in items.enumerated() where order[item.id] == nil { order[item.id] = index }
        guard let bounds = bounds(order) else { return nil }
        var parts: [String] = []
        for position in bounds.start.order...bounds.end.order {
            let item = items[position]
            guard let text = views[item.id]?.view?.string ?? Self.shownText(of: item) else { continue }
            let length = (text as NSString).length
            guard let range = Self.range(at: position, length: length, start: bounds.start, end: bounds.end) else { continue }
            parts.append((text as NSString).substring(with: range))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// A message's text as its view shows it — for one not on screen.
    /// Only prompts and replies are selectable text.
    static func shownText(of item: ClaudeTimelineItem) -> String? {
        switch item.kind {
        case .user(let text, _, _):
            return text.isEmpty ? nil : text
        case .assistant(let text, _):
            return ClaudeRichText.render(text, style: .init(fontSize: 12, theme: .athenaDark)).text.string
        default:
            return nil
        }
    }
}
