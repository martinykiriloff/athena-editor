// AthenaCommands.swift
// Athena — SwiftUI Commands (menu bar) for the main window.
// Swift 6, strict concurrency.
//
// Commands cannot access @Environment directly, so actions are broadcast
// via NotificationCenter and observed by MainWindowView (or any other
// view that subscribes).

import SwiftUI
import AppKit

// MARK: - Notification Names

extension Notification.Name {
    /// Generic menu→app dispatch carrying a `KeyAction` as its `object`. Lets
    /// menu commands run the exact same code path as the keybinding monitor.
    static let athenaPerformAction  = Notification.Name("athena.performAction")
    /// Editor-level command carrying an `EditorCommand` as its `object`.
    static let athenaEditorCommand  = Notification.Name("athena.editorCommand")

    static let athenaOpenFile        = Notification.Name("athena.openFile")
    static let athenaOpenWorkspace   = Notification.Name("athena.openWorkspace")
    static let athenaSaveAll         = Notification.Name("athena.saveAll")
    static let athenaSaveAs          = Notification.Name("athena.saveAs")
    static let athenaRevertFile      = Notification.Name("athena.revertFile")
    static let athenaCloseFolder     = Notification.Name("athena.closeFolder")
    static let athenaNewWindow       = Notification.Name("athena.newWindow")
    static let athenaZoomIn          = Notification.Name("athena.zoomIn")
    static let athenaZoomOut         = Notification.Name("athena.zoomOut")
    static let athenaResetZoom       = Notification.Name("athena.resetZoom")
    static let athenaGitRefresh      = Notification.Name("athena.gitRefresh")
    static let athenaGitStageAll     = Notification.Name("athena.gitStageAll")
    static let athenaGitCommit       = Notification.Name("athena.gitCommit")
    static let athenaCheckForUpdates = Notification.Name("athena.checkForUpdates")
}

// MARK: - Menu action helper

private func performAction(_ action: KeyAction) {
    NotificationCenter.default.post(name: .athenaPerformAction, object: action)
}

// MARK: - AthenaCommands

struct AthenaCommands: Commands {

    // Persisted via UserDefaults so Commands (which can't read @Environment)
    // can bind the Auto Save toggle and read the recent-folders list.
    @AppStorage("athenaAutoSave")    private var autoSave   = false
    /// Read only so the menu redraws when the list changes.
    @AppStorage(AppState.recentWorkspacesKey) private var recentRaw = ""

    /// File ▸ Open Recent: recently opened folders only, as in VS Code.
    private var recentFolders: [URL] {
        _ = recentRaw
        return AppState.openRecentFolders()
    }

    var body: some Commands {
        appInfoCommands
        fileCommands
        findCommands
        viewCommands
        goCommands
        gitCommands
    }

    // MARK: - App Menu (injected after "About Athena")

    @CommandsBuilder
    private var appInfoCommands: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") {
                NotificationCenter.default.post(name: .athenaCheckForUpdates, object: nil)
            }
            Button("Show Logs") { performAction(.showLogs) }
            Button("Export Settings Profile…") { performAction(.exportSettingsProfile) }
            Button("Import Settings Profile…") { performAction(.importSettingsProfile) }
            Button("Trust This Workspace…") { performAction(.trustWorkspace) }
            Divider()
        }
    }

    // MARK: - File Menu

    @CommandsBuilder
    private var fileCommands: some Commands {
        CommandGroup(replacing: .newItem) {

            // ── New ────────────────────────────────────────────────────────
            Button("New Text File") {
                performAction(.newFile)
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("New File…") {
                // Let the user name and locate the file before opening it.
                let panel = NSSavePanel()
                panel.title = "New File"
                panel.nameFieldStringValue = "Untitled.txt"
                panel.begin { response in
                    guard response == .OK, let url = panel.url else { return }
                    do {
                        try "".write(to: url, atomically: true, encoding: .utf8)
                        NotificationCenter.default.post(name: .athenaOpenFile, object: url)
                    } catch { }
                }
            }
            .keyboardShortcut("n", modifiers: [.control, .option, .command])

            Button("New Window") {
                NotificationCenter.default.post(name: .athenaNewWindow, object: nil)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Divider()

            // ── Open ───────────────────────────────────────────────────────
            Button("Open…") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = false
                panel.title = "Open File"
                panel.begin { response in
                    guard response == .OK, let url = panel.url else { return }
                    NotificationCenter.default.post(name: .athenaOpenFile, object: url)
                }
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Open Folder…") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.allowsMultipleSelection = false
                panel.title = "Open Folder"
                panel.begin { response in
                    guard response == .OK, let url = panel.url else { return }
                    NotificationCenter.default.post(name: .athenaOpenWorkspace, object: url)
                }
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Menu("Open Recent") {
                if recentFolders.isEmpty {
                    Text("No Recent Folders")
                } else {
                    ForEach(recentFolders, id: \.path) { url in
                        Button(AppState.abbreviatedPath(url.path)) {
                            NotificationCenter.default.post(name: .athenaOpenWorkspace, object: url)
                        }
                    }
                    Divider()
                    Button("Clear Recent") {
                        AppState.clearRecentWorkspaces()
                    }
                }
            }

            Divider()

            // ── Save ───────────────────────────────────────────────────────
            // ⌘S is owned by the keybinding monitor; click routes the same way.
            Button("Save") {
                performAction(.saveFile)
            }

            Button("Save As…") {
                NotificationCenter.default.post(name: .athenaSaveAs, object: nil)
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])

            Button("Save All") {
                NotificationCenter.default.post(name: .athenaSaveAll, object: nil)
            }
            .keyboardShortcut("s", modifiers: [.command, .option])

            Divider()

            // ── Auto Save toggle ───────────────────────────────────────────
            Toggle("Auto Save", isOn: $autoSave)

            Divider()

            // ── File lifecycle ─────────────────────────────────────────────
            Button("Revert File") {
                NotificationCenter.default.post(name: .athenaRevertFile, object: nil)
            }

            // ⌘W is owned by the keybinding monitor; click routes the same way.
            Button("Close Editor") {
                performAction(.closeTab)
            }

            // ⇧⌘T is owned by the keybinding monitor; click routes the same way.
            Button("Reopen Closed Editor") {
                performAction(.reopenClosedTab)
            }

            Button("Local History…") {
                performAction(.showLocalHistory)
            }

            Button("Close Folder") {
                NotificationCenter.default.post(name: .athenaCloseFolder, object: nil)
            }

            Button("Close Window") {
                NSApplication.shared.keyWindow?.close()
            }
            .keyboardShortcut("w", modifiers: [.command, .shift])
        }
    }

    // MARK: - Find Menu

    @CommandsBuilder
    private var findCommands: some Commands {
        CommandMenu("Find") {
            // ⌘F and ⌥⌘F are owned by the keybinding monitor (so they aren't
            // shadowed by the menu); clicks route through the same actions.
            Button("Find…") {
                performAction(.findInFile)
            }

            Button("Find and Replace…") {
                performAction(.findAndReplace)
            }
        }
    }

    // MARK: - View Menu

    @CommandsBuilder
    private var viewCommands: some Commands {
        CommandMenu("View") {
            // ⌘B and ⌃` are owned by the keybinding monitor (so it isn't
            // shadowed by the menu); clicks route through the same action.
            Button("Toggle Sidebar") {
                performAction(.toggleSidebar)
            }

            Button("Toggle Terminal") {
                performAction(.toggleTerminal)
            }

            Divider()

            Button("Background Agents") {
                performAction(.showBackgroundAgents)
            }

            Button("New Background Agent…") {
                performAction(.newBackgroundAgent)
            }

            Divider()

            // ⌘\ is owned by the keybinding monitor (so it isn't shadowed by
            // the menu); clicks route through the same action.
            Button("Split Editor Right") {
                performAction(.splitEditorRight)
            }

            Divider()

            // ⌃⌘Z is owned by the keybinding monitor (so it isn't shadowed by
            // the menu); clicks route through the same action.
            Button("Toggle Zen Mode") {
                performAction(.toggleZenMode)
            }

            Divider()

            Button("Zoom In") {
                NotificationCenter.default.post(name: .athenaZoomIn, object: nil)
            }
            .keyboardShortcut("=", modifiers: .command)

            Button("Zoom Out") {
                NotificationCenter.default.post(name: .athenaZoomOut, object: nil)
            }
            .keyboardShortcut("-", modifiers: .command)

            Button("Reset Zoom") {
                NotificationCenter.default.post(name: .athenaResetZoom, object: nil)
            }
            .keyboardShortcut("0", modifiers: .command)
        }
    }

    // MARK: - Go Menu

    @CommandsBuilder
    private var goCommands: some Commands {
        CommandMenu("Go") {
            // ⌘P, ⇧⌘P, and ⌘⌃G are owned by the keybinding monitor; clicks
            // route through the same actions.
            Button("Go to File…") {
                performAction(.quickOpen)
            }

            Button("Command Palette…") {
                performAction(.commandPalette)
            }

            Button("Go to Line…") {
                performAction(.goToLine)
            }

            Button("Go to Symbol…") {
                performAction(.goToSymbol)
            }

            Button("Run Task…") {
                performAction(.runTask)
            }

            Button("Go to Symbol in Workspace…") {
                performAction(.goToWorkspaceSymbol)
            }

            Button("Search Everywhere…") {
                performAction(.searchEverywhere)
            }

            Button("Search Codebase by Meaning…") {
                performAction(.searchByMeaning)
            }

            Button("Go to Route…") {
                performAction(.showRoutes)
            }

            Button("Workspace Packages…") {
                performAction(.showWorkspacePackages)
            }

            Divider()

            // ⌥⇧F12 and F2 are owned by the keybinding monitor; clicks route
            // through the same actions.
            Button("Find All References") {
                performAction(.findReferences)
            }

            Button("Rename Symbol…") {
                performAction(.renameSymbol)
            }

            // ⌘., F8 and ⇧F8 are owned by the keybinding monitor.
            Button("Quick Fix…") {
                performAction(.quickFix)
            }

            Button("Organize Imports") {
                performAction(.organizeImports)
            }

            Button("Show Call Hierarchy") {
                performAction(.showCallHierarchy)
            }

            Button("Show Type Hierarchy") {
                performAction(.showTypeHierarchy)
            }

            Button("Refactor This…") {
                performAction(.refactorThis)
            }

            // ⌘K is owned by the keybinding monitor.
            Button("Edit with Claude…") {
                performAction(.inlineEdit)
            }

            Button("Safe Delete") {
                performAction(.safeDelete)
            }

            Divider()

            Button("Next Problem") {
                performAction(.nextProblem)
            }

            Button("Previous Problem") {
                performAction(.previousProblem)
            }
        }
    }

    // MARK: - Git Menu

    @CommandsBuilder
    private var gitCommands: some Commands {
        CommandMenu("Git") {
            Button("Refresh Status") {
                NotificationCenter.default.post(name: .athenaGitRefresh, object: nil)
            }

            Button("Stage All") {
                NotificationCenter.default.post(name: .athenaGitStageAll, object: nil)
            }

            Button("Commit…") {
                NotificationCenter.default.post(name: .athenaGitCommit, object: nil)
            }
        }

        CommandMenu("Debug") {
            // F5/F9 and the step keys are owned by the keybinding monitor,
            // as ⌘P is; the menu routes through the same actions.
            Button("Start Debugging / Continue") { performAction(.startOrContinueDebug) }
            Button("Stop Debugging") { performAction(.stopDebug) }

            Divider()

            Button("Step Over") { performAction(.debugStepOver) }
            Button("Step Into") { performAction(.debugStepInto) }
            Button("Step Out")  { performAction(.debugStepOut) }

            Divider()

            Button("Toggle Breakpoint") { performAction(.toggleBreakpoint) }
            Button("Remove All Breakpoints") { performAction(.removeAllBreakpoints) }
        }

        CommandMenu("Request") {
            Button("Send HTTP Request / Run SQL Query") { performAction(.runRequestOrQuery) }
        }

        CommandMenu("SFCC") {
            Button("Upload All Cartridges") {
                performAction(.sfccUploadAllCartridges)
            }
        }
    }
}
