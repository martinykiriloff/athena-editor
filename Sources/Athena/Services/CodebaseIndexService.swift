// CodebaseIndexService.swift
// Athena — keeps the workspace's codebase index (CodebaseIndex) current and
// answers "search by meaning" and @codebase. Everything stays on this Mac;
// only the query goes to Claude for expansion, in AppState.
// Swift 6, strict concurrency.

import Foundation

actor CodebaseIndexService {

    /// Lists the workspace's files as paths relative to the root, or nil
    /// to fall back to walking the folder. `git ls-files` in the app, so
    /// .gitignore is respected.
    typealias Lister = @Sendable (URL) async -> [String]?

    /// Measured: ~2 s and ~30 MB per 2,000 files of web code.
    static let maxFiles = 15_000
    static let maxFileSize = 512 * 1024
    /// Files longer than this per line on average are minified or data.
    static let maxAverageLineLength = 300

    static let skippedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "ico", "icns", "tiff", "heic", "psd", "ai", "sketch", "fig",
        "pdf", "zip", "gz", "tgz", "bz2", "xz", "7z", "rar", "jar", "war", "dmg", "pkg", "iso",
        "mp3", "mp4", "mov", "avi", "wav", "flac", "ogg", "webm", "m4a",
        "woff", "woff2", "ttf", "otf", "eot",
        "so", "dylib", "dll", "exe", "o", "a", "class", "pyc", "wasm", "bin", "dat", "db", "sqlite", "sqlite3",
        "map", "snap", "lock", "car", "nib", "xcassets", "mlmodel",
    ]
    static let skippedFileNames: Set<String> = [
        "package-lock.json", "yarn.lock", "pnpm-lock.yaml", "bun.lockb", "Cargo.lock", "Gemfile.lock",
        "composer.lock", "poetry.lock", "Package.resolved", "go.sum", ".DS_Store",
    ]
    static let skippedFolders: Set<String> = [
        ".git", "node_modules", ".build", "build", "dist", "out", "DerivedData", ".next", ".nuxt",
        "coverage", "vendor", "Pods", ".venv", "venv", "__pycache__", "target", ".gradle", ".idea", ".svelte-kit",
    ]

    private let lister: Lister
    private var index = CodebaseIndex()
    private var root: URL?
    private var refreshTask: Task<Void, Never>?
    private var refreshGeneration = 0

    init(lister: @escaping Lister) {
        self.lister = lister
    }

    // MARK: - Status

    var fileCount: Int { index.fileCount }
    var chunkCount: Int { index.chunkCount }

    /// The most common file extensions indexed, most common first.
    func mainExtensions(limit: Int = 3) -> [String] {
        var counts: [String: Int] = [:]
        for path in index.files.keys {
            let ext = (path as NSString).pathExtension.lowercased()
            if !ext.isEmpty { counts[ext, default: 0] += 1 }
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(limit).map(\.key)
    }

    // MARK: - Refresh

    /// Brings the index up to date with `root`: new and changed files are
    /// (re)indexed, deleted ones dropped. A switch of root starts over.
    /// Concurrent callers share one refresh.
    func refresh(root: URL) async {
        let root = root.standardizedFileURL
        if self.root != root {
            refreshTask?.cancel()
            refreshTask = nil
            refreshGeneration += 1
            index = CodebaseIndex()
            self.root = root
        }
        if let running = refreshTask {
            await running.value
            return
        }
        let generation = refreshGeneration
        let task = Task { await self.performRefresh(root: root, generation: generation) }
        refreshTask = task
        await task.value
        if refreshGeneration == generation { refreshTask = nil }
    }

    private func performRefresh(root: URL, generation: Int) async {
        let listed = await lister(root)
        guard generation == refreshGeneration, !Task.isCancelled else { return }
        let relative = Array((listed ?? Self.walk(root)).prefix(Self.maxFiles))
        var seen = Set<String>()
        let fm = FileManager.default
        for path in relative where Self.isCandidate(path) {
            let absolute = root.appendingPathComponent(path).path
            guard let attributes = try? fm.attributesOfItem(atPath: absolute),
                  (attributes[.type] as? FileAttributeType) == .typeRegular,
                  let size = (attributes[.size] as? NSNumber)?.intValue, size <= Self.maxFileSize,
                  let modified = attributes[.modificationDate] as? Date else { continue }
            seen.insert(absolute)
            if let entry = index.files[absolute], entry.modified == modified, entry.size == size { continue }
            guard let text = Self.readText(atPath: absolute) else {
                index.remove(path: absolute)
                continue
            }
            index.add(path: absolute, text: text, modified: modified, size: size)
        }
        for path in index.files.keys where !seen.contains(path) {
            index.remove(path: path)
        }
    }

    // MARK: - Search

    /// The chunks that best match `query` (with Claude's `expansion` terms,
    /// when there are any), each with its code. Refreshes first.
    func search(_ query: String, expansion: String?, root: URL, limit: Int = 20, perFile: Int = 3) async -> [CodebaseHit] {
        await refresh(root: root)
        let base = root.standardizedFileURL.path
        var texts: [String: [String]] = [:]
        return index.search(query, expansion: expansion, limit: limit, perFile: perFile).compactMap { hit in
            if texts[hit.path] == nil {
                texts[hit.path] = Self.readText(atPath: hit.path)?.components(separatedBy: "\n")
            }
            guard let lines = texts[hit.path], hit.lines.upperBound <= lines.count else { return nil }
            var range = hit.lines
            // Trim blank lines at the ends of the chunk.
            while range.lowerBound < range.upperBound,
                  lines[range.lowerBound - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                range = (range.lowerBound + 1)...range.upperBound
            }
            while range.upperBound > range.lowerBound,
                  lines[range.upperBound - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                range = range.lowerBound...(range.upperBound - 1)
            }
            let relative = hit.path.hasPrefix(base + "/") ? String(hit.path.dropFirst(base.count + 1)) : hit.path
            return CodebaseHit(fileURL: URL(fileURLWithPath: hit.path), relativePath: relative,
                               startLine: range.lowerBound, endLine: range.upperBound, score: hit.score,
                               code: lines[(range.lowerBound - 1)...(range.upperBound - 1)].joined(separator: "\n"))
        }
    }

    // MARK: - Files

    static func isCandidate(_ relativePath: String) -> Bool {
        let components = relativePath.split(separator: "/")
        guard let name = components.last.map(String.init) else { return false }
        if components.dropLast().contains(where: { skippedFolders.contains(String($0)) }) { return false }
        if skippedFileNames.contains(name) { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        if skippedExtensions.contains(ext) { return false }
        if name.hasSuffix(".min.js") || name.hasSuffix(".min.css") { return false }
        return true
    }

    /// UTF-8 text that isn't binary (no NUL in the first 8 KB) or minified.
    static func readText(atPath path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        if data.prefix(8192).contains(0) { return nil }
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lineCount = text.reduce(into: 1) { if $1 == "\n" { $0 += 1 } }
        if text.utf8.count / lineCount > maxAverageLineLength { return nil }
        return text
    }

    /// Relative paths under `root`, skipping hidden and build folders —
    /// used when the folder isn't a git repository.
    static func walk(_ root: URL) -> [String] {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsPackageDescendants]
        ) else { return [] }
        let base = root.standardizedFileURL.path
        var out: [String] = []
        while let url = enumerator.nextObject() as? URL {
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if values?.isDirectory == true {
                if skippedFolders.contains(name) || (name.hasPrefix(".") && name != ".github") {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard values?.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(base + "/") else { continue }
            out.append(String(path.dropFirst(base.count + 1)))
            if out.count >= maxFiles { break }
        }
        return out
    }
}

// MARK: - Git listing

extension CodebaseIndexService {
    /// Tracked and untracked-but-not-ignored files, or nil outside a repo.
    static let gitLister: Lister = { root in
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path),
              let output = try? await GitService().run(
                args: ["ls-files", "-z", "--cached", "--others", "--exclude-standard"], at: root)
        else { return nil }
        return output.split(separator: "\0").map(String.init)
    }
}
