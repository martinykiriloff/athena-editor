// ClaudeIDEHooksTests.swift
// Athena — the editor hooks: autosave before Claude reads or writes a file,
// diagnostics the edit introduced reported back.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude editor hooks")
@MainActor
struct ClaudeIDEHooksTests {

    @Test func decoderPassesHookCallbacks() {
        var decoder = ClaudeStreamDecoder()
        let events = decoder.decode(line: #"{"type":"control_request","request_id":"r9","request":{"subtype":"hook_callback","callback_id":"athena_autosave","input":{"hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"/w/a.txt"}},"tool_use_id":"toolu_1"}}"#)
        guard case .hookCallback(let id, let callback, let input) = events.first else { Issue.record("no hook event"); return }
        #expect(id == "r9")
        #expect(callback == "athena_autosave")
        #expect(input["tool_input"]?["file_path"]?.stringValue == "/w/a.txt")
    }

    @Test func registersTheExtensionsHooks() {
        let hooks = ClaudeAgentService.ideHooks
        let pre = hooks["PreToolUse"] as? [[String: Any]]
        #expect(pre?.compactMap { $0["matcher"] as? String } == ["Edit|Write|MultiEdit", "Edit|Write|Read"])
        let post = hooks["PostToolUse"] as? [[String: Any]]
        #expect(post?.first?["matcher"] as? String == "Edit|Write|MultiEdit")
    }

    @Test func onlyNewDiagnosticsAreReported() {
        let url = URL(fileURLWithPath: "/w/a.ts")
        let old = Diagnostic(fileURL: url, line: 3, column: 1, message: "unused x", severity: .warning)
        let new = Diagnostic(fileURL: url, line: 7, column: 5, message: "Cannot find name 'y'.", severity: .error, source: "ts")
        let fresh = AppState.newDiagnostics([old, new], comparedWith: [old])
        #expect(fresh == [new])
        let report = AppState.diagnosticsReport(fresh)
        #expect(report.contains("\"filePath\" : \"\\/w\\/a.ts\"") || report.contains("\"filePath\" : \"/w/a.ts\""))
        #expect(report.contains("\"line\" : 7"))
        #expect(report.contains("\"severity\" : \"Error\""))
    }

    /// An open file with unsaved changes is saved before Claude reads it.
    @Test func autosaveSavesADirtyOpenFile() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "athena-autosave-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "notes.txt")
        try "on disk\n".write(to: file, atomically: true, encoding: .utf8)
        let state = AppState()
        state.claudeEventTask = Task {}
        state.workspace = WorkspaceModel(rootURL: dir)
        await state.openFile(file)
        let index = try #require(state.openTabs.firstIndex { $0.fileURL == file })
        state.openTabs[index].content = "typed, not saved\n"
        state.openTabs[index].isDirty = true

        let input = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"\#(file.path)"}}"#.utf8))
        await state.claudeAutosave(input)
        #expect(try String(contentsOf: file, encoding: .utf8) == "typed, not saved\n")

        state.claudeAutosaveEnabled = false
        state.openTabs[index].content = "later\n"
        state.openTabs[index].isDirty = true
        await state.claudeAutosave(input)
        #expect(try String(contentsOf: file, encoding: .utf8) == "typed, not saved\n", "off: nothing saved")
    }
}
