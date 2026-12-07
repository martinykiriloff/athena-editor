// InlineEdit.swift
// Athena — ⌘K "Edit with Claude": what is being edited, what Claude is
// asked, how its answer becomes the replacement, and the line diff the
// preview shows.
// Swift 6, strict concurrency.

import Foundation

// MARK: - Target

/// The part of a document ⌘K edits: the selection, or the caret (an
/// insertion) when nothing is selected. Offsets are UTF-16, as the editor's.
struct InlineEditTarget: Sendable, Equatable {
    let fileName: String
    let language: String
    let documentText: String
    let location: Int
    let length: Int

    var selectedText: String {
        let ns = documentText as NSString
        guard location >= 0, location + length <= ns.length else { return "" }
        return ns.substring(with: NSRange(location: location, length: length))
    }

    var isInsertion: Bool { length == 0 }

    /// Up to 60 characters just before the target: how an insertion point
    /// is recognised again if the document moved on in the meantime.
    var precedingText: String {
        let ns = documentText as NSString
        let start = max(0, location - 60)
        guard location <= ns.length else { return "" }
        return ns.substring(with: NSRange(location: start, length: location - start))
    }
}

/// What the editor applies when an inline edit is accepted.
struct InlineEditApplication: Sendable, Equatable {
    let tabId: UUID
    let location: Int
    /// The text that must still be there (the original selection).
    let expected: String
    /// For an insertion: the text that must still precede the caret.
    let preceding: String
    let replacement: String
}

// MARK: - Session

/// One ⌘K edit, from the question to the answer.
struct InlineEditSession: Sendable, Equatable, Identifiable {
    enum Phase: Sendable, Equatable {
        /// Waiting for the instruction.
        case asking
        case working
        /// A proposal is shown.
        case ready
        case failed(String)
    }

    let id: UUID
    let tabId: UUID
    let target: InlineEditTarget
    var phase: Phase = .asking
    /// Instructions sent so far, oldest first.
    var instructions: [String] = []
    /// Claude's latest replacement.
    var proposal: String?

    init(tabId: UUID, target: InlineEditTarget, id: UUID = UUID()) {
        self.id = id
        self.tabId = tabId
        self.target = target
    }

    var isWorking: Bool { phase == .working }

    /// What the next request shows as the marked part: the latest proposal
    /// when refining one, else the original selection.
    var current: String { proposal ?? target.selectedText }
}

// MARK: - Prompt

struct InlineEditPrompt: Sendable, Equatable {
    let target: InlineEditTarget
    let instruction: String
    /// The text currently in place of the selection (the original, or the
    /// proposal being refined).
    let current: String
    /// Earlier instructions in this edit, oldest first.
    let earlier: [String]

    static let selectionStart = "<<<ATHENA_SELECTION_START>>>"
    static let selectionEnd = "<<<ATHENA_SELECTION_END>>>"
    static let cursor = "<<<ATHENA_CURSOR>>>"
    /// Characters of the file kept on each side of the target in a big file.
    static let contextLimit = 50_000

    static let system = """
    You are a code editing engine inside a code editor. You get a source file on stdin \
    in which the part to change is between \(selectionStart) and \(selectionEnd), \
    or a \(cursor) marker where new code goes, and an instruction. \
    Reply with ONLY the text that replaces the marked part (or is inserted at the cursor): \
    no markers, no explanations, no code fences, nothing before or after. \
    Keep the file's indentation, quotes and style; indent the first line as the original was indented. \
    Change only what the instruction asks for. If the instruction is a question, still reply with code only.
    """

    var prompt: String {
        var text = "Instruction: \(instruction)\nFile: \(target.fileName)"
        if !target.language.isEmpty { text += "\nLanguage: \(target.language)" }
        if !earlier.isEmpty {
            text += "\nThe marked part already reflects these earlier instructions: "
                + earlier.map { "\"\($0)\"" }.joined(separator: "; ")
        }
        text += target.isInsertion && current.isEmpty
            ? "\nReply with the code to insert at the cursor."
            : "\nReply with the replacement for the marked part."
        return text
    }

    /// The file with the target marked, trimmed to `contextLimit`
    /// characters either side.
    var input: Data {
        let ns = target.documentText as NSString
        let location = min(max(target.location, 0), ns.length)
        let end = min(location + max(target.length, 0), ns.length)
        let beforeStart = max(0, location - Self.contextLimit)
        let afterEnd = min(ns.length, end + Self.contextLimit)
        var text = beforeStart > 0 ? "[… earlier part of the file left out …]\n" : ""
        text += ns.substring(with: NSRange(location: beforeStart, length: location - beforeStart))
        if target.isInsertion && current.isEmpty {
            text += Self.cursor
        } else {
            text += Self.selectionStart + current + Self.selectionEnd
        }
        text += ns.substring(with: NSRange(location: end, length: afterEnd - end))
        if afterEnd < ns.length { text += "\n[… rest of the file left out …]" }
        return Data(text.utf8)
    }

    /// Claude's answer as the replacement: a fence around the whole answer
    /// and echoed markers removed, indentation kept, and the trailing line
    /// break matched to the text it replaces.
    static func replacement(from answer: String, replacing original: String) -> String {
        var text = answer.replacingOccurrences(of: "\r\n", with: "\n")
        for marker in [selectionStart, selectionEnd, cursor] {
            text = text.replacingOccurrences(of: marker, with: "")
        }
        var lines = text.components(separatedBy: "\n")
        let firstContent = lines.firstIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let lastContent = lines.lastIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if let first = firstContent, let last = lastContent, first < last,
           lines[first].trimmingCharacters(in: .whitespaces).hasPrefix("```"),
           lines[last].trimmingCharacters(in: .whitespaces) == "```" {
            lines = Array(lines[(first + 1)..<last])
            text = lines.joined(separator: "\n")
        }
        // Blank lines at the start, unless the original began with one.
        if !original.hasPrefix("\n") {
            while text.hasPrefix("\n") { text.removeFirst() }
        }
        // Trailing line break: as the original had it.
        while text.hasSuffix("\n") { text.removeLast() }
        if original.hasSuffix("\n") && !text.isEmpty { text += "\n" }
        return text
    }
}

// MARK: - Line diff

/// A line-by-line diff for the preview: removed, added and unchanged lines
/// in order (longest common subsequence).
enum LineDiff {
    enum Line: Sendable, Equatable {
        case same(String)
        case removed(String)
        case added(String)
    }

    /// Lines above this many on either side are shown as all removed, then
    /// all added, rather than aligned.
    static let alignLimit = 2_000

    static func lines(from old: String, to new: String) -> [Line] {
        let a = split(old), b = split(new)
        guard a.count <= alignLimit, b.count <= alignLimit else {
            return a.map(Line.removed) + b.map(Line.added)
        }
        let n = a.count, m = b.count
        var table = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i][j] = a[i] == b[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var result: [Line] = []
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                result.append(.same(a[i])); i += 1; j += 1
            } else if j < m, i == n || table[i][j + 1] >= table[i + 1][j] {
                result.append(.added(b[j])); j += 1
            } else {
                result.append(.removed(a[i])); i += 1
            }
        }
        // Removals first within each changed run, as diffs read.
        return reorderRuns(result)
    }

    private static func split(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines = text.components(separatedBy: "\n")
        if text.hasSuffix("\n") { lines.removeLast() }
        return lines
    }

    private static func reorderRuns(_ lines: [Line]) -> [Line] {
        var out: [Line] = []
        var removed: [Line] = [], added: [Line] = []
        func flush() { out += removed; out += added; removed = []; added = [] }
        for line in lines {
            switch line {
            case .same: flush(); out.append(line)
            case .removed: removed.append(line)
            case .added: added.append(line)
            }
        }
        flush()
        return out
    }

    /// Counts for the bar: lines added and removed.
    static func summary(_ lines: [Line]) -> (added: Int, removed: Int) {
        lines.reduce(into: (0, 0)) { counts, line in
            switch line {
            case .added: counts.0 += 1
            case .removed: counts.1 += 1
            case .same: break
            }
        }
    }
}
