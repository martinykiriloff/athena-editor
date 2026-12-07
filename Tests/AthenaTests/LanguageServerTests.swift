// LanguageServerTests.swift
// Athena — the language-server catalog (PHP, Bash, GraphQL, Prisma, Astro,
// Docker, SQL, C/C++, TOML, Ruby, Markdown, Java, Kotlin), TypeScript SDK
// lookup, pull diagnostics, and real servers when this Mac has them.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

private func makeFolder(_ files: [String: String]) throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("athena-lsp-\(UUID().uuidString)").resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    for (path, text) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    return root
}

// MARK: - Catalog

@Suite("Language server catalog")
struct LanguageServerSpecTests {

    @Test func everyNewLanguageHasItsServer() {
        let expected: [Language: (String, [String])] = [
            .php: ("intelephense", ["--stdio"]),
            .shell: ("bash-language-server", ["start"]),
            .graphql: ("graphql-lsp", ["server", "-m", "stream"]),
            .prisma: ("prisma-language-server", ["--stdio"]),
            .astro: ("astro-ls", ["--stdio"]),
            .dockerfile: ("docker-langserver", ["--stdio"]),
            .sql: ("sql-language-server", ["up", "--method", "stdio"]),
            .c: ("clangd", []),
            .cpp: ("clangd", []),
            .toml: ("taplo", ["lsp", "stdio"]),
            .ruby: ("ruby-lsp", []),
            .markdown: ("marksman", ["server"]),
            .java: ("jdtls", []),
            .kotlin: ("kotlin-language-server", []),
        ]
        for (language, (executable, arguments)) in expected {
            let spec = LanguageServerCatalog.spec(for: language)
            #expect(spec?.executable == executable, "\(language)")
            #expect(spec?.arguments == arguments, "\(language)")
            #expect(spec?.installCommand.isEmpty == false, "\(language)")
            #expect(LanguageServerCatalog.configurableLanguages.contains(language), "\(language)")
        }
        #expect(LanguageServerCatalog.spec(for: .astro)?.needsTypeScriptSDK == true)
        #expect(LanguageServerCatalog.spec(for: .php)?.needsTypeScriptSDK == false)
        #expect(LanguageServerCatalog.spec(for: .cpp)?.fallbackPaths.contains("/usr/bin/clangd") == true)
    }

    @Test func languagesWithoutAServerStayWithout() {
        for language: Language in [.isml, .ds, .image, .plaintext, .env] {
            #expect(LanguageServerCatalog.spec(for: language) == nil, "\(language)")
        }
    }

    @Test func markdownStartsMarksmanButNeverNags() {
        #expect(LanguageServerCatalog.spec(for: .markdown)?.announcesMissing == false)
        #expect(ToolCheckService.languageServerNotice(for: .markdown) == nil)
        #expect(ToolCheckService.languageServerNotice(for: .ruby)?.installCommand == "gem install ruby-lsp")
        #expect(ToolCheckService.languageServerNotice(for: .prisma)?.installCommand == "npm install -g @prisma/language-server")
    }

    @Test func newFileTypesAreDetected() {
        #expect(Language.detect(from: URL(fileURLWithPath: "/p/schema.prisma")) == .prisma)
        #expect(Language.detect(from: URL(fileURLWithPath: "/p/src/pages/index.astro")) == .astro)
        #expect(Language.prisma.lspLanguageId(for: URL(fileURLWithPath: "/p/schema.prisma")) == "prisma")
        #expect(Language.astro.lspLanguageId(for: URL(fileURLWithPath: "/p/a.astro")) == "astro")
        #expect(Language.prisma.lineCommentToken == "//")
    }

    @Test func typeScriptSDKPrefersTheProjectsOwn() {
        let workspace = URL(fileURLWithPath: "/w")
        let present: Set<String> = [
            "/w/node_modules/typescript/lib/typescript.js",
            "/g/lib/node_modules/typescript/lib/typescript.js",
        ]
        let sdk = LanguageServerCatalog.typeScriptSDK(
            workspace: workspace, serverExecutable: "/g/bin/astro-ls", exists: { present.contains($0) })
        #expect(sdk == "/w/node_modules/typescript/lib")
    }

    @Test func typeScriptSDKFallsBackToOneBesideTheServer() {
        // `npm install -g @astrojs/language-server typescript` with the
        // prefix /g: the server in /g/bin, TypeScript in /g/lib/node_modules.
        let present: Set<String> = ["/g/lib/node_modules/typescript/lib/typescript.js"]
        let sdk = LanguageServerCatalog.typeScriptSDK(
            workspace: URL(fileURLWithPath: "/w"), serverExecutable: "/g/bin/astro-ls",
            exists: { present.contains($0) })
        #expect(sdk == "/g/lib/node_modules/typescript/lib")
        #expect(LanguageServerCatalog.typeScriptSDK(
            workspace: URL(fileURLWithPath: "/w"), serverExecutable: "/g/bin/astro-ls", exists: { _ in false }) == nil)
    }
}

// MARK: - Pull diagnostics

@Suite("LSP pull diagnostics")
struct LSPPullDiagnosticsTests {
    private func data(_ s: String) -> Data { Data(s.utf8) }

    @Test func readsTheCapabilityFromInitialize() {
        #expect(LSPManager.advertisesPullDiagnostics(initializeReply: data(
            #"{"id":1,"result":{"capabilities":{"diagnosticProvider":{"interFileDependencies":false,"workspaceDiagnostics":false}}}}"#)))
        #expect(LSPManager.advertisesPullDiagnostics(initializeReply: data(
            #"{"id":1,"result":{"capabilities":{"diagnosticProvider":true}}}"#)))
        #expect(!LSPManager.advertisesPullDiagnostics(initializeReply: data(
            #"{"id":1,"result":{"capabilities":{"hoverProvider":true}}}"#)))
        #expect(!LSPManager.advertisesPullDiagnostics(initializeReply: data(
            #"{"id":1,"result":{"capabilities":{"diagnosticProvider":null}}}"#)))
        #expect(!LSPManager.advertisesPullDiagnostics(initializeReply: data(
            #"{"id":1,"result":{"capabilities":{"diagnosticProvider":false}}}"#)))
        #expect(!LSPManager.advertisesPullDiagnostics(initializeReply: data("garbage")))
    }

    @Test func readsDynamicRegistrations() {
        let register: [String: Any] = ["registrations": [
            ["id": "a", "method": "workspace/didChangeWatchedFiles"],
            ["id": "b", "method": "textDocument/diagnostic", "registerOptions": [:] as [String: Any]],
        ]]
        #expect(LSPManager.registrations(register, include: "textDocument/diagnostic"))
        #expect(!LSPManager.registrations(register, include: "textDocument/formatting"))
        let unregister: [String: Any] = ["unregisterations": [["id": "b", "method": "textDocument/diagnostic"]]]
        #expect(LSPManager.registrations(unregister, include: "textDocument/diagnostic", key: "unregisterations"))
        #expect(!LSPManager.registrations(nil, include: "textDocument/diagnostic"))
    }

    @Test func parsesFullAndUnchangedReports() {
        let full = LSPManager.parsePulledDiagnostics(from: data(#"""
        {"id":4,"result":{"kind":"full","resultId":"7","items":[
          {"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":8}},"severity":1,"message":"expected `end`"}]}}
        """#))
        guard case .full(let items, let resultId)? = full else {
            Issue.record("expected a full report"); return
        }
        #expect(items.count == 1)
        #expect(items.first?["message"] as? String == "expected `end`")
        #expect(resultId == "7")

        guard case .unchanged(let same)? = LSPManager.parsePulledDiagnostics(from: data(
            #"{"id":5,"result":{"kind":"unchanged","resultId":"7"}}"#)) else {
            Issue.record("expected unchanged"); return
        }
        #expect(same == "7")

        // A full report with no items clears the file's problems.
        guard case .full(let none, nil)? = LSPManager.parsePulledDiagnostics(from: data(
            #"{"id":6,"result":{"kind":"full","items":[]}}"#)) else {
            Issue.record("expected an empty full report"); return
        }
        #expect(none.isEmpty)

        #expect(LSPManager.parsePulledDiagnostics(from: data(
            #"{"id":7,"error":{"code":-32601,"message":"no"}}"#)) == nil)
    }
}

// MARK: - Real servers

/// Starts real servers through `LSPManager`, when this Mac has them:
/// npm ones from `ATHENA_LSP_TEST_NODE_MODULES` (a `node_modules` folder)
/// run by `ATHENA_LSP_TEST_NODE` (a `node` binary), ruby-lsp from
/// `ATHENA_LSP_TEST_RUBY_LSP` (its gems found through the inherited
/// `GEM_PATH`), taplo from `ATHENA_LSP_TEST_TAPLO`, clangd from /usr/bin.
/// Without them each test returns early.
@Suite("Language servers (real)", .serialized)
struct LanguageServerLiveTests {

    private static let env = ProcessInfo.processInfo.environment

    private var node: String? { Self.env["ATHENA_LSP_TEST_NODE"] }
    private var modules: URL? { Self.env["ATHENA_LSP_TEST_NODE_MODULES"].map { URL(fileURLWithPath: $0) } }

    /// An override running `node <script> <args>`, so the test needn't put
    /// node on the login-shell PATH the manager resolves.
    private func npmOverride(_ bin: String, _ arguments: String) -> LanguageServerOverride? {
        guard let node, let modules else { return nil }
        let script = modules.appendingPathComponent(".bin/\(bin)").path
        guard FileManager.default.fileExists(atPath: script) else { return nil }
        return LanguageServerOverride(path: node, arguments: "\(script) \(arguments)")
    }

    /// Starts `language`'s server on `root`, opens `file` and waits for the
    /// first non-empty diagnostics for it (pushed or pulled).
    private func diagnostics(
        _ language: Language, override: LanguageServerOverride, root: URL, file: String,
        timeout: Duration = .seconds(60), pulling: ((Bool) -> Void)? = nil
    ) async throws -> [Diagnostic] {
        let manager = LSPManager()
        await manager.setServerOverrides([language: override])
        let stream = await manager.diagnosticsStream()
        try await manager.startServer(for: language, workspaceURL: root)
        let url = root.appendingPathComponent(file)
        await manager.didOpen(fileURL: url, content: try String(contentsOf: url, encoding: .utf8))

        let found = await withTaskGroup(of: [Diagnostic]?.self) { group in
            group.addTask {
                for await (fileURL, list) in stream
                where fileURL.standardizedFileURL.path == url.standardizedFileURL.path && !list.isEmpty {
                    return list
                }
                return nil
            }
            group.addTask {
                let clock = ContinuousClock()
                try? await clock.sleep(until: clock.now + timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? []
        }
        pulling?(await manager.isPullingDiagnostics(for: language))
        await manager.stopAllServers()
        return found
    }

    @Test func intelephenseReportsAPHPSyntaxError() async throws {
        guard let override = npmOverride("intelephense", "--stdio") else { return }
        let root = try makeFolder(["index.php": "<?php\n$x = ;\n"])
        let found = try await diagnostics(.php, override: override, root: root, file: "index.php")
        #expect(found.contains { $0.line == 2 && $0.severity == .error }, "\(found)")
    }

    @Test func prismaReportsAnInvalidSchema() async throws {
        guard let override = npmOverride("prisma-language-server", "--stdio") else { return }
        let root = try makeFolder(["schema.prisma": "model User {\n  id Int @id\n  name Strin\n}\n"])
        let found = try await diagnostics(.prisma, override: override, root: root, file: "schema.prisma")
        #expect(found.contains { $0.line == 3 }, "\(found)")
    }

    @Test func dockerReportsAnUnknownInstruction() async throws {
        guard let override = npmOverride("docker-langserver", "--stdio") else { return }
        let root = try makeFolder(["Dockerfile": "FROM alpine\nFOO bar\n"])
        let found = try await diagnostics(.dockerfile, override: override, root: root, file: "Dockerfile")
        #expect(found.contains { $0.line == 2 }, "\(found)")
    }

    /// The vscode-* servers switch to pull when a client claims it; Athena
    /// doesn't, so they keep pushing.
    @Test func cssStillPushesDiagnostics() async throws {
        guard let override = npmOverride("vscode-css-language-server", "--stdio") else { return }
        let root = try makeFolder(["a.css": "a {\n  color: ;\n}\n"])
        var pulling = true
        let found = try await diagnostics(.css, override: override, root: root, file: "a.css") { pulling = $0 }
        #expect(!found.isEmpty, "\(found)")
        #expect(!pulling, "it offers pull too, but pushes, so it isn't asked")
    }

    /// ruby-lsp only answers `textDocument/diagnostic`: this is the pull path.
    @Test func rubyLSPReportsASyntaxErrorByPull() async throws {
        guard let path = Self.env["ATHENA_LSP_TEST_RUBY_LSP"],
              FileManager.default.isExecutableFile(atPath: path) else { return }
        let root = try makeFolder(["app.rb": "def greet(name\n  puts name\n"])
        var pulling = false
        let found = try await diagnostics(
            .ruby, override: LanguageServerOverride(path: path, arguments: ""), root: root, file: "app.rb") { pulling = $0 }
        #expect(found.contains { $0.severity == .error }, "\(found)")
        #expect(pulling)
    }

    /// astro-ls refuses to start without `typescript.tsdk`; the project's
    /// own TypeScript is found and passed.
    @Test func astroStartsWithTheProjectsTypeScript() async throws {
        guard let override = npmOverride("astro-ls", "--stdio"), let modules else { return }
        let root = try makeFolder(["src/pages/index.astro": "---\nconst title = 'Hi'\n---\n<h1>{title}</h1>\n"])
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("node_modules/typescript"),
            withDestinationURL: modules.appendingPathComponent("typescript"))

        let manager = LSPManager()
        await manager.setServerOverrides([.astro: override])
        try await manager.startServer(for: .astro, workspaceURL: root)
        let url = root.appendingPathComponent("src/pages/index.astro")
        await manager.didOpen(fileURL: url, content: try String(contentsOf: url, encoding: .utf8))
        // The first requests can land before the TypeScript project loads.
        var hover: String?
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(60)
        while hover?.contains("title") != true, clock.now < deadline {
            hover = try await manager.hover(fileURL: url, line: 3, character: 6)
            if hover?.contains("title") != true { try await clock.sleep(until: clock.now + .milliseconds(500)) }
        }
        await manager.stopAllServers()
        #expect(hover?.contains("title") == true, "\(hover ?? "nil")")
    }

    @Test func otherServersAnswerInitialize() async throws {
        var cases: [(Language, LanguageServerOverride, [String: String])] = []
        if let o = npmOverride("bash-language-server", "start") { cases.append((.shell, o, ["a.sh": "echo hi\n"])) }
        if let o = npmOverride("graphql-lsp", "server -m stream") { cases.append((.graphql, o, ["a.graphql": "type Q { a: Int }\n"])) }
        if let o = npmOverride("sql-language-server", "up --method stdio") { cases.append((.sql, o, ["a.sql": "SELECT 1;\n"])) }
        // Servers Athena had before: still start with workspaceFolders and
        // the workspace as their working folder.
        if let o = npmOverride("vscode-html-language-server", "--stdio") { cases.append((.html, o, ["a.html": "<p>hi</p>\n"])) }
        if let o = npmOverride("vscode-json-language-server", "--stdio") { cases.append((.json, o, ["a.json": "{}\n"])) }
        if let o = npmOverride("yaml-language-server", "--stdio") { cases.append((.yaml, o, ["a.yaml": "a: 1\n"])) }
        if let taplo = Self.env["ATHENA_LSP_TEST_TAPLO"] {
            cases.append((.toml, LanguageServerOverride(path: taplo, arguments: "lsp stdio"), ["a.toml": "a = 1\n"]))
        }
        if FileManager.default.isExecutableFile(atPath: "/usr/bin/clangd") {
            cases.append((.c, LanguageServerOverride(path: "/usr/bin/clangd", arguments: ""), ["a.c": "int main(void) { return 0; }\n"]))
        }
        for (language, override, files) in cases {
            let root = try makeFolder(files)
            let manager = LSPManager()
            await manager.setServerOverrides([language: override])
            await #expect(throws: Never.self, "\(language)") {
                try await manager.startServer(for: language, workspaceURL: root)
            }
            #expect(await manager.hasServer(for: language), "\(language)")
            await manager.stopAllServers()
        }
    }
}
