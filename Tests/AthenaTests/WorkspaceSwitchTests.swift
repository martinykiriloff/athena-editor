// WorkspaceSwitchTests.swift
// Athena — opening another project closes the previous project's tabs,
// asks about unsaved changes first, and gives each project its own tabs
// back when it is opened again. Runs openWorkspace on throwaway folders.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@MainActor
@Suite("Switching projects")
struct WorkspaceSwitchTests {

    // MARK: - Helpers

    private struct Fixture {
        let state: AppState
        let a: URL
        let b: URL
        let root: URL
        func file(_ project: URL, _ name: String) -> URL { project.appendingPathComponent(name) }
    }

    /// Two projects with plain-text files (no language server starts), and
    /// an AppState whose settings live in the same throwaway folder.
    private func makeFixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("athena-switch-\(UUID().uuidString)")
        let a = root.appendingPathComponent("project-a"), b = root.appendingPathComponent("project-b")
        for dir in [a, b, root.appendingPathComponent("settings")] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        for (dir, names) in [(a, ["a1.txt", "a2.txt"]), (b, ["b1.txt"])] {
            for name in names { try "\(name)\n".write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        }
        let state = AppState(settingsService: SettingsService(directory: root.appendingPathComponent("settings")))
        state.askAboutUnsavedTabs = { _ in
            Issue.record("asked about unsaved changes unexpectedly")
            return .cancel
        }
        return Fixture(state: state, a: a, b: b, root: root)
    }

    private func paths(_ tabs: [TabModel]) -> [String] { tabs.compactMap { $0.fileURL?.lastPathComponent } }

    private func edit(_ state: AppState, _ name: String, to text: String) throws {
        let i = try #require(state.openTabs.firstIndex { $0.fileURL?.lastPathComponent == name })
        state.openTabs[i].content = text
        state.openTabs[i].isDirty = true
    }

    // MARK: - Tests

    @Test func openingAnotherProjectClosesTheOldTabsAndEachGetsItsOwnBack() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let state = f.state

        await state.openWorkspace(f.a)
        await state.openFile(f.file(f.a, "a1.txt"))
        await state.openFile(f.file(f.a, "a2.txt"))
        #expect(paths(state.openTabs) == ["a1.txt", "a2.txt"])

        await state.openWorkspace(f.b)
        #expect(state.workspace?.rootURL == f.b)
        #expect(state.openTabs.isEmpty)
        #expect(state.activeTabId == nil)
        #expect(state.recentlyClosedTabs.isEmpty)
        await state.openFile(f.file(f.b, "b1.txt"))

        // Back to A: its two tabs, not B's.
        await state.openWorkspace(f.a)
        #expect(paths(state.openTabs) == ["a1.txt", "a2.txt"])
        #expect(state.openTabs.first { $0.id == state.activeTabId }?.fileURL?.lastPathComponent == "a2.txt")

        // And B kept its own.
        await state.openWorkspace(f.b)
        #expect(paths(state.openTabs) == ["b1.txt"])
    }

    @Test func theSplitGroupIsClosedToo() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let state = f.state
        await state.openWorkspace(f.a)
        await state.openFile(f.file(f.a, "a1.txt"))
        await state.openFileToSide(f.file(f.a, "a2.txt"))
        #expect(state.secondaryGroup != nil)

        await state.openWorkspace(f.b)
        #expect(state.secondaryGroup == nil)
        #expect(state.focusedGroup == .primary)
        #expect(state.openTabs.isEmpty)
    }

    @Test func reopeningTheSameProjectKeepsItsTabs() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let state = f.state
        await state.openWorkspace(f.a)
        await state.openFile(f.file(f.a, "a1.txt"))
        try edit(state, "a1.txt", to: "unsaved\n")

        await state.openWorkspace(f.a)
        #expect(paths(state.openTabs) == ["a1.txt"])
        #expect(state.openTabs.first?.isDirty == true)
    }

    @Test func cancelKeepsTheProjectAndItsUnsavedChanges() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let state = f.state
        await state.openWorkspace(f.a)
        await state.openFile(f.file(f.a, "a1.txt"))
        try edit(state, "a1.txt", to: "unsaved\n")
        var asked: [String] = []
        state.askAboutUnsavedTabs = { titles in asked = titles; return .cancel }

        await state.openWorkspace(f.b)
        #expect(asked == ["a1.txt"])
        #expect(state.workspace?.rootURL == f.a)
        #expect(state.openTabs.first?.content == "unsaved\n")
        #expect(state.openTabs.first?.isDirty == true)
    }

    @Test func dontSaveClosesWithoutWriting() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let state = f.state
        await state.openWorkspace(f.a)
        await state.openFile(f.file(f.a, "a1.txt"))
        try edit(state, "a1.txt", to: "unsaved\n")
        state.askAboutUnsavedTabs = { _ in .discard }

        await state.openWorkspace(f.b)
        #expect(state.workspace?.rootURL == f.b)
        #expect(state.openTabs.isEmpty)
        #expect(try String(contentsOf: f.file(f.a, "a1.txt"), encoding: .utf8) == "a1.txt\n")
    }

    @Test func saveAllWritesTheFilesThenSwitches() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let state = f.state
        await state.openWorkspace(f.a)
        await state.openFile(f.file(f.a, "a1.txt"))
        try edit(state, "a1.txt", to: "saved on switch\n")
        state.askAboutUnsavedTabs = { _ in .saveAll }

        await state.openWorkspace(f.b)
        #expect(state.workspace?.rootURL == f.b)
        #expect(try String(contentsOf: f.file(f.a, "a1.txt"), encoding: .utf8) == "saved on switch\n")
    }

    @Test func anUntitledTabThatCantBeSavedStopsTheSwitch() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let state = f.state
        await state.openWorkspace(f.a)
        state.openNewTab(in: .primary)
        let i = try #require(state.openTabs.indices.last)
        state.openTabs[i].content = "notes"
        state.openTabs[i].isDirty = true
        state.askAboutUnsavedTabs = { _ in .saveAll }

        await state.openWorkspace(f.b)
        #expect(state.workspace?.rootURL == f.a)
        #expect(state.openTabs.last?.content == "notes")
        #expect(state.statusMessage.contains("Untitled"))
    }

    @Test func closeFolderAsksTooAndRemembersTheTabs() async throws {
        let f = try makeFixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let state = f.state
        await state.openWorkspace(f.a)
        await state.openFile(f.file(f.a, "a1.txt"))
        try edit(state, "a1.txt", to: "unsaved\n")

        state.askAboutUnsavedTabs = { _ in .cancel }
        await state.closeFolder()
        #expect(state.workspace?.rootURL == f.a)
        #expect(state.openTabs.count == 1)

        state.askAboutUnsavedTabs = { _ in .discard }
        await state.closeFolder()
        #expect(state.workspace == nil)
        #expect(state.openTabs.isEmpty)

        await state.openWorkspace(f.a)
        #expect(paths(state.openTabs) == ["a1.txt"])
    }

    @Test func theQuestionUsesVSCodesWords() {
        let one = AppState.unsavedTabsMessage(for: ["index.ts"])
        #expect(one.message == "Do you want to save the changes you made to index.ts?")
        #expect(one.save == "Save")
        let many = AppState.unsavedTabsMessage(for: (1...10).map { "f\($0).ts" })
        #expect(many.message == "Do you want to save the changes to the following 10 files?")
        #expect(many.detail.contains("f8.ts") && !many.detail.contains("f9.ts"))
        #expect(many.detail.contains("…and 2 more"))
        #expect(many.save == "Save All")
    }
}
