// AppState+ClaudeIDEHooks.swift
// Athena — the editor's side of the hooks the extension registers with the
// CLI: save an open file before Claude reads or writes it (autosave), and
// after an edit tell Claude about diagnostics the edit introduced.
// Swift 6, strict concurrency.

import Foundation

extension AppState {

    /// Answers a `hook_callback`. Always replies — a hook never blocks Claude.
    func handleClaudeHook(requestId: String, callbackId: String, input: JSONValue) {
        let service = claudeAgentService
        let conversation = claudeTarget
        Task { [weak self] in
            var output: JSONValue = .object(["continue": .bool(true)])
            if let self {
                switch callbackId {
                case ClaudeAgentService.IDEHook.autosave:
                    await self.claudeAutosave(input)
                case ClaudeAgentService.IDEHook.baseline:
                    self.claudeCaptureDiagnosticsBaseline(input, in: conversation)
                case ClaudeAgentService.IDEHook.diagnostics:
                    if let report = await self.claudeNewDiagnostics(input, in: conversation) {
                        output = .object([
                            "continue": .bool(true),
                            "hookSpecificOutput": .object([
                                "hookEventName": .string("PostToolUse"),
                                "additionalContext": .string("<ide_diagnostics>\(report)</ide_diagnostics>"),
                            ]),
                        ])
                    }
                default:
                    break
                }
            }
            await service.respondToHook(requestId, output: output)
        }
    }

    private static func hookFilePath(_ input: JSONValue) -> String? {
        guard let path = input["tool_input"]?["file_path"]?.stringValue, path.hasPrefix("/") else { return nil }
        return path
    }

    // MARK: Autosave

    /// Saves the file if it's open with unsaved changes, so Claude reads and
    /// edits what you see (VS Code's `autosave`, on by default).
    func claudeAutosave(_ input: JSONValue) async {
        guard claudeAutosaveEnabled, let path = Self.hookFilePath(input) else { return }
        for side in [EditorGroupSide.primary, .secondary] {
            if let tab = tabs(in: side).first(where: { $0.fileURL?.path == path && $0.isDirty }) {
                await saveTab(id: tab.id, in: side)
                return
            }
        }
    }

    // MARK: Diagnostics

    func claudeCaptureDiagnosticsBaseline(_ input: JSONValue, in conversation: ClaudeConversation) {
        guard let path = Self.hookFilePath(input) else { return }
        conversation.claudeDiagnosticsBaseline[path] = diagnostics[URL(fileURLWithPath: path)] ?? []
    }

    /// After an edit: shows the file's new contents to its language server
    /// (when it's open), waits for its diagnostics, and returns those that
    /// weren't there before the edit as the extension's JSON — nil if none.
    func claudeNewDiagnostics(_ input: JSONValue, in conversation: ClaudeConversation) async -> String? {
        guard let path = Self.hookFilePath(input) else { return nil }
        let url = URL(fileURLWithPath: path)
        let baseline = conversation.claudeDiagnosticsBaseline.removeValue(forKey: path) ?? []
        // Language servers only see open files, as in VS Code.
        guard let index = openTabs.firstIndex(where: { $0.fileURL?.path == path }), !openTabs[index].isDirty,
              let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let before = diagnostics[url] ?? []
        openTabs[index].content = text

        // The extension's waits: 1.5 s for the file on screen, else 1 s; stop
        // early once diagnostics change and settle, or after 0.75 s of silence.
        let visible = focusedTab?.fileURL?.path == path
        let clock = ContinuousClock()
        let start = clock.now
        let cap: Duration = visible ? .milliseconds(1500) : .milliseconds(1000)
        var lastChange: ContinuousClock.Instant?
        var seen = before
        while clock.now - start < cap {
            try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(50)))
            let current = diagnostics[url] ?? []
            if current != seen { seen = current; lastChange = clock.now }
            if let lastChange, clock.now - lastChange >= .milliseconds(150) { break }
            if lastChange == nil, clock.now - start >= .milliseconds(750) { break }
        }
        let fresh = Self.newDiagnostics(seen, comparedWith: baseline)
        return fresh.isEmpty ? nil : Self.diagnosticsReport(fresh)
    }

    /// Diagnostics not in `baseline` (same message, severity and line).
    nonisolated static func newDiagnostics(_ current: [Diagnostic], comparedWith baseline: [Diagnostic]) -> [Diagnostic] {
        current.filter { diagnostic in
            !baseline.contains { $0.message == diagnostic.message && $0.severity == diagnostic.severity && $0.line == diagnostic.line }
        }
    }

    /// The extension's format: a JSON array of filePath, line, column,
    /// message, code, severity.
    nonisolated static func diagnosticsReport(_ diagnostics: [Diagnostic]) -> String {
        let entries: [[String: Any]] = diagnostics.map { diagnostic in
            ["filePath": diagnostic.fileURL.path, "line": diagnostic.line, "column": diagnostic.column,
             "message": diagnostic.message, "code": diagnostic.source ?? "",
             "severity": "\(diagnostic.severity)".capitalized]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: entries, options: [.prettyPrinted, .sortedKeys]) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }
}
