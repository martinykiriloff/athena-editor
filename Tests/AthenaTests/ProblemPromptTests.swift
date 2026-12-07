// ProblemPromptTests.swift
// Athena — "Fix / Explain with Claude" on problems: the message and the
// ⌘. menu's caret-line lookup.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Problem prompt")
struct ProblemPromptTests {

    private let url = URL(fileURLWithPath: "/w/src/cart.ts")

    private func diagnostic(_ line: Int, _ message: String, severity: DiagnosticSeverity = .error,
                            source: String? = nil) -> Diagnostic {
        Diagnostic(fileURL: url, line: line, column: 5, message: message, severity: severity, source: source)
    }

    @Test func excerptNumbersAndMarksTheLine() {
        let text = (1...12).map { "line \($0)" }.joined(separator: "\n")
        #expect(ProblemPrompt.excerpt(of: text, around: 10, radius: 2) ==
                "   8 | line 8\n   9 | line 9\n> 10 | line 10\n  11 | line 11\n  12 | line 12")
    }

    @Test func excerptClampsAtTheEdgesAndRejectsMissingLines() {
        #expect(ProblemPrompt.excerpt(of: "a\nb", around: 1, radius: 3) == "> 1 | a\n  2 | b")
        #expect(ProblemPrompt.excerpt(of: "a", around: 2) == nil)
        #expect(ProblemPrompt.excerpt(of: "a", around: 0) == nil)
    }

    @Test func fixMessageForOneProblem() {
        let item = ProblemPrompt.Item(diagnostic: diagnostic(3, "Cannot find name 'totl'.", source: "tsc"),
                                      path: "src/cart.ts", excerpt: "> 3 | return totl;")
        let message = ProblemPrompt(request: .fix, items: [item]).message
        #expect(message == """
            Fix this problem:

            Error in src/cart.ts:3:5 (tsc)
            Cannot find name 'totl'.
            ```
            > 3 | return totl;
            ```

            Fix the cause, not only the symptom, and keep the change as small as it can be.
            """)
    }

    @Test func explainMessageAsksForNoChanges() {
        let items = [diagnostic(1, "a", severity: .warning), diagnostic(2, "b", severity: .hint)].map {
            ProblemPrompt.Item(diagnostic: $0, path: "src/cart.ts", excerpt: nil)
        }
        let message = ProblemPrompt(request: .explain, items: items).message
        #expect(message.hasPrefix("Explain these 2 problems"))
        #expect(message.contains("Don't change any files."))
        #expect(message.contains("Warning in src/cart.ts:1:5\na"))
        #expect(message.contains("Hint in src/cart.ts:2:5\nb"))
        #expect(!message.contains("```"))
        #expect(!message.contains("Fix the cause"))
    }

    @Test func longListsAreCut() {
        let items = (1...(ProblemPrompt.listLimit + 5)).map {
            ProblemPrompt.Item(diagnostic: diagnostic($0, "p\($0)"), path: "x", excerpt: nil)
        }
        let message = ProblemPrompt(request: .fix, items: items).message
        #expect(message.contains("p\(ProblemPrompt.listLimit)"))
        #expect(!message.contains("p\(ProblemPrompt.listLimit + 1)\n"))
        #expect(message.contains("…and 5 more"))
    }

    @MainActor
    @Test func caretLineDiagnostics() {
        let all = [diagnostic(1, "one"), diagnostic(2, "two"), diagnostic(2, "two b"), diagnostic(3, "three")]
        let text = "aaa\nbbb\nccc"
        #expect(EditorView.Coordinator.diagnostics(all, onLineOf: 0, in: text).map(\.message) == ["one"])
        #expect(EditorView.Coordinator.diagnostics(all, onLineOf: 4, in: text).map(\.message) == ["two", "two b"])
        #expect(EditorView.Coordinator.diagnostics(all, onLineOf: 7, in: text).map(\.message) == ["two", "two b"])
        #expect(EditorView.Coordinator.diagnostics(all, onLineOf: 8, in: text).map(\.message) == ["three"])
        #expect(EditorView.Coordinator.diagnostics(all, onLineOf: 999, in: text).map(\.message) == ["three"])
        #expect(EditorView.Coordinator.diagnostics([], onLineOf: 0, in: text).isEmpty)
    }
}
