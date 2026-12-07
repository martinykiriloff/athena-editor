// AppState+WorkspaceSwitch.swift
// Athena — switching projects closes the previous project's tabs, asking
// about unsaved changes first, as VS Code does when a window opens a folder.
// Swift 6, strict concurrency.

@preconcurrency import AppKit

@MainActor
extension AppState {

    // MARK: - Unsaved changes

    /// Every tab, in both groups, with changes not yet saved.
    var unsavedTabs: [TabModel] {
        (openTabs + (secondaryGroup?.tabs ?? [])).filter(\.isDirty)
    }

    /// Asks about unsaved changes before every tab is closed. True when the
    /// tabs may be closed: nothing unsaved, "Don't Save", or "Save All" saved
    /// them all. False on Cancel, or when something couldn't be saved
    /// (an Untitled tab has nowhere to go; a write failed).
    func confirmClosingAllTabs() async -> Bool {
        let unsaved = unsavedTabs
        guard !unsaved.isEmpty else { return true }
        switch askAboutUnsavedTabs(unsaved.map(\.title)) {
        case .cancel:
            return false
        case .discard:
            return true
        case .saveAll:
            await saveAllTabs()
            let left = unsavedTabs
            guard left.isEmpty else {
                statusMessage = left.contains { $0.fileURL == nil }
                    ? "Untitled files weren't saved. Save them, or choose Don't Save."
                    : "Some files couldn't be saved, so nothing was closed."
                return false
            }
            return true
        }
    }

    /// The question, VS Code's words.
    nonisolated static func unsavedTabsMessage(for titles: [String]) -> (message: String, detail: String, save: String) {
        let detail = "Your changes will be lost if you don't save them."
        if titles.count == 1 {
            return ("Do you want to save the changes you made to \(titles[0])?", detail, "Save")
        }
        let shown = titles.prefix(8).joined(separator: "\n")
        let more = titles.count > 8 ? "\n…and \(titles.count - 8) more" : ""
        return ("Do you want to save the changes to the following \(titles.count) files?",
                shown + more + "\n\n" + detail, "Save All")
    }

    static func askAboutUnsavedTabsWithAlert(_ titles: [String]) -> UnsavedTabsChoice {
        let text = unsavedTabsMessage(for: titles)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = text.message
        alert.informativeText = text.detail
        alert.addButton(withTitle: text.save)
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .saveAll
        case .alertSecondButtonReturn: return .discard
        default: return .cancel
        }
    }

    // MARK: - Closing every tab

    /// Closes every editor tab in both groups, with what belongs to them:
    /// file watches, diagnostics, change bars, blame, large-file choices and
    /// the Reopen Closed Editor list (it would reopen the other project's
    /// files). Doesn't save the tab layout — the caller remembers it first.
    func closeAllEditorTabs() async {
        let tabs = openTabs + (secondaryGroup?.tabs ?? [])
        let urls = Set(tabs.compactMap(\.fileURL))
        let ids = Set(tabs.map(\.id))

        openTabs = []
        activeTabId = nil
        secondaryGroup = nil
        focusedGroup = .primary
        diffViewerChange = nil
        recentlyClosedTabs = []
        pendingPins = []
        blameCache = [:]
        for url in urls {
            diagnostics.removeValue(forKey: url)
            gitLineChanges.removeValue(forKey: url)
        }
        largeFileOverrides.subtract(ids)
        largeFileBannerDismissed.subtract(ids)
        lspSuspendedTabs.subtract(ids)

        for url in urls {
            await lspManager.didClose(fileURL: url)
            await fileWatchService.stopWatchingFile(url)
        }
    }
}
