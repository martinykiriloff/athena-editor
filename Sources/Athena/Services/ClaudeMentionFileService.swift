// ClaudeMentionFileService.swift
// Athena — the files and folders an @-mention offers, listed as the
// extension lists them: ripgrep's file list, honouring .gitignore.
// Swift 6, strict concurrency.

import Foundation

actor ClaudeMentionFileService {

    /// VS Code's default `files.exclude` and `search.exclude`, which the
    /// extension passes to ripgrep as negative globs.
    static let excludeGlobs = ["**/.git", "**/.svn", "**/.hg", "**/CVS", "**/.DS_Store", "**/Thumbs.db",
                               "**/node_modules", "**/bower_components", "**/*.code-search"]

    static func ripgrepArguments(respectGitIgnore: Bool) -> [String] {
        var args = ["--files", "--follow", "--hidden"]
        if !respectGitIgnore { args.append("--no-ignore-vcs") }
        for glob in excludeGlobs { args += ["--glob", "!" + glob] }
        return args
    }

    /// Paths relative to `root`, files then the folders that hold them
    /// ("src/"). Nil when ripgrep is missing or fails, so the caller can fall
    /// back to the file tree.
    func list(root: URL, respectGitIgnore: Bool) async -> [String]? {
        guard let rg = Self.ripgrep() else { return nil }
        let handle = ProcessHandle()
        // The extension gives ripgrep 10 s and keeps what it had by then.
        let timeout = Task {
            let clock = ContinuousClock()
            try? await clock.sleep(until: clock.now + .seconds(10))
            guard !Task.isCancelled else { return }
            handle.terminate()
        }
        defer { timeout.cancel() }
        guard let result = try? await ProcessCapture.run(
            executable: URL(fileURLWithPath: rg),
            arguments: Self.ripgrepArguments(respectGitIgnore: respectGitIgnore),
            cwd: root, handle: handle)
        else { return nil }
        // 1: nothing matched. A timeout still leaves usable lines.
        let files = result.stdout.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        guard result.status == 0 || result.status == 1 || !files.isEmpty else { return nil }
        return Self.withFolders(files)
    }

    /// ripgrep: the system's, else the copy inside the Claude CLI — the
    /// claude binary runs as ripgrep when started under the name "rg" (how
    /// the CLI runs its own searches), so a link named rg is kept beside
    /// Athena's settings. The link points at the CLI's launcher, so CLI
    /// updates carry over.
    static func ripgrep() -> String? {
        if let system = SearchService.rgExecutable() { return system }
        guard let claude = ClaudeAgentService.resolveBinary("claude", extraPaths: ClaudeAgentService.searchPaths) else {
            return nil
        }
        let fm = FileManager.default
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let bin = support.appendingPathComponent("Athena/bin", isDirectory: true)
        let link = bin.appendingPathComponent("rg")
        if (try? fm.destinationOfSymbolicLink(atPath: link.path)) != claude {
            try? fm.createDirectory(at: bin, withIntermediateDirectories: true)
            try? fm.removeItem(at: link)
            guard (try? fm.createSymbolicLink(atPath: link.path, withDestinationPath: claude)) != nil else { return nil }
        }
        return link.path
    }

    /// The files, then every folder above them with a trailing "/".
    static func withFolders(_ files: [String]) -> [String] {
        var folders = Set<String>()
        for file in files {
            var index = file.firstIndex(of: "/")
            while let slash = index {
                folders.insert(String(file[..<slash]))
                index = file[file.index(after: slash)...].firstIndex(of: "/")
            }
        }
        return folders.sorted().map { $0 + "/" } + files
    }

    /// Entries for the menu, path-sorted (what `rankQuickOpenEntries`
    /// expects). Folders are directory nodes named without the "/".
    static func entries(_ paths: [String], root: URL) -> [QuickOpenEntry] {
        paths.map { path in
            let isFolder = path.hasSuffix("/")
            let relative = isFolder ? String(path.dropLast()) : path
            return QuickOpenEntry(file: FileNode(url: root.appendingPathComponent(relative), isDirectory: isFolder),
                                  relativePath: relative)
        }
        .sorted { $0.relativePath < $1.relativePath }
    }

    /// What the menu shows for `query`: with none, the top level (folders
    /// marked "/"); otherwise the best `limit` matches, narrowed to the typed
    /// folder once the query has one ("src/comp" only looks under "src/").
    static func matches(_ entries: [QuickOpenEntry], query: String, limit: Int = 100) -> [QuickOpenEntry] {
        guard !query.isEmpty else {
            return Array(entries.filter { !$0.relativePath.contains("/") }.prefix(limit))
        }
        var pool = entries
        if let slash = query.lastIndex(of: "/"), query.distance(from: query.startIndex, to: slash) > 2 {
            let folder = String(query[..<slash])
            pool = pool.filter { $0.relativePath.hasPrefix(folder) }
        }
        return rankQuickOpenEntries(pool, query: query, limit: limit)
    }
}
