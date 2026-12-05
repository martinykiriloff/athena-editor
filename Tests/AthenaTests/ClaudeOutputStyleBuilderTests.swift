// ClaudeOutputStyleBuilderTests.swift
// Athena — "Build a custom style": the extension's rules, the file it
// writes, and where.
// Swift 6, strict concurrency.

import Foundation
import Testing
@testable import Athena

@Suite("Claude output style builder")
struct ClaudeOutputStyleBuilderTests {

    @Test func nameRules() {
        let existing = ["default", "Explanatory", "Learning"]
        #expect(ClaudeOutputStyleDraft.nameProblem("   ", existing: existing) == .empty)
        for bad in ["a/b", #"a\b"#, "a:b", "a*", "why?", #"say "hi""#, "<x>", "a|b", ".hidden", "con", "COM1.md", "lpt9", "a---b", "tab\there"] {
            #expect(ClaudeOutputStyleDraft.nameProblem(bad, existing: existing) == .characters, "\(bad)")
        }
        #expect(ClaudeOutputStyleDraft.nameProblem("explanatory", existing: existing) == .taken)
        #expect(ClaudeOutputStyleDraft.nameProblem(" Diagrams first ", existing: existing) == nil)
        #expect(ClaudeOutputStyleDraft.nameProblem("console", existing: existing) == nil)
        #expect(ClaudeOutputStyleDraft.nameProblemText(.taken, name: " Learning ") == "Learning is already a style name. Choose another.")
    }

    @Test func descriptionAndInstructionRules() {
        #expect(!ClaudeOutputStyleDraft.descriptionIsValid("one --- two"))
        #expect(ClaudeOutputStyleDraft.descriptionIsValid(""))
        #expect(!ClaudeOutputStyleDraft.instructionsAreValid(" \n "))
        #expect(ClaudeOutputStyleDraft.instructionsAreValid("Lead with a diagram."))
    }

    @Test func yamlQuotingAsTheExtension() {
        #expect(ClaudeOutputStyleDraft.yamlScalar("Diagrams first") == "Diagrams first")
        #expect(ClaudeOutputStyleDraft.yamlScalar("Lead every explanation with a diagram.") == "Lead every explanation with a diagram.")
        #expect(ClaudeOutputStyleDraft.yamlScalar("yes") == #""yes""#)
        #expect(ClaudeOutputStyleDraft.yamlScalar("Null") == #""Null""#)
        #expect(ClaudeOutputStyleDraft.yamlScalar("note: this") == #""note: this""#)
        #expect(ClaudeOutputStyleDraft.yamlScalar("1st style") == #""1st style""#)
        #expect(ClaudeOutputStyleDraft.yamlScalar("a") == #""a""#)
        #expect(ClaudeOutputStyleDraft.yamlScalar("src/app") == #""src/app""#)
        #expect(ClaudeOutputStyleDraft.yamlScalar(#"say "hi""#) == #""say \"hi\"""#)
    }

    @Test func fileAsTheExtensionWritesIt() {
        var draft = ClaudeOutputStyleDraft(name: " Diagrams first ", description: " Lead with a diagram ",
                                           instructions: "\nStart with a diagram.\n\n", keepCodingInstructions: true)
        #expect(ClaudeOutputStyleDraft.fileName(draft.name) == "Diagrams first.md")
        #expect(draft.fileContents == """
        ---
        name: Diagrams first
        description: Lead with a diagram
        keep-coding-instructions: true
        ---

        Start with a diagram.

        """)
        draft.description = ""
        draft.keepCodingInstructions = false
        #expect(draft.fileContents == "---\nname: Diagrams first\n---\n\nStart with a diagram.\n")
    }

    @Test func userFolder() {
        #expect(ClaudeOutputStyleService.userDirectory(reported: "/Users/x/.claude-work/output-styles", configHome: nil).path
            == "/Users/x/.claude-work/output-styles")
        // Not a plain absolute output-styles path: this Mac's own folder.
        let fallback = ClaudeOutputStyleService.userDirectory(reported: "relative/output-styles", configHome: "/cfg").path
        #expect(fallback == "/cfg/output-styles")
        #expect(ClaudeOutputStyleService.userDirectory(reported: "/a/../b/output-styles", configHome: "/cfg").path == "/cfg/output-styles")
        #expect(ClaudeOutputStyleService.userDirectory(reported: "/a/styles", configHome: "/cfg").path == "/cfg/output-styles")
        #expect(ClaudeOutputStyleService.userDirectory(reported: nil, configHome: nil).path.hasSuffix("/.claude/output-styles"))
    }

    // MARK: - Saving

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("athena-styles-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    @Test func savesOnceThenAsksBeforeReplacing() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let user = root.appendingPathComponent("home/output-styles")
        let service = ClaudeOutputStyleService()
        var draft = ClaudeOutputStyleDraft(name: "Terse", description: "", instructions: "Be brief.")

        let first = try await service.save(draft, level: .project, projectRoot: root, userDirectory: user, replace: false)
        let file = root.appendingPathComponent(".claude/output-styles/Terse.md")
        #expect(first == .saved(file))
        #expect(try String(contentsOf: file, encoding: .utf8).contains("Be brief."))

        draft.instructions = "Be briefer."
        #expect(try await service.save(draft, level: .project, projectRoot: root, userDirectory: user, replace: false) == .exists)
        #expect(try String(contentsOf: file, encoding: .utf8).contains("Be brief."))

        #expect(try await service.save(draft, level: .project, projectRoot: root, userDirectory: user, replace: true) == .saved(file))
        #expect(try String(contentsOf: file, encoding: .utf8).contains("Be briefer."))
        // No temp file left behind.
        #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == ["Terse.md"])

        let saved = try await service.save(draft, level: .user, projectRoot: root, userDirectory: user, replace: false)
        #expect(saved == .saved(user.appendingPathComponent("Terse.md")))
    }

    @Test func refusesAProjectFolderThatLinksElsewhere() async throws {
        let root = try temporaryFolder()
        let elsewhere = try temporaryFolder()
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: elsewhere)
        }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent(".claude"), withDestinationURL: elsewhere)
        let draft = ClaudeOutputStyleDraft(name: "Terse", description: "", instructions: "Be brief.")
        await #expect(throws: ClaudeOutputStyleError.linkedProjectFolder) {
            try await ClaudeOutputStyleService().save(draft, level: .project, projectRoot: root,
                                                     userDirectory: elsewhere, replace: false)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    @Test func refusesWhatTheBuilderWouldRefuse() async throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ClaudeOutputStyleService()
        await #expect(throws: ClaudeOutputStyleError.invalidName) {
            try await service.save(.init(name: "../escape", instructions: "x"), level: .project,
                                   projectRoot: root, userDirectory: root, replace: false)
        }
        await #expect(throws: ClaudeOutputStyleError.invalidDescription) {
            try await service.save(.init(name: "ok", description: "a --- b", instructions: "x"), level: .project,
                                   projectRoot: root, userDirectory: root, replace: false)
        }
    }
}
