// CodebaseIndexTests.swift
// Athena — the codebase index behind search by meaning and @codebase:
// words, chunks, BM25 ranking, the service's refresh rules, retrieval on
// Athena's own sources, and the @codebase message block.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

// MARK: - Words

@Suite("Codebase words")
struct CodeWordsTests {

    @Test func identifiersSplitAndKeepTheirWholeForm() {
        #expect(CodeWords.words("installAndRelaunch") == ["install", "relaunch", "installandrelaunch"])
        #expect(CodeWords.words("URLSession") == ["url", "session", "urlsession"])
        #expect(CodeWords.words("parse_git_status") == ["parse", "git", "status", "parsegitstatus"])
        #expect(CodeWords.words("Base64Encoder") == ["base", "encoder", "base64encoder"])
    }

    @Test func stopWordsAndShortTokensAreDropped() {
        #expect(CodeWords.words("where is the user's password checked?") == ["user", "password", "check"])
        #expect(CodeWords.words("a b 42 x") == [])
    }

    @Test func stemmingMeetsCommonForms() {
        #expect(CodeWords.stem("shortcuts") == "shortcut")
        #expect(CodeWords.stem("conflicting") == "conflict")
        #expect(CodeWords.stem("installed") == "install")
        #expect(CodeWords.stem("entries") == "entry")
        #expect(CodeWords.stem("class") == "class")
        #expect(CodeWords.stem("status") == "status")
        #expect(CodeWords.stem("analysis") == "analysis")
        #expect(CodeWords.stem("ring") == "ring")
    }
}

// MARK: - Chunks

@Suite("Codebase chunks")
struct CodeChunkerTests {

    @Test func chunksOverlapAndCoverEveryLine() {
        #expect(CodeChunker.ranges(lineCount: 0) == [])
        #expect(CodeChunker.ranges(lineCount: 10) == [1...10])
        #expect(CodeChunker.ranges(lineCount: 40) == [1...40])
        #expect(CodeChunker.ranges(lineCount: 41) == [1...40, 31...41])
        #expect(CodeChunker.ranges(lineCount: 100) == [1...40, 31...70, 61...100])
    }
}

// MARK: - Index

@Suite("Codebase index")
struct CodebaseIndexModelTests {

    private func index(_ files: [String: String]) -> CodebaseIndex {
        var index = CodebaseIndex()
        for (path, text) in files.sorted(by: { $0.key < $1.key }) {
            index.add(path: path, text: text, modified: .distantPast, size: text.utf8.count)
        }
        return index
    }

    @Test func ranksTheChunkAboutTheQueryFirst() {
        let idx = index([
            "/w/Auth.swift": "func verifyPassword(_ password: String, for user: User) -> Bool {\n  hash(password) == user.passwordHash\n}",
            "/w/Minimap.swift": "func drawMinimap(in rect: NSRect) {\n  for line in lines { draw(line) }\n}",
            "/w/Readme.md": "# Project\nThis project has a minimap and a password field.",
        ])
        #expect(idx.search("check the user password").first?.path == "/w/Auth.swift")
        #expect(idx.search("draw the minimap").first?.path == "/w/Minimap.swift")
        #expect(idx.search("zebra unicorn").isEmpty)
    }

    @Test func fileNamesCount() {
        let idx = index([
            "/w/UpdateInstaller.swift": "let x = 1\nlet y = 2",
            "/w/Other.swift": "let z = 3",
        ])
        #expect(idx.search("installer").first?.path == "/w/UpdateInstaller.swift")
    }

    @Test func expansionFindsWhatTheWordsMiss() {
        let idx = index([
            "/w/KeyBinding.swift": "struct KeyCombo { }\nfunc duplicateCombos(_ bindings: [KeyBinding]) -> [KeyCombo] { }",
            "/w/Shortcuts.md": "Keyboard shortcuts are listed in the docs.",
        ])
        let plain = idx.search("keyboard shortcuts that clash")
        #expect(plain.first?.path == "/w/Shortcuts.md")
        let expanded = idx.search("keyboard shortcuts that clash", expansion: "keybinding keycombo duplicate conflict combos")
        #expect(expanded.first?.path == "/w/KeyBinding.swift")
        #expect(expanded.contains { $0.path == "/w/Shortcuts.md" })
    }

    @Test func perFileLimitAndLimit() {
        let long = (1...400).map { "func handlePayment\($0)() { payment() }" }.joined(separator: "\n")
        let idx = index(["/w/Pay.swift": long, "/w/Other.swift": "func payment() {}"])
        let hits = idx.search("payment", limit: 20, perFile: 3)
        #expect(hits.filter { $0.path == "/w/Pay.swift" }.count == 3)
        #expect(hits.contains { $0.path == "/w/Other.swift" })
        #expect(idx.search("payment", limit: 2, perFile: 5).count == 2)
    }

    @Test func replacingAndRemovingFilesKeepsCountsRight() {
        var idx = index(["/w/A.swift": "alpha beta", "/w/B.swift": "gamma"])
        #expect(idx.fileCount == 2 && idx.chunkCount == 2)
        idx.add(path: "/w/A.swift", text: "delta", modified: .now, size: 5)
        #expect(idx.fileCount == 2 && idx.chunkCount == 2)
        #expect(idx.search("alpha").isEmpty)
        #expect(idx.search("delta").first?.path == "/w/A.swift")
        idx.remove(path: "/w/A.swift")
        idx.remove(path: "/w/B.swift")
        #expect(idx.fileCount == 0 && idx.chunkCount == 0)
        #expect(idx.search("gamma").isEmpty)
    }

    @Test func emptyFilesAddNoChunks() {
        let idx = index(["/w/Empty.swift": "", "/w/Braces.swift": "{\n}\n"])
        #expect(idx.chunkCount == 0)
    }
}

// MARK: - Service

@Suite("Codebase index service")
struct CodebaseIndexServiceTests {

    private func makeFolder(_ files: [String: Data]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("codebase-\(UUID().uuidString)")
        for (path, data) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        return root
    }

    @Test func walksTheFolderSkippingBuildOutputBinariesAndMinifiedFiles() async throws {
        let root = try makeFolder([
            "src/auth.ts": Data("export function verifyPassword(password: string) {}\n".utf8),
            "node_modules/lib/auth.js": Data("function verifyPassword() {}\n".utf8),
            ".build/out.swift": Data("func verifyPassword() {}\n".utf8),
            "logo.png": Data([0x89, 0x50, 0x4E, 0x47, 0, 1, 2]),
            "data.bin2": Data([0x41, 0, 0x42]),
            "app.min.js": Data("function verifyPassword(){}\n".utf8),
            "bundle.js": Data((String(repeating: "verifyPassword();", count: 100) + "\n").utf8),
            "package-lock.json": Data("{\"verifyPassword\": 1}\n".utf8),
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let service = CodebaseIndexService(lister: { _ in nil })
        let hits = await service.search("verify password", expansion: nil, root: root)
        #expect(hits.map(\.relativePath) == ["src/auth.ts"])
        #expect(await service.fileCount == 1)
        let hit = try #require(hits.first)
        #expect(hit.startLine == 1 && hit.endLine == 1)
        #expect(hit.code == "export function verifyPassword(password: string) {}")
    }

    @Test func usesTheListerWhenItAnswers() async throws {
        let root = try makeFolder([
            "listed.swift": Data("func checkout() {}\n".utf8),
            "ignored.swift": Data("func checkout() {}\n".utf8),
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let service = CodebaseIndexService(lister: { _ in ["listed.swift", "missing.swift"] })
        let hits = await service.search("checkout", expansion: nil, root: root)
        #expect(hits.map(\.relativePath) == ["listed.swift"])
    }

    @Test func picksUpChangedAddedAndDeletedFiles() async throws {
        let root = try makeFolder(["a.swift": Data("func alpha() {}\n".utf8)])
        defer { try? FileManager.default.removeItem(at: root) }
        let service = CodebaseIndexService(lister: { _ in nil })
        #expect(await service.search("alpha", expansion: nil, root: root).count == 1)

        let a = root.appendingPathComponent("a.swift")
        try Data("func omega() {}\n// longer now\n".utf8).write(to: a)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: a.path)
        try Data("func beta() {}\n".utf8).write(to: root.appendingPathComponent("b.swift"))
        #expect(await service.search("alpha", expansion: nil, root: root).isEmpty)
        #expect(await service.search("omega", expansion: nil, root: root).count == 1)
        #expect(await service.search("beta", expansion: nil, root: root).count == 1)

        try FileManager.default.removeItem(at: root.appendingPathComponent("b.swift"))
        #expect(await service.search("beta", expansion: nil, root: root).isEmpty)
        #expect(await service.fileCount == 1)
    }

    @Test func aNewRootStartsOver() async throws {
        let one = try makeFolder(["one.swift": Data("func first() {}\n".utf8)])
        let two = try makeFolder(["two.swift": Data("func second() {}\n".utf8)])
        defer { try? FileManager.default.removeItem(at: one); try? FileManager.default.removeItem(at: two) }
        let service = CodebaseIndexService(lister: { _ in nil })
        #expect(await service.search("first", expansion: nil, root: one).count == 1)
        #expect(await service.search("first", expansion: nil, root: two).isEmpty)
        #expect(await service.search("second", expansion: nil, root: two).count == 1)
        #expect(await service.fileCount == 1)
    }

    @Test func concurrentSearchesShareOneConsistentIndex() async throws {
        var files: [String: Data] = [:]
        for i in 0..<60 { files["f\(i).swift"] = Data("func handler\(i)() { process(order: \(i)) }\n".utf8) }
        let root = try makeFolder(files)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = CodebaseIndexService(lister: { _ in nil })
        let counts = await withTaskGroup(of: Int.self) { group in
            for _ in 0..<8 {
                group.addTask { await service.search("process order", expansion: nil, root: root, limit: 100).count }
            }
            return await group.reduce(into: [Int]()) { $0.append($1) }
        }
        #expect(counts == Array(repeating: 60, count: 8))
        #expect(await service.chunkCount == 60)
    }

    @Test func mainExtensions() async throws {
        let root = try makeFolder([
            "a.ts": Data("x1\n".utf8), "b.ts": Data("x2\n".utf8), "c.swift": Data("x3\n".utf8),
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let service = CodebaseIndexService(lister: { _ in nil })
        await service.refresh(root: root)
        #expect(await service.mainExtensions() == ["ts", "swift"])
    }
}

// MARK: - Retrieval on Athena's own sources

/// Questions about this codebase whose answer file is known: plain BM25
/// (no Claude) must put it in the top five.
@Suite("Codebase retrieval (Athena sources)")
struct CodebaseRetrievalTests {

    private static var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
    }

    @Test func knownQuestionsFindTheirFile() async {
        let service = CodebaseIndexService(lister: { _ in nil })
        let cases: [(String, String)] = [
            ("parse git status output", "GitService.swift"),
            ("draw the minimap", "MinimapView.swift"),
            ("close open files when switching to another project", "AppState+WorkspaceSwitch.swift"),
            ("generate a commit message from the staged diff", "AppState+AICommit.swift"),
            ("ask the user to save unsaved changes before closing", "AppState+WorkspaceSwitch.swift"),
            ("syntax colors for keywords and strings", "SyntaxHighlighter.swift"),
            ("sign in to the claude account", "AppState+ClaudeAuth.swift"),
            ("install the downloaded update and relaunch", "UpdateService.swift"),
        ]
        for (question, file) in cases {
            let hits = await service.search(question, expansion: nil, root: Self.sources, limit: 30, perFile: 1)
            let rank = hits.firstIndex { $0.fileURL.lastPathComponent == file }.map { $0 + 1 }
            #expect(rank != nil && rank! <= 5, "\(question) → \(file) ranked \(rank.map(String.init) ?? "absent")")
        }
    }
}

// MARK: - Query and @codebase

@Suite("Codebase query")
struct CodebaseQueryTests {

    @Test func codebaseMention() {
        #expect(CodebaseQuery.mentionsCodebase("@codebase where is auth"))
        #expect(CodebaseQuery.mentionsCodebase("where is auth @codebase"))
        #expect(CodebaseQuery.mentionsCodebase("look in @codebase, please"))
        #expect(!CodebaseQuery.mentionsCodebase("mail@codebase.com"))
        #expect(!CodebaseQuery.mentionsCodebase("@codebases"))
        #expect(CodebaseQuery.query(fromMessage: "@codebase where is auth") == "where is auth")
    }

    @Test func termsAreOneCleanLine() {
        #expect(CodebaseQuery.terms(from: "```\nkeyBinding, KeyCombo; conflict_check.\n```") == "keyBinding KeyCombo conflict_check")
        #expect(CodebaseQuery.terms(from: "  \n ") == "")
        let many = (1...60).map { "w\($0)" }.joined(separator: " ")
        #expect(CodebaseQuery.terms(from: many).split(separator: " ").count == 40)
    }

    @Test func proseAnswersAreNotUsedAsTerms() {
        let prose = "Next error I need the error output or the file it points to before I can name search terms for it Paste the error or tell me where to look"
        #expect(CodebaseQuery.looksLikeProse(prose))
        #expect(CodebaseQuery.terms(from: prose) == "")
        #expect(CodebaseQuery.terms(from: "Could you share more details?") == "")
        let terms = "next error diagnostic problem goToNext navigate adjacent F8 issue warning lint jump nextProblem"
        #expect(!CodebaseQuery.looksLikeProse(terms))
        #expect(CodebaseQuery.terms(from: terms) == terms)
    }

    @Test func expansionPromptQuotesTheDescription() {
        #expect(CodebaseQuery.expansionPrompt(for: "the \"save\" button") == "Code to find: \"the 'save' button\"\nSearch terms:")
    }

    @Test func expansionSystemNamesTheLanguages() {
        #expect(CodebaseQuery.expansionSystem(languages: ["ts", "swift"]).hasSuffix("main file types: ts, swift."))
        #expect(!CodebaseQuery.expansionSystem(languages: []).contains("file types"))
    }

    @Test func contextNoteListsChunksWithinTheLimit() {
        func hit(_ n: Int, size: Int = 10) -> CodebaseHit {
            CodebaseHit(fileURL: URL(fileURLWithPath: "/w/f\(n).swift"), relativePath: "f\(n).swift",
                        startLine: n, endLine: n + 3, score: 1, code: String(repeating: "x", count: size))
        }
        #expect(CodebaseQuery.contextNote(for: []) == nil)
        let note = try! #require(CodebaseQuery.contextNote(for: [hit(1), hit(2)]))
        #expect(note.hasPrefix("<codebase_context>\n"))
        #expect(note.hasSuffix("</codebase_context>"))
        #expect(note.contains("\nf1.swift (lines 1-4):\n```\nxxxxxxxxxx\n```\n"))
        #expect(note.contains("f2.swift (lines 2-5)"))

        let many = CodebaseQuery.contextNote(for: (1...20).map { hit($0) })!
        #expect(many.contains("f\(CodebaseQuery.contextChunks).swift"))
        #expect(!many.contains("f\(CodebaseQuery.contextChunks + 1).swift"))

        let big = CodebaseQuery.contextNote(for: [hit(1, size: 20_000), hit(2, size: 20_000)])!
        #expect(big.contains("f1.swift") && !big.contains("f2.swift"))
        // The first chunk always goes in, even alone over the limit.
        #expect(CodebaseQuery.contextNote(for: [hit(1, size: 30_000)])!.contains("f1.swift"))
    }
}

// MARK: - Live

/// Claude's query expansion with the signed-in CLI;
/// `ATHENA_SKIP_LIVE_CLAUDE_TESTS=1` turns it off.
@Suite(
    "Codebase search by meaning (live)",
    .enabled(if: ProcessInfo.processInfo.environment["ATHENA_SKIP_LIVE_CLAUDE_TESTS"] == nil)
)
@MainActor
struct CodebaseSearchLiveTests {

    /// Athena's own sources, read only.
    private static var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources")
    }

    /// "go to the next error" shares few words with its answer (F8's
    /// `goToAdjacentProblem` over diagnostics); Claude's terms bridge that.
    @Test func claudeExpandsTheQuestionAndFindsTheAnswer() async throws {
        guard ClaudeAgentService.resolveBinary("claude", extraPaths: ClaudeAgentService.searchPaths) != nil else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("codebase-live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let state = AppState(settingsService: SettingsService(directory: dir.appendingPathComponent(".settings")))
        state.workspace = WorkspaceModel(rootURL: Self.sources)

        let question = "go to the next error"
        state.runCodebaseSearch(question)
        #expect(state.isSearchingCodebase)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(90))
        while state.isSearchingCodebase, clock.now < deadline {
            try await clock.sleep(until: clock.now.advanced(by: .milliseconds(200)))
        }
        let expansion = try #require(state.codebaseExpansions[question])
        #expect(!expansion.isEmpty)
        #expect(state.codebaseSearchQuery == question)
        var files: [String] = []
        for hit in state.codebaseSearchHits where !files.contains(hit.fileURL.lastPathComponent) {
            files.append(hit.fileURL.lastPathComponent)
        }
        let rank = files.firstIndex(of: "AppState+Problems.swift").map { $0 + 1 }
        #expect(rank != nil && rank! <= 5, "\(files.prefix(8)) for \(expansion)")
    }
}
