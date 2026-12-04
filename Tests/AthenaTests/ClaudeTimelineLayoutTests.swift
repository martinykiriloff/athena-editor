// ClaudeTimelineLayoutTests.swift
// Athena — message times, day lines, Focus view folds, spinner words.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude timeline layout")
struct ClaudeTimelineLayoutTests {

    private let berlin = TimeZone(identifier: "Europe/Berlin")!
    /// 2026-12-04 15:05:09 UTC = 16:05:09 in Berlin.
    private let moment = Date(timeIntervalSince1970: 1_796_396_709)

    // MARK: Times

    @Test func stampsFollowTheTimeFormat() {
        #expect(ClaudeMessageTime.stamp(moment, format: .auto, timeZone: berlin) == "4:05 PM")
        #expect(ClaudeMessageTime.stamp(moment, format: .twelveHour, timeZone: berlin) == "4:05 PM")
        #expect(ClaudeMessageTime.stamp(moment, format: .twentyFourHour, timeZone: berlin) == "16:05")
        #expect(ClaudeMessageTime.stamp(moment, format: .twentyFourHourUTC, timeZone: berlin) == "15:05Z")
        #expect(ClaudeTimeFormat(setting: "%H:%M") == .auto, "patterns aren't formatted; they read as auto")
        #expect(ClaudeTimeFormat(setting: nil) == .auto)
    }

    @Test func tooltipIsTheFullMoment() {
        #expect(ClaudeMessageTime.tooltip(moment, format: .twentyFourHourUTC) == "2026-12-04 15:05:09Z")
        #expect(ClaudeMessageTime.tooltip(moment, format: .twentyFourHour, timeZone: berlin).hasPrefix("2026-12-04 16:05:09"))
    }

    @Test func dayLineAddsTheYearOnlyWhenItDiffers() {
        #expect(ClaudeMessageTime.dayLine(moment, now: moment, timeZone: berlin) == "Fri, Dec 4")
        let nextYear = moment.addingTimeInterval(400 * 86_400)
        #expect(ClaudeMessageTime.dayLine(moment, now: nextYear, timeZone: berlin) == "Fri, Dec 4, 2026")
    }

    /// The first stamped message gets a line, then each change of day.
    @Test func dayLinesMarkWhereTheDayChanges() {
        let later = moment.addingTimeInterval(3_600)
        let tomorrow = moment.addingTimeInterval(86_400)
        let items: [ClaudeTimelineItem] = [
            .init(id: "u1", kind: .user(text: "a", attachments: [], contexts: []), timestamp: moment),
            .init(id: "t1", kind: .notice(text: "n", level: .info), timestamp: moment),
            .init(id: "a1", kind: .assistant(text: "b", isStreaming: false), timestamp: later),
            .init(id: "u2", kind: .user(text: "c", attachments: [], contexts: []), timestamp: tomorrow),
        ]
        let lines = ClaudeMessageTime.dayLines(for: items, now: moment, timeZone: berlin)
        #expect(lines == ["u1": "Fri, Dec 4", "u2": "Sat, Dec 5"])
    }

    // MARK: Focus view

    private func user(_ id: String) -> ClaudeTimelineItem {
        .init(id: id, kind: .user(text: id, attachments: [], contexts: []))
    }
    private func text(_ id: String, streaming: Bool = false, parent: String? = nil) -> ClaudeTimelineItem {
        .init(id: id, kind: .assistant(text: id, isStreaming: streaming), parentToolUseId: parent)
    }
    private func tool(_ id: String, _ name: String = "Read", status: ClaudeToolStatus = .success) -> ClaudeTimelineItem {
        var call = ClaudeToolCall(id: id, name: name)
        call.status = status
        return .init(id: "tool:\(id)", kind: .tool(call))
    }
    private func thinking(_ id: String, streaming: Bool = false) -> ClaudeTimelineItem {
        .init(id: id, kind: .thinking(text: "…", isStreaming: streaming))
    }

    /// A finished turn: the prompt and the final reply stay; the activity
    /// and the interim text before the reply fold into one row.
    @Test func finishedTurnFoldsItsActivity() {
        let items = [user("u1"), thinking("k1"), tool("t1"), text("interim"), tool("t2", status: .failed), text("reply")]
        let entries = ClaudeFocusLayout.entries(for: items, isStreaming: false)
        #expect(entries.count == 3)
        #expect(entries[0] == .item("u1"))
        guard case .fold(let fold) = entries[1] else { Issue.record("no fold"); return }
        #expect(fold.itemIds == ["k1", "tool:t1", "interim", "tool:t2"])
        #expect(fold.summary == "2 tool calls · 1 failed")
        #expect(fold.state == .failure)
        #expect(fold.liveLabel == nil)
        #expect(entries[2] == .item("reply"))
    }

    /// While running, the fold after the latest text says what's happening.
    @Test func liveTurnNamesTheRunningTool() {
        let items = [user("u1"), text("Let me look."), tool("t1"), tool("t2", "Bash", status: .running)]
        let entries = ClaudeFocusLayout.entries(for: items, isStreaming: true)
        #expect(entries.first == .item("u1"))
        #expect(entries[1] == .item("Let me look."))
        guard case .fold(let fold) = entries.last else { Issue.record("no fold"); return }
        #expect(fold.isLive)
        #expect(fold.liveLabel == "Running Bash…")
        #expect(fold.state == .progress)
    }

    @Test func pendingPermissionAndQuestionsSayWhatTheyWaitFor() {
        let items = [user("u1"), tool("t1", "Bash", status: .awaitingPermission)]
        let waiting = ClaudeFocusLayout.entries(for: items, isStreaming: true, pendingToolUseIds: ["t1"])
        guard case .fold(let fold) = waiting.last else { Issue.record("no fold"); return }
        #expect(fold.liveLabel == "Waiting for permission…")

        let asking = ClaudeFocusLayout.entries(for: [user("u1"), tool("q1", "AskUserQuestion", status: .running)], isStreaming: true)
        guard case .fold(let question) = asking.last else { Issue.record("no fold"); return }
        #expect(question.liveLabel == "Waiting for your answer…")
    }

    @Test func thinkingOnlyFolds() {
        let done = ClaudeFocusLayout.entries(for: [user("u1"), thinking("k1"), text("r")], isStreaming: false)
        guard case .fold(let fold) = done[1] else { Issue.record("no fold"); return }
        #expect(fold.summary == "Thinking")
        let live = ClaudeFocusLayout.entries(for: [user("u1"), thinking("k1", streaming: true)], isStreaming: true)
        guard case .fold(let thinkingNow) = live.last else { Issue.record("no fold"); return }
        #expect(thinkingNow.liveLabel == "Thinking…")
    }

    /// Prompts waiting for an answer and notices never fold away.
    @Test func promptsAndNoticesStayVisible() {
        let request = ClaudePermissionRequest(id: "r", toolUseId: "t1", toolName: "Bash", displayName: "Bash",
                                              input: .object([:]), reason: nil, suggestions: [])
        let items = [user("u1"), tool("t1", "Bash", status: .awaitingPermission),
                     .init(id: "p", kind: .permission(request)), .init(id: "n", kind: .notice(text: "x", level: .error))]
        let entries = ClaudeFocusLayout.entries(for: items, isStreaming: true, pendingToolUseIds: ["t1"])
        #expect(entries.contains(.item("p")))
        #expect(entries.contains(.item("n")))
    }

    /// Subagent text is activity, not the reply.
    @Test func subagentTextFolds() {
        let items = [user("u1"), tool("a1", "Task", status: .success), text("sub", parent: "a1"), text("reply")]
        let entries = ClaudeFocusLayout.entries(for: items, isStreaming: false)
        guard case .fold(let fold) = entries[1] else { Issue.record("no fold"); return }
        #expect(fold.itemIds == ["tool:a1", "sub"])
        #expect(entries.last == .item("reply"))
    }

    @Test func hiddenStepsWithoutToolsOrThinking() {
        let entries = ClaudeFocusLayout.entries(for: [user("u1"), text("one"), text("two")], isStreaming: false)
        guard case .fold(let fold) = entries[1] else { Issue.record("no fold"); return }
        #expect(fold.summary == "1 hidden step")
    }

    // MARK: Spinner

    @Test func spinnerVerbsAppendOrReplace() {
        #expect(ClaudeSpinner.verbs(replacing: false, custom: []) == ClaudeSpinner.builtInVerbs)
        #expect(ClaudeSpinner.verbs(replacing: false, custom: ["Shipping"]).last == "Shipping")
        #expect(ClaudeSpinner.verbs(replacing: true, custom: ["Shipping", " "]) == ["Shipping"])
        #expect(ClaudeSpinner.verbs(replacing: true, custom: []) == ClaudeSpinner.builtInVerbs,
                "replace with nothing listed falls back to the built-in words")
        #expect(ClaudeSpinner.builtInVerbs.contains("Clauding"))
    }

    @Test func spinnerWordsSlowDown() {
        #expect(ClaudeSpinner.dwell(afterChanges: 0) == .seconds(2))
        #expect(ClaudeSpinner.dwell(afterChanges: 1) == .seconds(3))
        #expect(ClaudeSpinner.dwell(afterChanges: 2) == .seconds(5))
        #expect(ClaudeSpinner.dwell(afterChanges: 9) == .seconds(5))
    }

    /// `status: null` clears the CLI status (compaction finished).
    @Test func nullStatusClears() {
        var decoder = ClaudeStreamDecoder()
        #expect(decoder.decode(line: #"{"type":"system","subtype":"status","status":"compacting"}"#) == [.status("compacting")])
        #expect(decoder.decode(line: #"{"type":"system","subtype":"status","status":null}"#) == [.status("")])
    }
}
