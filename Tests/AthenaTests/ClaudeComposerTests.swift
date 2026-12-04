// ClaudeComposerTests.swift
// Athena — what the Claude composer adds to a message on its own.
// Swift 6, strict concurrency.

import Testing
import Foundation
import AppKit
@testable import Athena

@Suite("Claude composer context")
@MainActor
struct ClaudeComposerTests {

    /// A state with `src/notes.txt` open, without launching the CLI. Plain
    /// text on purpose: a code file would start its language server, which
    /// these tests don't need and a busy suite can't spare.
    private func makeState() async throws -> (AppState, URL) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "athena-composer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appending(path: "src"), withIntermediateDirectories: true)
        let file = dir.appending(path: "src/notes.txt")
        try "line one\nline two\nline three\nline four\n".write(to: file, atomically: true, encoding: .utf8)
        let state = AppState()
        state.workspace = WorkspaceModel(rootURL: dir)
        state.trust.state = .trusted
        state.claudeEventTask = Task {}
        await state.openFile(file)
        return (state, file)
    }

    /// No selection: Claude is told which file is open, not its contents.
    @Test func sharesTheOpenFilesName() async throws {
        let (state, file) = try await makeState()
        let note = try #require(state.claudeIDEContextNote())
        #expect(note.hasPrefix("<ide_opened_file>"))
        #expect(note.contains(file.path))
        #expect(!note.contains("line two"))
    }

    /// A selection is shared with its text, from the tab (unsaved included).
    @Test func sharesTheSelectedLines() async throws {
        let (state, file) = try await makeState()
        state.setClaudeEditorSelection(url: file, startLine: 2, endLine: 3)
        let note = try #require(state.claudeIDEContextNote())
        #expect(note.hasPrefix("<ide_selection>"))
        #expect(note.contains("lines 2 to 3"))
        #expect(note.contains("line two\nline three"))
        #expect(!note.contains("line four"))
    }

    /// The X removes it until the selection changes.
    @Test func dismissingLastsUntilTheSelectionChanges() async throws {
        let (state, file) = try await makeState()
        state.setClaudeEditorSelection(url: file, startLine: 2, endLine: 3)
        state.dismissClaudeAutoContext()
        #expect(state.claudeAutoContext == nil)
        #expect(state.claudeIDEContextNote() == nil)

        state.setClaudeEditorSelection(url: file, startLine: 1, endLine: 1)
        #expect(state.claudeAutoContext?.lineRange == 1...1)
    }

    @Test func respectsTheShareSettings() async throws {
        let (state, file) = try await makeState()
        state.setClaudeEditorSelection(url: file, startLine: 2, endLine: 3)
        state.claudeAttachSelection = false
        #expect(state.claudeAutoContext?.lineRange == nil, "falls back to the open file")
        state.claudeAttachOpenFile = false
        #expect(state.claudeAutoContext == nil)
    }

    /// Explicitly attached context isn't also sent as auto context.
    @Test func skipsWhatIsAlreadyAttached() async throws {
        let (state, _) = try await makeState()
        let ref = try #require(state.focusedTabContextRef())
        state.addClaudeContext(ref)
        #expect(state.claudeAutoContext == nil)
    }

    /// `/plan` is a mode switch, not a message to the agent.
    @Test func planCommandSwitchesModeLocally() async throws {
        let (state, _) = try await makeState()
        state.claudePermissionMode = .normal
        state.sendClaudeMessage("/plan")
        #expect(state.claudePermissionMode == .plan)
        #expect(!state.claudeTimeline.contains { if case .user = $0.kind { return true }; return false })
    }

    /// The latest top-level to-do list is pinned while unfinished.
    @Test func pinsTheLatestUnfinishedTodoList() async throws {
        let (state, _) = try await makeState()
        func todo(_ id: String, _ items: [(String, String)], parent: String? = nil) -> ClaudeTimelineItem {
            var call = ClaudeToolCall(id: id, name: "TodoWrite", parentToolUseId: parent)
            call.input = .object(["todos": .array(items.map {
                .object(["content": .string($0.0), "status": .string($0.1)])
            })])
            return ClaudeTimelineItem(id: "tool:\(id)", kind: .tool(call), parentToolUseId: parent)
        }
        state.claudeTimeline = [todo("t1", [("old", "pending")]), todo("t2", [("a", "completed"), ("b", "in_progress")])]
        #expect(state.claudeActiveTodos.map(\.content) == ["a", "b"])

        state.claudeTimeline.append(todo("t3", [("sub", "pending")], parent: "toolu_agent"))
        #expect(state.claudeActiveTodos.map(\.content) == ["a", "b"], "subagent lists aren't pinned")

        state.claudeTimeline.append(todo("t4", [("a", "completed"), ("b", "completed")]))
        #expect(state.claudeActiveTodos.isEmpty, "a finished list unpins")
    }

    // MARK: Shortcuts and attention

    /// ⌘Esc from the editor opens the panel and asks it to focus its input.
    @Test func focusInputOpensThePanelAndRequestsFocus() async throws {
        let (state, _) = try await makeState()
        state.showClaudePanel = false
        let before = state.claudeFocusRequest
        await state.perform(.claudeFocusInput)
        #expect(state.showClaudePanel)
        #expect(state.claudeFocusRequest == before + 1)
    }

    /// The extension's shortcuts are bound by default and collide with nothing.
    @Test func claudeShortcutsAreUniqueDefaults() {
        let defaults = KeyBinding.vscodeDefaults
        for action in [KeyAction.claudeFocusInput, .claudeNewConversation, .claudeInsertMention, .claudeCycleMode, .claudeToggleFocusView] {
            let combo = defaults.first { $0.action == action }?.combo
            #expect(combo != nil, "\(action) has no default")
            #expect(defaults.filter { $0.combo == combo }.count == 1, "\(action) collides")
        }
    }

    /// A turn that ends while the panel is hidden raises the orange dot.
    @Test func finishingOutOfSightIsFlagged() async throws {
        let (state, _) = try await makeState()
        state.showClaudePanel = false
        state.apply(.turnResult(ClaudeTurnResult()))
        #expect(state.claudeFinishedWhileHidden)

        state.claudeFinishedWhileHidden = false
        state.showClaudePanel = true
        state.apply(.turnResult(ClaudeTurnResult()))
        #expect(!state.claudeFinishedWhileHidden)
    }
    /// Shift+Tab walks the safe modes and comes back round; it never lands on Bypass.
    /// Shift+Tab walks the modes on offer and comes back round: Manual →
    /// Edit automatically → Plan; Bypass only when it's allowed.
    @Test func cyclingFollowsTheOfferedModes() async throws {
        let (state, _) = try await makeState()
        state.claudePermissionMode = .normal
        state.claudeAllowBypassPermissions = false
        var seen: [ClaudePermissionMode] = []
        for _ in ClaudePermissionMode.allCases {
            await state.perform(.claudeCycleMode)
            seen.append(state.claudePermissionMode)
            if state.claudePermissionMode == .normal { break }
        }
        #expect(seen == [.acceptEdits, .plan, .normal], "got \(seen)")

        state.claudeAllowBypassPermissions = true
        state.claudePermissionMode = .plan
        await state.perform(.claudeCycleMode)
        #expect(state.claudePermissionMode == .bypassPermissions)
    }

    // MARK: Paste

    private func scratchPasteboard() -> NSPasteboard {
        NSPasteboard(name: .init("athena-test-\(UUID().uuidString)"))
    }

    /// Text on the clipboard is the field's to paste.
    @Test func pastingTextIsLeftToTheField() async throws {
        let (state, _) = try await makeState()
        let board = scratchPasteboard()
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("hello", forType: .string)
        #expect(!state.pasteIntoClaudeComposer(from: board))
        #expect(state.claudePendingAttachments.isEmpty)
    }

    /// A screenshot (an image with no text) becomes a PNG attachment.
    @Test func pastingABareImageAttachesIt() async throws {
        let (state, _) = try await makeState()
        let board = scratchPasteboard()
        defer { board.releaseGlobally() }
        let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.red.setFill(); rect.fill(); return true
        }
        board.clearContents()
        #expect(board.writeObjects([image]))
        #expect(state.pasteIntoClaudeComposer(from: board))
        let attached = try #require(state.claudePendingAttachments.first)
        #expect(attached.url.pathExtension == "png")
        #expect(FileManager.default.fileExists(atPath: attached.url.path))
        try? FileManager.default.removeItem(at: attached.url)
    }

    /// Files copied in Finder are attached, not pasted as their names.
    @Test func pastingCopiedFilesAttachesThem() async throws {
        let (state, file) = try await makeState()
        let board = scratchPasteboard()
        defer { board.releaseGlobally() }
        board.clearContents()
        #expect(board.writeObjects([file as NSURL]))
        board.setString(file.lastPathComponent, forType: .string)
        #expect(state.pasteIntoClaudeComposer(from: board))
        #expect(state.claudePendingAttachments.map(\.url.standardizedFileURL) == [file.standardizedFileURL])
    }
}
