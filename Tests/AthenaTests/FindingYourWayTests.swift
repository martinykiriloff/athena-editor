// FindingYourWayTests.swift
// Athena — recent workspaces, Settings search and first-run tool checks.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

// MARK: - Helpers

private func scratchDefaults() -> UserDefaults {
    let name = "athena-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

private func makeDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("athena-recent-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

// MARK: - Recent workspaces

@Suite("Recent workspaces")
struct RecentWorkspaceTests {
    @Test func newestFirstWithoutDuplicates() {
        let defaults = scratchDefaults()
        AppState.registerRecentWorkspace(URL(fileURLWithPath: "/a"), in: defaults)
        AppState.registerRecentWorkspace(URL(fileURLWithPath: "/b"), in: defaults)
        AppState.registerRecentWorkspace(URL(fileURLWithPath: "/a"), in: defaults)
        #expect(AppState.recentWorkspacePaths(in: defaults) == ["/a", "/b"])
    }

    @Test func capsTheList() {
        let defaults = scratchDefaults()
        for i in 0..<20 { AppState.registerRecentWorkspace(URL(fileURLWithPath: "/w\(i)"), in: defaults) }
        #expect(AppState.recentWorkspacePaths(in: defaults).count == AppState.recentWorkspacesLimit)
        #expect(AppState.recentWorkspacePaths(in: defaults).first == "/w19")
    }

    @Test func removeDropsOnlyThatFolder() {
        let defaults = scratchDefaults()
        AppState.registerRecentWorkspace(URL(fileURLWithPath: "/a"), in: defaults)
        AppState.registerRecentWorkspace(URL(fileURLWithPath: "/b"), in: defaults)
        AppState.removeRecentWorkspace("/a", in: defaults)
        #expect(AppState.recentWorkspacePaths(in: defaults) == ["/b"])
    }

    @Test func seedsFromFoldersInTheSharedRecentList() throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("f.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        let defaults = scratchDefaults()
        defaults.set([file.path, dir.path, "/does/not/exist"].joined(separator: "\n"), forKey: "athenaRecentPaths")

        #expect(AppState.recentWorkspacePaths(in: defaults) == [dir.path])
    }

    // MARK: File ▸ Open Recent

    @Test func openRecentListsOnlyFoldersStillOnDisk() throws {
        let older = try makeDir(), newer = try makeDir()
        defer {
            try? FileManager.default.removeItem(at: older)
            try? FileManager.default.removeItem(at: newer)
        }
        let file = older.appendingPathComponent("index.ts")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        let defaults = scratchDefaults()
        // A file (from an older list) and a folder since deleted are left out.
        defaults.set([newer.path, file.path, "/does/not/exist", older.path].joined(separator: "\n"),
                     forKey: AppState.recentWorkspacesKey)

        #expect(AppState.openRecentFolders(in: defaults).map(\.path) == [newer.path, older.path])
    }

    @Test func openRecentIgnoresFilesInTheOldMixedList() throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("app.swift")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        let defaults = scratchDefaults()
        defaults.set([file.path, dir.path].joined(separator: "\n"), forKey: "athenaRecentPaths")

        #expect(AppState.openRecentFolders(in: defaults).map(\.path) == [dir.path])
    }

    @Test func clearEmptiesTheListAndItStaysEmpty() throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = scratchDefaults()
        // Folders in the old list would seed an absent list again.
        defaults.set(dir.path, forKey: "athenaRecentPaths")
        AppState.registerRecentWorkspace(dir, in: defaults)
        #expect(AppState.openRecentFolders(in: defaults).count == 1)

        AppState.clearRecentWorkspaces(in: defaults)
        #expect(AppState.openRecentFolders(in: defaults).isEmpty)
        #expect(AppState.recentWorkspacePaths(in: defaults).isEmpty)

        AppState.registerRecentWorkspace(dir, in: defaults)
        #expect(AppState.openRecentFolders(in: defaults).map(\.path) == [dir.path])
    }

    @Test func menuLabelsShortenTheHomeFolder() {
        let home = "/Users/someone"
        #expect(AppState.abbreviatedPath("/Users/someone/Sites/shop", home: home) == "~/Sites/shop")
        #expect(AppState.abbreviatedPath("/Users/someone", home: home) == "~")
        // Only a whole folder name counts as inside home.
        #expect(AppState.abbreviatedPath("/Users/someone2/shop", home: home) == "/Users/someone2/shop")
        #expect(AppState.abbreviatedPath("/opt/work", home: home) == "/opt/work")
        #expect(AppState.abbreviatedPath("/Users/someone/x", home: "/Users/someone/") == "~/x")
        #expect(AppState.abbreviatedPath("/x", home: "/") == "/x")
    }
}

// MARK: - Settings search

@Suite("Settings search")
struct SettingsFilterTests {
    @Test func emptyQueryMatchesEverything() {
        #expect(!SettingsFilter(query: "  ").isActive)
        #expect(SettingsFilter(query: "").matches(["Anything"]))
    }

    @Test func matchesCaseInsensitiveSubstrings() {
        let filter = SettingsFilter(query: "wrap")
        #expect(filter.isActive)
        #expect(filter.matches(["Word Wrap"]))
        #expect(!filter.matches(["Line Numbers"]))
    }

    @Test func everySectionIsFindableByATypicalQuery() {
        func sections(_ q: String) -> [String] {
            SettingsIndex.all.filter { SettingsFilter(query: q).matches([$0.title] + $0.labels) }.map(\.title)
        }
        #expect(sections("font") == ["Font"])
        #expect(sections("tab size") == ["Indentation"])
        #expect(sections("minimap") == ["Minimap"])
        #expect(sections("zzz").isEmpty)
    }
}

// MARK: - Tool checks

@Suite("Tool checks")
struct ToolCheckTests {
    @Test func languageServerNoticesCoverKnownServersOnly() {
        #expect(ToolCheckService.languageServerNotice(for: .typescript)?.id == "lsp.typescript")
        // JS and TS share typescript-language-server, so they share a notice.
        #expect(ToolCheckService.languageServerNotice(for: .javascript)?.id == "lsp.typescript")
        #expect(ToolCheckService.languageServerNotice(for: .go)?.installCommand.contains("gopls") == true)
        #expect(ToolCheckService.languageServerNotice(for: .markdown) == nil)
        #expect(ToolCheckService.languageServerNotice(for: .swift) == nil)
    }

    @Test func missingClaudeBinaryIsReported() async {
        let service = ToolCheckService()
        let notice = await service.claudeNotice(binaryName: "/nonexistent/claude-\(UUID().uuidString)")
        #expect(notice?.id == "claude")
        #expect(notice?.installCommand.isEmpty == false)
    }
}

@Suite("Tool notices", .serialized)
@MainActor
struct ToolNoticeTests {
    @Test func dismissedNoticesStayHidden() {
        let key = AppState.dismissedToolNoticesKey
        let saved = UserDefaults.standard.stringArray(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)

        let state = AppState()
        let notice = ToolNotice(id: "test.tool", title: "t", detail: "d", installCommand: "c")
        state.showToolNotice(notice)
        state.showToolNotice(notice)
        #expect(state.toolNotices.count == 1)

        state.dismissToolNotice("test.tool")
        #expect(state.toolNotices.isEmpty)
        state.showToolNotice(notice)
        #expect(state.toolNotices.isEmpty)
    }
}
