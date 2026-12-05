// ClaudeTranscriptSelectionTests.swift
// Athena — selecting across messages: what part of each message a drag
// covers, and what ⌘C copies, also for messages scrolled away.
// Swift 6, strict concurrency.

@preconcurrency import AppKit
import Testing
@testable import Athena

@MainActor
@Suite("Claude selection across messages")
struct ClaudeTranscriptSelectionTests {

    private let items: [ClaudeTimelineItem] = [
        .init(id: "u1", kind: .user(text: "Why does checkout fail?", attachments: [], contexts: [])),
        .init(id: "a1", kind: .assistant(text: "The total is computed before tax.", isStreaming: false)),
        .init(id: "t1", kind: .notice(text: "a tool ran", level: .info)),
        .init(id: "u2", kind: .user(text: "Fix it then", attachments: [], contexts: [])),
        .init(id: "a2", kind: .assistant(text: "Done.", isStreaming: false)),
    ]

    private func view(_ text: String) -> MessageTextView {
        let view = MessageTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.string = text
        return view
    }

    private func setUp() -> (ClaudeTranscriptSelection, [String: MessageTextView]) {
        let selection = ClaudeTranscriptSelection()
        let items = self.items
        selection.items = { items }
        var views: [String: MessageTextView] = [:]
        for item in items {
            guard let text = ClaudeTranscriptSelection.shownText(of: item) else { continue }
            let v = view(text)
            v.transcriptSelection = selection
            v.transcriptId = item.id
            selection.register(v, id: item.id)
            views[item.id] = v
        }
        return (selection, views)
    }

    @Test func rangeOfEachMessage() {
        let start = (order: 1, offset: 4), end = (order: 3, offset: 3)
        #expect(ClaudeTranscriptSelection.range(at: 0, length: 10, start: start, end: end) == nil)
        #expect(ClaudeTranscriptSelection.range(at: 1, length: 10, start: start, end: end) == NSRange(location: 4, length: 6))
        #expect(ClaudeTranscriptSelection.range(at: 2, length: 10, start: start, end: end) == NSRange(location: 0, length: 10))
        #expect(ClaudeTranscriptSelection.range(at: 3, length: 10, start: start, end: end) == NSRange(location: 0, length: 3))
        #expect(ClaudeTranscriptSelection.range(at: 4, length: 10, start: start, end: end) == nil)
        // An offset past the end is clamped; an empty part is no part.
        #expect(ClaudeTranscriptSelection.range(at: 1, length: 3, start: start, end: end) == nil)
    }

    @Test func aDragMarksEveryMessageItCrosses() throws {
        let (selection, views) = setUp()
        selection.begin(.init(id: "a1", offset: 4))
        selection.extend(to: .init(id: "u2", offset: 3))
        #expect(selection.spansMessages)
        #expect(views["u1"]?.selectedRange().length == 0)
        #expect(views["a1"]?.selectedRange() == NSRange(location: 4, length: ("The total is computed before tax." as NSString).length - 4))
        #expect(views["u2"]?.selectedRange() == NSRange(location: 0, length: 3))
        #expect(views["a2"]?.selectedRange().length == 0)
        #expect(selection.copiedText() == "total is computed before tax.\n\nFix")

        // Back above where it began: the anchor is now the end.
        selection.extend(to: .init(id: "u1", offset: 4))
        #expect(views["u1"]?.selectedRange() == NSRange(location: 4, length: 19))
        #expect(views["a1"]?.selectedRange() == NSRange(location: 0, length: 4))
        #expect(views["u2"]?.selectedRange().length == 0)
        #expect(selection.copiedText() == "does checkout fail?\n\nThe ")

        selection.clear()
        #expect(views.values.allSatisfy { $0.selectedRange().length == 0 })
        #expect(selection.copiedText() == nil)
    }

    @Test func withinOneMessageItsOwnCopyApplies() {
        let (selection, views) = setUp()
        selection.begin(.init(id: "a1", offset: 0))
        selection.extend(to: .init(id: "a1", offset: 9))
        #expect(!selection.spansMessages)
        #expect(views["a1"]?.selectedRange() == NSRange(location: 0, length: 9))
        #expect(selection.copiedText() == nil)
    }

    @Test func messagesScrolledAwayAreStillCopied() {
        let (selection, views) = setUp()
        // a1 and u2 have left the lazy timeline.
        for id in ["a1", "u2"] { selection.unregister(views[id]!, id: id) }
        selection.begin(.init(id: "u1", offset: 0))
        selection.extend(to: .init(id: "a2", offset: 4))
        #expect(selection.copiedText()
            == "Why does checkout fail?\n\nThe total is computed before tax.\n\nFix it then\n\nDone")

        // One coming back mid-selection is marked as it registers.
        let back = view("Fix it then")
        selection.register(back, id: "u2")
        #expect(back.selectedRange() == NSRange(location: 0, length: 11))
    }

    @Test func onlyPromptsAndRepliesAreText() {
        #expect(ClaudeTranscriptSelection.shownText(of: items[2]) == nil)
        #expect(ClaudeTranscriptSelection.shownText(of: .init(id: "e", kind: .user(text: "", attachments: [], contexts: []))) == nil)
        // A reply reads as rendered, not as markdown source.
        let reply = ClaudeTimelineItem(id: "m", kind: .assistant(text: "**Bold** and `code`", isStreaming: false))
        #expect(ClaudeTranscriptSelection.shownText(of: reply) == "Bold and code")
    }

    /// The drag loop: press in one message, drag into the next, let go —
    /// events fed in order (in the app they come from AppKit's queue; a
    /// nested event loop isn't safe inside the parallel test run), hit-tested
    /// through a real window as in the app.
    @Test func draggingWithTheMouseCrossesIntoTheNextMessage() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        // Swift owns it: AppKit releasing it on close as well would crash.
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        window.contentView = content
        let selection = ClaudeTranscriptSelection()
        let items: [ClaudeTimelineItem] = [
            .init(id: "u1", kind: .user(text: "first message text", attachments: [], contexts: [])),
            .init(id: "u2", kind: .user(text: "second message text", attachments: [], contexts: [])),
        ]
        selection.items = { items }
        func make(_ text: String, _ id: String, y: CGFloat) -> MessageTextView {
            let v = MessageTextView(frame: NSRect(x: 10, y: y, width: 280, height: 30))
            v.isEditable = false
            v.isSelectable = true
            v.string = text
            v.transcriptSelection = selection
            v.transcriptId = id
            content.addSubview(v)
            selection.register(v, id: id)
            return v
        }
        let top = make("first message text", "u1", y: 140)
        let bottom = make("second message text", "u2", y: 40)
        func event(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                            timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                            eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let down = top.convert(NSPoint(x: 40, y: 8), to: nil)
        let gap = NSPoint(x: down.x, y: (down.y + bottom.convert(NSPoint(x: 40, y: 8), to: nil).y) / 2)
        let up = bottom.convert(NSPoint(x: 40, y: 8), to: nil)
        let startOffset = top.characterIndexForInsertion(at: NSPoint(x: 40, y: 8))
        let endOffset = bottom.characterIndexForInsertion(at: NSPoint(x: 40, y: 8))
        #expect(startOffset > 0 && endOffset > 0)

        // Down in the top message, through the gap between them, into the
        // bottom one, up.
        var queue = [try event(.leftMouseDragged, gap), try event(.leftMouseDragged, up), try event(.leftMouseUp, up)]
        top.trackSelection(from: try event(.leftMouseDown, down), at: startOffset, in: window) {
            queue.isEmpty ? nil : queue.removeFirst()
        }

        #expect(top.selectedRange() == NSRange(location: startOffset, length: 18 - startOffset))
        #expect(bottom.selectedRange() == NSRange(location: 0, length: endOffset))
        let first = ("first message text" as NSString).substring(from: startOffset)
        let second = ("second message text" as NSString).substring(to: endOffset)
        #expect(selection.copiedText() == first + "\n\n" + second)
    }
}
