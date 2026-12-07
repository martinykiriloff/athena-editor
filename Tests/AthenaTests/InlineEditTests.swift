// InlineEditTests.swift
// Athena — ⌘K "Edit with Claude": the prompt, the answer cleaning, the
// preview diff, applying to the text view, and the AppState flow.
// Swift 6, strict concurrency.

import Testing
import Foundation
import AppKit
@testable import Athena

private func target(_ marked: String, file: String = "cart.js") -> InlineEditTarget {
    // "[" … "]" marks the selection; a lone "|" marks the caret.
    let ns = marked as NSString
    if ns.range(of: "|").location != NSNotFound {
        let caret = ns.range(of: "|").location
        return InlineEditTarget(fileName: file, language: "JavaScript",
                                documentText: ns.replacingOccurrences(of: "|", with: ""),
                                location: caret, length: 0)
    }
    let start = ns.range(of: "[").location
    let end = ns.range(of: "]").location
    let text = ns.replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
    return InlineEditTarget(fileName: file, language: "JavaScript", documentText: text,
                            location: start, length: end - start - 1)
}

// MARK: - Target

@Suite("Inline edit target")
struct InlineEditTargetTests {

    @Test func selectionAndPrecedingText() {
        let t = target("let a = 1;\n[let b = 2;]\n")
        #expect(t.selectedText == "let b = 2;")
        #expect(!t.isInsertion)
        #expect(t.precedingText == "let a = 1;\n")
    }

    @Test func caretIsAnInsertion() {
        let t = target("function f() {\n  |\n}")
        #expect(t.isInsertion)
        #expect(t.selectedText == "")
        #expect(t.precedingText == "function f() {\n  ")
    }

    @Test func precedingTextIsCappedAt60() {
        let t = target(String(repeating: "x", count: 100) + "|")
        #expect(t.precedingText.count == 60)
    }

    @Test func outOfRangeIsEmptyNotACrash() {
        let t = InlineEditTarget(fileName: "a", language: "", documentText: "abc", location: 2, length: 5)
        #expect(t.selectedText == "")
    }
}

// MARK: - Prompt

@Suite("Inline edit prompt")
struct InlineEditPromptTests {

    @Test func selectionIsMarkedInTheFile() {
        let t = target("const a = 1;\n[const b = 2;]\nconst c = 3;\n")
        let p = InlineEditPrompt(target: t, instruction: "rename b to total", current: t.selectedText, earlier: [])
        let input = String(decoding: p.input, as: UTF8.self)
        #expect(input == "const a = 1;\n<<<ATHENA_SELECTION_START>>>const b = 2;<<<ATHENA_SELECTION_END>>>\nconst c = 3;\n")
        #expect(p.prompt.contains("Instruction: rename b to total"))
        #expect(p.prompt.contains("File: cart.js"))
        #expect(p.prompt.contains("Language: JavaScript"))
        #expect(p.prompt.contains("replacement for the marked part"))
    }

    @Test func caretIsMarkedForAnInsertion() {
        let t = target("function f() {\n  |\n}")
        let p = InlineEditPrompt(target: t, instruction: "log hello", current: "", earlier: [])
        #expect(String(decoding: p.input, as: UTF8.self) == "function f() {\n  <<<ATHENA_CURSOR>>>\n}")
        #expect(p.prompt.contains("insert at the cursor"))
    }

    @Test func followUpMarksTheProposalAndNamesEarlierInstructions() {
        let t = target("[a]b")
        let p = InlineEditPrompt(target: t, instruction: "uppercase it", current: "alpha", earlier: ["spell it out"])
        #expect(String(decoding: p.input, as: UTF8.self) == "<<<ATHENA_SELECTION_START>>>alpha<<<ATHENA_SELECTION_END>>>b")
        #expect(p.prompt.contains("\"spell it out\""))
    }

    @Test func followUpOnAnInsertionMarksTheProposal() {
        let t = target("x|y")
        let p = InlineEditPrompt(target: t, instruction: "more", current: "inserted", earlier: ["add"])
        #expect(String(decoding: p.input, as: UTF8.self) == "x<<<ATHENA_SELECTION_START>>>inserted<<<ATHENA_SELECTION_END>>>y")
    }

    @Test func bigFilesAreTrimmedAroundTheTarget() {
        let pad = String(repeating: "a", count: InlineEditPrompt.contextLimit + 10)
        let t = target(pad + "[x]" + pad)
        let input = String(decoding: InlineEditPrompt(target: t, instruction: "i", current: "x", earlier: []).input, as: UTF8.self)
        #expect(input.hasPrefix("[… earlier part of the file left out …]\n"))
        #expect(input.hasSuffix("\n[… rest of the file left out …]"))
        #expect(input.contains("<<<ATHENA_SELECTION_START>>>x<<<ATHENA_SELECTION_END>>>"))
        #expect(input.count < 2 * InlineEditPrompt.contextLimit + 200)
    }
}

// MARK: - Answer cleaning

@Suite("Inline edit replacement")
struct InlineEditReplacementTests {

    @Test func fenceAroundTheWholeAnswerIsRemoved() {
        let answer = "```js\nconst total = 2;\n```"
        #expect(InlineEditPrompt.replacement(from: answer, replacing: "const b = 2;") == "const total = 2;")
    }

    @Test func fenceInsideTheCodeIsKept() {
        let answer = "const md = `\n```\n`;"
        #expect(InlineEditPrompt.replacement(from: answer, replacing: "x") == answer)
    }

    @Test func echoedMarkersAreRemoved() {
        let answer = "<<<ATHENA_SELECTION_START>>>let x = 1;<<<ATHENA_SELECTION_END>>>"
        #expect(InlineEditPrompt.replacement(from: answer, replacing: "let y = 1;") == "let x = 1;")
    }

    @Test func trailingNewlineFollowsTheOriginal() {
        #expect(InlineEditPrompt.replacement(from: "a\nb", replacing: "x\ny\n") == "a\nb\n")
        #expect(InlineEditPrompt.replacement(from: "a\nb\n\n", replacing: "x\ny") == "a\nb")
    }

    @Test func indentationIsKept() {
        #expect(InlineEditPrompt.replacement(from: "\n    return 1;", replacing: "    return 0;") == "    return 1;")
        #expect(InlineEditPrompt.replacement(from: "\r\n  a\r\n  b", replacing: "  c") == "  a\n  b")
    }

    @Test func emptyAnswerStaysEmpty() {
        #expect(InlineEditPrompt.replacement(from: "\n\n", replacing: "x\n") == "")
    }
}

// MARK: - Line diff

@Suite("Inline edit line diff")
struct LineDiffTests {

    @Test func unchangedLinesAreKeptAndChangesGrouped() {
        let lines = LineDiff.lines(from: "a\nb\nc\n", to: "a\nB\nc\nd\n")
        #expect(lines == [.same("a"), .removed("b"), .added("B"), .same("c"), .added("d")])
        let counts = LineDiff.summary(lines)
        #expect(counts.added == 2 && counts.removed == 1)
    }

    @Test func insertionIsAllAdded() {
        #expect(LineDiff.lines(from: "", to: "x\ny") == [.added("x"), .added("y")])
    }

    @Test func deletionIsAllRemoved() {
        #expect(LineDiff.lines(from: "x\ny", to: "") == [.removed("x"), .removed("y")])
    }

    @Test func hugeInputsAreNotAligned() {
        let big = (0...LineDiff.alignLimit).map(String.init).joined(separator: "\n")
        let lines = LineDiff.lines(from: big, to: big)
        #expect(lines.count == 2 * (LineDiff.alignLimit + 1))
    }
}

// MARK: - Applying

@Suite("Inline edit applying")
@MainActor
struct InlineEditApplierTests {

    private func makeTextView(_ text: String) -> (NSWindow, NSTextView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        textView.allowsUndo = true
        window.contentView = textView
        textView.string = text
        return (window, textView)
    }

    private func edit(_ t: InlineEditTarget, _ replacement: String) -> InlineEditApplication {
        InlineEditApplication(tabId: UUID(), location: t.location, expected: t.selectedText,
                              preceding: t.precedingText, replacement: replacement)
    }

    @Test func replacesTheSelectionAsOneUndoableChange() {
        let t = target("let a = 1;\n[let b = 2;]\n")
        let (window, tv) = makeTextView(t.documentText)
        defer { window.close() }
        #expect(InlineEditApplier.apply(edit(t, "let total = 2;"), in: tv))
        #expect(tv.string == "let a = 1;\nlet total = 2;\n")
        #expect(tv.selectedRange() == NSRange(location: 11, length: 14))
        tv.undoManager?.undo()
        #expect(tv.string == "let a = 1;\nlet b = 2;\n")
    }

    @Test func insertsAtTheCaret() {
        let t = target("f() {\n  |\n}")
        let (window, tv) = makeTextView(t.documentText)
        defer { window.close() }
        #expect(InlineEditApplier.apply(edit(t, "log(1);"), in: tv))
        #expect(tv.string == "f() {\n  log(1);\n}")
    }

    @Test func followsTheSelectionWhenTextAboveChanged() {
        let t = target("a\n[b = 2]\nc")
        let (window, tv) = makeTextView("NEW LINE\na\nb = 2\nc")
        defer { window.close() }
        #expect(InlineEditApplier.apply(edit(t, "b = 3"), in: tv))
        #expect(tv.string == "NEW LINE\na\nb = 3\nc")
    }

    @Test func followsAnInsertionPointWhenTextAboveChanged() {
        let t = target("start\nunique anchor |end")
        let (window, tv) = makeTextView("added\nstart\nunique anchor end")
        defer { window.close() }
        #expect(InlineEditApplier.apply(edit(t, "X "), in: tv))
        #expect(tv.string == "added\nstart\nunique anchor X end")
    }

    @Test func refusesWhenTheOriginalIsGone() {
        let t = target("[b = 2]\n")
        let (window, tv) = makeTextView("b = 9\n")
        defer { window.close() }
        #expect(!InlineEditApplier.apply(edit(t, "b = 3"), in: tv))
        #expect(tv.string == "b = 9\n")
    }

    @Test func refusesWhenTheOriginalMovedAndIsAmbiguous() {
        let t = target("[x]")
        let (window, tv) = makeTextView("y x x")
        defer { window.close() }
        #expect(!InlineEditApplier.apply(edit(t, "z"), in: tv))
        #expect(tv.string == "y x x")
    }
}

// MARK: - AppState flow

@Suite("Inline edit flow")
@MainActor
struct InlineEditFlowTests {

    private func makeState() -> (AppState, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("inline-edit-\(UUID().uuidString)")
        return (AppState(settingsService: SettingsService(directory: dir)), dir)
    }

    @Test func beginOpensTheBarAndRejectClosesIt() {
        let (state, dir) = makeState()
        defer { try? FileManager.default.removeItem(at: dir) }
        let tab = UUID()
        state.beginInlineEdit(tabId: tab, target: target("[a]"))
        #expect(state.inlineEdit?.tabId == tab)
        #expect(state.inlineEdit?.phase == .asking)
        let focus = state.inlineEditFocusRequest
        // ⌘K again on the same tab refocuses, keeping the edit.
        let id = state.inlineEdit?.id
        state.beginInlineEdit(tabId: tab, target: target("[a]"))
        #expect(state.inlineEdit?.id == id)
        #expect(state.inlineEditFocusRequest == focus + 1)
        state.rejectInlineEdit()
        #expect(state.inlineEdit == nil)
    }

    @Test func aNewSelectionWhileAskingStartsOver() {
        let (state, dir) = makeState()
        defer { try? FileManager.default.removeItem(at: dir) }
        let tab = UUID()
        state.beginInlineEdit(tabId: tab, target: target("[a]b"))
        let id = state.inlineEdit?.id
        state.beginInlineEdit(tabId: tab, target: target("a[b]"))
        #expect(state.inlineEdit?.id != id)
        #expect(state.inlineEdit?.target.selectedText == "b")
    }

    @Test func emptyInstructionDoesNothingWhileAsking() {
        let (state, dir) = makeState()
        defer { try? FileManager.default.removeItem(at: dir) }
        state.beginInlineEdit(tabId: UUID(), target: target("[a]"))
        state.submitInlineEdit("   ")
        #expect(state.inlineEdit?.phase == .asking)
        #expect(state.inlineEditTask == nil)
    }

    @Test func acceptAppliesThroughTheEditorAndCloses() {
        let (state, dir) = makeState()
        defer { try? FileManager.default.removeItem(at: dir) }
        let tab = UUID()
        state.beginInlineEdit(tabId: tab, target: target("[a]"))
        state.inlineEdit?.proposal = "b"
        state.inlineEdit?.phase = .ready
        nonisolated(unsafe) var received: InlineEditApplication?
        let observer = NotificationCenter.default.addObserver(forName: .athenaEditorCommand, object: nil, queue: nil) { note in
            guard case .applyInlineEdit(let app)? = note.object as? EditorCommand, app.tabId == tab else { return }
            received = app
            MainActor.assumeIsolated { state.inlineEditApplied(true) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        state.acceptInlineEdit()
        #expect(received == InlineEditApplication(tabId: tab, location: 0, expected: "a", preceding: "", replacement: "b"))
        #expect(state.inlineEdit == nil)
    }

    @Test func acceptKeepsTheBarWhenTheEditorRefuses() {
        let (state, dir) = makeState()
        defer { try? FileManager.default.removeItem(at: dir) }
        let tab = UUID()
        state.beginInlineEdit(tabId: tab, target: target("[a]"))
        state.inlineEdit?.proposal = "b"
        state.inlineEdit?.phase = .ready
        let observer = NotificationCenter.default.addObserver(forName: .athenaEditorCommand, object: nil, queue: nil) { note in
            guard case .applyInlineEdit(let app)? = note.object as? EditorCommand, app.tabId == tab else { return }
            MainActor.assumeIsolated { state.inlineEditApplied(false) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        state.acceptInlineEdit()
        guard case .failed(let message)? = state.inlineEdit?.phase else { Issue.record("not failed"); return }
        #expect(message.contains("wasn't applied"))
        #expect(state.inlineEdit?.proposal == "b")
    }

    @Test func acceptWithNoEditorSaysSo() {
        let (state, dir) = makeState()
        defer { try? FileManager.default.removeItem(at: dir) }
        state.beginInlineEdit(tabId: UUID(), target: target("[a]"))
        state.inlineEdit?.proposal = "b"
        state.inlineEdit?.phase = .ready
        state.acceptInlineEdit()
        guard case .failed(let message)? = state.inlineEdit?.phase else { Issue.record("not failed"); return }
        #expect(message.contains("isn't open"))
    }
}

// MARK: - Live

/// Real `claude -p` on Sonnet with the signed-in CLI, like the other live
/// suites; `ATHENA_SKIP_LIVE_CLAUDE_TESTS=1` turns it off.
@Suite(
    "Inline edit (live)",
    .enabled(if: ProcessInfo.processInfo.environment["ATHENA_SKIP_LIVE_CLAUDE_TESTS"] == nil)
)
@MainActor
struct InlineEditLiveTests {

    @Test func claudeProposesAndRefinesAnEdit() async throws {
        guard ClaudeAgentService.resolveBinary("claude", extraPaths: ClaudeAgentService.searchPaths) != nil else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("inline-edit-live-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let state = AppState(settingsService: SettingsService(directory: dir.appendingPathComponent(".settings")))
        state.workspace = WorkspaceModel(rootURL: dir)

        let t = target("export function total(items) {\n[  let s = 0;\n  for (const i of items) s += i.price;\n  return s;\n]}\n")
        state.beginInlineEdit(tabId: UUID(), target: t)
        state.submitInlineEdit("rewrite this using reduce")
        #expect(state.inlineEdit?.isWorking == true)
        try await waitWhileWorking(state)
        let first = try #require(state.inlineEdit?.proposal, "phase: \(String(describing: state.inlineEdit?.phase))")
        #expect(first.contains("reduce"))
        #expect(!first.contains("<<<"))
        #expect(!first.contains("```"))
        #expect(first.hasSuffix("\n"))

        state.submitInlineEdit("name the accumulator sum")
        try await waitWhileWorking(state)
        let second = try #require(state.inlineEdit?.proposal)
        #expect(second.contains("sum"))
        #expect(state.inlineEdit?.instructions.count == 2)
    }

    private func waitWhileWorking(_ state: AppState) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(120))
        while state.inlineEdit?.isWorking == true, clock.now < deadline {
            try await clock.sleep(until: clock.now.advanced(by: .milliseconds(200)))
        }
        #expect(state.inlineEdit?.phase == .ready)
    }
}
