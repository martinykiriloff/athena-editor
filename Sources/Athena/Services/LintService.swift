// LintService.swift
// Athena — runs the workspace's own ESLint / Biome / tsc and `npm audit`; parses their output.
// Swift 6, strict concurrency.

import Foundation

enum LintError: Error, LocalizedError {
    case failed(String)
    var errorDescription: String? {
        switch self { case .failed(let m): return m }
    }
}

// MARK: - LintService

actor LintService {

    // MARK: - Availability

    /// Where installed command-line tools live, after the project's own.
    static let toolFolders: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.cargo/bin"]
    }()

    /// The binary for `tool` in this project, or nil when it isn't there or
    /// the project isn't one it checks. The JavaScript tools are only the
    /// project-local ones, as `PrettierService` resolves Prettier — never a
    /// global install; tsc also needs a tsconfig.json. ruff and pyright come
    /// from the project's virtualenv first, then an installed one, in a
    /// Python project; cargo needs a Cargo.toml.
    nonisolated func binary(for tool: LintTool, root: URL, toolFolders: [String] = LintService.toolFolders) -> URL? {
        let fm = FileManager.default
        func has(_ name: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(name).path) }
        func first(_ paths: [String]) -> URL? {
            paths.lazy.map { URL(fileURLWithPath: $0) }.first { fm.isExecutableFile(atPath: $0.path) }
        }
        let local = root.appendingPathComponent("node_modules/.bin/\(tool.rawValue)").path
        let venvs = [".venv/bin", "venv/bin", "env/bin"].map { root.appendingPathComponent($0).path }
        switch tool {
        case .eslint, .biome:
            return first([local])
        case .tsc:
            return has("tsconfig.json") ? first([local]) : nil
        case .ruff:
            guard Self.isPythonProject(root) else { return nil }
            return first(venvs.map { "\($0)/ruff" } + toolFolders.map { "\($0)/ruff" })
        case .pyright:
            guard Self.isPythonProject(root) else { return nil }
            return first([local] + venvs.map { "\($0)/pyright" } + toolFolders.map { "\($0)/pyright" })
        case .cargo:
            guard has("Cargo.toml") else { return nil }
            return first(toolFolders.map { "\($0)/cargo" })
        }
    }

    /// A folder with Python project files at its top.
    nonisolated static func isPythonProject(_ root: URL) -> Bool {
        ["pyproject.toml", "setup.py", "setup.cfg", "requirements.txt", "ruff.toml", ".ruff.toml", "pyrightconfig.json", "Pipfile"]
            .contains { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
    }

    // MARK: - Linting

    /// Diagnostics for `file`, or for the whole project when `file` is nil
    /// (tsc, pyright and cargo always check the whole project). `nil` when
    /// the tool isn't installed or the project isn't one it checks.
    func lint(tool: LintTool, file: URL?, root: URL, reportUnused: Bool = false) async throws -> [Diagnostic]? {
        guard let exe = binary(for: tool, root: root) else { return nil }
        let target = file?.path ?? "."
        switch tool {
        case .eslint:
            let r = try await ProcessCapture.run(executable: exe, arguments: ["-f", "json", target], cwd: root)
            guard r.status <= 1 else { throw LintError.failed("eslint: " + firstLine(r.stderr)) }
            return LintOutputParser.parseESLintJSON(Data(r.stdout.utf8))
        case .biome:
            let r = try await ProcessCapture.run(executable: exe,
                                                 arguments: ["check", "--reporter=github", target], cwd: root)
            return LintOutputParser.parseBiomeGitHub(r.stdout, directory: root)
        case .ruff:
            let r = try await ProcessCapture.run(executable: exe, arguments: ["check", "--output-format", "json", target], cwd: root)
            guard r.status <= 1 else { throw LintError.failed("ruff: " + firstLine(r.stderr.isEmpty ? r.stdout : r.stderr)) }
            return LintOutputParser.parseRuffJSON(Data(r.stdout.utf8))
        case .pyright:
            let r = try await ProcessCapture.run(executable: exe, arguments: ["--outputjson"], cwd: root)
            guard let found = LintOutputParser.parsePyrightJSON(r.stdout) else {
                throw LintError.failed("pyright: " + firstLine(r.stderr.isEmpty ? r.stdout : r.stderr))
            }
            return found
        case .cargo:
            let r = try await ProcessCapture.run(executable: exe, arguments: ["check", "--message-format=json", "--quiet"], cwd: root)
            let found = LintOutputParser.parseCargoJSON(r.stdout, root: root)
            // 101 is cargo's "the build failed" — the errors are in the JSON.
            guard r.status == 0 || r.status == 101 else {
                throw LintError.failed("cargo: " + firstLine(r.stderr.isEmpty ? r.stdout : r.stderr))
            }
            return found
        case .tsc:
            var args = ["--noEmit", "--pretty", "false"]
            if reportUnused { args.append("--noUnusedLocals") }
            let r = try await ProcessCapture.run(executable: exe, arguments: args, cwd: root)
            return LintOutputParser.parseTSC(r.stdout, directory: root)
        }
    }

    /// `eslint --fix` / `biome check --write` on one file. Returns false if
    /// the tool is missing or failed to run.
    func fix(tool: LintTool, file: URL, root: URL) async -> Bool {
        guard let exe = binary(for: tool, root: root) else { return false }
        let args: [String]
        switch tool {
        case .eslint: args = ["--fix", file.path]
        case .biome: args = ["check", "--write", file.path]
        case .ruff: args = ["check", "--fix", file.path]
        case .tsc, .pyright, .cargo: return false
        }
        return (try? await ProcessCapture.run(executable: exe, arguments: args, cwd: root)) != nil
    }

    // MARK: - npm audit

    func audit(root: URL) async throws -> AuditReport {
        let r = try await ProcessCapture.runLoginShell("npm audit --json", cwd: root)
        // npm exits non-zero when vulnerabilities exist; the JSON is still on stdout.
        guard let report = NPMAuditParser.parse(Data(r.stdout.utf8)) else {
            throw LintError.failed("npm audit: " + firstLine(r.stderr.isEmpty ? r.stdout : r.stderr))
        }
        return report
    }

    private func firstLine(_ s: String) -> String {
        s.split(separator: "\n").first.map(String.init) ?? "no output"
    }
}

// MARK: - LintOutputParser

enum LintOutputParser {

    /// `eslint -f json`: `[{ filePath, messages: [{ ruleId, severity, message, line, column }] }]`.
    static func parseESLintJSON(_ data: Data) -> [Diagnostic] {
        guard let files = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var out: [Diagnostic] = []
        for file in files {
            guard let path = file["filePath"] as? String else { continue }
            for m in file["messages"] as? [[String: Any]] ?? [] {
                guard var message = m["message"] as? String else { continue }
                if message.hasPrefix("File ignored") { continue }
                if let rule = m["ruleId"] as? String { message += " (\(rule))" }
                out.append(Diagnostic(
                    fileURL: URL(fileURLWithPath: path),
                    line: max(1, m["line"] as? Int ?? 1), column: max(1, m["column"] as? Int ?? 1),
                    message: message,
                    severity: (m["severity"] as? Int) == 2 ? .error : .warning,
                    source: "eslint"))
            }
        }
        return out
    }

    /// Biome's `--reporter=github`: `::error title=lint/x,file=a.ts,line=1,endLine=1,col=7,endColumn=8::message`.
    static func parseBiomeGitHub(_ output: String, directory: URL) -> [Diagnostic] {
        guard let line = try? NSRegularExpression(pattern: #"^::(error|warning|notice) (.*?)::(.*)$"#),
              let prop = try? NSRegularExpression(pattern: #"(\w+)=([^,]*)"#) else { return [] }
        var out: [Diagnostic] = []
        for raw in output.split(separator: "\n") {
            let text = String(raw)
            guard let m = line.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let level = Range(m.range(at: 1), in: text), let props = Range(m.range(at: 2), in: text),
                  let msg = Range(m.range(at: 3), in: text) else { continue }
            var dict: [String: String] = [:]
            let p = String(text[props])
            for pm in prop.matches(in: p, range: NSRange(p.startIndex..., in: p)) {
                if let k = Range(pm.range(at: 1), in: p), let v = Range(pm.range(at: 2), in: p) {
                    dict[String(p[k])] = String(p[v])
                }
            }
            guard let file = dict["file"] else { continue }
            let url = file.hasPrefix("/") ? URL(fileURLWithPath: file)
                                          : directory.appendingPathComponent(file).standardizedFileURL
            var message = String(text[msg])
            if let title = dict["title"] { message += " (\(title))" }
            out.append(Diagnostic(
                fileURL: url, line: Int(dict["line"] ?? "") ?? 1, column: Int(dict["col"] ?? "") ?? 1,
                message: message,
                severity: text[level] == "error" ? .error : (text[level] == "warning" ? .warning : .information),
                source: "biome"))
        }
        return out
    }

    /// `tsc --pretty false`: `src/a.ts(12,5): error TS2322: message`.
    /// `ruff check --output-format json`: an array of findings with 1-based
    /// rows and columns.
    static func parseRuffJSON(_ data: Data) -> [Diagnostic] {
        guard let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let file = item["filename"] as? String,
                  let location = item["location"] as? [String: Any],
                  let row = location["row"] as? Int, let column = location["column"] as? Int,
                  let message = item["message"] as? String else { return nil }
            let code = (item["code"] as? String).map { "\($0) " } ?? ""
            let severity: DiagnosticSeverity = (item["severity"] as? String) == "warning" ? .warning : .error
            return Diagnostic(fileURL: URL(fileURLWithPath: file), line: row, column: column,
                              message: code + message, severity: severity, source: "ruff")
        }
    }

    /// `pyright --outputjson`: 0-based positions. The pip wrapper can print
    /// a line before the JSON, so parsing starts at the first `{` line.
    /// Nil when there's no JSON report.
    static func parsePyrightJSON(_ output: String) -> [Diagnostic]? {
        guard let start = output.range(of: "\n{") .map({ output.index(after: $0.lowerBound) })
                ?? (output.hasPrefix("{") ? output.startIndex : nil),
              let report = try? JSONSerialization.jsonObject(with: Data(output[start...].utf8)) as? [String: Any],
              let items = report["generalDiagnostics"] as? [[String: Any]] else { return nil }
        return items.compactMap { item in
            guard let file = item["file"] as? String, let message = item["message"] as? String,
                  let range = item["range"] as? [String: Any], let begin = range["start"] as? [String: Any],
                  let line = begin["line"] as? Int, let character = begin["character"] as? Int else { return nil }
            let severity: DiagnosticSeverity
            switch item["severity"] as? String {
            case "warning": severity = .warning
            case "information": severity = .information
            default: severity = .error
            }
            let rule = (item["rule"] as? String).map { " (\($0))" } ?? ""
            let firstLine = message.split(separator: "\n").first.map(String.init) ?? message
            return Diagnostic(fileURL: URL(fileURLWithPath: file), line: line + 1, column: character + 1,
                              message: firstLine + rule, severity: severity, source: "pyright")
        }
    }

    /// `cargo check --message-format=json`: one JSON object per line; the
    /// compiler messages' primary spans. Span paths are relative to the
    /// cargo workspace root, which for a member crate isn't the crate's
    /// folder: tried against `root`, then the crate's manifest folder.
    static func parseCargoJSON(_ output: String, root: URL) -> [Diagnostic] {
        var found: [Diagnostic] = []
        for line in output.split(separator: "\n") where line.hasPrefix("{") {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  object["reason"] as? String == "compiler-message",
                  let message = object["message"] as? [String: Any],
                  let level = message["level"] as? String, ["error", "warning"].contains(level),
                  let text = message["message"] as? String,
                  let spans = message["spans"] as? [[String: Any]],
                  let span = spans.first(where: { $0["is_primary"] as? Bool == true }),
                  let fileName = span["file_name"] as? String,
                  let lineNumber = span["line_start"] as? Int,
                  let column = span["column_start"] as? Int else { continue }
            var url = fileName.hasPrefix("/") ? URL(fileURLWithPath: fileName) : root.appendingPathComponent(fileName)
            if !FileManager.default.fileExists(atPath: url.path),
               let manifest = object["manifest_path"] as? String {
                url = URL(fileURLWithPath: manifest).deletingLastPathComponent().appendingPathComponent(fileName)
            }
            let code = (message["code"] as? [String: Any])?["code"] as? String
            found.append(Diagnostic(fileURL: url.standardizedFileURL, line: lineNumber, column: column,
                                    message: (code.map { "\($0): " } ?? "") + text,
                                    severity: level == "warning" ? .warning : .error, source: "cargo"))
        }
        return found
    }

    static func parseTSC(_ output: String, directory: URL) -> [Diagnostic] {
        guard let re = try? NSRegularExpression(
            pattern: #"^(.+?)\((\d+),(\d+)\):\s+(error|warning)\s+(TS\d+):\s+(.*)$"#,
            options: .anchorsMatchLines) else { return [] }
        return re.matches(in: output, range: NSRange(output.startIndex..., in: output)).compactMap { m in
            func g(_ i: Int) -> String { Range(m.range(at: i), in: output).map { String(output[$0]) } ?? "" }
            guard let line = Int(g(2)), let col = Int(g(3)) else { return nil }
            let path = g(1)
            let url = path.hasPrefix("/") ? URL(fileURLWithPath: path)
                                          : directory.appendingPathComponent(path).standardizedFileURL
            return Diagnostic(fileURL: url, line: line, column: col, message: "\(g(6)) (\(g(5)))",
                              severity: g(4) == "warning" ? .warning : .error, source: "tsc")
        }
    }
}

// MARK: - NPMAuditParser

enum NPMAuditParser {

    private static let severityOrder = ["critical", "high", "moderate", "low", "info"]

    /// `npm audit --json`, npm 7+ (`vulnerabilities`) or npm 6 (`advisories`). `nil` if not an audit report.
    static func parse(_ data: Data) -> AuditReport? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var vulns: [AuditVulnerability] = []

        if let map = root["vulnerabilities"] as? [String: [String: Any]] {
            for (name, v) in map {
                var title = ""
                var url: String?
                for via in v["via"] as? [Any] ?? [] {
                    if let d = via as? [String: Any] {
                        title = (d["title"] as? String) ?? title
                        url = (d["url"] as? String) ?? url
                    } else if let s = via as? String, title.isEmpty {
                        title = "via \(s)"
                    }
                }
                let fix = v["fixAvailable"]
                vulns.append(AuditVulnerability(
                    name: (v["name"] as? String) ?? name, severity: (v["severity"] as? String) ?? "info",
                    title: title, url: url, range: v["range"] as? String,
                    isDirect: (v["isDirect"] as? Bool) ?? false,
                    fixAvailable: (fix as? Bool) ?? (fix is [String: Any])))
            }
        } else if let map = root["advisories"] as? [String: [String: Any]] {
            for (_, a) in map {
                vulns.append(AuditVulnerability(
                    name: (a["module_name"] as? String) ?? "?", severity: (a["severity"] as? String) ?? "info",
                    title: (a["title"] as? String) ?? "", url: a["url"] as? String,
                    range: a["vulnerable_versions"] as? String, isDirect: true, fixAvailable: false))
            }
        } else if root["metadata"] == nil {
            return nil
        }

        vulns.sort {
            let a = severityOrder.firstIndex(of: $0.severity) ?? 99, b = severityOrder.firstIndex(of: $1.severity) ?? 99
            return (a, $0.name) < (b, $1.name)
        }
        var counts: [String: Int] = [:]
        if let meta = (root["metadata"] as? [String: Any])?["vulnerabilities"] as? [String: Any] {
            for s in severityOrder { if let n = meta[s] as? Int, n > 0 { counts[s] = n } }
        } else {
            for v in vulns { counts[v.severity, default: 0] += 1 }
        }
        return AuditReport(vulnerabilities: vulns, counts: counts)
    }

    static func render(_ report: AuditReport) -> String {
        if report.vulnerabilities.isEmpty { return "[npm audit] No vulnerabilities found.\n" }
        var out = "[npm audit] " + severityOrder.compactMap { s in
            report.counts[s].map { "\($0) \(s)" }
        }.joined(separator: ", ") + "\n"
        for v in report.vulnerabilities {
            out += "  [\(v.severity)] \(v.name)\(v.isDirect ? "" : " (transitive)")"
            if let r = v.range { out += " \(r)" }
            out += "\n    \(v.title)"
            if let u = v.url { out += "  \(u)" }
            out += v.fixAvailable ? "  (fix available: npm audit fix)\n" : "\n"
        }
        return out
    }
}
