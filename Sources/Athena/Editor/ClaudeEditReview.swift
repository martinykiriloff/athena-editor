// ClaudeEditReview.swift
// Athena — a proposed Claude edit as original vs. proposal, reviewable per change.
// Swift 6, strict concurrency.

import Foundation

// MARK: - ClaudeEditReview

/// One `Edit` / `MultiEdit` / `Write` awaiting approval, expanded into the
/// whole file before and after — the model behind the side-by-side review.
///
/// The proposal is editable and individual changes can be reverted; when the
/// result differs from what Claude proposed, `updatedInput` turns it back
/// into a tool input the CLI accepts (`updatedInput` on the allow reply).
struct ClaudeEditReview: Sendable, Equatable {

    /// One contiguous run of changed lines.
    struct Change: Identifiable, Sendable, Equatable {
        let id: Int
        /// Line indices in the original.
        let oldLines: Range<Int>
        /// Line indices in the proposal.
        let newLines: Range<Int>
    }

    /// Above this many changes the per-change buttons are hidden and the
    /// file is reviewed as a whole, as in VS Code.
    static let perChangeLimit = 100

    let requestId: String
    let toolName: String
    let filePath: String
    /// The file as it is on disk now (empty for a new file).
    let original: String
    /// What Claude proposed, untouched.
    let initialProposal: String
    /// What will be written if accepted — the user may edit it.
    var proposal: String
    let isNewFile: Bool

    // MARK: Init

    /// Builds the review, or `nil` when the edit can't be applied to the
    /// current file (its `old_string` is gone) — the plain prompt remains.
    init?(request: ClaudePermissionRequest, currentContent: String?) {
        guard let path = request.previewCall.filePath else { return nil }
        let input = request.input
        let original = currentContent ?? ""

        let proposal: String
        switch request.toolName {
        case "Write":
            guard let content = input["content"]?.stringValue else { return nil }
            proposal = content
        case "Edit":
            guard let applied = Self.apply(
                old: input["old_string"]?.stringValue,
                new: input["new_string"]?.stringValue,
                replaceAll: input["replace_all"]?.boolValue ?? false,
                to: original
            ) else { return nil }
            proposal = applied
        case "MultiEdit":
            var text: String? = original
            for edit in input["edits"]?.arrayValue ?? [] {
                text = text.flatMap {
                    Self.apply(
                        old: edit["old_string"]?.stringValue,
                        new: edit["new_string"]?.stringValue,
                        replaceAll: edit["replace_all"]?.boolValue ?? false,
                        to: $0
                    )
                }
            }
            guard let applied = text else { return nil }
            proposal = applied
        default:
            return nil
        }

        self.requestId = request.id
        self.toolName = request.toolName
        self.filePath = path
        self.original = original
        self.initialProposal = proposal
        self.proposal = proposal
        self.isNewFile = currentContent == nil
    }

    /// `str.replacing(old, with: new)` the way the Edit tool does it: the
    /// first occurrence, or all of them. `nil` when `old` isn't there.
    private static func apply(old: String?, new: String?, replaceAll: Bool, to text: String) -> String? {
        guard let old, let new else { return nil }
        // An empty `old_string` on an empty file is how Edit creates content.
        if old.isEmpty { return text.isEmpty ? new : nil }
        guard let range = text.range(of: old) else { return nil }
        return replaceAll
            ? text.replacingOccurrences(of: old, with: new)
            : text.replacingCharacters(in: range, with: new)
    }

    // MARK: Changes

    var isModified: Bool { proposal != initialProposal }

    /// True when the user reverted everything — accepting would be a no-op.
    var rejectsEverything: Bool { proposal == original && initialProposal != original }

    var changes: [Change] {
        Self.changes(from: Self.lines(original), to: Self.lines(proposal))
    }

    var insertions: Int { changes.reduce(0) { $0 + $1.newLines.count } }
    var deletions: Int { changes.reduce(0) { $0 + $1.oldLines.count } }

    /// Reverts one change in the proposal to the original's lines.
    mutating func reject(_ change: Change) {
        var newLines = Self.lines(proposal)
        let oldLines = Self.lines(original)
        guard change.newLines.upperBound <= newLines.count,
              change.oldLines.upperBound <= oldLines.count else { return }
        newLines.replaceSubrange(change.newLines, with: oldLines[change.oldLines])
        proposal = newLines.joined()
    }

    // MARK: Tool input

    /// The tool input that writes `proposal`: unchanged when the user edited
    /// nothing, otherwise a minimal, uniquely-anchored replacement.
    func updatedInput(from input: JSONValue) -> JSONValue {
        guard isModified, var object = input.objectValue else { return input }
        switch toolName {
        case "Write":
            object["content"] = .string(proposal)
        case "Edit", "MultiEdit":
            let (old, new) = Self.minimalReplacement(from: original, to: proposal)
            if toolName == "Edit" {
                object["old_string"] = .string(old)
                object["new_string"] = .string(new)
                object["replace_all"] = .bool(false)
            } else {
                object["edits"] = .array([.object([
                    "old_string": .string(old),
                    "new_string": .string(new),
                ])])
            }
        default:
            break
        }
        return .object(object)
    }

    /// The smallest whole-line `old → new` that turns `original` into
    /// `proposal`, widened with context until `old` occurs exactly once —
    /// the Edit tool refuses an ambiguous or empty `old_string`.
    static func minimalReplacement(from original: String, to proposal: String) -> (old: String, new: String) {
        let a = lines(original), b = lines(proposal)
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix,
              a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }

        func segments() -> (String, String) {
            (a[prefix..<(a.count - suffix)].joined(), b[prefix..<(b.count - suffix)].joined())
        }
        var (old, new) = segments()
        while old.isEmpty || occurrences(of: old, in: original) != 1 {
            if prefix > 0 { prefix -= 1 } else if suffix > 0 { suffix -= 1 } else { break }
            (old, new) = segments()
        }
        return (old, new)
    }

    // MARK: Line helpers

    /// Lines with their terminators, so joining them is exact.
    static func lines(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character == "\n" || character == "\r\n" {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func occurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var count = 0
        var searchRange = haystack.startIndex..<haystack.endIndex
        while let found = haystack.range(of: needle, range: searchRange) {
            count += 1
            if count > 1 { return count }
            searchRange = haystack.index(after: found.lowerBound)..<haystack.endIndex
        }
        return count
    }

    /// Contiguous changed runs between two line arrays.
    static func changes(from old: [String], to new: [String]) -> [Change] {
        let difference = new.difference(from: old)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }

        var result: [Change] = []
        var i = 0, j = 0
        while i < old.count || j < new.count {
            let removing = i < old.count && removed.contains(i)
            let inserting = j < new.count && inserted.contains(j)
            guard removing || inserting else { i += 1; j += 1; continue }
            let oldStart = i, newStart = j
            while i < old.count, removed.contains(i) { i += 1 }
            while j < new.count, inserted.contains(j) { j += 1 }
            result.append(Change(id: result.count, oldLines: oldStart..<i, newLines: newStart..<j))
        }
        return result
    }
}
