// CommitMessagePrompt.swift
// Athena — what Claude is asked when it writes a commit message, and how
// its answer is tidied into the message box.
// Swift 6, strict concurrency.

import Foundation

struct CommitMessagePrompt: Sendable, Equatable {
    /// The staged diff; cut at `diffLimit` characters.
    let diff: String
    /// Recent commit subjects, newest first, to follow the repo's style.
    let recentSubjects: [String]

    static let diffLimit = 60_000

    static let system = """
    You write git commit messages for the staged changes you are given. \
    Reply with the commit message only: no preamble, no quotes, no code fences. \
    First line: an imperative summary of at most 72 characters. \
    If the change needs explaining, add a blank line and a short body wrapped at 72 columns \
    that says what changed and why. Follow the style of the repository's recent commits \
    (for example a "type(scope): " prefix) when they have one.
    """

    /// Sent as the prompt; the diff goes on stdin after it.
    var prompt: String {
        var text = "Write the commit message for the staged diff that follows."
        if !recentSubjects.isEmpty {
            text += "\n\nRecent commit subjects in this repository, newest first:\n"
            text += recentSubjects.prefix(10).map { "- " + $0 }.joined(separator: "\n")
        }
        if wasCut {
            text += "\n\nThe diff is long and was cut after \(Self.diffLimit) characters; write the message from what is shown."
        }
        return text
    }

    var wasCut: Bool { diff.count > Self.diffLimit }

    /// What goes on stdin.
    var input: Data { Data(String(diff.prefix(Self.diffLimit)).utf8) }

    /// The answer as a message: surrounding quotes, code fences and blank
    /// lines dropped, trailing spaces trimmed from each line.
    static func cleaned(_ answer: String) -> String {
        var lines = answer.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        lines = lines.map { line in
            var l = Substring(line)
            while l.last == " " || l.last == "\t" { l = l.dropLast() }
            return String(l)
        }
        // A fenced answer: keep what's inside the fence.
        if let open = lines.firstIndex(where: { $0.hasPrefix("```") }),
           let close = lines[(open + 1)...].firstIndex(where: { $0.hasPrefix("```") }) {
            lines = Array(lines[(open + 1)..<close])
        }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        while lines.last?.isEmpty == true { lines.removeLast() }
        var text = lines.joined(separator: "\n")
        for (open, close) in [("\"", "\""), ("“", "”"), ("'", "'"), ("`", "`")]
        where text.count >= 2 && text.hasPrefix(open) && text.hasSuffix(close) && !text.dropFirst().dropLast().contains("\n\n") {
            text = String(text.dropFirst().dropLast())
        }
        return text
    }
}
