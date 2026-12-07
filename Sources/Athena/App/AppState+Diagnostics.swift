// AppState+Diagnostics.swift
// Athena — external diagnostic feeds (ESLint, Biome, tsc, ruff, pyright, cargo, task problem matchers), run-on-save, npm audit.
// Swift 6, strict concurrency.

import Foundation

// MARK: - DiagnosticsCenter

/// State for diagnostics that don't come from an LSP server. Each feed (keyed
/// "eslint", "biome", "tsc", "task:<label>") owns its own dictionary, so an
/// LSP `publishDiagnostics` (which replaces `AppState.diagnostics[url]`) can
/// never overwrite them; `AppState.allDiagnostics(for:)` merges at read time.
@Observable @MainActor
final class DiagnosticsCenter {
    var feeds: [String: [URL: [Diagnostic]]] = [:]
    var eslintOnSave = true
    var biomeOnSave = true
    var tscOnSave = false
    var fixOnSave = false
    var tscReportUnused = false
    var ruffOnSave = true
    var pyrightOnSave = false
    var cargoOnSave = false
    var isRunning = false
    @ObservationIgnored let service = LintService()
    @ObservationIgnored var debounce: Task<Void, Never>?
    @ObservationIgnored var pending: Set<URL> = []

    func clearAll() {
        feeds = [:]
        pending = []
        debounce?.cancel()
    }
}

// MARK: - AppState

@MainActor
extension AppState {

    static let lintableExtensions: Set<String> = ["js", "jsx", "ts", "tsx", "mjs", "cjs", "mts", "cts"]

    // MARK: - Merging

    /// LSP diagnostics for `url` plus every external feed's.
    func allDiagnostics(for url: URL) -> [Diagnostic] {
        var list = diagnostics[url] ?? []
        for feed in diagnosticsCenter.feeds.values { list += feed[url] ?? [] }
        return list
    }

    /// Every file's diagnostics, LSP and external feeds merged.
    var mergedDiagnostics: [URL: [Diagnostic]] {
        var merged = diagnostics
        for feed in diagnosticsCenter.feeds.values {
            for (url, list) in feed where !list.isEmpty { merged[url, default: []] += list }
        }
        return merged
    }

    // MARK: - Settings

    func loadDiagnosticsSettings() async {
        let c = diagnosticsCenter
        c.eslintOnSave = await settingsService.value(for: "lintEslintOnSave", default: true)
        c.biomeOnSave = await settingsService.value(for: "lintBiomeOnSave", default: true)
        c.tscOnSave = await settingsService.value(for: "lintTscOnSave", default: false)
        c.fixOnSave = await settingsService.value(for: "lintFixOnSave", default: false)
        c.tscReportUnused = await settingsService.value(for: "lintTscUnused", default: false)
        c.ruffOnSave = await settingsService.value(for: "lintRuffOnSave", default: true)
        c.pyrightOnSave = await settingsService.value(for: "lintPyrightOnSave", default: false)
        c.cargoOnSave = await settingsService.value(for: "lintCargoOnSave", default: false)
    }

    // MARK: - Task problems

    /// Replaces the problems a task reported (an empty list clears them).
    func setTaskDiagnostics(label: String, _ list: [Diagnostic]) {
        var byFile: [URL: [Diagnostic]] = [:]
        for var d in list {
            d.source = "task: \(label)"
            byFile[d.fileURL, default: []].append(d)
        }
        diagnosticsCenter.feeds["task:\(label)"] = byFile
    }

    // MARK: - Run on save

    /// The tools run when `url` is saved: per-file ones on that file, and
    /// the project-wide ones (tsc, pyright, cargo) for their file types.
    func toolsOnSave(for url: URL) -> [LintTool] {
        let c = diagnosticsCenter
        let ext = url.pathExtension.lowercased()
        let enabled: [LintTool: Bool] = [
            .eslint: c.eslintOnSave, .biome: c.biomeOnSave, .tsc: c.tscOnSave,
            .ruff: c.ruffOnSave, .pyright: c.pyrightOnSave, .cargo: c.cargoOnSave,
        ]
        return LintTool.allCases.filter { enabled[$0] == true && $0.extensions.contains(ext) }
    }

    /// Called after a save. Debounced (the burst of auto-saves while typing
    /// would otherwise spawn a linter per keystroke pause).
    func scheduleDiagnostics(forSaved url: URL) {
        guard let root = workspace?.rootURL, !toolsOnSave(for: url).isEmpty else { return }
        let c = diagnosticsCenter
        c.pending.insert(url)
        c.debounce?.cancel()
        c.debounce = Task { [weak self] in
            let clock = ContinuousClock()
            try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(700)))
            guard !Task.isCancelled, let self else { return }
            let files = Array(c.pending)
            c.pending = []
            await self.runLintersOnSave(files: files, root: root)
        }
    }

    /// "Run Diagnostics": every linter the project has, over the whole
    /// project — ESLint, Biome, tsc, ruff, pyright, cargo check.
    func runWorkspaceDiagnostics() async {
        guard let root = workspace?.rootURL else { statusMessage = "Open a folder first."; return }
        let c = diagnosticsCenter
        let tools = LintTool.allCases.filter { c.service.binary(for: $0, root: root) != nil }
        guard !tools.isEmpty else {
            statusMessage = "No linters found in this project (ESLint, Biome, tsc, ruff, pyright, cargo)."
            return
        }
        statusMessage = "Running diagnostics: " + tools.map(\.rawValue).joined(separator: ", ") + "…"
        c.isRunning = true
        defer { c.isRunning = false }
        var counts: [String] = []
        for tool in tools {
            if let found = await runProjectLinter(tool, root: root) { counts.append("\(tool.rawValue) \(found)") }
        }
        statusMessage = "Diagnostics finished: " + counts.joined(separator: ", ")
    }

    private func runLintersOnSave(files: [URL], root: URL) async {
        let c = diagnosticsCenter
        let service = c.service
        c.isRunning = true
        defer { c.isRunning = false }

        var projectTools: [LintTool] = []
        for file in files {
            for tool in toolsOnSave(for: file) {
                guard tool.isPerFile else {
                    if !projectTools.contains(tool) { projectTools.append(tool) }
                    continue
                }
                if c.fixOnSave {
                    // The tab reloads from disk through the file watcher when it is clean.
                    _ = await service.fix(tool: tool, file: file, root: root)
                }
                do {
                    if let found = try await service.lint(tool: tool, file: file, root: root) {
                        var feed = c.feeds[tool.rawValue] ?? [:]
                        feed[file] = found.filter { $0.fileURL.standardizedFileURL == file.standardizedFileURL }
                        c.feeds[tool.rawValue] = feed
                    }
                } catch {
                    scriptOutput += "[\(tool.rawValue)] \(error.localizedDescription)\n"
                }
            }
        }
        for tool in projectTools {
            _ = await runProjectLinter(tool, root: root)
        }
    }

    /// Runs `tool` over the whole project and replaces its feed. Returns
    /// how many problems it found, or nil when it didn't run.
    @discardableResult
    private func runProjectLinter(_ tool: LintTool, root: URL) async -> Int? {
        let c = diagnosticsCenter
        do {
            guard let found = try await c.service.lint(tool: tool, file: nil, root: root,
                                                       reportUnused: c.tscReportUnused) else { return nil }
            var byFile: [URL: [Diagnostic]] = [:]
            for d in found { byFile[d.fileURL.standardizedFileURL, default: []].append(d) }
            c.feeds[tool.rawValue] = byFile
            return found.count
        } catch {
            scriptOutput += "[\(tool.rawValue)] \(error.localizedDescription)\n"
            return nil
        }
    }

    // MARK: - npm audit

    /// Runs `npm audit --json` and prints the vulnerabilities in the Output panel.
    func runNPMAudit() async {
        guard let root = workspace?.rootURL else { statusMessage = "Open a folder first."; return }
        showBottomPanel = true
        activeBottomPanel = .output
        statusMessage = "Running npm audit…"
        scriptOutput += "\n> npm audit\n"
        do {
            let report = try await diagnosticsCenter.service.audit(root: root)
            scriptOutput += NPMAuditParser.render(report)
            statusMessage = report.vulnerabilities.isEmpty ? "npm audit: clean" : "npm audit: \(report.vulnerabilities.count) vulnerable packages"
        } catch {
            scriptOutput += "\(error.localizedDescription)\n"
            statusMessage = "npm audit failed"
        }
    }
}
