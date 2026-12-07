// AppState+Problems.swift
// Athena — navigating diagnostics: Problems panel clicks and F8 / ⇧F8.
// Swift 6, strict concurrency.

import Foundation

@MainActor
extension AppState {

    // MARK: - Navigation

    /// Opens the diagnostic's file and puts the caret on its line/column.
    /// Both are 1-based, the same as `DefinitionLocation`.
    func navigateToDiagnostic(_ diagnostic: Diagnostic) async {
        await navigateTo(DefinitionLocation(
            fileURL: diagnostic.fileURL,
            line: diagnostic.line,
            character: diagnostic.column
        ))
    }

    /// F8 / ⇧F8: moves to the next (or previous) diagnostic after the caret
    /// across every file, wrapping at the ends, as VS Code does.
    func goToAdjacentProblem(forward: Bool) async {
        let tab = focusedTab
        guard let target = Self.adjacentDiagnostic(
            in: sortedDiagnostics,
            fileURL: tab?.fileURL,
            line: tab?.cursorLine ?? 1,
            column: tab?.cursorColumn ?? 1,
            forward: forward
        ) else {
            statusMessage = "No problems"
            return
        }
        await navigateToDiagnostic(target)
        statusMessage = target.message
    }

    // MARK: - Ordering

    /// Every diagnostic ordered by file path, then line and column — the
    /// order the Problems panel lists them in and F8 walks.
    var sortedDiagnostics: [Diagnostic] {
        mergedDiagnostics.values.joined().sorted(by: Self.problemOrder)
    }

    nonisolated static func problemOrder(_ a: Diagnostic, _ b: Diagnostic) -> Bool {
        (a.fileURL.path, a.line, a.column) < (b.fileURL.path, b.line, b.column)
    }

    /// The first diagnostic strictly after (or, backward, strictly before)
    /// the given position in `sorted`, wrapping around. With no file open it
    /// starts from the top (or bottom). Pure, for tests.
    nonisolated static func adjacentDiagnostic(
        in sorted: [Diagnostic],
        fileURL: URL?,
        line: Int,
        column: Int,
        forward: Bool
    ) -> Diagnostic? {
        guard !sorted.isEmpty else { return nil }
        guard let path = fileURL?.path else {
            return forward ? sorted.first : sorted.last
        }
        let here = (path, line, column)
        if forward {
            return sorted.first { ($0.fileURL.path, $0.line, $0.column) > here } ?? sorted.first
        } else {
            return sorted.last { ($0.fileURL.path, $0.line, $0.column) < here } ?? sorted.last
        }
    }
}

// MARK: - Claude

@MainActor
extension AppState {

    /// "Fix with Claude" / "Explain with Claude": sends the problems, with
    /// the code around each, to the Claude panel.
    func askClaude(about diagnostics: [Diagnostic], _ request: ProblemRequest) async {
        guard !diagnostics.isEmpty else { return }
        var texts: [URL: String] = [:]
        for url in Set(diagnostics.map(\.fileURL)) {
            if let tab = openTabs.first(where: { $0.fileURL == url }) ?? secondaryGroup?.tabs.first(where: { $0.fileURL == url }) {
                texts[url] = tab.content
            } else {
                texts[url] = await Self.readTextFile(url)
            }
        }
        let items = diagnostics.sorted(by: Self.problemOrder).map { d in
            ProblemPrompt.Item(diagnostic: d, path: relativePath(of: d.fileURL),
                               excerpt: texts[d.fileURL].flatMap { ProblemPrompt.excerpt(of: $0, around: d.line) })
        }
        showClaudePanel = true
        sendClaudeMessage(ProblemPrompt(request: request, items: items).message, fromComposer: false)
        claudeFocusRequest += 1
    }

    /// A text file's contents, read off the main thread; nil when it can't
    /// be read as UTF-8.
    nonisolated static func readTextFile(_ url: URL) async -> String? {
        await Task.detached(priority: .userInitiated) {
            try? String(contentsOf: url, encoding: .utf8)
        }.value
    }
}
