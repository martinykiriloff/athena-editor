// KeyBinding.swift — bindable actions, key combos, and VS Code defaults.

@preconcurrency import AppKit

// MARK: - KeyAction

enum KeyAction: String, Codable, CaseIterable, Sendable {
    // File
    case saveFile           = "workbench.action.files.save"
    case newFile            = "workbench.action.files.newUntitledFile"
    case closeTab           = "workbench.action.closeActiveEditor"
    case reopenClosedTab    = "workbench.action.reopenClosedEditor"
    case showLocalHistory   = "athena.localHistory.show"
    // View
    case toggleSidebar      = "workbench.action.toggleSidebarVisibility"
    case toggleTerminal     = "workbench.action.terminal.toggleTerminal"
    case newTerminal        = "workbench.action.terminal.new"
    case showExplorer       = "workbench.view.explorer"
    case showSourceControl  = "workbench.view.scm"
    case showSearch         = "workbench.view.search"
    case searchByMeaning    = "athena.searchCodebaseByMeaning"
    case showDatabase       = "workbench.view.database"
    case showClaude         = "workbench.view.claude"
    case claudeAddContext   = "claude.addSelectionToChat"
    case claudeInterrupt    = "claude.interrupt"
    case claudeFocusInput   = "claude.focusInput"
    case claudeNewConversation = "claude.newConversation"
    case claudeInsertMention = "claude.insertAtMention"
    case claudeCycleMode    = "claude.cyclePermissionMode"
    case claudeToggleFocusView = "claude.toggleFocusView"
    case claudeFocusLastMessage = "claude.focusLastMessage"
    case claudeShowLogs     = "claude-vscode.showLogs"
    case claudeCreateWorktree = "claude-vscode.createWorktree"
    case newBackgroundAgent = "athena.newBackgroundAgent"
    case showBackgroundAgents = "athena.showBackgroundAgents"
    // Navigation
    case quickOpen          = "workbench.action.quickOpen"
    case commandPalette     = "workbench.action.showCommands"
    case nextTab            = "workbench.action.nextEditor"
    case previousTab        = "workbench.action.previousEditor"
    case goToLine           = "workbench.action.gotoLine"
    case goToSymbol         = "workbench.action.gotoSymbol"
    case runTask            = "workbench.action.tasks.runTask"
    case stopTask           = "workbench.action.tasks.terminate"
    case showTesting        = "workbench.view.testing.focus"
    case runAllTests        = "testing.runAll"
    case rerunFailedTests   = "testing.reRunFailTests"
    case runDiagnostics     = "athena.diagnostics.run"
    case npmAudit           = "athena.npm.audit"
    case goToWorkspaceSymbol = "workbench.action.showAllSymbols"
    case organizeImports    = "editor.action.organizeImports"
    case showCallHierarchy  = "references-view.showCallHierarchy"
    case showTypeHierarchy  = "references-view.showTypeHierarchy"
    case searchEverywhere   = "athena.searchEverywhere"
    case showRoutes         = "athena.framework.showRoutes"
    case showWorkspacePackages = "athena.framework.showWorkspacePackages"
    case nextProblem        = "editor.action.marker.nextInFiles"
    case previousProblem    = "editor.action.marker.prevInFiles"
    // Layout
    case splitEditorRight   = "workbench.action.splitEditorRight"
    case toggleZenMode      = "workbench.action.toggleZenMode"
    // Editor
    case findInFile         = "actions.find"
    case findAndReplace     = "editor.action.startFindReplaceAction"
    case toggleComment      = "editor.action.commentLine"
    case indentLine         = "editor.action.indentLines"
    case outdentLine        = "editor.action.outdentLines"
    case selectNextOccurrence = "editor.action.addSelectionToNextFindMatch"
    case findReferences      = "editor.action.referenceSearch.trigger"
    case renameSymbol        = "editor.action.rename"
    case quickFix            = "editor.action.quickFix"
    case refactorThis        = "editor.action.refactor"
    case refactorExtract     = "editor.action.refactor.extract"
    case refactorInline      = "editor.action.refactor.inline"
    case refactorMove        = "editor.action.refactor.move"
    case refactorRewrite     = "editor.action.refactor.rewrite"
    case safeDelete          = "athena.refactor.safeDelete"
    case inlineEdit          = "inlineChat.start"
    case moveLineUp          = "editor.action.moveLinesUpAction"
    case moveLineDown        = "editor.action.moveLinesDownAction"
    case copyLineUp          = "editor.action.copyLinesUpAction"
    case copyLineDown        = "editor.action.copyLinesDownAction"
    case deleteLine          = "editor.action.deleteLines"
    case fold                = "editor.fold"
    case unfold              = "editor.unfold"
    case toggleFold          = "editor.toggleFold"
    case foldAll             = "editor.foldAll"
    case unfoldAll           = "editor.unfoldAll"
    case foldLevel1          = "editor.foldLevel1"
    case foldLevel2          = "editor.foldLevel2"
    case foldLevel3          = "editor.foldLevel3"
    case foldLevel4          = "editor.foldLevel4"
    case foldLevel5          = "editor.foldLevel5"
    case foldLevel6          = "editor.foldLevel6"
    case foldLevel7          = "editor.foldLevel7"
    case goToMatchingBracket = "editor.action.jumpToBracket"
    case sortLinesAscending  = "editor.action.sortLinesAscending"
    case sortLinesDescending = "editor.action.sortLinesDescending"
    case reverseLines        = "athena.editor.reverseLines"
    case removeDuplicateLines = "editor.action.removeDuplicateLines"
    case trimTrailingWhitespace = "editor.action.trimTrailingWhitespace"
    case joinLines           = "editor.action.joinLines"
    case transformToUppercase = "editor.action.transformToUppercase"
    case transformToLowercase = "editor.action.transformToLowercase"
    case transformToTitlecase = "editor.action.transformToTitlecase"
    case insertCursorAbove   = "editor.action.insertCursorAbove"
    case insertCursorBelow   = "editor.action.insertCursorBelow"
    case columnSelectUp      = "cursorColumnSelectUp"
    case columnSelectDown    = "cursorColumnSelectDown"
    case columnSelectLeft    = "cursorColumnSelectLeft"
    case columnSelectRight   = "cursorColumnSelectRight"
    case expandEmmet         = "editor.emmet.action.expandAbbreviation"
    case triggerInlineSuggestion    = "editor.action.inlineSuggest.trigger"
    case acceptInlineSuggestionLine = "editor.action.inlineSuggest.acceptNextLine"
    case triggerNextEdit            = "athena.nextEdit.trigger"
    // Debug
    case toggleBreakpoint       = "editor.debug.action.toggleBreakpoint"
    case removeAllBreakpoints   = "workbench.debug.viewlet.action.removeAllBreakpoints"
    case startOrContinueDebug   = "workbench.action.debug.start"
    case stopDebug              = "workbench.action.debug.stop"
    case debugStepOver          = "workbench.action.debug.stepOver"
    case debugStepInto          = "workbench.action.debug.stepInto"
    case debugStepOut           = "workbench.action.debug.stepOut"
    // Requests
    case runRequestOrQuery   = "athena.editor.runRequestOrQuery"
    // SFCC
    case sfccUploadAllCartridges = "athena.sfcc.uploadAllCartridges"
    // Workspace / safety
    case trustWorkspace     = "workbench.trust.manage"
    case exportSettingsProfile = "athena.profile.export"
    case importSettingsProfile = "athena.profile.import"
    case showLogs           = "athena.diagnostics.showLogs"
    // Zoom
    case zoomIn             = "workbench.action.zoomIn"
    case zoomOut            = "workbench.action.zoomOut"
    case resetZoom          = "workbench.action.zoomReset"

    var displayName: String {
        switch self {
        case .saveFile:          return "Save File"
        case .newFile:           return "New File"
        case .closeTab:          return "Close Editor"
        case .reopenClosedTab:   return "Reopen Closed Editor"
        case .showLocalHistory:  return "Local History: Show for Active File"
        case .toggleSidebar:     return "Toggle Sidebar"
        case .toggleTerminal:    return "Toggle Terminal"
        case .newTerminal:       return "New Terminal"
        case .showExplorer:      return "Show Explorer"
        case .showSourceControl: return "Show Source Control"
        case .showSearch:        return "Show Search"
        case .searchByMeaning:   return "Search Codebase by Meaning"
        case .showDatabase:      return "Show DB Connections"
        case .showClaude:        return "Show Claude"
        case .claudeAddContext:  return "Add Selection to Claude"
        case .claudeInterrupt:   return "Stop Claude"
        case .claudeFocusInput:  return "Claude: Focus Input"
        case .claudeNewConversation: return "Claude: New Conversation"
        case .claudeInsertMention: return "Claude: Insert @-Mention Reference"
        case .claudeCycleMode:   return "Claude: Cycle Permission Mode"
        case .claudeToggleFocusView: return "Claude: Toggle Focus View"
        case .claudeFocusLastMessage: return "Claude: Focus Last Message"
        case .claudeShowLogs:    return "Claude: Show Logs"
        case .claudeCreateWorktree: return "Claude: Create Worktree"
        case .newBackgroundAgent: return "Claude: New Background Agent…"
        case .showBackgroundAgents: return "Claude: Show Background Agents"
        case .toggleBreakpoint:      return "Toggle Breakpoint"
        case .removeAllBreakpoints:  return "Remove All Breakpoints"
        case .startOrContinueDebug:  return "Start Debugging / Continue"
        case .stopDebug:             return "Stop Debugging"
        case .debugStepOver:         return "Step Over"
        case .debugStepInto:         return "Step Into"
        case .debugStepOut:          return "Step Out"
        case .sfccUploadAllCartridges: return "Upload All Cartridges"
        case .runRequestOrQuery: return "Send HTTP Request / Run SQL Query"
        case .quickOpen:        return "Quick Open"
        case .commandPalette:    return "Command Palette"
        case .nextTab:           return "Next Editor"
        case .previousTab:       return "Previous Editor"
        case .goToLine:          return "Go to Line"
        case .goToSymbol:        return "Go to Symbol"
        case .runTask:           return "Run Task"
        case .stopTask:          return "Terminate Task"
        case .showTesting:       return "Show Testing"
        case .runAllTests:       return "Test: Run All Tests"
        case .rerunFailedTests:  return "Test: Re-run Failed Tests"
        case .runDiagnostics:    return "Run Diagnostics (ESLint, Biome, tsc)"
        case .npmAudit:          return "npm: Audit Dependencies"
        case .goToWorkspaceSymbol: return "Go to Symbol in Workspace"
        case .organizeImports:   return "Organize Imports"
        case .showCallHierarchy: return "Show Call Hierarchy"
        case .showTypeHierarchy: return "Show Type Hierarchy"
        case .searchEverywhere:  return "Search Everywhere"
        case .showRoutes:        return "Go to Route (Next.js / NestJS)…"
        case .showWorkspacePackages: return "Workspace Packages: Run Script…"
        case .nextProblem:       return "Go to Next Problem"
        case .previousProblem:   return "Go to Previous Problem"
        case .splitEditorRight:  return "Split Editor Right"
        case .toggleZenMode:     return "Toggle Zen Mode"
        case .findInFile:        return "Find in File"
        case .findAndReplace:    return "Find and Replace"
        case .toggleComment:     return "Toggle Line Comment"
        case .indentLine:        return "Indent Line"
        case .outdentLine:       return "Outdent Line"
        case .selectNextOccurrence: return "Select Next Occurrence"
        case .findReferences:    return "Find All References"
        case .renameSymbol:      return "Rename Symbol"
        case .quickFix:          return "Quick Fix"
        case .refactorThis:      return "Refactor This…"
        case .refactorExtract:   return "Refactor: Extract…"
        case .refactorInline:    return "Refactor: Inline…"
        case .refactorMove:      return "Refactor: Move…"
        case .refactorRewrite:   return "Refactor: Rewrite…"
        case .safeDelete:        return "Safe Delete"
        case .inlineEdit:        return "Edit with Claude…"
        case .moveLineUp:        return "Move Line Up"
        case .moveLineDown:      return "Move Line Down"
        case .copyLineUp:        return "Copy Line Up"
        case .copyLineDown:      return "Copy Line Down"
        case .deleteLine:        return "Delete Line"
        case .fold:              return "Fold"
        case .unfold:            return "Unfold"
        case .toggleFold:        return "Toggle Fold"
        case .foldAll:           return "Fold All"
        case .unfoldAll:         return "Unfold All"
        case .foldLevel1, .foldLevel2, .foldLevel3, .foldLevel4, .foldLevel5, .foldLevel6, .foldLevel7:
            return "Fold Level \(foldLevel ?? 1)"
        case .goToMatchingBracket: return "Go to Bracket"
        case .trustWorkspace:    return "Workspace: Trust This Workspace"
        case .exportSettingsProfile: return "Settings Profile: Export…"
        case .importSettingsProfile: return "Settings Profile: Import…"
        case .showLogs:          return "Show Logs"
        case .sortLinesAscending:  return "Sort Lines Ascending"
        case .sortLinesDescending: return "Sort Lines Descending"
        case .reverseLines:        return "Reverse Lines"
        case .removeDuplicateLines: return "Delete Duplicate Lines"
        case .trimTrailingWhitespace: return "Trim Trailing Whitespace"
        case .joinLines:           return "Join Lines"
        case .transformToUppercase: return "Transform to Uppercase"
        case .transformToLowercase: return "Transform to Lowercase"
        case .transformToTitlecase: return "Transform to Title Case"
        case .insertCursorAbove:   return "Add Cursor Above"
        case .insertCursorBelow:   return "Add Cursor Below"
        case .columnSelectUp:      return "Column Selection Up"
        case .columnSelectDown:    return "Column Selection Down"
        case .columnSelectLeft:    return "Column Selection Left"
        case .columnSelectRight:   return "Column Selection Right"
        case .expandEmmet:         return "Emmet: Expand Abbreviation"
        case .triggerInlineSuggestion:    return "Trigger Inline Suggestion"
        case .acceptInlineSuggestionLine: return "Accept Next Line of Inline Suggestion"
        case .triggerNextEdit:            return "Suggest Next Edit"
        case .zoomIn:            return "Zoom In"
        case .zoomOut:           return "Zoom Out"
        case .resetZoom:         return "Reset Zoom"
        }
    }

    /// The level for `foldLevelN` actions.
    var foldLevel: Int? {
        switch self {
        case .foldLevel1: return 1
        case .foldLevel2: return 2
        case .foldLevel3: return 3
        case .foldLevel4: return 4
        case .foldLevel5: return 5
        case .foldLevel6: return 6
        case .foldLevel7: return 7
        default: return nil
        }
    }

    var category: String {
        switch self {
        case .saveFile, .newFile, .closeTab, .reopenClosedTab, .showLocalHistory:
            return "File"
        case .toggleSidebar, .toggleTerminal, .newTerminal,
             .showExplorer, .showSourceControl, .showSearch, .searchByMeaning, .showDatabase, .showClaude,
             .claudeAddContext, .claudeInterrupt, .claudeFocusInput, .claudeNewConversation, .claudeInsertMention,
             .claudeCycleMode, .claudeToggleFocusView, .claudeFocusLastMessage, .claudeShowLogs, .claudeCreateWorktree,
             .newBackgroundAgent, .showBackgroundAgents,
             .zoomIn, .zoomOut, .resetZoom, .splitEditorRight, .toggleZenMode:
            return "View"
        case .quickOpen, .commandPalette, .nextTab, .previousTab, .goToLine, .goToSymbol,
             .goToWorkspaceSymbol, .searchEverywhere, .showRoutes, .showWorkspacePackages,
             .nextProblem, .previousProblem:
            return "Navigation"
        case .runTask, .stopTask:
            return "Tasks"
        case .showTesting, .runAllTests, .rerunFailedTests:
            return "Testing"
        case .runDiagnostics, .npmAudit:
            return "Diagnostics"
        case .toggleBreakpoint, .removeAllBreakpoints, .startOrContinueDebug, .stopDebug,
             .debugStepOver, .debugStepInto, .debugStepOut:
            return "Debug"
        case .sfccUploadAllCartridges:
            return "SFCC"
        case .trustWorkspace, .exportSettingsProfile, .importSettingsProfile, .showLogs:
            return "Workspace"
        case .runRequestOrQuery:
            return "Editor"
        case .findInFile, .findAndReplace, .toggleComment, .indentLine, .outdentLine,
             .selectNextOccurrence, .findReferences, .renameSymbol, .quickFix,
             .organizeImports, .showCallHierarchy, .showTypeHierarchy,
             .refactorThis, .refactorExtract, .refactorInline, .refactorMove, .refactorRewrite, .safeDelete,
             .inlineEdit,
             .moveLineUp, .moveLineDown, .copyLineUp, .copyLineDown, .deleteLine,
             .fold, .unfold, .toggleFold, .foldAll, .unfoldAll, .goToMatchingBracket,
             .foldLevel1, .foldLevel2, .foldLevel3, .foldLevel4, .foldLevel5, .foldLevel6, .foldLevel7,
             .sortLinesAscending, .sortLinesDescending, .reverseLines, .removeDuplicateLines,
             .trimTrailingWhitespace, .joinLines, .transformToUppercase, .transformToLowercase,
             .transformToTitlecase, .insertCursorAbove, .insertCursorBelow,
             .columnSelectUp, .columnSelectDown, .columnSelectLeft, .columnSelectRight, .expandEmmet,
             .triggerInlineSuggestion, .acceptInlineSuggestionLine, .triggerNextEdit:
            return "Editor"
        }
    }
}

// MARK: - KeyCombo

struct KeyCombo: Equatable, Hashable, Codable, Sendable {
    var key: String      // lowercase char or special name ("backtick", "tab", "f1"…)
    var command: Bool = false
    var shift:   Bool = false
    var option:  Bool = false
    var control: Bool = false

    // MARK: Display

    var displayString: String {
        var s = ""
        if control { s += "⌃" }
        if option  { s += "⌥" }
        if shift   { s += "⇧" }
        if command { s += "⌘" }
        switch key {
        case "backtick": s += "`"
        case "tab":      s += "⇥"
        case "enter":    s += "↩"
        case "escape":   s += "⎋"
        case "delete":   s += "⌫"
        case "up":       s += "↑"
        case "down":     s += "↓"
        case "left":     s += "←"
        case "right":    s += "→"
        default:         s += key.uppercased()
        }
        return s
    }

    // MARK: VS Code JSON format ("cmd+shift+e")

    var vsCodeString: String {
        var parts: [String] = []
        if control { parts.append("ctrl") }
        if option  { parts.append("alt") }
        if shift   { parts.append("shift") }
        if command { parts.append("cmd") }
        parts.append(key)
        return parts.joined(separator: "+")
    }

    static func from(vsCodeString s: String) -> KeyCombo? {
        let parts = s.lowercased().split(separator: "+").map(String.init)
        guard let key = parts.last else { return nil }
        let mods = Set(parts.dropLast())
        return KeyCombo(
            key: key,
            command: mods.contains("cmd"),
            shift:   mods.contains("shift"),
            option:  mods.contains("alt"),
            control: mods.contains("ctrl")
        )
    }

    // MARK: NSEvent parsing

    /// Primitive-based factory — safe to call from @Sendable contexts because
    /// no NSEvent crosses the actor boundary; only UInt16/UInt/String do.
    static func from(keyCode: UInt16, modRaw: UInt, chars: String) -> KeyCombo? {
        let flags = NSEvent.ModifierFlags(rawValue: modRaw)
            .intersection([.command, .shift, .option, .control])
        let key = Self.keyName(for: keyCode, chars: chars)
        guard let key else { return nil }
        return KeyCombo(
            key: key,
            command: flags.contains(.command),
            shift:   flags.contains(.shift),
            option:  flags.contains(.option),
            control: flags.contains(.control)
        )
    }

    private static func keyName(for keyCode: UInt16, chars: String) -> String? {
        switch keyCode {
        case 50: return "backtick";  case 48: return "tab"
        case 36: return "enter";     case 53: return "escape"
        case 51: return "delete";    case 117: return "forwarddelete"
        case 126: return "up";       case 125: return "down"
        case 123: return "left";     case 124: return "right"
        case 115: return "home";     case 119: return "end"
        case 116: return "pageup";   case 121: return "pagedown"
        case 122: return "f1";  case 120: return "f2"
        case 99:  return "f3";  case 118: return "f4"
        case 96:  return "f5";  case 97:  return "f6"
        case 98:  return "f7";  case 100: return "f8"
        case 101: return "f9";  case 109: return "f10"
        case 103: return "f11"; case 111: return "f12"
        default:
            let c = chars.lowercased()
            return c.isEmpty ? nil : c
        }
    }

    static func from(_ event: NSEvent) -> KeyCombo? {
        from(keyCode: event.keyCode,
             modRaw: event.modifierFlags.rawValue,
             chars: event.charactersIgnoringModifiers ?? "")
    }
}

// MARK: - KeyBinding

struct KeyBinding: Identifiable, Codable, Sendable {
    var id: String { action.rawValue }
    var action: KeyAction
    var combo: KeyCombo?
    var isCustomized: Bool = false

    // MARK: VS Code macOS defaults

    static let vscodeDefaults: [KeyBinding] = [
        // File
        KeyBinding(action: .saveFile,          combo: KeyCombo(key: "s",   command: true)),
        KeyBinding(action: .newFile,           combo: KeyCombo(key: "n",   command: true)),
        KeyBinding(action: .closeTab,          combo: KeyCombo(key: "w",   command: true)),
        KeyBinding(action: .reopenClosedTab,   combo: KeyCombo(key: "t",   command: true, shift: true)),
        KeyBinding(action: .showLocalHistory,  combo: KeyCombo(key: "h",   command: true, option: true)),
        // View
        KeyBinding(action: .toggleSidebar,     combo: KeyCombo(key: "b",   command: true)),
        KeyBinding(action: .toggleTerminal,    combo: KeyCombo(key: "backtick", control: true)),
        KeyBinding(action: .newTerminal,       combo: KeyCombo(key: "backtick", shift: true, control: true)),
        KeyBinding(action: .showExplorer,      combo: KeyCombo(key: "e",   command: true, shift: true)),
        KeyBinding(action: .showSourceControl, combo: KeyCombo(key: "g",   command: true, shift: true)),
        KeyBinding(action: .showSearch,        combo: KeyCombo(key: "f",   command: true, shift: true)),
        KeyBinding(action: .searchByMeaning,   combo: nil),
        KeyBinding(action: .showDatabase,      combo: nil),
        KeyBinding(action: .showClaude,        combo: KeyCombo(key: "a",   command: true, shift: true)),
        KeyBinding(action: .claudeAddContext,  combo: KeyCombo(key: "l",   command: true)),
        // Unbound: ⌘. is Quick Fix, as in VS Code. Esc in the Claude panel
        // and its Stop button still end a turn.
        KeyBinding(action: .claudeInterrupt,   combo: nil),
        // The Claude Code extension's own defaults.
        KeyBinding(action: .claudeFocusInput,  combo: KeyCombo(key: "escape", command: true)),
        KeyBinding(action: .claudeNewConversation, combo: KeyCombo(key: "escape", command: true, shift: true)),
        KeyBinding(action: .claudeInsertMention, combo: KeyCombo(key: "k", option: true)),
        // Shift+Tab, as in the CLI; only while Claude's input has focus.
        KeyBinding(action: .claudeCycleMode,   combo: KeyCombo(key: "tab", shift: true)),
        KeyBinding(action: .claudeToggleFocusView, combo: KeyCombo(key: "f", option: true, control: true)),
        // No default key, as in the extension; bindable.
        KeyBinding(action: .claudeFocusLastMessage, combo: nil),
        // Command palette only, as the extension's "Claude Code: Show Logs".
        KeyBinding(action: .claudeShowLogs, combo: nil),
        KeyBinding(action: .claudeCreateWorktree, combo: nil),
        KeyBinding(action: .newBackgroundAgent, combo: nil),
        KeyBinding(action: .showBackgroundAgents, combo: nil),
        // Navigation
        KeyBinding(action: .quickOpen,         combo: KeyCombo(key: "p",   command: true)),
        KeyBinding(action: .commandPalette,    combo: KeyCombo(key: "p",   command: true, shift: true)),
        KeyBinding(action: .nextTab,           combo: KeyCombo(key: "tab", control: true)),
        KeyBinding(action: .previousTab,       combo: KeyCombo(key: "tab", shift: true, control: true)),
        KeyBinding(action: .goToLine,          combo: KeyCombo(key: "g",   control: true)),
        KeyBinding(action: .goToSymbol,        combo: KeyCombo(key: "o",   command: true, shift: true)),
        KeyBinding(action: .runTask,           combo: KeyCombo(key: "r",   command: true, option: true)),
        KeyBinding(action: .goToWorkspaceSymbol, combo: KeyCombo(key: "t", command: true)),
        // Search Everywhere: double-⇧ is unreliable in the key monitor, so ⌥⌘O.
        KeyBinding(action: .searchEverywhere,  combo: KeyCombo(key: "o", command: true, option: true)),
        KeyBinding(action: .showRoutes,        combo: nil),
        KeyBinding(action: .showWorkspacePackages, combo: nil),
        KeyBinding(action: .stopTask,          combo: nil),
        KeyBinding(action: .showTesting,       combo: nil),
        KeyBinding(action: .runAllTests,       combo: nil),
        KeyBinding(action: .rerunFailedTests,  combo: nil),
        KeyBinding(action: .runDiagnostics,    combo: nil),
        KeyBinding(action: .npmAudit,          combo: nil),
        KeyBinding(action: .nextProblem,       combo: KeyCombo(key: "f8")),
        // VS Code defaults: ⇧⌥O organize imports, ⇧⌥H call hierarchy.
        KeyBinding(action: .organizeImports,   combo: KeyCombo(key: "o",   shift: true, option: true)),
        KeyBinding(action: .showCallHierarchy, combo: KeyCombo(key: "h",   shift: true, option: true)),
        KeyBinding(action: .showTypeHierarchy, combo: nil),
        KeyBinding(action: .previousProblem,   combo: KeyCombo(key: "f8",  shift: true)),
        // Layout — ⌘\ is VS Code's real macOS default for "Split Editor Right"
        // (plan.md item 22); no existing binding above claims the "\" key.
        KeyBinding(action: .splitEditorRight,  combo: KeyCombo(key: "\\",  command: true)),
        // Zen Mode (plan.md item 28, "C8"). VS Code's real default is the
        // two-key CHORD ⌘K Z, but `KeyCombo` has no chord support anywhere in
        // this codebase (it's a flat modifiers+key struct, and
        // `dispatchKeyInfo` looks up a single combo per keystroke — adding
        // chord sequencing would be a much bigger, riskier change than this
        // feature warrants). ⌃⌘Z is the simpler single-combo alternative the
        // task explicitly allows for this exact situation: unclaimed by any
        // other binding above, and distinct from the OS-level Cmd+Z (Undo)
        // since it also requires Control.
        KeyBinding(action: .toggleZenMode,     combo: KeyCombo(key: "z",   command: true, control: true)),
        // Editor
        KeyBinding(action: .findInFile,        combo: KeyCombo(key: "f",   command: true)),
        KeyBinding(action: .findAndReplace,    combo: KeyCombo(key: "f",   command: true, option: true)),
        KeyBinding(action: .toggleComment,     combo: KeyCombo(key: "/",   command: true)),
        KeyBinding(action: .indentLine,        combo: KeyCombo(key: "]",   command: true)),
        KeyBinding(action: .outdentLine,       combo: KeyCombo(key: "[",   command: true)),
        KeyBinding(action: .selectNextOccurrence, combo: KeyCombo(key: "d", command: true)),
        // Rename Symbol is plain F2, per VS Code, as directed.
        KeyBinding(action: .renameSymbol,       combo: KeyCombo(key: "f2")),
        KeyBinding(action: .quickFix,           combo: KeyCombo(key: ".",  command: true)),
        // Refactor menu: WebStorm's ⌃T. The per-family entries and Safe
        // Delete are palette-only.
        KeyBinding(action: .refactorThis,       combo: KeyCombo(key: "t",  control: true)),
        KeyBinding(action: .refactorExtract,    combo: nil),
        KeyBinding(action: .refactorInline,     combo: nil),
        KeyBinding(action: .refactorMove,       combo: nil),
        KeyBinding(action: .refactorRewrite,    combo: nil),
        KeyBinding(action: .safeDelete,         combo: nil),
        // ⌘K edits the selection with Claude, as in Cursor (Athena has no
        // ⌘K chords to collide with).
        KeyBinding(action: .inlineEdit,         combo: KeyCombo(key: "k",  command: true)),
        // Find All References deliberately deviates from VS Code's plain
        // ⇧F12: on stock Mac keyboard settings ("Use F1, F2, etc. keys as
        // standard function keys" off, the default), F12 alone is the
        // volume-up media key and never reaches the app as a keyDown, so
        // plain ⇧F12 would silently never fire for most users. ⌥⇧F12 avoids
        // that collision — see plan.md item 13's implementation notes.
        KeyBinding(action: .findReferences,     combo: KeyCombo(key: "f12", shift: true, option: true)),
        // Line operations (plan.md item 17, "B7") — exact VS Code macOS defaults.
        KeyBinding(action: .moveLineUp,         combo: KeyCombo(key: "up",   option: true)),
        KeyBinding(action: .moveLineDown,       combo: KeyCombo(key: "down", option: true)),
        KeyBinding(action: .copyLineUp,         combo: KeyCombo(key: "up",   shift: true, option: true)),
        KeyBinding(action: .copyLineDown,       combo: KeyCombo(key: "down", shift: true, option: true)),
        KeyBinding(action: .deleteLine,         combo: KeyCombo(key: "k",    command: true, shift: true)),
        // Folding — VS Code's ⌥⌘[ / ⌥⌘]. Fold All, Unfold All and Fold Level N are
        // chords in VS Code (⌘K ⌘0 / ⌘J / ⌘1…7); chords aren't supported, so they
        // are unbound here and reachable from the command palette.
        KeyBinding(action: .fold,               combo: KeyCombo(key: "[",    command: true, option: true)),
        KeyBinding(action: .unfold,             combo: KeyCombo(key: "]",    command: true, option: true)),
        KeyBinding(action: .toggleFold,         combo: nil),
        KeyBinding(action: .foldAll,            combo: nil),
        KeyBinding(action: .unfoldAll,          combo: nil),
        KeyBinding(action: .foldLevel1,         combo: nil),
        KeyBinding(action: .foldLevel2,         combo: nil),
        KeyBinding(action: .foldLevel3,         combo: nil),
        KeyBinding(action: .foldLevel4,         combo: nil),
        KeyBinding(action: .foldLevel5,         combo: nil),
        KeyBinding(action: .foldLevel6,         combo: nil),
        KeyBinding(action: .foldLevel7,         combo: nil),
        KeyBinding(action: .goToMatchingBracket, combo: KeyCombo(key: "\\", command: true, shift: true)),
        // Line transforms, multi-cursor and Emmet. Ids follow VS Code; VS Code
        // has no default key for sort/case/dedupe/trim, so those are palette-only.
        // Emmet expansion is bound to Tab inside the editor's key handler (not a
        // KeyCombo, which would steal Tab everywhere).
        KeyBinding(action: .sortLinesAscending,  combo: nil),
        KeyBinding(action: .sortLinesDescending, combo: nil),
        KeyBinding(action: .reverseLines,        combo: nil),
        KeyBinding(action: .removeDuplicateLines, combo: nil),
        KeyBinding(action: .trimTrailingWhitespace, combo: nil),
        KeyBinding(action: .joinLines,           combo: KeyCombo(key: "j", control: true)),
        KeyBinding(action: .transformToUppercase, combo: nil),
        KeyBinding(action: .transformToLowercase, combo: nil),
        KeyBinding(action: .transformToTitlecase, combo: nil),
        KeyBinding(action: .insertCursorAbove,   combo: KeyCombo(key: "up",   command: true, option: true)),
        KeyBinding(action: .insertCursorBelow,   combo: KeyCombo(key: "down", command: true, option: true)),
        KeyBinding(action: .columnSelectUp,      combo: KeyCombo(key: "up",    command: true, shift: true, option: true)),
        KeyBinding(action: .columnSelectDown,    combo: KeyCombo(key: "down",  command: true, shift: true, option: true)),
        KeyBinding(action: .columnSelectLeft,    combo: KeyCombo(key: "left",  command: true, shift: true, option: true)),
        KeyBinding(action: .columnSelectRight,   combo: KeyCombo(key: "right", command: true, shift: true, option: true)),
        KeyBinding(action: .expandEmmet,         combo: nil),
        // VS Code's ⌥\ asks for a suggestion now. Accept-word (⌘→) and the
        // alternatives (⌥] / ⌥[) are handled by the editor only while a
        // suggestion shows, so those keys keep their meaning otherwise.
        KeyBinding(action: .triggerInlineSuggestion,    combo: KeyCombo(key: "\\", option: true)),
        KeyBinding(action: .acceptInlineSuggestionLine, combo: nil),
        KeyBinding(action: .triggerNextEdit,            combo: nil),
        // Debug — VS Code's own function keys. Breakpoints had no binding,
        // no menu item and no palette entry at all, so the only way to set
        // one was to know the gutter was clickable.
        KeyBinding(action: .toggleBreakpoint,      combo: KeyCombo(key: "f9")),
        KeyBinding(action: .removeAllBreakpoints,  combo: nil),
        KeyBinding(action: .trustWorkspace,        combo: nil),
        KeyBinding(action: .exportSettingsProfile, combo: nil),
        KeyBinding(action: .importSettingsProfile, combo: nil),
        KeyBinding(action: .showLogs,              combo: nil),
        KeyBinding(action: .startOrContinueDebug,  combo: KeyCombo(key: "f5")),
        KeyBinding(action: .stopDebug,             combo: KeyCombo(key: "f5", shift: true)),
        KeyBinding(action: .debugStepOver,         combo: KeyCombo(key: "f10")),
        KeyBinding(action: .debugStepInto,         combo: KeyCombo(key: "f11")),
        KeyBinding(action: .debugStepOut,          combo: KeyCombo(key: "f11", shift: true)),
        // ⌘↩ runs the request / query at the caret in a .http / .rest / .sql
        // file. AppState only consumes the key there (see canRunRequestOrQuery).
        KeyBinding(action: .runRequestOrQuery,     combo: KeyCombo(key: "enter", command: true)),
        // SFCC — no default shortcut: it replaces every cartridge on the
        // sandbox, so it is reached deliberately from the palette or the
        // menu rather than by a key that could be hit by accident.
        KeyBinding(action: .sfccUploadAllCartridges, combo: nil),
        // Zoom — default binding is Cmd+= (no shift); Cmd++ also triggers it (see dispatchKeyInfo)
        KeyBinding(action: .zoomIn,            combo: KeyCombo(key: "=",   command: true)),
        KeyBinding(action: .zoomOut,           combo: KeyCombo(key: "-",   command: true)),
        KeyBinding(action: .resetZoom,         combo: KeyCombo(key: "0",   command: true)),
    ]

    // Ordered category list for display
    static let categories: [String] = ["File", "View", "Navigation", "Editor"]
}
