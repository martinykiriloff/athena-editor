// ProjectLintTests.swift
// Athena — Python and Rust linters and whole-project runs: tool discovery,
// the parsers (on output captured from ruff 0.17, pyright 1.1.414 and
// cargo), and the real tools when installed.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

private func makeFolder(_ files: [String: String]) throws -> URL {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("athena-lint-\(UUID().uuidString)").resolvingSymlinksInPath()
    for (path, text) in files {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    return root
}

// MARK: - Parsers

@Suite("Lint parsers: ruff, pyright, cargo")
struct ProjectLintParserTests {

    @Test func ruff() {
        let json = """
        [{"cell":null,"code":"F401","end_location":{"column":10,"row":1},"filename":"/w/pkg/mod.py","fix":null,
          "location":{"column":8,"row":1},"message":"`os` imported but unused","name":"unused-import","noqa_row":1,
          "severity":"error","url":"https://docs.astral.sh/ruff/rules/unused-import"},
         {"cell":null,"code":"F821","end_location":{"column":15,"row":6},"filename":"/w/pkg/mod.py","fix":null,
          "location":{"column":1,"row":6},"message":"Undefined name `undefined_name`","name":"undefined-name",
          "noqa_row":6,"url":"https://docs.astral.sh/ruff/rules/undefined-name"}]
        """
        let found = LintOutputParser.parseRuffJSON(Data(json.utf8))
        #expect(found == [
            Diagnostic(fileURL: URL(fileURLWithPath: "/w/pkg/mod.py"), line: 1, column: 8,
                       message: "F401 `os` imported but unused", severity: .error, source: "ruff"),
            Diagnostic(fileURL: URL(fileURLWithPath: "/w/pkg/mod.py"), line: 6, column: 1,
                       message: "F821 Undefined name `undefined_name`", severity: .error, source: "ruff"),
        ])
        #expect(LintOutputParser.parseRuffJSON(Data("[]".utf8)).isEmpty)
        #expect(LintOutputParser.parseRuffJSON(Data("not json".utf8)).isEmpty)
    }

    @Test func pyrightAfterTheWrappersLine() throws {
        let output = """
         * Install prebuilt node (26.14.0) ..... done.
        {
            "version": "1.1.414",
            "generalDiagnostics": [
                {"file": "/w/pkg/mod.py", "severity": "error",
                 "message": "Type \\"int\\" is not assignable to return type \\"str\\"\\n  \\"int\\" is not assignable to \\"str\\"",
                 "range": {"start": {"line": 3, "character": 11}, "end": {"line": 3, "character": 12}},
                 "rule": "reportReturnType"},
                {"file": "/w/pkg/mod.py", "severity": "warning", "message": "Expression value is unused",
                 "range": {"start": {"line": 5, "character": 0}, "end": {"line": 5, "character": 14}},
                 "rule": "reportUnusedExpression"}
            ],
            "summary": {"filesAnalyzed": 1, "errorCount": 1, "warningCount": 1}
        }
        """
        let found = try #require(LintOutputParser.parsePyrightJSON(output))
        #expect(found == [
            Diagnostic(fileURL: URL(fileURLWithPath: "/w/pkg/mod.py"), line: 4, column: 12,
                       message: "Type \"int\" is not assignable to return type \"str\" (reportReturnType)",
                       severity: .error, source: "pyright"),
            Diagnostic(fileURL: URL(fileURLWithPath: "/w/pkg/mod.py"), line: 6, column: 1,
                       message: "Expression value is unused (reportUnusedExpression)", severity: .warning, source: "pyright"),
        ])
        #expect(LintOutputParser.parsePyrightJSON("{\"generalDiagnostics\": []}") == [])
        #expect(LintOutputParser.parsePyrightJSON("pyright: command failed") == nil)
    }

    @Test func cargoSingleCrateAndWorkspaceMember() throws {
        let root = try makeFolder([
            "Cargo.toml": "[workspace]\n", "src/main.rs": "fn main() {}\n", "crates/app/src/lib.rs": "\n",
            "crates/app/Cargo.toml": "[package]\n",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let output = """
        {"reason":"compiler-message","manifest_path":"\(root.path)/Cargo.toml","message":{"level":"error","message":"cannot find value `missing` in this scope","code":{"code":"E0425","explanation":"…"},"spans":[{"file_name":"src/main.rs","line_start":3,"column_start":20,"is_primary":true}]}}
        {"reason":"compiler-message","manifest_path":"\(root.path)/crates/app/Cargo.toml","message":{"level":"warning","message":"unused variable: `x`","code":null,"spans":[{"file_name":"crates/app/src/lib.rs","line_start":2,"column_start":9,"is_primary":true}]}}
        {"reason":"compiler-message","manifest_path":"\(root.path)/crates/app/Cargo.toml","message":{"level":"warning","message":"member-relative path","code":null,"spans":[{"file_name":"src/lib.rs","line_start":1,"column_start":1,"is_primary":true}]}}
        {"reason":"compiler-message","message":{"level":"failure-note","message":"For more information about this error, try `rustc --explain E0425`.","code":null,"spans":[]}}
        {"reason":"build-finished","success":false}
        not json
        """
        let found = LintOutputParser.parseCargoJSON(output, root: root)
        #expect(found.map(\.fileURL.path) == [
            root.appendingPathComponent("src/main.rs").path,
            root.appendingPathComponent("crates/app/src/lib.rs").path,
            root.appendingPathComponent("crates/app/src/lib.rs").path,
        ])
        #expect(found[0].message == "E0425: cannot find value `missing` in this scope")
        #expect(found[0].severity == .error && found[0].line == 3 && found[0].column == 20)
        #expect(found[1].severity == .warning && found[1].message == "unused variable: `x`")
    }
}

// MARK: - Discovery

@Suite("Lint tool discovery")
struct LintDiscoveryTests {

    @Test func toolsOnlyRunInTheirKindOfProject() throws {
        let plain = try makeFolder(["notes.txt": "x"])
        defer { try? FileManager.default.removeItem(at: plain) }
        let bin = try makeFolder(["ruff": "#!/bin/sh\n", "cargo": "#!/bin/sh\n", "pyright": "#!/bin/sh\n"])
        defer { try? FileManager.default.removeItem(at: bin) }
        for name in ["ruff", "cargo", "pyright"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent(name).path)
        }
        let service = LintService()
        for tool in LintTool.allCases {
            #expect(service.binary(for: tool, root: plain, toolFolders: [bin.path]) == nil, "\(tool) in a plain folder")
        }

        let python = try makeFolder(["pyproject.toml": "[project]\n"])
        defer { try? FileManager.default.removeItem(at: python) }
        #expect(service.binary(for: .ruff, root: python, toolFolders: [bin.path])?.path == bin.appendingPathComponent("ruff").path)
        #expect(service.binary(for: .pyright, root: python, toolFolders: [bin.path]) != nil)
        #expect(service.binary(for: .cargo, root: python, toolFolders: [bin.path]) == nil)

        let rust = try makeFolder(["Cargo.toml": "[package]\n"])
        defer { try? FileManager.default.removeItem(at: rust) }
        #expect(service.binary(for: .cargo, root: rust, toolFolders: [bin.path]) != nil)
        #expect(service.binary(for: .ruff, root: rust, toolFolders: [bin.path]) == nil)
    }

    @Test func theProjectsVirtualenvComesFirst() throws {
        let project = try makeFolder(["pyproject.toml": "", ".venv/bin/ruff": "#!/bin/sh\n"])
        defer { try? FileManager.default.removeItem(at: project) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: project.appendingPathComponent(".venv/bin/ruff").path)
        let bin = try makeFolder(["ruff": "#!/bin/sh\n"])
        defer { try? FileManager.default.removeItem(at: bin) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("ruff").path)
        #expect(LintService().binary(for: .ruff, root: project, toolFolders: [bin.path])?.path
                == project.appendingPathComponent(".venv/bin/ruff").path)
    }

    @Test func fileTypes() {
        #expect(LintTool.ruff.extensions.contains("py") && LintTool.ruff.isPerFile)
        #expect(LintTool.pyright.extensions.contains("py") && !LintTool.pyright.isPerFile)
        #expect(LintTool.cargo.extensions == ["rs"] && !LintTool.cargo.isPerFile)
        #expect(LintTool.eslint.isPerFile && !LintTool.tsc.isPerFile)
    }

    @MainActor
    @Test func toolsOnSaveFollowTheSettings() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lint-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let state = AppState(settingsService: SettingsService(directory: dir))
        let c = state.diagnosticsCenter
        c.eslintOnSave = true; c.biomeOnSave = false; c.tscOnSave = false
        c.ruffOnSave = true; c.pyrightOnSave = false; c.cargoOnSave = false
        #expect(state.toolsOnSave(for: URL(fileURLWithPath: "/w/a.ts")) == [.eslint])
        #expect(state.toolsOnSave(for: URL(fileURLWithPath: "/w/a.py")) == [.ruff])
        #expect(state.toolsOnSave(for: URL(fileURLWithPath: "/w/a.rs")).isEmpty)
        c.pyrightOnSave = true; c.cargoOnSave = true
        #expect(state.toolsOnSave(for: URL(fileURLWithPath: "/w/a.py")) == [.ruff, .pyright])
        #expect(state.toolsOnSave(for: URL(fileURLWithPath: "/w/a.rs")) == [.cargo])
        #expect(state.toolsOnSave(for: URL(fileURLWithPath: "/w/a.md")).isEmpty)
    }
}

// MARK: - Real tools

/// The real tools, when this Mac has them: cargo from the usual places;
/// ruff and pyright from `ATHENA_LINT_TEST_VENV` (a virtualenv's folder),
/// linked in as the project's `.venv`.
@Suite("Project lint (real tools)", .serialized)
struct ProjectLintLiveTests {

    private var venv: URL? {
        ProcessInfo.processInfo.environment["ATHENA_LINT_TEST_VENV"].map { URL(fileURLWithPath: $0) }
    }

    private func pythonProject() throws -> URL? {
        guard let venv, FileManager.default.isExecutableFile(atPath: venv.appendingPathComponent("bin/ruff").path) else { return nil }
        let root = try makeFolder([
            "pyproject.toml": "[project]\nname = \"t\"\nversion = \"0\"\n",
            "pkg/mod.py": "import os\n\ndef f(x: int) -> str:\n    return x\n\nundefined_name\n",
        ])
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent(".venv"), withDestinationURL: venv)
        return root
    }

    @Test func ruffOnAFileAndTheProject() async throws {
        guard let root = try pythonProject() else { return }
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("pkg/mod.py")
        let one = try #require(try await LintService().lint(tool: .ruff, file: file, root: root))
        #expect(one.contains { $0.message.hasPrefix("F401") && $0.line == 1 })
        #expect(one.contains { $0.message.hasPrefix("F821") && $0.line == 6 })
        #expect(one.allSatisfy { $0.fileURL.resolvingSymlinksInPath().path == file.resolvingSymlinksInPath().path })
        let all = try #require(try await LintService().lint(tool: .ruff, file: nil, root: root))
        #expect(all.count == one.count)
    }

    @Test func pyrightOnTheProject() async throws {
        guard let root = try pythonProject(),
              FileManager.default.isExecutableFile(atPath: root.appendingPathComponent(".venv/bin/pyright").path) else { return }
        defer { try? FileManager.default.removeItem(at: root) }
        let found = try #require(try await LintService().lint(tool: .pyright, file: nil, root: root))
        #expect(found.contains { $0.line == 4 && $0.message.contains("reportReturnType") && $0.severity == .error })
        #expect(found.contains { $0.line == 6 && $0.message.contains("is not defined") })
    }

    @Test func cargoCheckOnACrate() async throws {
        let root = try makeFolder([
            "Cargo.toml": "[package]\nname = \"t\"\nversion = \"0.1.0\"\nedition = \"2021\"\n",
            "src/main.rs": "fn main() {\n    let unused = 1;\n    println!(\"{}\", missing);\n}\n",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        guard LintService().binary(for: .cargo, root: root) != nil else { return }
        let found = try #require(try await LintService().lint(tool: .cargo, file: nil, root: root))
        let error = try #require(found.first { $0.severity == .error })
        #expect(error.message.hasPrefix("E0425"))
        #expect(error.line == 3 && error.column == 20)
        #expect(error.fileURL.path == root.appendingPathComponent("src/main.rs").path)
    }
}
