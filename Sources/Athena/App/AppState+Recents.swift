// AppState+Recents.swift
// Athena — recently opened workspaces, for the Welcome screen and
// File ▸ Open Recent.
// Swift 6, strict concurrency.

import Foundation

extension AppState {

    // MARK: - Recent workspaces

    /// Newline-separated folder paths, newest first. Only folders: the
    /// older `athenaRecentPaths` list mixed in every opened file, which soon
    /// pushed the folders out; it is read only to seed this list once.
    nonisolated static let recentWorkspacesKey = "athenaRecentWorkspaces"
    nonisolated static let recentWorkspacesLimit = 12

    nonisolated static func recentWorkspacePaths(in defaults: UserDefaults = .standard) -> [String] {
        if let stored = defaults.string(forKey: recentWorkspacesKey) {
            return stored.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        }
        // First run with this list: seed it from the folders already in the
        // shared recent list, so the Welcome screen isn't empty after updating.
        let seeded = (defaults.string(forKey: "athenaRecentPaths") ?? "")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
            .filter { path in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
            }
        return Array(seeded.prefix(recentWorkspacesLimit))
    }

    nonisolated static func registerRecentWorkspace(_ url: URL, in defaults: UserDefaults = .standard) {
        var paths = recentWorkspacePaths(in: defaults)
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        defaults.set(paths.prefix(recentWorkspacesLimit).joined(separator: "\n"), forKey: recentWorkspacesKey)
    }

    nonisolated static func removeRecentWorkspace(_ path: String, in defaults: UserDefaults = .standard) {
        let paths = recentWorkspacePaths(in: defaults).filter { $0 != path }
        defaults.set(paths.joined(separator: "\n"), forKey: recentWorkspacesKey)
    }

    /// Empties the list (File ▸ Open Recent ▸ Clear Recent). Stored as an
    /// empty string, not removed, so it isn't seeded again.
    nonisolated static func clearRecentWorkspaces(in defaults: UserDefaults = .standard) {
        defaults.set("", forKey: recentWorkspacesKey)
    }

    /// The folders File ▸ Open Recent lists: recent workspaces that are
    /// still folders on disk, newest first.
    nonisolated static func openRecentFolders(in defaults: UserDefaults = .standard) -> [URL] {
        recentWorkspacePaths(in: defaults)
            .filter { path in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
            }
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// `path` with the home folder shortened to `~`, as menus show it.
    nonisolated static func abbreviatedPath(_ path: String, home: String = NSHomeDirectory()) -> String {
        guard !home.isEmpty, home != "/" else { return path }
        if path == home { return "~" }
        let prefix = home.hasSuffix("/") ? home : home + "/"
        return path.hasPrefix(prefix) ? "~/" + path.dropFirst(prefix.count) : path
    }
}
