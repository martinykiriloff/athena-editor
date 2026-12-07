// ProblemPrompt.swift
// Athena — "Fix with Claude" / "Explain with Claude" on problems: the
// message the Claude panel sends for one or more diagnostics.
// Swift 6, strict concurrency.

import Foundation

enum ProblemRequest: Sendable, Equatable {
    case fix
    case explain
}

struct ProblemPrompt: Sendable, Equatable {
    /// One diagnostic, located for the message.
    struct Item: Sendable, Equatable {
        let diagnostic: Diagnostic
        /// Workspace-relative path.
        let path: String
        /// Numbered lines around the problem, when the file could be read.
        let excerpt: String?
    }

    let request: ProblemRequest
    let items: [Item]

    /// Lines kept either side of the problem's line in the excerpt.
    static let radius = 3
    /// Problems listed in one message; more are counted, not listed.
    static let listLimit = 30

    var message: String {
        let shown = items.prefix(Self.listLimit)
        var text: String
        switch request {
        case .fix:
            text = items.count == 1
                ? "Fix this problem:"
                : "Fix these \(items.count) problems:"
        case .explain:
            text = items.count == 1
                ? "Explain this problem — what causes it and how to fix it. Don't change any files."
                : "Explain these \(items.count) problems — what causes them and how to fix them. Don't change any files."
        }
        for item in shown {
            let d = item.diagnostic
            text += "\n\n\(Self.label(d.severity)) in \(item.path):\(d.line):\(d.column)"
            if let source = d.source { text += " (\(source))" }
            text += "\n" + d.message
            if let excerpt = item.excerpt {
                text += "\n```\n" + excerpt + "\n```"
            }
        }
        if items.count > shown.count {
            text += "\n\n…and \(items.count - shown.count) more in the same files."
        }
        if request == .fix {
            text += "\n\nFix the cause, not only the symptom, and keep the change as small as it can be."
        }
        return text
    }

    static func label(_ severity: DiagnosticSeverity) -> String {
        switch severity {
        case .error: return "Error"
        case .warning: return "Warning"
        case .information: return "Info"
        case .hint: return "Hint"
        }
    }

    /// Lines `line - radius … line + radius` (1-based) of `text`, numbered,
    /// with the problem's line marked by `>`. Nil when the line isn't in
    /// the text.
    static func excerpt(of text: String, around line: Int, radius: Int = radius) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard line >= 1, line <= lines.count else { return nil }
        let first = max(1, line - radius), last = min(lines.count, line + radius)
        let width = String(last).count
        return (first...last).map { number in
            let marker = number == line ? ">" : " "
            let padded = String(repeating: " ", count: width - String(number).count) + String(number)
            return "\(marker) \(padded) | \(lines[number - 1])"
        }.joined(separator: "\n")
    }
}
