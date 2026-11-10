// ClaudeEditReviewTests.swift
// Athena — expanding Claude's proposed edits into a reviewable before/after.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude edit review")
struct ClaudeEditReviewTests {

    private func request(_ tool: String, _ input: [String: JSONValue]) -> ClaudePermissionRequest {
        ClaudePermissionRequest(
            id: "req-1", toolUseId: "toolu-1", toolName: tool, displayName: tool,
            input: .object(input), reason: nil, suggestions: []
        )
    }

    private let file = "one\ntwo\nthree\n"

    private func editTwo(to replacement: String = "2") -> ClaudePermissionRequest {
        request("Edit", [
            "file_path": .string("/w/a.txt"), "old_string": .string("two"),
            "new_string": .string(replacement), "replace_all": .bool(false),
        ])
    }

    @Test func expandsAnEditIntoTheWholeFile() throws {
        let review = try #require(ClaudeEditReview(request: editTwo(), currentContent: file))
        #expect(review.original == file)
        #expect(review.proposal == "one\n2\nthree\n")
        #expect(review.changes == [.init(id: 0, oldLines: 1..<2, newLines: 1..<2)])
        #expect(review.insertions == 1 && review.deletions == 1)
        #expect(!review.isNewFile)
    }

    /// An edit whose `old_string` is no longer in the file can't be shown as
    /// a diff; the plain permission card stays the way to answer it.
    @Test func refusesAnEditThatNoLongerApplies() {
        #expect(ClaudeEditReview(request: editTwo(), currentContent: "nothing here\n") == nil)
    }

    @Test func treatsAWriteToAMissingFileAsNew() throws {
        let write = request("Write", ["file_path": .string("/w/new.txt"), "content": .string("hello\n")])
        let review = try #require(ClaudeEditReview(request: write, currentContent: nil))
        #expect(review.isNewFile)
        #expect(review.original.isEmpty)
        #expect(review.changes.first?.newLines == 0..<1)
    }

    @Test func appliesMultiEditInOrder() throws {
        let multi = request("MultiEdit", [
            "file_path": .string("/w/a.txt"),
            "edits": .array([
                .object(["old_string": .string("one"), "new_string": .string("1")]),
                .object(["old_string": .string("three"), "new_string": .string("3")]),
            ]),
        ])
        let review = try #require(ClaudeEditReview(request: multi, currentContent: file))
        #expect(review.proposal == "1\ntwo\n3\n")
        #expect(review.changes.count == 2)
    }

    /// Accepting untouched sends Claude's own input back verbatim.
    @Test func leavesAnUntouchedProposalAlone() throws {
        let edit = editTwo()
        let review = try #require(ClaudeEditReview(request: edit, currentContent: file))
        #expect(review.updatedInput(from: edit.input) == edit.input)
    }

    /// Rejecting one change reverts just that change in the proposal.
    @Test func rejectsOneChangeOfSeveral() throws {
        let multi = request("MultiEdit", [
            "file_path": .string("/w/a.txt"),
            "edits": .array([
                .object(["old_string": .string("one"), "new_string": .string("1")]),
                .object(["old_string": .string("three"), "new_string": .string("3")]),
            ]),
        ])
        var review = try #require(ClaudeEditReview(request: multi, currentContent: file))
        review.reject(review.changes[0])
        #expect(review.proposal == "one\ntwo\n3\n")
        #expect(review.changes.count == 1)

        review.reject(review.changes[0])
        #expect(review.rejectsEverything)
    }

    /// A hand-edited proposal becomes an Edit the CLI can apply: it must
    /// turn the current file into exactly what the user approved.
    @Test func turnsAHandEditedProposalIntoAnApplicableEdit() throws {
        let edit = editTwo()
        var review = try #require(ClaudeEditReview(request: edit, currentContent: file))
        review.proposal = "one\nTWO (mine)\nthree\n"

        let updated = review.updatedInput(from: edit.input)
        let old = try #require(updated["old_string"]?.stringValue)
        let new = try #require(updated["new_string"]?.stringValue)
        #expect(updated["replace_all"]?.boolValue == false)
        #expect(updated["file_path"]?.stringValue == "/w/a.txt")
        #expect(file.replacingOccurrences(of: old, with: new) == review.proposal)
    }

    /// The Edit tool rejects an `old_string` that matches twice, so a change
    /// next to a repeated line is widened until it is unique.
    @Test func widensAnAmbiguousAnchorUntilUnique() {
        let original = "x\nx\nx\nend\n"
        let proposal = "x\nx\nx\nx\nend\n"
        let (old, new) = ClaudeEditReview.minimalReplacement(from: original, to: proposal)
        #expect(!old.isEmpty)
        #expect(original.components(separatedBy: old).count == 2, "old_string must occur exactly once: \(old.debugDescription)")
        #expect(original.replacingOccurrences(of: old, with: new) == proposal)
    }

    /// A pure insertion has an empty changed region; it is anchored to a
    /// neighbouring line because an empty `old_string` isn't allowed.
    @Test func anchorsAPureInsertion() {
        let (old, new) = ClaudeEditReview.minimalReplacement(from: "a\nb\n", to: "a\nnew\nb\n")
        #expect(!old.isEmpty)
        #expect("a\nb\n".replacingOccurrences(of: old, with: new) == "a\nnew\nb\n")
    }

    @Test func rewritesAWriteWithTheEditedContent() throws {
        let write = request("Write", ["file_path": .string("/w/new.txt"), "content": .string("hello\n")])
        var review = try #require(ClaudeEditReview(request: write, currentContent: nil))
        review.proposal = "hello, edited\n"
        #expect(review.updatedInput(from: write.input)["content"]?.stringValue == "hello, edited\n")
    }

    @Test func keepsLineTerminatorsExact() {
        #expect(ClaudeEditReview.lines("a\nb") == ["a\n", "b"])
        #expect(ClaudeEditReview.lines("a\n\n") == ["a\n", "\n"])
        #expect(ClaudeEditReview.lines("").isEmpty)
    }
}
