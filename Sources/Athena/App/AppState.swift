// AppState.swift
// Athena — central observable application state, bound to the main actor.
// Swift 6, strict concurrency.

import SwiftUI
import Foundation
@preconcurrency import AppKit

@Observable
@MainActor
final class AppState {

    // MARK: - Services (actors)

    let fileService: FileService
    let gitService: GitService
    /// Per-file save snapshots (see `AppState+LocalHistory.swift`).
    let localHistoryService = LocalHistoryService()
    /// Presentation + selection state of `LocalHistoryView`.
    var localHistory = LocalHistoryState()
    let claudeSessionStore: ClaudeSessionStore
    let searchService: SearchService
    /// The local index behind search by meaning and @codebase.
    let codebaseIndexService = CodebaseIndexService(lister: CodebaseIndexService.gitLister)
    let settingsService: SettingsService
    let keychainService: KeychainService
    let lspManager: LSPManager
    let keyBindingService: KeyBindingService
    let blameService: GitBlameService
    let importResolver: ImportResolver
    let sfccService: SFCCService
    let sfccWatchService: SFCCWatchService
    let fileWatchService: FileWatchService
    let prettierService: PrettierService
    let postgresService: PostgresService
    let sqliteService: SQLiteService
    let inlineCompletionService: InlineCompletionService
    let toolCheckService = ToolCheckService()

    // MARK: - UI State

    var workspace: WorkspaceModel?
    var openTabs: [TabModel] = []
    var activeTabId: UUID?

    // MARK: - Editor Groups (Split Editor)

    /// The secondary editor pane's tab state (plan.md item 22, "Split
    /// Editor Right"). `nil` means single-pane — `openTabs`/`activeTabId`
    /// above ARE the primary group's state (see `EditorGroupSide`'s doc
    /// comment in SharedTypes.swift). Created by `splitEditorRight()`;
    /// closing its last tab sets this back to `nil` (collapses to
    /// single-pane).
    var secondaryGroup: EditorGroup?
    /// Which pane the user last interacted with (activated a tab in it, or
    /// clicked/moved the cursor in its editor — see `activateTab(_:)` and
    /// `setCursorPosition`). Determines which group "current file" commands
    /// (Cmd+S, Save As, Revert, format-on-save, breadcrumbs, Go to
    /// Symbol/Outline) act on via `focusedTab`. Always `.primary` while
    /// `secondaryGroup == nil`, so single-pane behavior is unaffected.
    var focusedGroup: EditorGroupSide = .primary

    /// Most recently closed file tabs, newest last — popped by Reopen Closed
    /// Editor (⇧⌘T). Capped at `closedTabLimit`.
    /// Missing tools to tell the user about; see `AppState+ToolChecks`.
    var toolNotices: [ToolNotice] = []
    var recentlyClosedTabs: [ClosedTab] = []
    /// Files double-clicked while their preview open was still reading the
    /// file; `openFile` opens them permanent instead. See `keepOpen(_:)`.
    @ObservationIgnored var pendingPins: Set<URL> = []
    /// Asked before switching projects closes tabs with unsaved changes;
    /// given their titles. A test replaces it — the default is a modal alert.
    @ObservationIgnored var askAboutUnsavedTabs: @MainActor ([String]) -> UnsavedTabsChoice = AppState.askAboutUnsavedTabsWithAlert
    /// Above zero while a project is being switched: the tab layout is
    /// half-torn-down then, so it must not be saved as either project's.
    @ObservationIgnored var workspaceSwitchDepth = 0
    // Hot exit (see AppState+Session.swift).
    @ObservationIgnored var sessionStore = SessionStore()
    @ObservationIgnored var pendingSessionSnapshot: SessionSnapshot?
    @ObservationIgnored var sessionAutosaveEnabled = false
    @ObservationIgnored var sessionAutosaveTask: Task<Void, Never>?
    static let closedTabLimit = 30

    /// Every assignment (workspace open/close, file-watcher rebuild, the
    /// sidebar's create/rename/delete/expand paths) re-derives the cached
    /// ⌘P index — the sidebar mutates this directly, so `didSet` is the one
    /// place that sees all of them.
    var fileTree: [FileNode] = [] {
        didSet { scheduleQuickOpenIndexRebuild() }
    }

    /// Prebuilt, path-sorted ⌘P candidates for `fileTree` (see
    /// `makeQuickOpenIndex`). Built off the main thread when the tree
    /// changes so opening the palette and every keystroke only rank
    /// precomputed entries. `quickOpenIndexVersion` bumps on each rebuild so
    /// an open palette can re-rank (`QuickOpenEntry` isn't `Equatable`).
    private(set) var quickOpenIndex: [QuickOpenEntry] = []
    private(set) var quickOpenIndexVersion: Int = 0
    var gitStatus: GitStatus = GitStatus()
    /// All local + remote-tracking branches for the current workspace, kept
    /// fresh opportunistically by `refreshGitStatus()`. Powers the
    /// branch-switcher menu in `StatusBarView` (plan.md item 20 point 1).
    var branches: [GitBranch] = []
    var searchResults: [SearchResult] = []
    var diagnostics: [URL: [Diagnostic]] = [:]
    var activeSidebarPanel: SidebarPanel = .files
    var showSidebar: Bool = true
    var showBottomPanel: Bool = false
    /// Distraction-free mode (plan.md item 28, "C8") — hides the activity
    /// bar, sidebar, tab bar, and status bar, leaving just the editor
    /// content (centered with a max width, VS Code-style). Deliberately a
    /// plain bool rather than deriving from `showSidebar`/`showBottomPanel`
    /// etc.: toggling Zen mode off must restore whichever of those the user
    /// had before entering it, so their own state has to be preserved
    /// untouched underneath (`MainWindowView`/`EditorContainerView` gate on
    /// `showSidebar && !isZenMode` etc., not one flag stomping the other).
    var isZenMode: Bool = false
    var activeBottomPanel: BottomPanel = .terminal
    var sidebarWidth: CGFloat = 260
    var bottomPanelHeight: CGFloat = 220
    /// The bottom panel fills the whole editor column (VS Code's "Maximize
    /// Panel Size"); `bottomPanelHeight` is kept for when it is restored.
    var isBottomPanelMaximized: Bool = false
    /// Width of the terminal list beside the terminal, in unzoomed points.
    var terminalListWidth: CGFloat = 170
    var statusMessage: String = ""
    var searchQuery: String = ""
    var commitMessage: String = ""
    /// `git stash list`, refreshed with status. Shown as a section in the
    /// Source Control panel.
    var gitStashes: [GitStash] = []
    /// True while a push/pull/fetch runs, so the panel can disable the
    /// buttons and show progress instead of letting a second sync start.
    var isGitSyncing: Bool = false
    /// The ⌘K edit in progress, if any (one at a time).
    var inlineEdit: InlineEditSession?
    @ObservationIgnored var inlineEditTask: Task<Void, Never>?
    /// Bumped to focus the ⌘K bar's field.
    var inlineEditFocusRequest = 0
    /// The editor's synchronous answer while an accepted edit is applied.
    @ObservationIgnored var inlineEditApplyResult: Bool?
    /// Search by meaning: its results, and whether it's running.
    /// The Search panel searches by meaning instead of by text.
    var searchByMeaning = false
    /// Bumped to focus the Search panel's field.
    var searchFocusRequest = 0
    var codebaseSearchHits: [CodebaseHit] = []
    var isSearchingCodebase = false
    /// The query the hits are for.
    var codebaseSearchQuery = ""
    @ObservationIgnored var codebaseSearchTask: Task<Void, Never>?
    /// Claude's search terms per question, for this run of the app.
    @ObservationIgnored var codebaseExpansions: [String: String] = [:]
    /// Claude is writing the commit message (Source Control ✨).
    var isGeneratingCommitMessage = false
    @ObservationIgnored var commitMessageTask: Task<Void, Never>?
    /// Source Control panel toggle between Changes and History — lives here
    /// (not in the view) so "File History" from a file row can switch it.
    var gitPanelShowsHistory: Bool = false
    /// Merge/rebase state, tags, graph, PR status (see `AppState+GitAdvanced.swift`).
    var gitExtras = GitExtrasState()
    let githubService = GitHubService()
    var currentTheme: EditorTheme = .athenaMidnight {
        didSet { if currentTheme != oldValue { applyAppearance() } }
    }
    /// User-imported VS Code themes (plan.md item 27, "G4"), persisted via
    /// `settingsService` under the `"customThemes"` key alongside every
    /// other setting. Combined with the built-ins for the theme picker via
    /// `allThemes` — kept separate from `EditorTheme.all` so built-in theme
    /// resolution (`EditorTheme.named(_:)`) stays a pure static lookup.
    var customThemes: [EditorTheme] = []
    var dbConnections: [DBConnection] = []

    // MARK: - DB Data Browser

    /// The connection currently shown in the data-browser sheet, `nil` when
    /// it's closed.
    var dbBrowserConnectionId: UUID?
    var dbBrowserTables: [DBTableRef] = []
    var dbBrowserSelectedTable: DBTableRef?
    var dbBrowserTableData: DBTableData?
    var dbBrowserIsLoading: Bool = false
    var dbBrowserErrorMessage: String?
    /// Query console state for the open browser sheet.
    var dbQueryResult: DBQueryResult?
    var dbQueryIsRunning: Bool = false
    var dbQueryErrorMessage: String?

    var sfccConnections: [SFCCConnection] = []
    var sfccAvailableLogs: [String] = []
    var sfccSelectedLog: String = ""
    var sfccLogContent: String = ""
    var sfccLogOffset: Int = 0
    @ObservationIgnored private var sfccLogTask: Task<Void, Never>?
    /// Upload activity feed (bottom panel → SFCC Logs → "Uploads"), newest
    /// first, capped at 500. Every entry is also appended to the durable
    /// on-disk log at `SFCCService.uploadLogFileURL`.
    var sfccUploadLog: [SFCCUploadRecord] = []
    @ObservationIgnored private var sfccWatchTask: Task<Void, Never>?
    /// The cartridges root the FSEvents watch currently covers — lets
    /// `restartSFCCAutoUpload()` no-op when nothing relevant changed instead
    /// of dropping and re-arming the stream (and its event window) each time.
    @ObservationIgnored private var sfccWatchRoot: URL?

    // MARK: - Terminal Sessions

    /// Every open terminal tab (plan.md item 21). Defaults to a single
    /// session at launch so a user who never touches this feature sees the
    /// same single-terminal behavior as before — see `init`.
    var terminalSessions: [TerminalSession] = []
    var activeTerminalSessionId: UUID?
    /// Monotonically increasing per launch (never reused, unlike
    /// `terminalSessions.count`) so two sessions never collide on the same
    /// default title after one is closed and a new one is opened in between.
    @ObservationIgnored private var terminalSessionSequence: Int = 0

    // MARK: - Drizzle + AI Completion
    let drizzleService: DrizzleCompletionService = DrizzleCompletionService()
    var claudeAPIKey: String = ""
    var ghostTextProvider: GhostTextProvider = .none
    /// Per-language language-server launch overrides (Settings, Language Servers).
    var languageServerOverrides: [Language: LanguageServerOverride] = [:]
    // 127.0.0.1, not "localhost": Ollama binds IPv4 only, but "localhost"
    // resolves to the IPv6 loopback (::1) first on many Macs — URLSession
    // hard-fails on that refused IPv6 attempt instead of falling back to
    // IPv4 the way curl does, surfacing as "Ollama unreachable" even though
    // the server is healthy and reachable. Skipping DNS entirely avoids it.
    static let defaultOllamaEndpoint = "http://127.0.0.1:11434"
    static let defaultOllamaModel    = "qwen2.5-coder:7b"
    var ollamaEndpoint:    String = defaultOllamaEndpoint
    var ollamaModel:       String = defaultOllamaModel
    /// A second local provider — any server speaking the OpenAI
    /// `/v1/completions` shape (LM Studio, llama.cpp `server`, vLLM, …).
    /// `localOAIEndpoint` is expected to include the `/v1` prefix those
    /// servers use, e.g. `http://127.0.0.1:1234/v1`.
    var localOAIEndpoint: String = ""
    var localOAIModel:    String = ""
    var localOAIAPIKey:   String = ""
    /// Tunables that used to be hardcoded in `requestOllamaInlineCompletion`
    /// / `GhostTextController` — surfaced in Settings once there was a
    /// second local provider to share them with.
    var ghostTextTemperature: Double = 0.1
    var ghostTextMaxTokens:   Int    = 96
    var ghostTextDebounceMs:  Int    = 700
    /// Gives ghost text context beyond the code around the caret: the
    /// file's imports and enclosing symbol, outlines of imported files,
    /// language-server definitions, and similar code from open tabs (see
    /// `gatherInlineContext`). Off skips that work entirely — useful when it
    /// hurts latency more than it helps on a slow, CPU-only local model.
    var includeGhostTextContext: Bool = true
    /// Whether code from *other* files may be sent to the cloud provider.
    /// Off by default: with it off, Claude sees only the file being edited.
    /// Local providers never leave the machine and always get the context.
    var ghostTextShareContextWithCloud: Bool = false
    /// Languages (raw values) where ghost text is never requested.
    var ghostTextDisabledLanguages: Set<String> = []
    /// Cap on cloud ghost-text requests per calendar day; 0 means no cap.
    var ghostTextCloudDailyLimit: Int = 2000
    /// Cloud requests used today, persisted so the cap survives relaunch.
    var ghostTextCloudUsage = GhostTextCloudUsage()
    /// Experimental: predict the next edit elsewhere in the file (Claude only).
    var nextEditPredictionEnabled: Bool = false
    /// Requests in flight — the status bar shows a spinner while > 0.
    var inlineCompletionsInFlight: Int = 0
    /// This session's suggestions shown and accepted (Settings → AI).
    var ghostTextShownCount: Int = 0
    var ghostTextAcceptedCount: Int = 0
    /// No cloud request before this (set from a 429/529 `retry-after`).
    @ObservationIgnored var cloudBackoffUntil: Date?
    @ObservationIgnored var lastCloudRequestAt: Date?
    /// Definition snippets from the language server, by file + identifier.
    @ObservationIgnored var definitionSnippetCache: [String: (snippet: InlineContextSnippet?, at: Date)] = [:]
    /// Outlines of imported files, by path, valid while the mtime matches.
    @ObservationIgnored var importOutlineCache: [String: (modified: Date, outline: String)] = [:]

    // MARK: - NPM Scripts
    var npmPackages: [NPMPackageInfo] = []
    var scriptOutput: String = ""
    var runningScriptKeys: Set<String> = []
    @ObservationIgnored private var runningScriptProcesses: [String: Process] = [:]
    let npmScriptService: NPMScriptService = NPMScriptService()
    let trust: TrustCenter          // Workspace Trust — see AppState+Trust.swift
    let taskCenter = TaskCenter()   // .vscode/tasks.json — see AppState+Tasks.swift
    let testCenter = TestCenter()   // Testing sidebar — see AppState+Tests.swift
    let diagnosticsCenter = DiagnosticsCenter()   // ESLint/Biome/tsc/task feeds — see AppState+Diagnostics.swift
    let breakpointCenter = BreakpointCenter()   // breakpoint options, exception pauses, inline values — see AppState+Breakpoints.swift
    let requestCenter = RequestCenter()         // .http requests + SQL history — see AppState+Requests.swift

    // Selected package + script for the Scripts bottom panel.
    var selectedNPMPackageId:   String? = nil
    var selectedNPMScriptName:  String? = nil

    var selectedNPMPackage: NPMPackageInfo? {
        guard let id = selectedNPMPackageId else { return npmPackages.first }
        return npmPackages.first { $0.id == id } ?? npmPackages.first
    }

    var selectedScriptIsRunning: Bool {
        guard let pkg  = selectedNPMPackage,
              let name = selectedNPMScriptName else { return false }
        return runningScriptKeys.contains(pkg.id + ":" + name)
    }

    // MARK: - Debugger
    var debugState: DebugState = .idle
    var debugBreakpoints: [String: Set<Int>] = [:]   // filePath → line numbers
    var debugStackFrames: [DebugStackFrame] = []
    var debugVariables: [DebugVariable] = []
    var debugCurrentFile: URL? = nil
    var debugCurrentLine: Int? = nil
    var debugOutput: String = ""
    var launchConfigs: [LaunchConfig] = []
    var selectedLaunchConfigId: UUID? = nil
    @ObservationIgnored let debugService: DebugService = DebugService()

    /// The stack frame `DebugSidebarView`'s call-stack list has selected —
    /// `nil` until a pause happens, then defaults to the top/innermost frame
    /// (plan.md item 24). Both watch expressions and the debug console REPL
    /// evaluate against this frame, not just "the debuggee" generically.
    var selectedFrameId: Int? = nil
    /// User-defined watch expressions (plan.md item 24) — persist across
    /// debug steps and re-evaluate every time the debugger pauses.
    var watchExpressions: [WatchExpression] = []
    /// Debug console REPL transcript (plan.md item 24) — one entry per
    /// evaluated expression, shown in `DebugConsoleView`.
    var debugConsoleEntries: [DebugConsoleEntry] = []

    // MARK: - Claude agent sidebar

    var activeClaudeAccount: ClaudeAccount = .personal

    // MARK: Conversations (tabs)

    /// Open conversations, one CLI process each, in tab order.
    var claudeConversations: [ClaudeConversation]
    /// The conversation on screen.
    var activeClaudeConversationId: UUID?
    /// While set, the `claude…` properties below read and write this
    /// conversation instead of the one on screen — how a background tab's
    /// events and late task results land in their own conversation.
    @ObservationIgnored var claudeConversationOverride: ClaudeConversation?
    /// The session manager and what it remembers (groups, archive, unread).
    var claudeSessionManagerOpen: Bool = false
    var claudeSessionLibrary = ClaudeSessionLibrary()
    @ObservationIgnored var claudeSessionLibraryService = ClaudeSessionLibraryService()
    /// "Start new session in this group": the tab, and the group its session
    /// joins once the CLI names it.
    @ObservationIgnored var claudePendingGroupForNewSession: (conversation: UUID, group: UUID)?
    /// Archive sessions after this many days without activity
    /// (VS Code's `archiveInactiveSessions`); 0 turns it off.
    var claudeArchiveInactiveDays: Int = 14
    /// Sessions of closed tabs, newest last, for ⌘⇧T.
    @ObservationIgnored var claudeClosedSessionIds: [String] = []
    /// The last thing closed was a Claude tab, so ⌘⇧T reopens that.
    @ObservationIgnored var claudeLastClosedWasConversation = false

    var claudeActiveConversation: ClaudeConversation {
        claudeConversations.first { $0.id == activeClaudeConversationId } ?? claudeConversations[0]
    }
    /// The conversation the `claude…` properties refer to right now.
    var claudeTarget: ClaudeConversation { claudeConversationOverride ?? claudeActiveConversation }

    /// Runs `body` with the `claude…` properties pointing at `conversation`.
    @discardableResult
    func withClaudeConversation<T>(_ conversation: ClaudeConversation, _ body: () throws -> T) rethrows -> T {
        let previous = claudeConversationOverride
        claudeConversationOverride = conversation
        defer { claudeConversationOverride = previous }
        return try body()
    }

    // MARK: Per-conversation state (the conversation in `claudeTarget`)

    var claudeAgentService: ClaudeAgentService { claudeTarget.service }
    var claudeAgentTasks: [ClaudeAgentTask] {
        get { claudeTarget.claudeAgentTasks }
        set { claudeTarget.claudeAgentTasks = newValue }
    }
    var claudeSideThread: [ClaudeSideExchange] {
        get { claudeTarget.claudeSideThread }
        set { claudeTarget.claudeSideThread = newValue }
    }
    var claudeSideQuestionOpen: Bool {
        get { claudeTarget.claudeSideQuestionOpen }
        set { claudeTarget.claudeSideQuestionOpen = newValue }
    }
    /// Return breaks the line and ⌘/⌃↩ sends (VS Code's `useCtrlEnterToSend`).
    var claudeUseCtrlEnterToSend: Bool = false
    /// Save an open file before Claude reads or writes it (VS Code's `autosave`).
    var claudeAutosaveEnabled: Bool = true
    /// Environment every Claude process starts with (VS Code's
    /// `environmentVariables`); new sessions pick changes up.
    var claudeEnvironmentVariables: [ClaudeEnvironmentVariable] = []
    /// ⌘N in the Claude panel starts a new conversation (VS Code's
    /// `enableNewConversationShortcut`, off by default).
    var claudeNewConversationShortcut: Bool = false
    /// ⇧⌘T reopens a just-closed Claude tab (VS Code's
    /// `enableReopenClosedSessionShortcut`, on by default).
    var claudeReopenClosedSessionShortcut: Bool = true
    /// A restored tab whose turn was cut off continues it (VS Code's
    /// `continueAfterReload`).
    var claudeContinueAfterReload: Bool = true
    /// @-mentions skip what .gitignore ignores (VS Code's `respectGitIgnore`).
    var claudeRespectGitIgnore: Bool = true
    /// What an @-mention offers: ripgrep's list (files and folders), else
    /// the file tree's files.
    var claudeMentionIndex: [QuickOpenEntry] = []
    @ObservationIgnored var claudeMentionIndexKey: String?
    @ObservationIgnored var claudeMentionIndexTask: Task<Void, Never>?
    @ObservationIgnored let claudeMentionFileService = ClaudeMentionFileService()
    /// Word suggestions above the composer; learnt from sent prompts, the
    /// open conversation and file names.
    var claudeWordSuggestionsEnabled: Bool = true
    var claudeWordModel: ClaudeWordModel = .empty
    @ObservationIgnored var claudeWordModelKey: String?
    @ObservationIgnored var claudeWordModelTask: Task<Void, Never>?
    /// Sent prompts (oldest first), once read from disk.
    @ObservationIgnored var claudePromptHistory: [String]?
    @ObservationIgnored let claudePromptHistoryService = ClaudePromptHistoryService()
    /// "Learn Claude Code": milestones done, and whether it was finished.
    var claudeOnboardingCompleted: Set<String> = []
    var claudeOnboardingDismissed: Bool = false
    /// Never show the checklist (VS Code's `hideOnboarding`).
    var claudeHideOnboarding: Bool = false
    /// The checklist's X: hidden until the header's Learn button.
    var claudeOnboardingCardClosed: Bool = false
    /// A prompt was ever sent: the empty conversation then shows a random
    /// tip instead of the first-run line (the extension's first-run flag).
    var claudeFirstRunBypassed: Bool = false
    /// "Create Worktree": the name dialog and its progress.
    var claudeWorktreeDialogOpen: Bool = false
    var claudeWorktreeCreating: Bool = false
    var claudeWorktreeError: String?
    @ObservationIgnored let claudeWorktreeService = ClaudeWorktreeService()
    /// Background agents (AppState+BackgroundAgents.swift).
    @ObservationIgnored let backgroundAgentService = BackgroundAgentService()
    var backgroundAgents: [BackgroundAgentRecord] = []
    /// Agent name → the Claude tab running it.
    var backgroundAgentConversations: [String: UUID] = [:]
    var backgroundAgentDialogOpen = false
    var backgroundAgentsOpen = false
    var backgroundAgentStarting = false
    var backgroundAgentError: String?
    /// Agent name → what it's doing now ("Committing…").
    var backgroundAgentBusy: [String: String] = [:]
    /// Agent name → the last action's result or error.
    var backgroundAgentMessages: [String: String] = [:]
    /// Agent name → files it changed, as last read.
    var backgroundAgentChanges: [String: [BackgroundAgentChange]] = [:]
    /// The Claude log sheet ("Claude: Show Logs").
    var claudeLogsOpen: Bool = false
    /// Who the CLI is signed in as (`claude auth status`); nil until asked.
    var claudeAuthStatus: ClaudeAuthStatus?
    /// The sign-in screen, when it shows (signed out, or Switch account).
    var claudeLoginStep: ClaudeLoginStep?
    var claudeLoginError: String?
    @ObservationIgnored var claudeLoginTask: Task<Void, Never>?
    /// Never offer the sign-in screen by itself (VS Code's `disableLoginPrompt`).
    var claudeDisableLoginPrompt: Bool = false
    /// Executable that launches the CLI (VS Code's `claudeProcessWrapper`).
    var claudeProcessWrapper: String = ""
    var claudeLaunchSettings: ClaudeLaunchSettings {
        ClaudeLaunchSettings(environmentVariables: claudeEnvironmentVariables, processWrapper: claudeProcessWrapper)
    }
    /// The agent map, when open.
    var claudeAgentMapOpen: Bool = false
    var claudeTimeline: [ClaudeTimelineItem] {
        get { claudeTarget.claudeTimeline }
        set { claudeTarget.claudeTimeline = newValue }
    }
    var claudeIsStreaming: Bool {
        get { claudeTarget.claudeIsStreaming }
        set { claudeTarget.claudeIsStreaming = newValue }
    }
    var claudeStatus: String {
        get { claudeTarget.claudeStatus }
        set { claudeTarget.claudeStatus = newValue }
    }
    var claudeSessionInfo: ClaudeSessionInfo? {
        get { claudeTarget.claudeSessionInfo }
        set { claudeTarget.claudeSessionInfo = newValue }
    }
    var claudeSlashCommands: [ClaudeSlashCommand] {
        get { claudeTarget.claudeSlashCommands }
        set { claudeTarget.claudeSlashCommands = newValue }
    }
    var claudePendingPermissions: [ClaudePermissionRequest] {
        get { claudeTarget.claudePendingPermissions }
        set { claudeTarget.claudePendingPermissions = newValue }
    }
    var claudePlanComments: [String: [ClaudePlanComment]] {
        get { claudeTarget.claudePlanComments }
        set { claudeTarget.claudePlanComments = newValue }
    }
    var claudeQueuedMessages: [String] {
        get { claudeTarget.claudeQueuedMessages }
        set { claudeTarget.claudeQueuedMessages = newValue }
    }
    var claudeModel: ClaudeModelOption {
        get { claudeTarget.claudeModel }
        set { claudeTarget.claudeModel = newValue }
    }
    var claudePermissionMode: ClaudePermissionMode {
        get { claudeTarget.claudePermissionMode }
        set { claudeTarget.claudePermissionMode = newValue }
    }
    var claudeSessionCostUSD: Double {
        get { claudeTarget.claudeSessionCostUSD }
        set { claudeTarget.claudeSessionCostUSD = newValue }
    }
    var claudeSessionTokens: Int {
        get { claudeTarget.claudeSessionTokens }
        set { claudeTarget.claudeSessionTokens = newValue }
    }
    var claudePendingAttachments: [ClaudeAttachment] {
        get { claudeTarget.claudePendingAttachments }
        set { claudeTarget.claudePendingAttachments = newValue }
    }
    var claudePendingContexts: [ClaudeContextRef] {
        get { claudeTarget.claudePendingContexts }
        set { claudeTarget.claudePendingContexts = newValue }
    }
    var claudeEventTask: Task<Void, Never>? {
        get { claudeTarget.claudeEventTask }
        set { claudeTarget.claudeEventTask = newValue }
    }
    var claudeBlockIndex: [String: String] {
        get { claudeTarget.claudeBlockIndex }
        set { claudeTarget.claudeBlockIndex = newValue }
    }
    var claudeToolIndex: [String: String] {
        get { claudeTarget.claudeToolIndex }
        set { claudeTarget.claudeToolIndex = newValue }
    }
    var claudeTouchedPaths: Set<String> {
        get { claudeTarget.claudeTouchedPaths }
        set { claudeTarget.claudeTouchedPaths = newValue }
    }
    var claudeIsLoadingHistory: Bool {
        get { claudeTarget.claudeIsLoadingHistory }
        set { claudeTarget.claudeIsLoadingHistory = newValue }
    }
    var claudeSessionGeneration: Int {
        get { claudeTarget.claudeSessionGeneration }
        set { claudeTarget.claudeSessionGeneration = newValue }
    }
    var claudeContextUsage: ClaudeContextUsage? {
        get { claudeTarget.claudeContextUsage }
        set { claudeTarget.claudeContextUsage = newValue }
    }
    var claudeThinkingEnabled: Bool {
        get { claudeTarget.claudeThinkingEnabled }
        set { claudeTarget.claudeThinkingEnabled = newValue }
    }
    var claudeLastAssistantUuid: String? {
        get { claudeTarget.claudeLastAssistantUuid }
        set { claudeTarget.claudeLastAssistantUuid = newValue }
    }
    var claudeAwaitingReplay: [ClaudeAwaitingReplay] {
        get { claudeTarget.claudeAwaitingReplay }
        set { claudeTarget.claudeAwaitingReplay = newValue }
    }
    var claudeNextTurnNotes: [String] {
        get { claudeTarget.claudeNextTurnNotes }
        set { claudeTarget.claudeNextTurnNotes = newValue }
    }
    var claudeLastSessionId: String? {
        get { claudeTarget.claudeLastSessionId }
        set { claudeTarget.claudeLastSessionId = newValue }
    }
    var claudeEditReview: ClaudeEditReview? {
        get { claudeTarget.claudeEditReview }
        set { claudeTarget.claudeEditReview = newValue }
    }
    var claudeComposerDraft: String? {
        get { claudeTarget.claudeComposerDraft }
        set { claudeTarget.claudeComposerDraft = newValue }
    }
    var claudeRatings: [String: ClaudeRating] {
        get { claudeTarget.claudeRatings }
        set { claudeTarget.claudeRatings = newValue }
    }
    var claudeFeedbackMode: ClaudeFeedbackMode {
        get { claudeTarget.claudeFeedbackMode }
        set { claudeTarget.claudeFeedbackMode = newValue }
    }
    var claudeBookmarks: [ClaudeBookmark] {
        get { claudeTarget.claudeBookmarks }
        set { claudeTarget.claudeBookmarks = newValue }
    }
    var claudeExpandedFolds: Set<String> {
        get { claudeTarget.claudeExpandedFolds }
        set { claudeTarget.claudeExpandedFolds = newValue }
    }
    var claudeModels: [ClaudeModelOption] {
        get { claudeTarget.claudeModels }
        set { claudeTarget.claudeModels = newValue }
    }
    var claudeOutputStyles: [String] {
        get { claudeTarget.claudeOutputStyles }
        set { claudeTarget.claudeOutputStyles = newValue }
    }
    var claudeOutputStyle: String? {
        get { claudeTarget.claudeOutputStyle }
        set { claudeTarget.claudeOutputStyle = newValue }
    }
    var claudeEffortLevel: String? {
        get { claudeTarget.claudeEffortLevel }
        set { claudeTarget.claudeEffortLevel = newValue }
    }
    var claudeCLIStatus: String? {
        get { claudeTarget.claudeCLIStatus }
        set { claudeTarget.claudeCLIStatus = newValue }
    }
    var claudeThinkingTokenEstimate: Int? {
        get { claudeTarget.claudeThinkingTokenEstimate }
        set { claudeTarget.claudeThinkingTokenEstimate = newValue }
    }
    var claudePromptCache: ClaudePromptCacheRecord? {
        get { claudeTarget.claudePromptCache }
        set { claudeTarget.claudePromptCache = newValue }
    }
    var claudePromptCacheRequestAt: Date? {
        get { claudeTarget.claudePromptCacheRequestAt }
        set { claudeTarget.claudePromptCacheRequestAt = newValue }
    }
    var claudePromptSuggestion: String? {
        get { claudeTarget.claudePromptSuggestion }
        set { claudeTarget.claudePromptSuggestion = newValue }
    }
    var claudeMCPServers: [ClaudeMCPServer] {
        get { claudeTarget.claudeMCPServers }
        set { claudeTarget.claudeMCPServers = newValue }
    }
    /// Set when the editor has a live selection, offered as a one-click chip.
    var claudeEditorSelection: ClaudeContextRef?
    var showClaudePanel: Bool = false
    var claudePanelWidth: CGFloat = 340

    /// Resumable conversations for this workspace, loaded on demand by the
    /// panel's history menu.
    var claudeRecentSessions: [ClaudeStoredSession] = []
    /// Share the editor selection with each message (VS Code's
    /// `attachSelection`), and the open file's name (`attachOpenFile`).
    var claudeAttachSelection: Bool = true
    var claudeAttachOpenFile: Bool = true
    /// The mode new sessions start in (VS Code's `initialPermissionMode`).
    var claudeInitialPermissionMode: ClaudePermissionMode = .normal
    /// The auto-attached context the user removed with its X; it stays off
    /// until the selection or file changes.
    var claudeDismissedAutoContext: ClaudeContextRef?
    /// Bumped to ask the panel to focus its input (⌘Esc, new conversation).
    var claudeFocusRequest: Int = 0
    /// Mirrors the panel input's focus, so ⌘Esc knows which way to toggle.
    var claudeInputFocused: Bool = false
    /// Claude finished a turn while the panel was hidden — the activity bar
    /// shows VS Code's orange dot until the panel is opened.
    var claudeFinishedWhileHidden: Bool = false
    /// The feedback form, open after a "bad response" or for a report.
    var claudeFeedbackFormOpen: Bool = false
    /// The bookmarks panel beside the conversation.
    var claudeShowBookmarks: Bool = false
    /// The export dialog's content while it is open.
    var claudeExport: ClaudeConversationExport?
    /// Asks the conversation to scroll to this row (bookmarks, rewind picker).
    var claudeScrollTarget: String?
    /// Where bookmarks are kept; tests point it at a temporary folder.
    @ObservationIgnored var claudeBookmarkService = ClaudeBookmarkService()
    /// When each message was sent, with a line where the day changes
    /// (VS Code's `showMessageTimestamps`).
    var claudeShowMessageTimestamps: Bool = true
    /// Focus view: only your prompts and Claude's replies; activity folds
    /// (VS Code's `focusView`, ⌃⌥F).
    var claudeFocusView: Bool = false
    /// Jump to the bottom when you send (VS Code's `scrollToBottomOnSend`).
    var claudeScrollToBottomOnSend: Bool = true
    /// The working indicator's words (VS Code's `spinnerVerbs`): yours added
    /// to the built-in ones, or replacing them.
    var claudeSpinnerVerbsReplace: Bool = false
    var claudeSpinnerVerbs: [String] = []
    /// The output style picker, when open.
    var claudeOutputStylePickerOpen: Bool = false
    /// "Build a custom style".
    var claudeOutputStyleBuilderOpen: Bool = false
    /// Dictation Athena started in the composer and hasn't stopped. AppKit
    /// doesn't say when the system ends it, so leaving the composer resets it.
    var claudeDictationActive: Bool = false
    /// One selection across the conversation's prompts and replies.
    @ObservationIgnored let claudeTranscriptSelection = ClaudeTranscriptSelection()
    /// The user-level styles folder the CLI reads (`initialize`'s
    /// `user_output_styles_dir`).
    var claudeUserOutputStylesDir: String?
    @ObservationIgnored let claudeOutputStyleService = ClaudeOutputStyleService()
    /// Offer Bypass permissions (VS Code's `allowDangerouslySkipPermissions`).
    var claudeAllowBypassPermissions: Bool = false
    /// The MCP servers dialog: its list, the row to show, busy rows, the
    /// server whose browser sign-in is under way, and the last error.
    var claudeMCPDialogOpen: Bool = false
    var claudeMCPFocus: String?
    var claudeMCPBusy: [String: String] = [:]
    var claudeMCPAwaitingAuth: String?
    var claudeMCPError: String?
    /// Hooks, Memory or Slash commands, when open, and what they show.
    var claudeCustomizeDialog: ClaudeCustomizeDialog?
    var claudeHooks: ClaudeHooksListing?
    var claudeMemory: ClaudeMemoryDialog?
    var claudeSkills: [ClaudeSkill] = []
    var claudeCustomizeError: String?
    /// The Sandbox dialog.
    var claudeSandboxOpen: Bool = false
    /// The Claude in Chrome dialog and what it shows.
    var claudeChromeOpen: Bool = false
    var claudeChrome: ClaudeChromeDialog?
    var claudeChromeError: String?
    var claudeChromeNotice: String?
    var claudeChromeSaving: Bool = false
    /// The extension was just opened for installing: say how to connect.
    var claudeChromeInstallHint: Bool = false
    /// Browsers the session's Chrome server can drive; nil while looking.
    var claudeChromeBrowsers: [ClaudeChromeBrowser]?
    var claudeChromeBrowserError: String?
    var claudeChromeBrowserNotice: String?
    var claudeChromeSwitchingTo: String?
    /// Connect Claude in Chrome as a session starts when "Enabled by
    /// default" says so. Live tests turn it off so they never reach the
    /// user's real browser.
    @ObservationIgnored var claudeChromeAutoConnect: Bool = true
    var claudeSandbox: ClaudeSandboxDialog?
    var claudeSandboxError: String?
    /// The Plugins dialog.
    var claudePluginsOpen: Bool = false
    var claudePluginCatalog = ClaudePluginCatalog()
    var claudePluginsError: String?
    var claudePluginBusy: [String: String] = [:]
    var claudePluginPendingCommand: ClaudePluginPendingCommand?
    var claudePluginsNeedRestart: Bool = false
    /// `claude plugin marketplace list`, and what each row is doing now.
    var claudeMarketplaces: [ClaudeMarketplace] = []
    var claudeMarketplaceBusy: [String: String] = [:]
    var claudeMarketplaceError: String?
    /// The permission rules dialog.
    var claudePermissionsDialogOpen: Bool = false
    var claudePermissionRules: ClaudePermissionRules?
    var claudePermissionsError: String?
    /// Runs one-shot `claude …` commands (`mcp add` / `mcp remove`).
    @ObservationIgnored var claudeCLICommandService = ClaudeCLICommandService()
    /// The signed-in account, from `initialize` (Account & usage).
    var claudeAccountInfo = ClaudeAccountInfo(json: nil)
    /// Status, Account & usage or Context usage, when open.
    var claudeInfoDialog: ClaudeInfoDialog?
    /// The rewind dialog, when open.
    var claudeRewindRequest: ClaudeRewindRequest?
    /// "Rewind to…": the list of prompts to restore from.
    var claudeRewindPickerOpen: Bool = false
    /// The CLI's `timeFormat` / `timeZone` settings, for message times.
    var claudeTimeFormat: ClaudeTimeFormat = .auto
    var claudeTimeZone: TimeZone = .current
    var keyBindings: [KeyBinding] = KeyBinding.vscodeDefaults
    var showQuickOpen: Bool = false
    /// Seeds QuickOpenView's query on presentation — "" for plain file quick-open,
    /// ">" to land directly in command-palette mode (⇧⌘P), "@" for Go to
    /// Symbol (⇧⌘O).
    var quickOpenPrefill: String = ""
    /// ⌘T "Go to Symbol in Workspace" overlay (LSP `workspace/symbol`).
    var showWorkspaceSymbols: Bool = false
    /// Search Everywhere overlay (files, symbols, actions, text).
    var showSearchEverywhere: Bool = false
    /// Generic list palette for Next/Nest routes and workspace packages.
    var frameworkPalette: FrameworkPalette?
    /// Monorepo layout and Tailwind flag, refreshed when a folder opens.
    var workspaceLayout: WorkspaceLayout?
    var isTailwindWorkspace: Bool = false
    @ObservationIgnored let packageVersionService = PackageVersionService()

    // MARK: - Explorer (file tree context menu)

    /// The file picked with "Select for Compare"; "Compare with Selected"
    /// diffs another file against it.
    var compareSelectionURL: URL?
    /// Set by "Find in Folder…" — `SearchPanelView` moves it into its
    /// include filter and clears it.
    var searchIncludePrefill: String?
    /// Items staged with "Cut". The URLs themselves live on the general
    /// pasteboard (so Finder copies paste in too); this only marks that a
    /// paste of exactly these items should move rather than copy.
    @ObservationIgnored var cutFileURLs: [URL] = []

    // MARK: - Diff Viewer

    /// The Git file change currently shown in `DiffViewerView`'s overlay —
    /// `nil` when the viewer isn't presented. Set by `GitPanelView`'s row
    /// click (`openDiffViewer(for:staged:)`), cleared by `closeDiffViewer()`.
    var diffViewerChange: GitFileChange?
    /// Whether `diffViewerChange` was opened from the "Staged Changes"
    /// section — determines whether `openDiffViewer` runs `git diff` or
    /// `git diff --cached`.
    var diffViewerStaged: Bool = false
    /// The commit currently shown in `DiffViewerView`'s overlay when it was
    /// opened from `CommitHistoryView` instead of a working-tree file change
    /// (plan.md item 20 point 2). Mutually exclusive with `diffViewerChange`
    /// — whichever `openDiffViewer` variant runs most recently clears the
    /// other.
    var diffViewerCommit: GitCommit?
    var diffViewerParsedDiff: ParsedDiff = .empty
    var diffViewerIsLoading: Bool = false
    var diffViewerErrorMessage: String?

    /// `DiffViewerView`'s presentation flag — mirrors `showQuickOpen`'s
    /// "state drives visibility" pattern via a computed property instead of a
    /// second bool that could drift out of sync with `diffViewerChange`/
    /// `diffViewerCommit`.
    var showDiffViewer: Bool { diffViewerChange != nil || diffViewerCommit != nil }

    // MARK: - Find All References / Rename Symbol

    /// Results of the most recent "Find All References" (⌥⇧F12), shown in
    /// `ReferencesPanelView`. Reuses `SearchResult` (mapped from each
    /// `DefinitionLocation` by reading that file's line content) so the
    /// panel can reuse `SearchPanelView`'s exact file-grouped row rendering.
    var referencesResults: [SearchResult] = []
    /// The identifier `referencesResults` was searched for — display only.
    var referencesSymbol: String = ""
    var isFindingReferences: Bool = false
    /// A pending cross-view "jump to this location" request — set by
    /// `navigateTo(_:)` (e.g. a References panel row click) and consumed by
    /// `EditorView`/`Coordinator.consumePendingNavigation` once the target
    /// file's content is loaded into the editor.
    var pendingNavigationTarget: NavigationRequest?

    // MARK: - Document Symbols (Go to Symbol / Outline / Breadcrumbs)

    /// The active tab's document-symbol tree — the single source the ⇧⌘O
    /// "Go to Symbol" palette mode, the Outline sidebar panel, and the
    /// breadcrumbs bar (via `breadcrumbPath`) all read from, so none of them
    /// issue their own LSP requests. Kept in sync by `loadDocumentSymbols(for:)`
    /// (refetched on every tab switch) and `scheduleDocumentSymbolsRefresh`
    /// (debounced after edits).
    var documentSymbols: [DocumentSymbol] = []
    /// Per-file cache keyed by path, so switching back to a previously-visited
    /// tab shows its last-known symbol tree instantly while a fresh request
    /// for it is still in flight, rather than a blank Outline/breadcrumb for
    /// the round-trip.
    @ObservationIgnored private var documentSymbolsCache: [String: [DocumentSymbol]] = [:]
    @ObservationIgnored private var documentSymbolsRefreshTask: Task<Void, Never>?

    /// The chain of symbols (outermost → innermost) containing the active
    /// tab's cursor line, derived from `documentSymbols` — feeds the
    /// breadcrumbs bar in `EditorContainerView`. Empty when there's no active
    /// tab, no symbols loaded yet, or the cursor sits outside every symbol's
    /// range.
    var breadcrumbPath: [DocumentSymbol] {
        guard let line = focusedTab?.cursorLine else { return [] }
        return breadcrumbSymbolPath(in: documentSymbols, containingLine: line)
    }

    // Blame data keyed by file path.
    var blameCache: [String: [Int: BlameLine]] = [:]

    // MARK: - Git Gutter Change Indicators

    /// Per-open-file, per-line git change classification relative to
    /// `HEAD` — the source `GutterView`'s change bar reads from (via
    /// `EditorContainerView`/`EditorView`, the same way `diagnostics` is
    /// sourced). Populated by `refreshGitLineChanges(for:)` and
    /// `scheduleGitLineChangesRefresh`.
    var gitLineChanges: [URL: [Int: GitLineChangeType]] = [:]
    @ObservationIgnored private var gitLineChangesRefreshTask: Task<Void, Never>?

    // MARK: - Editor settings (mirrored from SettingsService on launch)
    var editorFontSize:          CGFloat = 14

    /// Scale factor for all UI chrome fonts (sidebar, tabs, panels…).
    /// Derived from editorFontSize so Cmd+= / Cmd+- zooms the whole window.
    var uiScale: CGFloat { editorFontSize / 14.0 }

    /// Returns `base` multiplied by the current UI zoom scale.
    func sf(_ base: CGFloat) -> CGFloat { base * uiScale }
    var editorFontFamily:        String  = "JetBrains Mono"
    var editorFontLigatures:     Bool    = true
    var editorLineHeight:        CGFloat = 1.0
    var editorTabSize:           Int     = 4
    var editorInsertSpaces:      Bool    = true
    var editorWordWrap:          Bool    = false
    var editorLineNumbers:       Bool    = true
    var editorRenderWhitespace:  Bool    = true
    var editorIndentGuides:      Bool    = true
    var editorBracketPairColorization: Bool = true
    var editorStickyScroll:      Bool    = true
    var editorMinimapEnabled:    Bool    = true
    var editorCursorStyle:       String  = "line"
    var editorCursorBlink:       String  = "blink"
    var editorScrollBeyondLastLine: Bool = true
    var editorFormatOnSave:      Bool    = false
    var editorAutoIndent:        Bool    = true
    var editorDetectIndentation: Bool    = true
    /// Files larger than this (KB) open in large-file mode: no highlighting,
    /// minimap, blame or LSP sync. 0 disables large-file mode.
    var largeFileThresholdKB:    Int     = LargeFilePolicy.defaultThresholdKB
    /// Tabs where the user chose "Enable Features Anyway".
    var largeFileOverrides: Set<UUID> = []
    /// Tabs whose large-file banner was dismissed.
    var largeFileBannerDismissed: Set<UUID> = []
    /// Large tabs the language server has not been told about (no `didOpen`
    /// / `didChange`); re-synced with a fresh `didOpen` once they qualify.
    @ObservationIgnored var lspSuspendedTabs: Set<UUID> = []
    var editorTrimTrailingWhitespace: Bool = false
    // LSP extras (Settings → Editor). All off until opted into.
    var editorInlayHints:     Bool = false
    var editorSemanticTokens: Bool = false
    var editorCodeLens:       Bool = false
    var editorLinkedEditing:  Bool = false
    var editorFixAllOnSave:   Bool = false
    /// Call/type hierarchy panel state (see `AppState+LSPExtras.swift`).
    var hierarchyRoots: [HierarchyItem] = []
    var hierarchyChildren: [UUID: [HierarchyItem]] = [:]
    var hierarchyDirection: HierarchyDirection = .incomingCalls
    var isLoadingHierarchy: Bool = false
    var editorInsertFinalNewline: Bool   = false
    var editorUseEditorConfig:   Bool    = true
    /// Resolved .editorconfig settings keyed by file path; cleared whenever
    /// an .editorconfig is saved or the setting changes.
    @ObservationIgnored var editorConfigCache: [String: EditorConfigSettings] = [:]

    // MARK: - Computed

    var activeTab: TabModel? {
        openTabs.first { $0.id == activeTabId }
    }

    // MARK: - Editor Groups (Split Editor)

    /// `side`'s open tabs — primary is `openTabs` directly; secondary is
    /// `secondaryGroup?.tabs`, empty when not split.
    func tabs(in side: EditorGroupSide) -> [TabModel] {
        switch side {
        case .primary:   return openTabs
        case .secondary: return secondaryGroup?.tabs ?? []
        }
    }

    func activeTabId(in side: EditorGroupSide) -> UUID? {
        switch side {
        case .primary:   return activeTabId
        case .secondary: return secondaryGroup?.activeTabId
        }
    }

    func activeTab(in side: EditorGroupSide) -> TabModel? {
        tabs(in: side).first { $0.id == activeTabId(in: side) }
    }

    /// The focused group's active tab — the "current file" group-aware
    /// commands act on. Identical to `activeTab` (primary) while unsplit.
    var focusedTab: TabModel? { activeTab(in: focusedGroup) }

    func setTabs(_ tabs: [TabModel], in side: EditorGroupSide) {
        switch side {
        case .primary:   openTabs = tabs
        case .secondary: secondaryGroup?.tabs = tabs
        }
    }

    func setActiveTabId(_ id: UUID?, in side: EditorGroupSide) {
        switch side {
        case .primary:   activeTabId = id
        case .secondary: secondaryGroup?.activeTabId = id
        }
    }

    /// The group currently holding an open tab with id `id`, if any. Tab
    /// ids are unique per group — `splitEditorRight()` gives the secondary
    /// copy of a file its own fresh `TabModel`/id rather than sharing the
    /// source tab's — so a plain membership check is unambiguous.
    func side(ofTab id: UUID) -> EditorGroupSide? {
        if openTabs.contains(where: { $0.id == id }) { return .primary }
        if secondaryGroup?.tabs.contains(where: { $0.id == id }) == true { return .secondary }
        return nil
    }

    /// The group with an open tab for `url`, if any (used by `openFile` to
    /// reveal/focus an already-open file rather than duplicating it).
    func side(ofOpenFile url: URL) -> EditorGroupSide? {
        if openTabs.contains(where: { $0.fileURL == url }) { return .primary }
        if secondaryGroup?.tabs.contains(where: { $0.fileURL == url }) == true { return .secondary }
        return nil
    }

    private func isFileOpen(_ url: URL) -> Bool {
        openTabs.contains { $0.fileURL == url } || (secondaryGroup?.tabs.contains { $0.fileURL == url } ?? false)
    }

    /// Applies `mutate` to every open tab (in either group) whose `fileURL`
    /// equals `url` — used by URL-driven bulk updates (external file-change
    /// reload, discard changes, workspace search & replace) so a file split
    /// into both groups doesn't leave one pane showing stale content.
    func updateTabs(withFileURL url: URL, _ mutate: (inout TabModel) -> Void) {
        for side: EditorGroupSide in [.primary, .secondary] {
            var groupTabs = tabs(in: side)
            guard let index = groupTabs.firstIndex(where: { $0.fileURL == url }) else { continue }
            mutate(&groupTabs[index])
            setTabs(groupTabs, in: side)
        }
    }

    /// "Split Editor Right" (⌘\, plan.md item 22): opens the focused
    /// group's active tab's file as an INDEPENDENT tab (its own id, cursor,
    /// scroll position) in the secondary group, creating that group first
    /// if this is the first split — matching VS Code, which duplicates the
    /// file into a second, independent tab rather than sharing one `TabModel`
    /// across groups. Repeated ⌘\ on the same file activates the existing
    /// secondary copy instead of piling up duplicates (mirrors `openFile`'s
    /// own open-or-activate rule). No-op for an unsaved Untitled tab (no
    /// `fileURL` to duplicate) or when nothing is focused.
    func splitEditorRight() {
        guard let source = focusedTab, let url = source.fileURL else { return }

        if secondaryGroup == nil {
            secondaryGroup = EditorGroup()
        }

        if let existing = secondaryGroup?.tabs.first(where: { $0.fileURL == url }) {
            secondaryGroup?.activeTabId = existing.id
            focusedGroup = .secondary
            return
        }

        var copy = TabModel(title: source.title)
        copy.fileURL      = url
        copy.content      = source.content
        copy.language     = source.language
        copy.isDirty      = source.isDirty
        copy.cursorLine   = source.cursorLine
        copy.cursorColumn = source.cursorColumn

        secondaryGroup?.tabs.append(copy)
        secondaryGroup?.activeTabId = copy.id
        focusedGroup = .secondary
    }

    /// Explorer "Open to the Side": opens `url` in the secondary group
    /// (creating it on first use). An existing secondary tab for the file is
    /// activated; a file open only in the primary group gets an independent
    /// secondary copy, exactly like `splitEditorRight()`.
    func openFileToSide(_ url: URL) async {
        if secondaryGroup == nil {
            secondaryGroup = EditorGroup()
        }

        if let existing = secondaryGroup?.tabs.first(where: { $0.fileURL == url }) {
            secondaryGroup?.activeTabId = existing.id
            focusedGroup = .secondary
            return
        }

        if let source = openTabs.first(where: { $0.fileURL == url }) {
            var copy = TabModel(title: source.title)
            copy.fileURL  = url
            copy.content  = source.content
            copy.language = source.language
            copy.isDirty  = source.isDirty
            secondaryGroup?.tabs.append(copy)
            secondaryGroup?.activeTabId = copy.id
            focusedGroup = .secondary
            return
        }

        focusedGroup = .secondary
        await openFile(url)

        // A failed read leaves the fresh group empty — collapse it again.
        if secondaryGroup?.tabs.isEmpty == true {
            secondaryGroup = nil
            focusedGroup = .primary
        }
    }

    /// Records `tabId`'s cursor position (in `side`) and makes `side` the
    /// focused group — cursor movement (including a click) is itself a
    /// focus event (plan.md item 22 point 3). Feeds the status bar's
    /// "Ln n Col n", and — via `focusedTab` — the breadcrumbs bar.
    func setCursorPosition(tabId: UUID, in side: EditorGroupSide, line: Int, column: Int) {
        var groupTabs = tabs(in: side)
        guard let index = groupTabs.firstIndex(where: { $0.id == tabId }) else { return }
        groupTabs[index].cursorLine   = line
        groupTabs[index].cursorColumn = column
        setTabs(groupTabs, in: side)
        focusedGroup = side
    }

    // MARK: - Init

    @ObservationIgnored private var keyEventMonitor: Any? = nil
    @ObservationIgnored private var autoSaveTask:    Task<Void, Never>? = nil
    @ObservationIgnored private var diagnosticsTask: Task<Void, Never>? = nil
    @ObservationIgnored private var fileWatchTask:   Task<Void, Never>? = nil
    @ObservationIgnored private var fileTreeRebuildTask: Task<Void, Never>? = nil
    @ObservationIgnored private var quickOpenIndexTask: Task<Void, Never>? = nil

    init(
        fileService: FileService = FileService(),
        gitService: GitService = GitService(),
        claudeAgentService: ClaudeAgentService = ClaudeAgentService(),
        claudeSessionStore: ClaudeSessionStore = ClaudeSessionStore(),
        searchService: SearchService = SearchService(),
        settingsService: SettingsService = SettingsService(),
        keychainService: KeychainService = KeychainService(),
        lspManager: LSPManager = LSPManager(),
        keyBindingService: KeyBindingService = KeyBindingService(),
        blameService: GitBlameService = GitBlameService(),
        importResolver: ImportResolver = ImportResolver(),
        sfccService: SFCCService = SFCCService(),
        sfccWatchService: SFCCWatchService = SFCCWatchService(),
        fileWatchService: FileWatchService = FileWatchService(),
        prettierService: PrettierService = PrettierService(),
        postgresService: PostgresService = PostgresService(),
        sqliteService: SQLiteService = SQLiteService(),
        inlineCompletionService: InlineCompletionService = InlineCompletionService()
    ) {
        self.fileService = fileService
        self.gitService = gitService
        let firstConversation = ClaudeConversation(service: claudeAgentService)
        self.claudeConversations = [firstConversation]
        self.activeClaudeConversationId = firstConversation.id
        self.claudeSessionStore = claudeSessionStore
        self.searchService = searchService
        self.settingsService = settingsService
        self.trust = TrustCenter(settings: settingsService)
        self.keychainService = keychainService
        self.lspManager = lspManager
        self.keyBindingService = keyBindingService
        self.blameService = blameService
        self.importResolver = importResolver
        self.sfccService = sfccService
        self.sfccWatchService = sfccWatchService
        self.fileWatchService = fileWatchService
        self.prettierService = prettierService
        self.postgresService = postgresService
        self.sqliteService = sqliteService
        self.inlineCompletionService = inlineCompletionService

        // The first session is created when the terminal panel is first
        // shown, not here: at init time no workspace has been restored yet,
        // so a shell started now would sit in $HOME for the rest of the
        // session. `ensureTerminalSession()` does it once the workspace is
        // known, and the user still never has to click "+" first.
    }

    // MARK: - Methods

    /// Opens a file URL in a new tab, or activates the existing tab if
    /// already open. If the file is already open in EITHER group, this
    /// reveals it there (switching focus to that group) rather than opening
    /// a duplicate; otherwise it opens into the currently focused group
    /// (`.primary` while unsplit, so single-pane behavior is unchanged —
    /// plan.md item 22). Use `splitEditorRight()` to deliberately open the
    /// same file a second time as an independent tab in the other group.
    ///
    /// `preview` opens it as a preview tab that replaces the group's current
    /// one (explorer single click); any other open makes an already-open
    /// preview tab of the file permanent.
    func openFile(_ url: URL, preview: Bool = false) async {
        if let existingSide = side(ofOpenFile: url),
           let existingId = tabs(in: existingSide).first(where: { $0.fileURL == url })?.id {
            if !preview { pinTab(existingId) }
            setActiveTabId(existingId, in: existingSide)
            focusedGroup = existingSide
            if existingSide == .primary { await persistSession() }
            return
        }

        let side = focusedGroup
        let language = Language.detect(from: url)

        // Image files (plan.md item 26, "G1") never go through the text
        // decode path at all — `FileService.readFile` would happily decode
        // arbitrary binary bytes as ISO-Latin-1 "text" (see its fallback),
        // producing a garbage string that's expensive to hold and never
        // rendered (`ImagePreviewView` reads the file itself via `NSImage`).
        // No LSP hookup either: there's no document content for a language
        // server to reason about.
        guard language != .image else {
            var tab = TabModel(title: url.lastPathComponent)
            tab.fileURL = url
            tab.language = language
            tab.isDirty = false
            tab.isPreview = preview && pendingPins.remove(url) == nil

            placeNewTab(tab, in: side)

            statusMessage = "Opened \(url.lastPathComponent)"
            await fileWatchService.watchFile(url)
            if side == .primary { await persistSession() }
            return
        }

        do {
            let content = try await fileService.readFile(url)
            var tab = TabModel(title: url.lastPathComponent)
            tab.fileURL = url
            tab.content = content
            tab.language = language
            tab.isDirty = false
            tab.isPreview = preview && pendingPins.remove(url) == nil

            placeNewTab(tab, in: side)

            statusMessage = "Opened \(url.lastPathComponent)"
            await fileWatchService.watchFile(url)
            if side == .primary { await persistSession() }

            // Bring up the language server (no-op if none is installed) and tell
            // it about the newly opened document. Fired unstructured so file
            // opening itself stays instant.
            let openedAsLarge = isLargeFile(tab)
            if openedAsLarge { lspSuspendedTabs.insert(tab.id) }
            if let workspace, !openedAsLarge {
                Task {
                    do {
                        try await self.lspManager.startServer(for: language, workspaceURL: workspace.rootURL)
                    } catch {
                        // A silently-swallowed failure here is exactly how a
                        // real regression (a missing `process.run()` in
                        // LSPManager.startServer) shipped across several
                        // releases with completions/hover/etc. completely
                        // dead and nothing to show for it — surface it.
                        self.statusMessage = "Couldn't start \(language.rawValue) language server: \(error.localizedDescription)"
                    }
                    await self.lspManager.didOpen(fileURL: url, content: content)
                    await self.checkLanguageServer(for: language)
                }
            }
        } catch {
            statusMessage = "Error opening \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    /// Resolves `importPath` relative to `currentFileURL` and opens the result.
    func openImportedFile(_ importPath: String, from currentFileURL: URL) async {
        if let resolved = await importResolver.resolve(
            importPath,
            from: currentFileURL,
            workspaceURL: workspace?.rootURL
        ) {
            await openFile(resolved)
        } else {
            statusMessage = "Cannot resolve import: \(importPath)"
        }
    }

    /// Closes the tab with the given ID — looked up in whichever group
    /// currently contains it (see `side(ofTab:)`) — activating an adjacent
    /// tab in that same group if needed. Closing the secondary group's last
    /// tab collapses back to single-pane (plan.md item 22 point 4).
    func closeTab(_ id: UUID) {
        claudeLastClosedWasConversation = false
        guard let side = side(ofTab: id) else { return }

        var groupTabs = tabs(in: side)
        guard let index = groupTabs.firstIndex(where: { $0.id == id }) else { return }
        let closedURL = groupTabs[index].fileURL
        if let url = closedURL {
            rememberClosedTab(ClosedTab(
                fileURL: url,
                line: groupTabs[index].cursorLine,
                column: groupTabs[index].cursorColumn
            ))
        }

        // LSP/file-watch/diagnostics/gutter state is keyed by file URL and
        // shared by both groups when the same file is split into each — only
        // tear it down once the closed tab's file isn't ALSO open in the
        // other group (a still-open twin tab still needs it).
        if let url = closedURL, !tabs(in: side.other).contains(where: { $0.fileURL == url }) {
            Task {
                await self.lspManager.didClose(fileURL: url)
                await self.fileWatchService.stopWatchingFile(url)
            }
            diagnostics.removeValue(forKey: url)
            gitLineChanges.removeValue(forKey: url)
        }

        groupTabs.remove(at: index)
        setTabs(groupTabs, in: side)

        // If we just closed the active tab, select an adjacent one.
        if activeTabId(in: side) == id {
            if groupTabs.isEmpty {
                setActiveTabId(nil, in: side)
                // documentSymbols/breadcrumbs are refreshed centrally from
                // `focusedTab`'s identity (see `EditorContainerView`'s
                // document-symbols task), so no manual clear is needed here.
            } else {
                // Prefer the tab now at the same index; fall back to the last tab.
                let newIndex = min(index, groupTabs.count - 1)
                setActiveTabId(groupTabs[newIndex].id, in: side)
            }
        }

        // Closing the secondary group's last tab collapses back to single-pane.
        if side == .secondary, groupTabs.isEmpty {
            secondaryGroup = nil
            if focusedGroup == .secondary { focusedGroup = .primary }
        }

        // Session persistence only tracks the primary group (plan.md item
        // 22: split layout itself isn't restored across relaunches).
        if side == .primary {
            Task { await self.persistSession() }
        }
    }

    /// Activates the tab with the given ID (e.g. a tab-bar click) in
    /// whichever group contains it, makes that group focused (a tab click
    /// is itself a focus event), and — for the primary group — persists the
    /// new selection so a relaunch restores the same active tab.
    func activateTab(_ id: UUID) {
        guard let side = side(ofTab: id) else { return }
        setActiveTabId(id, in: side)
        focusedGroup = side
        if side == .primary {
            Task { await self.persistSession() }
        }
    }

    /// Opens a workspace directory, builds the file tree, and refreshes Git status.
    ///
    /// Switching from another project closes that project's tabs first (after
    /// asking about unsaved changes — Cancel keeps everything as it is) and
    /// remembers them for when it is opened again; the new project's own tabs
    /// are then restored.
    func openWorkspace(_ url: URL) async {
        let switching = workspace.map { $0.rootURL.standardizedFileURL.path != url.standardizedFileURL.path } ?? false
        if switching {
            guard await confirmClosingAllTabs() else { return }
            await persistSession()
        }
        workspaceSwitchDepth += 1
        var depthHeld = true
        defer { if depthHeld { workspaceSwitchDepth -= 1 } }
        if switching { await closeAllEditorTabs() }

        // Tear down any language servers (and their diagnostics) left over from
        // a previously open workspace before switching roots. This must be
        // awaited before any file in the new workspace can be opened, otherwise
        // LSPManager.startServer(for:workspaceURL:) — which only checks whether a
        // server for the language already exists — would find the stale server
        // still registered and skip starting a correctly-rooted one.
        await lspManager.stopAllServers()
        await lspManager.setWorkspaceTrusted(false)
        diagnostics = [:]
        diagnosticsCenter.clearAll()

        // Source Control state is per-repository; a File History filter,
        // stash list or half-typed commit message from the previous
        // workspace must not act on the next one.
        gitStatus = GitStatus()
        branches = []
        gitStashes = []
        commitHistory = []
        commitHistoryPath = nil
        gitPanelShowsHistory = false
        commitMessage = ""

        claudeWorkspaceWillChange(to: url)
        workspace = WorkspaceModel(rootURL: url)
        await evaluateTrust(for: url)
        statusMessage = "Opening workspace \(url.lastPathComponent)…"

        do {
            fileTree = try await fileService.buildFileTree(url)
        } catch {
            statusMessage = "Error building file tree: \(error.localizedDescription)"
        }

        // Replaces any watch left over from a previously open workspace root.
        await fileWatchService.watchDirectory(url)

        await refreshGitStatus()
        statusMessage = url.lastPathComponent

        try? await settingsService.setValue(url.path, for: "lastWorkspacePath")
        AppState.registerRecentWorkspace(url)
        loadPersistedBreakpoints(for: url)

        await discoverNPMPackages()
        await refreshFrameworkInfo()
        // Load SFCC connections here, not (only) in the SFCC sidebar's
        // `.task` — otherwise auto-upload silently does nothing until the
        // panel is first opened in a launch.
        await loadSFCCConnections()
        await restoreSession(for: url)
        workspaceSwitchDepth -= 1
        depthHeld = false
        await persistSession()
    }

    // MARK: - Large-file mode

    /// True when `tab` exceeds the large-file threshold and the user hasn't
    /// opted back in. Drives: no highlighting, minimap, blame or LSP sync.
    func isLargeFile(_ tab: TabModel) -> Bool {
        guard !largeFileOverrides.contains(tab.id) else { return false }
        return LargeFilePolicy(thresholdKB: largeFileThresholdKB)
            .isLarge(byteCount: tab.content.utf8.count)
    }

    func dismissLargeFileBanner(_ id: UUID) {
        largeFileBannerDismissed.insert(id)
    }

    /// Turns highlighting, minimap, blame and LSP back on for one tab.
    func enableFeaturesForLargeFile(_ tab: TabModel) {
        largeFileOverrides.insert(tab.id)
        largeFileBannerDismissed.insert(tab.id)
        guard let url = tab.fileURL else { return }
        if lspSuspendedTabs.remove(tab.id) != nil {
            let language = tab.language
            let content = tab.content
            Task {
                if let ws = self.workspace {
                    try? await self.lspManager.startServer(for: language, workspaceURL: ws.rootURL)
                }
                await self.lspManager.didOpen(fileURL: url, content: content)
            }
        }
        Task { await loadBlame(for: tab) }
    }

    // MARK: - Git Blame

    /// Loads (or returns cached) blame data for the file in `tab`.
    /// Only runs when a `.git` directory exists at the workspace root.
    func loadBlame(for tab: TabModel) async {
        guard let fileURL = tab.fileURL,
              let ws = workspace,
              !isLargeFile(tab) else { return }
        let gitDir = ws.rootURL.appendingPathComponent(".git")
        guard FileManager.default.fileExists(atPath: gitDir.path) else { return }
        let blame = await blameService.blame(fileURL: fileURL, workspaceURL: ws.rootURL)
        blameCache[fileURL.path] = blame
    }

    func invalidateBlame(for fileURL: URL) {
        blameCache.removeValue(forKey: fileURL.path)
        Task { await blameService.invalidate(fileURL: fileURL) }
    }

    // MARK: - Document Symbols (Go to Symbol / Outline / Breadcrumbs)

    /// Fetches `textDocument/documentSymbol` for `tab`'s file and populates
    /// `documentSymbols`. Called from a single `.task(id:)` in
    /// `EditorContainerView` keyed to the FOCUSED group's active tab, not
    /// each pane's own tab — `documentSymbols`/`breadcrumbPath` are a single
    /// global tree (unlike `diagnostics`/`gitLineChanges`, which are per-URL
    /// dictionaries), so only the focused pane may ever drive them, or two
    /// panes' fetches would race to overwrite each other (plan.md item 22).
    /// Shows the cached tree for this file (if any) immediately so switching
    /// back to a previously-visited tab doesn't blank the Outline panel/
    /// breadcrumbs for the round-trip, then replaces it with the fresh
    /// result — unless focus has already moved elsewhere by the time the
    /// response lands, in which case that move's own fetch owns what's shown.
    func loadDocumentSymbols(for tab: TabModel) async {
        guard let fileURL = tab.fileURL else {
            documentSymbols = []
            return
        }
        documentSymbols = documentSymbolsCache[fileURL.path] ?? []

        guard let symbols = try? await lspManager.documentSymbols(fileURL: fileURL) else { return }
        guard !Task.isCancelled, focusedTab?.id == tab.id else { return }
        documentSymbolsCache[fileURL.path] = symbols
        documentSymbols = symbols
    }

    /// Debounces a `textDocument/documentSymbol` refetch 800 ms after the
    /// last keystroke in the focused group's active tab's file (called from
    /// `updateTabContent`) — symbols don't need to track every keystroke,
    /// only be eventually consistent, matching the debounce style
    /// `EditorView.Coordinator` already uses for ghost text / completions.
    private func scheduleDocumentSymbolsRefresh(tabId: UUID, fileURL: URL) {
        documentSymbolsRefreshTask?.cancel()
        documentSymbolsRefreshTask = Task { [weak self] in
            let clock = ContinuousClock()
            try? await clock.sleep(until: clock.now.advanced(by: .nanoseconds(800_000_000)))
            guard !Task.isCancelled, let self else { return }
            guard let symbols = try? await self.lspManager.documentSymbols(fileURL: fileURL) else { return }
            guard !Task.isCancelled, self.focusedTab?.id == tabId else { return }
            self.documentSymbolsCache[fileURL.path] = symbols
            self.documentSymbols = symbols
        }
    }

    // MARK: - Git Gutter Change Indicators

    /// Recomputes the per-line git change classification for the file in
    /// `tab` and stores it in `gitLineChanges`. Called from
    /// `CodeEditorView`'s `.task(id: tab.id)` (mirroring `loadBlame(for:)`
    /// and `loadDocumentSymbols(for:)`, so it refreshes on every tab
    /// switch), and again after a successful save.
    func refreshGitLineChanges(for tab: TabModel) async {
        guard let fileURL = tab.fileURL else { return }
        guard let changes = await computeGitLineChanges(for: fileURL) else { return }
        gitLineChanges[fileURL] = changes
    }

    /// Debounces a `git diff` refetch 800 ms after the last keystroke in
    /// EITHER group's visible tab (called from `updateTabContent`) — mirrors
    /// `scheduleDocumentSymbolsRefresh`'s debounce style, but — unlike that
    /// single global tree — `gitLineChanges` is per-URL, so it's safe (and
    /// correct) for it to stay current for whichever group's tab is being
    /// edited, not just the focused one. The change bar only needs to be
    /// eventually consistent, not track every keystroke (a real `git diff`
    /// subprocess call per keystroke would be wasteful).
    private func scheduleGitLineChangesRefresh(tabId: UUID, fileURL: URL) {
        gitLineChangesRefreshTask?.cancel()
        gitLineChangesRefreshTask = Task { [weak self] in
            let clock = ContinuousClock()
            try? await clock.sleep(until: clock.now.advanced(by: .nanoseconds(800_000_000)))
            guard !Task.isCancelled, let self else { return }
            guard let changes = await self.computeGitLineChanges(for: fileURL) else { return }
            guard !Task.isCancelled,
                  let side = self.side(ofTab: tabId),
                  self.activeTabId(in: side) == tabId
            else { return }
            self.gitLineChanges[fileURL] = changes
        }
    }

    /// Runs `git diff` for `fileURL` (or, for an untracked file, synthesizes
    /// a whole-file "added" diff via `ParsedDiff.wholeFileAsAdded`, the same
    /// helper the diff viewer uses for the identical situation) and reduces
    /// it through `UnifiedDiffParser.classifyLineChanges`. Returns `nil`
    /// when there's no open workspace, no `.git` directory (mirroring
    /// `loadBlame(for:)`'s own guard), or the git/file read fails — callers
    /// treat `nil` as "leave the existing state alone" rather than clearing it.
    private func computeGitLineChanges(for fileURL: URL) async -> [Int: GitLineChangeType]? {
        guard let ws = workspace else { return nil }
        let gitDir = ws.rootURL.appendingPathComponent(".git")
        guard FileManager.default.fileExists(atPath: gitDir.path) else { return nil }

        let isUntracked = gitStatus.untracked.contains {
            ws.rootURL.appendingPathComponent($0.path).standardizedFileURL == fileURL.standardizedFileURL
        }

        let parsed: ParsedDiff
        if isUntracked {
            guard let content = try? await fileService.readFile(fileURL) else { return nil }
            parsed = .wholeFileAsAdded(content)
        } else {
            guard let diffText = try? await gitService.diff(path: fileURL.path, staged: false, at: ws.rootURL)
            else { return nil }
            parsed = UnifiedDiffParser.parse(diffText)
        }
        return UnifiedDiffParser.classifyLineChanges(in: parsed)
    }

    /// Whether `ConflictParser`'s raw marker-text scan should be trusted for
    /// `fileURL` — gates the editor's merge-conflict resolution UI (plan.md
    /// item 23, "D5") against a false positive on a file that merely
    /// *contains* the literal `<<<<<<<`/`=======`/`>>>>>>>` strings for an
    /// unrelated reason (e.g. a doc file explaining git conflicts) rather
    /// than an actual unresolved merge.
    ///
    /// Trusts the scan on its own (`true`) whenever there's no repo to check
    /// against, or `gitStatus` hasn't been populated yet (its all-empty
    /// default is indistinguishable from "a freshly opened, genuinely clean
    /// repo" — in that rare ambiguous case this errs toward showing the UI
    /// rather than risking hiding a real conflict). Once a real status is in
    /// hand, only a file git itself lists as unmerged (`gitStatus.conflicted`,
    /// matched the same way `computeGitLineChanges` matches `untracked`)
    /// opens the gate — any other known git state (clean, modified,
    /// untracked, staged) means this can't be a live conflict, since real
    /// conflict markers are themselves an uncommitted change git would have
    /// flagged as unmerged.
    func isConflictScanTrusted(for fileURL: URL) -> Bool {
        guard let ws = workspace else { return true }

        func matches(_ change: GitFileChange) -> Bool {
            ws.rootURL.appendingPathComponent(change.path).standardizedFileURL == fileURL.standardizedFileURL
        }

        if gitStatus.conflicted.contains(where: matches) { return true }

        let statusLoaded = !gitStatus.branch.isEmpty
            || !gitStatus.staged.isEmpty || !gitStatus.unstaged.isEmpty
            || !gitStatus.untracked.isEmpty || !gitStatus.conflicted.isEmpty
        return !statusLoaded
    }

    // MARK: - Settings persistence

    /// Loads all persisted settings into AppState. Call once at app launch.
    func loadSettings() async {
        async let fs   = settingsService.value(for: "editorFontSize",          default: 14.0)
        async let ff   = settingsService.value(for: "editorFontFamily",        default: "JetBrains Mono")
        async let fl   = settingsService.value(for: "editorFontLigatures",     default: true)
        async let lh   = settingsService.value(for: "editorLineHeight",        default: 1.0)
        async let ts   = settingsService.value(for: "editorTabSize",           default: 4)
        async let isp  = settingsService.value(for: "editorInsertSpaces",      default: true)
        async let ww   = settingsService.value(for: "editorWordWrap",          default: false)
        async let ln   = settingsService.value(for: "editorLineNumbers",       default: true)
        async let rws  = settingsService.value(for: "editorRenderWhitespace",  default: true)
        async let mm   = settingsService.value(for: "editorMinimapEnabled",    default: true)
        async let ig   = settingsService.value(for: "editorIndentGuides",      default: true)
        async let bpc  = settingsService.value(for: "editorBracketPairColorization", default: true)
        async let sks  = settingsService.value(for: "editorStickyScroll",      default: true)
        async let cs   = settingsService.value(for: "editorCursorStyle",       default: "line")
        async let cb   = settingsService.value(for: "editorCursorBlink",       default: "blink")
        async let sbl  = settingsService.value(for: "editorScrollBeyondLastLine", default: true)
        async let fos  = settingsService.value(for: "editorFormatOnSave",      default: false)
        async let ai   = settingsService.value(for: "editorAutoIndent",        default: true)
        async let di   = settingsService.value(for: "editorDetectIndentation", default: true)
        async let lft  = settingsService.value(for: "largeFileThresholdKB",    default: LargeFilePolicy.defaultThresholdKB)
        async let ttw  = settingsService.value(for: "editorTrimTrailingWhitespace", default: false)
        async let ifn  = settingsService.value(for: "editorInsertFinalNewline", default: false)
        async let inl  = settingsService.value(for: "editorInlayHints",        default: false)
        async let sem  = settingsService.value(for: "editorSemanticTokens",    default: false)
        async let lens = settingsService.value(for: "editorCodeLens",          default: false)
        async let lnk  = settingsService.value(for: "editorLinkedEditing",     default: false)
        async let fixa = settingsService.value(for: "editorFixAllOnSave",      default: false)
        async let uec  = settingsService.value(for: "editorUseEditorConfig",   default: true)
        async let th   = settingsService.value(for: "theme",                   default: "athena-midnight")
        async let ct   = settingsService.value(for: "customThemes",            default: [EditorTheme]())

        editorFontSize          = await fs
        editorFontFamily        = await ff
        editorFontLigatures     = await fl
        editorLineHeight        = await lh
        editorTabSize           = await ts
        editorInsertSpaces      = await isp
        editorWordWrap          = await ww
        editorLineNumbers       = await ln
        editorRenderWhitespace  = await rws
        editorMinimapEnabled    = await mm
        editorIndentGuides      = await ig
        editorBracketPairColorization = await bpc
        editorStickyScroll      = await sks
        editorCursorStyle       = await cs
        editorCursorBlink       = await cb
        editorScrollBeyondLastLine = await sbl
        editorFormatOnSave      = await fos
        await loadDiagnosticsSettings()
        editorAutoIndent        = await ai
        editorDetectIndentation = await di
        largeFileThresholdKB    = await lft
        editorTrimTrailingWhitespace = await ttw
        editorInsertFinalNewline = await ifn
        editorInlayHints        = await inl
        editorSemanticTokens    = await sem
        editorCodeLens          = await lens
        editorLinkedEditing     = await lnk
        editorFixAllOnSave      = await fixa
        editorUseEditorConfig   = await uec
        customThemes            = await ct
        let themeId             = await th
        currentTheme            = allThemes.first(where: { $0.id == themeId }) ?? EditorTheme.named(themeId)

        // Ghost text / predictive completion provider
        async let gtp = settingsService.value(for: "ghostTextProvider", default: "none")
        async let oep = settingsService.value(for: "ollamaEndpoint",    default: Self.defaultOllamaEndpoint)
        async let om  = settingsService.value(for: "ollamaModel",       default: Self.defaultOllamaModel)
        async let loep = settingsService.value(for: "localOAIEndpoint", default: "")
        async let lom  = settingsService.value(for: "localOAIModel",    default: "")
        async let loak = settingsService.value(for: "localOAIAPIKey",   default: "")
        async let gtt  = settingsService.value(for: "ghostTextTemperature",   default: 0.1)
        async let gtm  = settingsService.value(for: "ghostTextMaxTokens",     default: 96)
        async let gtd  = settingsService.value(for: "ghostTextDebounceMs",    default: 700)
        async let gtc  = settingsService.value(for: "includeGhostTextContext", default: true)
        async let gtcc = settingsService.value(for: "ghostTextShareContextWithCloud", default: false)
        async let gtdl = settingsService.value(for: "ghostTextDisabledLanguages", default: [String]())
        async let gtcl = settingsService.value(for: "ghostTextCloudDailyLimit", default: 2000)
        async let gtcu = settingsService.value(for: "ghostTextCloudUsage", default: GhostTextCloudUsage())
        async let nep  = settingsService.value(for: "nextEditPredictionEnabled", default: false)
        async let cas  = settingsService.value(for: "claudeAttachSelection", default: true)
        async let caof = settingsService.value(for: "claudeAttachOpenFile", default: true)
        async let cipm = settingsService.value(for: "claudeInitialPermissionMode", default: ClaudePermissionMode.normal.rawValue)
        async let csmt = settingsService.value(for: "claudeShowMessageTimestamps", default: true)
        async let cabp = settingsService.value(for: "claudeAllowBypassPermissions", default: false)
        async let caid = settingsService.value(for: "claudeArchiveInactiveDays", default: 14)
        async let cas2 = settingsService.value(for: "claudeAutosave", default: true)
        async let cces = settingsService.value(for: "claudeUseCtrlEnterToSend", default: false)
        async let cenv = settingsService.value(for: "claudeEnvironmentVariables", default: [ClaudeEnvironmentVariable]())
        async let cpw = settingsService.value(for: "claudeProcessWrapper", default: "")
        async let cncs = settingsService.value(for: "claudeNewConversationShortcut", default: false)
        async let cwsg = settingsService.value(for: "claudeWordSuggestions", default: true)
        async let crcs = settingsService.value(for: "claudeReopenClosedSessionShortcut", default: true)
        async let cdlp = settingsService.value(for: "claudeDisableLoginPrompt", default: false)
        async let crgi = settingsService.value(for: "claudeRespectGitIgnore", default: true)
        async let ccar = settingsService.value(for: "claudeContinueAfterReload", default: true)
        async let cobc = settingsService.value(for: "claudeOnboardingCompleted", default: [String]())
        async let cobd = settingsService.value(for: "claudeOnboardingDismissed", default: false)
        async let cfrb = settingsService.value(for: "claudeFirstRunBypassed", default: false)
        async let chob = settingsService.value(for: "claudeHideOnboarding", default: false)
        async let cfv  = settingsService.value(for: "claudeFocusView", default: false)
        async let csbs = settingsService.value(for: "claudeScrollToBottomOnSend", default: true)
        async let csvr = settingsService.value(for: "claudeSpinnerVerbsReplace", default: false)
        async let csv  = settingsService.value(for: "claudeSpinnerVerbs", default: [String]())
        ghostTextProvider = GhostTextProvider(rawValue: await gtp) ?? .none
        await loadLanguageServerOverrides()
        // An empty string is a valid `Codable` decode, not a missing key, so
        // a field a user cleared in Settings (the placeholder text is only a
        // visual hint — SwiftUI doesn't fall back to it) persists as `""`
        // rather than falling through to `settingsService`'s `default:`.
        // Treat it the same as "unset" here so Settings displays, and
        // `InlineCompletionService.requestOllama` sends, the real default
        // instead of building a host-less URL that fails as "unsupported URL".
        let loadedEndpoint = await oep
        let loadedModel    = await om
        ollamaEndpoint = loadedEndpoint.isEmpty ? Self.defaultOllamaEndpoint : loadedEndpoint
        ollamaModel    = loadedModel.isEmpty    ? Self.defaultOllamaModel    : loadedModel
        localOAIEndpoint = await loep
        localOAIModel    = await lom
        localOAIAPIKey   = await loak
        ghostTextTemperature    = await gtt
        ghostTextMaxTokens       = await gtm
        ghostTextDebounceMs      = await gtd
        includeGhostTextContext = await gtc
        ghostTextShareContextWithCloud = await gtcc
        ghostTextDisabledLanguages = Set(await gtdl)
        ghostTextCloudDailyLimit = await gtcl
        ghostTextCloudUsage = await gtcu
        nextEditPredictionEnabled = await nep
        claudeAttachSelection = await cas
        claudeAttachOpenFile = await caof
        claudeInitialPermissionMode = ClaudePermissionMode(rawValue: await cipm) ?? .normal
        claudeShowMessageTimestamps = await csmt
        claudeAllowBypassPermissions = await cabp
        claudeArchiveInactiveDays = await caid
        claudeAutosaveEnabled = await cas2
        claudeUseCtrlEnterToSend = await cces
        claudeEnvironmentVariables = await cenv
        claudeProcessWrapper = await cpw
        claudeNewConversationShortcut = await cncs
        claudeWordSuggestionsEnabled = await cwsg
        claudeReopenClosedSessionShortcut = await crcs
        claudeDisableLoginPrompt = await cdlp
        claudeRespectGitIgnore = await crgi
        claudeContinueAfterReload = await ccar
        claudeOnboardingCompleted = Set(await cobc)
        claudeOnboardingDismissed = await cobd
        claudeFirstRunBypassed = await cfrb
        claudeHideOnboarding = await chob
        claudeFocusView = await cfv
        claudeScrollToBottomOnSend = await csbs
        claudeSpinnerVerbsReplace = await csvr
        claudeSpinnerVerbs = await csv
        // Only before a session exists — never yank a live session's mode.
        if claudeSessionInfo == nil && claudeTimeline.isEmpty {
            claudePermissionMode = claudeInitialPermissionMode
        }

        // Claude API key (shared with chat) — stored in the Keychain
        await loadClaudeAPIKey()
    }

    /// Persists a single setting value, ignoring errors.
    func persistSetting<T: Codable & Sendable>(_ value: T, for key: String) {
        Task { try? await settingsService.setValue(value, for: key) }
    }

    // MARK: - VS Code theme import (plan.md item 27, "G4")

    /// Every selectable theme — built-ins plus user-imported VS Code
    /// themes — for `SettingsView`'s theme picker.
    var allThemes: [EditorTheme] { EditorTheme.all + customThemes }

    /// Switches the whole app between the light and dark system appearance
    /// to match `currentTheme` — every view that uses system colours
    /// (`controlBackgroundColor`, `.secondary`, …) follows automatically.
    /// Called on launch (before settings load, so the first frame is right
    /// for the default theme) and from `currentTheme`'s observer.
    /// Fill of the floating rounded panels ("islands") and the bars inside them.
    var panelBackground: Color { Color(nsColor: currentTheme.background) }

    /// Darker frame the islands float on; also the activity rail and status bar.
    var frameBackground: Color { Color(nsColor: currentTheme.frame) }

    func applyAppearance() {
        let name: NSAppearance.Name = currentTheme.isDark ? .darkAqua : .aqua
        if NSApplication.shared.appearance?.name != name {
            NSApplication.shared.appearance = NSAppearance(named: name)
        }
    }

    /// Reads `url`, parses it as a VS Code theme JSON file via
    /// `VSCodeThemeImporter`, and — on success — adds it to `customThemes`
    /// (persisted the same way every other setting is, via
    /// `settingsService`) and selects it immediately. Parse failures surface
    /// via `statusMessage` rather than throwing further, matching this
    /// app's other file-picker-triggered actions (e.g. `cloneRepository`) —
    /// a malformed or unrelated JSON file fails cleanly, no crash.
    func importVSCodeTheme(from url: URL) async {
        guard
            let data = try? Data(contentsOf: url),
            let json = String(data: data, encoding: .utf8)
        else {
            statusMessage = "Couldn't read \"\(url.lastPathComponent)\"."
            return
        }

        let id = uniqueCustomThemeId(from: url.deletingPathExtension().lastPathComponent)

        do {
            let theme = try VSCodeThemeImporter.parse(json, id: id)
            customThemes.append(theme)
            persistSetting(customThemes, for: "customThemes")
            currentTheme = theme
            persistSetting(theme.id, for: "theme")
            statusMessage = "Imported theme \"\(theme.name)\""
        } catch {
            statusMessage = "\"\(url.lastPathComponent)\" isn't a recognized VS Code theme file."
        }
    }

    /// Slugifies `base` (the file's name, sans extension) into a theme id,
    /// disambiguating against every existing built-in/custom id so
    /// re-importing a same-named theme (or two themes that happen to share
    /// a display name) never silently overwrites another entry.
    private func uniqueCustomThemeId(from base: String) -> String {
        let slug = base
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let candidateBase = "custom-\(slug.isEmpty ? "imported-theme" : slug)"

        let existingIds = Set(EditorTheme.all.map(\.id) + customThemes.map(\.id))
        guard existingIds.contains(candidateBase) else { return candidateBase }

        var suffix = 2
        while existingIds.contains("\(candidateBase)-\(suffix)") { suffix += 1 }
        return "\(candidateBase)-\(suffix)"
    }

    // MARK: - Claude API key (Keychain-backed)

    /// Loads the API key from the Keychain, migrating any legacy plaintext key
    /// that an older build persisted in the settings JSON.
    func loadClaudeAPIKey() async {
        if let key = await keychainService.get(account: KeychainService.claudeAPIKeyAccount), !key.isEmpty {
            claudeAPIKey = key
            return
        }
        let legacy = await settingsService.claudeApiKey()
        if !legacy.isEmpty {
            try? await keychainService.set(legacy, account: KeychainService.claudeAPIKeyAccount)
            await settingsService.reset(key: "claudeApiKey")
        }
        claudeAPIKey = legacy
    }

    /// Updates the in-memory key and persists it to the Keychain.
    func setClaudeAPIKey(_ key: String) {
        claudeAPIKey = key
        Task { try? await keychainService.set(key, account: KeychainService.claudeAPIKeyAccount) }
    }

    // MARK: - AI Ghost Text
    // See AppState+InlineCompletion.swift.

    // MARK: - Session Restore

    /// Reopens the last workspace if one was saved; called on app launch.
    func restoreLastWorkspace() async {
        let path = await settingsService.value(for: "lastWorkspacePath", default: "")
        guard !path.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return }
        await openWorkspace(url)
    }

    /// Reopens every tab persisted for `workspaceURL`'s previous session (in
    /// order, skipping any file that no longer exists on disk so a routine
    /// deleted/moved file doesn't crash or surface a confusing error),
    /// restores the previously-active tab, and restores each tab's last
    /// cursor line/column. Called from `openWorkspace(_:)` right after the
    /// file tree is built, so both explicit "Open Folder" and the launch-time
    /// `restoreLastWorkspace()` path get their tabs back.
    private func restoreSession(for workspaceURL: URL) async {
        if let snap = pendingSessionSnapshot, snap.workspacePath == workspaceURL.path {
            pendingSessionSnapshot = nil
            await applySessionSnapshot(snap)
            return
        }
        let sessions: [String: WorkspaceSession] = await settingsService.value(for: "workspaceSessions", default: [:])
        guard let session = sessions[workspaceURL.path], !session.tabs.isEmpty else { return }

        for persisted in session.tabs {
            guard FileManager.default.fileExists(atPath: persisted.path) else { continue }
            let fileURL = URL(fileURLWithPath: persisted.path)
            await openFile(fileURL)
            if let idx = openTabs.firstIndex(where: { $0.fileURL == fileURL }) {
                openTabs[idx].cursorLine   = persisted.cursorLine
                openTabs[idx].cursorColumn = persisted.cursorColumn
            }
        }

        if let activePath = session.activePath,
           let tab = openTabs.first(where: { $0.fileURL?.path == activePath }) {
            activeTabId = tab.id
        }

        // `openWorkspace` re-saves right after, so a since-deleted file
        // silently drops out of the session instead of being retried (and
        // skipped) on every future launch or reopen of this same folder.
    }

    /// Persists the current tab layout (open files + active tab + per-tab
    /// cursor position) for the current workspace, keyed by its root path in
    /// the `"workspaceSessions"` settings entry, so `restoreSession(for:)` can
    /// rebuild it next time this folder is opened. Untitled (unsaved) tabs
    /// have no `fileURL` and are intentionally not persisted.
    func persistSession() async {
        guard workspaceSwitchDepth == 0, let ws = workspace else { return }
        var sessions: [String: WorkspaceSession] = await settingsService.value(for: "workspaceSessions", default: [:])
        let tabs = openTabs.compactMap { tab -> SessionTab? in
            guard let url = tab.fileURL else { return nil }
            return SessionTab(path: url.path, cursorLine: tab.cursorLine, cursorColumn: tab.cursorColumn)
        }
        let activePath = openTabs.first(where: { $0.id == activeTabId })?.fileURL?.path
        sessions[ws.rootURL.path] = WorkspaceSession(tabs: tabs, activePath: activePath)
        try? await settingsService.setValue(sessions, for: "workspaceSessions")
    }

    // MARK: - Format on Save

    /// Web languages `PrettierService` is attempted for when LSP formatting
    /// isn't available — matches the file types `NPMScriptService`/the
    /// npm-script-runner feature already targets.
    private static let prettierLanguages: Set<Language> = [
        .typescript, .javascript, .css, .html, .json, .markdown,
    ]

    /// Runs the configured formatter(s) for `tab` when `editorFormatOnSave`
    /// is on: the active LSP server first, then — for web languages only —
    /// the workspace's own local Prettier install. Returns `nil` when
    /// format-on-save is off, `tab` has no file URL, or neither formatter
    /// produced a result (no server running / no local Prettier binary / no
    /// changes needed); callers should keep the tab's existing content then.
    private func formattedContent(for tab: TabModel) async -> String? {
        guard editorFormatOnSave, let url = tab.fileURL else { return nil }

        if let formatted = try? await lspManager.formatting(
            fileURL: url,
            content: tab.content,
            tabSize: editorTabSize,
            insertSpaces: editorInsertSpaces
        ) {
            return formatted
        }

        guard
            AppState.prettierLanguages.contains(tab.language),
            let ws = workspace,
            requireTrust(for: .workspaceFormatter)
        else { return nil }

        return try? await prettierService.format(
            fileURL: url,
            content: tab.content,
            workspaceRoot: ws.rootURL
        )
    }

    /// Saves the content of the currently active tab to disk. Acts on the
    /// FOCUSED group's active tab — "the current file" for Cmd+S is
    /// whichever pane the user was last in (plan.md item 22).
    ///
    /// Image tabs (plan.md item 26, "G1") are never dirty and are skipped
    /// here explicitly rather than relying on that alone — `saveTab` writes
    /// `tab.content` unconditionally (it doesn't re-check `isDirty`), and an
    /// image tab's `content` is always the empty string (never populated;
    /// see `openFile`'s image branch), so without this guard Cmd+S on an
    /// image tab would silently truncate the file on disk to zero bytes.
    func saveActiveTab() async {
        guard let tab = focusedTab, tab.language != .image else { return }
        await saveTab(id: tab.id, in: focusedGroup)
    }

    /// Saves `id`'s content (in `side`) to disk, running format-on-save
    /// first. Shared by `saveActiveTab()` (Cmd+S) and the debounced
    /// auto-save timer in `updateTabContent`, which must target the EDITED
    /// tab directly rather than "whichever tab is focused" — those can
    /// differ for a moment if focus moves to another pane while an
    /// auto-save for the previous edit is still in flight.
    func saveTab(id: UUID, in side: EditorGroupSide) async {
        var groupTabs = tabs(in: side)
        guard let index = groupTabs.firstIndex(where: { $0.id == id }),
              let url = groupTabs[index].fileURL
        else { return }
        var tab = groupTabs[index]

        if let fixed = await contentAfterFixAll(for: tab) {
            tab.content = fixed
            groupTabs = tabs(in: side)
            if let i = groupTabs.firstIndex(where: { $0.id == id }) {
                groupTabs[i].content = fixed
                setTabs(groupTabs, in: side)
            }
            groupTabs = tabs(in: side)
        }

        if let formatted = await formattedContent(for: tab) {
            tab.content = formatted
            groupTabs[index].content = formatted
            setTabs(groupTabs, in: side)
        }

        let prepared = contentPreparedForSave(tab.content, url: url)
        if prepared != tab.content {
            tab.content = prepared
            groupTabs = tabs(in: side)
            if let i = groupTabs.firstIndex(where: { $0.id == id }) {
                groupTabs[i].content = prepared
                setTabs(groupTabs, in: side)
            }
        }

        do {
            try await fileService.writeFile(url, content: tab.content)
            await recordLocalHistory(of: url, content: tab.content)
            groupTabs = tabs(in: side)
            if let i = groupTabs.firstIndex(where: { $0.id == id }) {
                groupTabs[i].isDirty = false
                groupTabs[i].isPreview = false
                // A completed save overwrites whatever triggered the
                // "changed on disk" banner, so it's no longer relevant.
                groupTabs[i].externallyModified = false
                setTabs(groupTabs, in: side)
                tab = groupTabs[i]
            }
            statusMessage = "Saved \(url.lastPathComponent)"
        } catch {
            statusMessage = "Error saving \(url.lastPathComponent): \(error.localizedDescription)"
            return
        }

        // A save changes the file-vs-HEAD relationship — recompute the
        // gutter's change bar for it now rather than waiting for the next
        // debounced edit or tab switch.
        await refreshGitLineChanges(for: tab)
        scheduleDiagnostics(forSaved: url)

        // SFCC upload is NOT triggered here: the disk write above fires the
        // cartridges FSEvents watch (`restartSFCCAutoUpload`), so editor
        // saves, git operations, and build output all take the same logged
        // upload path instead of saves having a private unlogged one.
    }

    // MARK: - Save As / Revert / Close Folder

    /// Acts on the focused group's active tab, same as `saveActiveTab()`.
    /// Guarded against image tabs for the same reason `saveActiveTab()` is —
    /// `tab.content` is always empty for one, so "Save As" would write an
    /// empty file rather than copying the image.
    func saveActiveTabAs() async {
        guard let tab = focusedTab, tab.language != .image else { return }
        let side = focusedGroup
        let panel = NSSavePanel()
        panel.title = "Save As"
        if let url = tab.fileURL {
            panel.directoryURL = url.deletingLastPathComponent()
            panel.nameFieldStringValue = url.lastPathComponent
        } else {
            panel.nameFieldStringValue = "Untitled"
        }
        let response = await withCheckedContinuation { cont in
            panel.begin { cont.resume(returning: $0) }
        }
        guard response == .OK, let newURL = panel.url else { return }
        do {
            try await fileService.writeFile(newURL, content: tab.content)
            var groupTabs = tabs(in: side)
            if let index = groupTabs.firstIndex(where: { $0.id == tab.id }) {
                groupTabs[index].fileURL    = newURL
                groupTabs[index].title      = newURL.lastPathComponent
                groupTabs[index].isDirty    = false
                groupTabs[index].externallyModified = false
                groupTabs[index].language   = Language.detect(from: newURL)
                setTabs(groupTabs, in: side)
            }
            statusMessage = "Saved \(newURL.lastPathComponent)"
            if let previousURL = tab.fileURL {
                await fileWatchService.stopWatchingFile(previousURL)
                gitLineChanges.removeValue(forKey: previousURL)
            }
            await fileWatchService.watchFile(newURL)
            groupTabs = tabs(in: side)
            if let index = groupTabs.firstIndex(where: { $0.id == tab.id }) {
                await refreshGitLineChanges(for: groupTabs[index])
            }
        } catch {
            statusMessage = "Save failed: \(error.localizedDescription)"
        }
    }

    /// Acts on the focused group's active tab, same as `saveActiveTab()`.
    /// Skips image tabs — there's no text buffer to revert (they're never
    /// dirty in the first place), and re-decoding the image's bytes as text
    /// would just be wasted work.
    func revertActiveTab() async {
        guard let tab = focusedTab, tab.language != .image, let url = tab.fileURL else { return }
        let side = focusedGroup
        do {
            let content = try await fileService.readFile(url)
            var groupTabs = tabs(in: side)
            if let index = groupTabs.firstIndex(where: { $0.id == tab.id }) {
                groupTabs[index].content = content
                groupTabs[index].isDirty = false
                groupTabs[index].externallyModified = false
                setTabs(groupTabs, in: side)
            }
            statusMessage = "Reverted \(url.lastPathComponent)"
        } catch {
            statusMessage = "Revert failed: \(error.localizedDescription)"
        }
    }

    func closeFolder() async {
        // Unsaved changes are asked about, as when switching projects; the
        // tabs are remembered for when this folder is opened again.
        guard await confirmClosingAllTabs() else { return }
        await persistSession()
        workspaceSwitchDepth += 1
        defer { workspaceSwitchDepth -= 1 }
        await closeAllEditorTabs()

        // Must be awaited before any new workspace/file can be opened — see the
        // comment in openWorkspace(_:) for why an unawaited Task here would let a
        // stale, wrong-rootUri server keep serving the next-opened workspace.
        await lspManager.stopAllServers()
        await fileWatchService.stopAll()
        stopSFCCAutoUpload()
        diagnostics  = [:]
        diagnosticsCenter.clearAll()
        gitLineChanges = [:]

        workspace    = nil
        fileTree     = []
        gitStatus    = GitStatus()
        openTabs     = []
        activeTabId  = nil
        secondaryGroup = nil
        focusedGroup   = .primary
        statusMessage = ""
        diffViewerChange = nil
    }

    // MARK: - NPM Scripts

    func discoverNPMPackages() async {
        guard let ws = workspace else { npmPackages = []; return }
        npmPackages = await npmScriptService.discoverPackages(in: ws.rootURL)
        // Auto-select the first package if nothing is selected (or if previous selection is gone).
        if selectedNPMPackageId == nil || !npmPackages.contains(where: { $0.id == selectedNPMPackageId }) {
            selectedNPMPackageId = npmPackages.first?.id
        }
    }

    func runNPMScript(_ script: String, in package: NPMPackageInfo) {
        guard requireTrust(for: .npmScript) else { return }
        let dir = package.path.deletingLastPathComponent()
        let key = package.id + ":" + script
        let pm  = package.packageManager.rawValue

        showBottomPanel = true
        // Stay in Scripts panel if already there; otherwise open Output.
        if activeBottomPanel != .scripts { activeBottomPanel = .output }
        scriptOutput += "\n$ \(pm) run \(script)\n"

        let process = Process()
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-l", "-c", "\(pm) run \(script)"]
        process.currentDirectoryURL = dir

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor [weak self] in
                self?.scriptOutput += text
            }
        }

        process.terminationHandler = { [weak self] proc in
            Task { @MainActor [weak self] in
                self?.scriptOutput += "\n[Process exited with code \(proc.terminationStatus)]\n"
                self?.runningScriptKeys.remove(key)
                self?.runningScriptProcesses.removeValue(forKey: key)
            }
        }

        do {
            try process.run()
            runningScriptProcesses[key] = process
            runningScriptKeys.insert(key)
        } catch {
            scriptOutput += "Error: \(error.localizedDescription)\n"
        }
    }

    func stopNPMScript(key: String) {
        runningScriptProcesses[key]?.terminate()
    }

    // MARK: - Debugger

    /// Toggles a breakpoint on the line the caret is on in the focused
    /// editor — what F9, the Debug menu and the command palette all call.
    /// Clicking the gutter does the same thing; this is the discoverable way.
    func toggleBreakpointAtCursor() {
        guard let tab = focusedTab, let path = tab.fileURL?.path else {
            statusMessage = "Open a file to set a breakpoint."
            return
        }
        toggleBreakpoint(filePath: path, line: tab.cursorLine)
        let isSet = debugBreakpoints[path]?.contains(tab.cursorLine) ?? false
        statusMessage = isSet
            ? "Breakpoint set at \((path as NSString).lastPathComponent):\(tab.cursorLine)"
            : "Breakpoint removed from \((path as NSString).lastPathComponent):\(tab.cursorLine)"
    }

    func removeAllBreakpoints() {
        let count = debugBreakpoints.values.reduce(0) { $0 + $1.count }
        debugBreakpoints = [:]
        breakpointsDidChange(changedFile: nil)
        statusMessage = count == 0 ? "No breakpoints to remove" : "Removed \(count) breakpoint\(count == 1 ? "" : "s")"
    }

    func toggleBreakpoint(filePath: String, line: Int) {
        if debugBreakpoints[filePath] == nil {
            debugBreakpoints[filePath] = []
        }
        if debugBreakpoints[filePath]!.contains(line) {
            debugBreakpoints[filePath]!.remove(line)
            breakpointCenter.options[filePath]?[line] = nil
        } else {
            debugBreakpoints[filePath]!.insert(line)
        }
        breakpointsDidChange(changedFile: filePath)
    }

    /// A toggle during a session reaches the debuggee immediately; a
    /// sandbox keeps halting storefront requests at a breakpoint the user
    /// visibly removed otherwise.
    func pushBreakpointsToLiveSession(changedFile: String) {
        switch debugState {
        case .running, .paused: break
        case .idle, .launching, .stopped: return
        }
        let lines = activeBreakpointLines(in: changedFile)
        let all = debugBreakpoints.keys.reduce(into: [String: [Int]]()) { $0[$1] = activeBreakpointLines(in: $1) }
        let options = breakpointCenter.options
        let exceptions = breakpointCenter.exceptions
        Task {
            do {
                await debugService.configureBreakpoints(options: options, exceptions: exceptions)
                try await debugService.updateBreakpoints(changedFile: changedFile, lines: lines, allByFile: all)
            } catch {
                debugOutput += "[Athena] Couldn't update breakpoints: \(error.localizedDescription)\n"
            }
        }
    }

    func startDebugging(using override: LaunchConfig? = nil) async {
        guard requireTrust(for: .debug) else { return }
        guard debugState == .idle || debugState == .stopped,
              let config = override ?? launchConfigs.first(where: { $0.id == selectedLaunchConfigId })
               ?? launchConfigs.first
        else { return }
        if let members = config.compoundMembers { await startCompound(config, members: members); return }

        debugState = .launching
        debugOutput = ""
        debugStackFrames = []
        debugVariables = []
        debugCurrentFile = nil
        debugCurrentLine = nil
        selectedFrameId = nil
        debugConsoleEntries = []
        // The Debug Console is where the session reports; opening the
        // generic Output tab instead is why a failed launch looked silent.
        showBottomPanel = true
        activeBottomPanel = .debugConsole

        // Wire up callbacks before launching.
        await debugService.setCallbacks(
            onStateChange: { [weak self] state in self?.debugState = state },
            onOutput:      { [weak self] text  in self?.debugOutput += text },
            onStopped:     { [weak self] stop  in
                guard let self else { return }
                // A halt with no local file (a cartridge that only exists
                // on the sandbox) still has frames, variables and watches.
                self.debugCurrentFile = stop.filePath.map { URL(fileURLWithPath: $0) }
                self.debugCurrentLine = stop.line
                Task { await self.refreshDebugState() }
            }
        )

        let bpMap = debugBreakpoints.keys.reduce(into: [String: [Int]]()) { $0[$1] = activeBreakpointLines(in: $1) }
        await debugService.configureBreakpoints(options: breakpointCenter.options, exceptions: breakpointCenter.exceptions)

        do {
            try await debugService.launch(config, workspaceURL: workspace?.rootURL, breakpointsByFile: bpMap,
                                          currentFileURL: focusedTab?.fileURL,
                                          sfccConnection: sfccConnections.first(where: { $0.isActive }))
            debugOutput += "[Athena] Debug session started: \(config.name)\n"
        } catch {
            debugOutput += "[Athena] Failed to start debugger: \(error.localizedDescription)\n"
            statusMessage = "Debug failed: \(error.localizedDescription)"
            debugState = .stopped
        }
    }

    func stopDebugging() async {
        await debugService.disconnect()
        debugCurrentFile = nil
        debugCurrentLine = nil
        debugStackFrames = []
        debugVariables   = []
        selectedFrameId  = nil
        breakpointCenter.inlineValues = [:]
        // Watch expressions themselves persist across sessions (they're
        // user-authored, not session state) — only their last-evaluated
        // values go stale once there's no debuggee to evaluate against.
        watchExpressions = watchExpressions.map {
            var expr = $0
            expr.lastValue = nil
            expr.lastType  = nil
            expr.lastError = nil
            return expr
        }
    }

    func debugContinue() async {
        // Cleared before the call: a backend may detect the next halt while
        // the continue request is still in flight, and that marker must win.
        debugCurrentLine = nil
        breakpointCenter.inlineValues = [:]
        try? await debugService.continueExecution()
    }

    func debugStepOver() async {
        try? await debugService.stepOver()
    }

    func debugStepIn() async {
        try? await debugService.stepIn()
    }

    func debugStepOut() async {
        try? await debugService.stepOut()
    }

    func debugPause() async {
        try? await debugService.pause()
    }

    private func refreshDebugState() async {
        guard case .paused = debugState else { return }
        do {
            debugStackFrames = try await debugService.fetchStackFrames()
            selectedFrameId = debugStackFrames.first?.id

            // Most adapters (lldb-dap among them) send `stopped` without a
            // location — the spec expects the client to read it from the top
            // stack frame. Without this the session pauses correctly but the
            // gutter never marks the current line.
            if debugCurrentFile == nil, let top = debugStackFrames.first, let source = top.sourceURL {
                debugCurrentFile = source
                debugCurrentLine = top.line
            }
            if let topFrame = debugStackFrames.first {
                debugVariables = try await debugService.fetchVariables(frameId: topFrame.id)
            }
            // Navigate to the paused file if it's different from the active tab.
            if let file = debugCurrentFile {
                await openFile(file)
            }
            updateInlineDebugValues()
        } catch {
            debugOutput += "[Athena] Error fetching debug state: \(error.localizedDescription)\n"
        }
        await reevaluateWatchExpressions()
    }

    // MARK: - Watch Expressions (plan.md item 24)

    /// Selects a call-stack frame as the target for subsequent variable
    /// fetches, watch-expression evaluation, and REPL evaluation —
    /// `DebugSidebarView`'s call-stack rows call this on click.
    func selectStackFrame(_ frameId: Int) async {
        guard selectedFrameId != frameId else { return }
        selectedFrameId = frameId
        do {
            debugVariables = try await debugService.fetchVariables(frameId: frameId)
        } catch {
            debugOutput += "[Athena] Error fetching variables: \(error.localizedDescription)\n"
        }
        await reevaluateWatchExpressions()
    }

    func addWatchExpression(_ expression: String) {
        let updated = WatchExpression.appending(expression, to: watchExpressions)
        guard updated.count != watchExpressions.count else { return }
        watchExpressions = updated
        Task { await reevaluateWatchExpressions() }
    }

    func removeWatchExpression(_ id: UUID) {
        watchExpressions = WatchExpression.removing(id, from: watchExpressions)
    }

    /// Re-evaluates every watch expression against the currently selected
    /// stack frame — called on every pause (via `refreshDebugState`) and
    /// after adding a new expression or switching the selected frame. A
    /// failing expression (e.g. an out-of-scope variable) records its error
    /// inline on that row rather than throwing/crashing or touching
    /// `statusMessage`.
    func reevaluateWatchExpressions() async {
        guard case .paused = debugState, !watchExpressions.isEmpty else { return }
        let frameId = selectedFrameId ?? debugStackFrames.first?.id
        var results: [UUID: WatchEvaluationOutcome] = [:]
        for expr in watchExpressions {
            do {
                let evaluated = try await debugService.evaluate(
                    expression: expr.expression, frameId: frameId, context: "watch")
                results[expr.id] = .success(evaluated)
            } catch {
                results[expr.id] = .failure(error.localizedDescription)
            }
        }
        watchExpressions = WatchExpression.applying(results, to: watchExpressions)
    }

    // MARK: - Debug Console REPL (plan.md item 24)

    /// Evaluates a typed expression in the debug console against the
    /// currently selected paused frame, appending it and its result (or
    /// error) to the transcript. No-op while not paused — `DebugConsoleView`
    /// also disables its input field in that state, this is the belt-and-
    /// suspenders guard against a stale Enter keypress racing a resume.
    func evaluateInConsole(_ expression: String) async {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, case .paused = debugState else { return }
        let frameId = selectedFrameId ?? debugStackFrames.first?.id
        do {
            let evaluated = try await debugService.evaluate(
                expression: trimmed, frameId: frameId, context: "repl")
            debugConsoleEntries.append(DebugConsoleEntry(expression: trimmed, result: evaluated.result, isError: false))
        } catch {
            debugConsoleEntries.append(
                DebugConsoleEntry(expression: trimmed, result: error.localizedDescription, isError: true))
        }
    }

    func loadLaunchConfigs() {
        guard let ws = workspace else { launchConfigs = builtInLaunchConfigs(); return }
        let launchJSON = ws.rootURL
            .appendingPathComponent(".vscode")
            .appendingPathComponent("launch.json")

        if let data = try? Data(contentsOf: launchJSON),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let configs = json["configurations"] as? [[String: Any]] {
            launchConfigs = configs.compactMap(LaunchConfig.from(json:)) + LaunchConfig.compounds(from: json)
            // A workspace with dw.json / an SFCC connection gets the SFCC
            // config even when launch.json predates Athena's debugger.
            if !launchConfigs.contains(where: \.isSFCC), let sfcc = sfccLaunchConfigIfApplicable() {
                launchConfigs.append(sfcc)
            }
        } else {
            launchConfigs = builtInLaunchConfigs()
        }

        if selectedLaunchConfigId == nil || !launchConfigs.contains(where: { $0.id == selectedLaunchConfigId }) {
            selectedLaunchConfigId = launchConfigs.first?.id
        }
    }

    private func builtInLaunchConfigs() -> [LaunchConfig] {
        var configs: [LaunchConfig] = []

        // Language-specific configs for the active tab.
        if let tab = activeTab {
            switch tab.language {
            case .swift:
                configs.append(LaunchConfig(
                    type: "lldb", request: "launch", name: "Debug Swift",
                    program: "${workspaceFolder}/.build/debug/\(workspace?.name ?? "App")"))
            case .python:
                configs.append(LaunchConfig(
                    type: "python", request: "launch", name: "Debug Python",
                    program: "${file}"))
            default:
                break
            }
        }

        if let sfcc = sfccLaunchConfigIfApplicable() { configs.append(sfcc) }

        // A Next.js project's server code (route handlers, server components,
        // middleware) runs inside the dev server, so it is reached by
        // attaching to that process — not by running the open file, which is
        // what "Debug Node.js (current file)" does.
        if let ws = workspace,
           ["next.config.ts", "next.config.js", "next.config.mjs"].contains(where: {
               FileManager.default.fileExists(atPath: ws.rootURL.appendingPathComponent($0).path)
           }) {
            // Starts the dev script with the inspector on, so the user
            // never has to remember NODE_OPTIONS or restart by hand.
            configs.append(LaunchConfig(
                type: "dev-server", request: "launch",
                name: "Debug Next.js dev server",
                program: "dev", debugPort: 9229))
            configs.append(LaunchConfig(
                type: "node-cdp", request: "attach",
                name: "Attach to Next.js dev server (port 9229)",
                program: "", debugPort: 9229))
        }

        // Node.js and browser configs are always included (no external adapter required).
        configs += [
            LaunchConfig(type: "node-cdp", request: "launch",
                         name: "Debug Node.js (current file)",
                         program: "${file}", debugPort: 9229),
            LaunchConfig(type: "node-cdp", request: "attach",
                         name: "Attach to Node.js (port 9229)",
                         program: "", debugPort: 9229),
            LaunchConfig(type: "chrome", request: "launch",
                         name: "Debug in Chrome",
                         program: "", debugPort: 9222, url: "http://localhost:3000"),
            LaunchConfig(type: "nextjs", request: "launch",
                         name: "Debug Next.js (browser)",
                         program: "", debugPort: 9222, url: "http://localhost:3000"),
        ]
        return configs
    }

    /// The built-in SFCC (Prophet-compatible) launch config, offered when the
    /// workspace has a `dw.json` or an active SFCC connection — the two
    /// places the debugger can get sandbox credentials from (ADR 0002).
    private func sfccLaunchConfigIfApplicable() -> LaunchConfig? {
        let hasDWJSON = workspace.map {
            FileManager.default.fileExists(atPath: $0.rootURL.appendingPathComponent("dw.json").path)
        } ?? false
        let hasConnection = sfccConnections.contains(where: \.isActive)
        guard hasDWJSON || hasConnection else { return nil }
        return LaunchConfig(type: "prophet", request: "launch", name: "Debug SFCC (sandbox)", program: "")
    }

    // MARK: - SFCC connections & auto-upload

    /// Loads connections from settings (passwords from the Keychain) and
    /// starts auto-upload if one is active. Called from `openWorkspace(_:)`
    /// and from the SFCC sidebar's `.task`; idempotent.
    func loadSFCCConnections() async {
        var decoded = await settingsService.value(for: "sfccConnections", default: [SFCCConnection]())
        var didMigrate = false
        for i in decoded.indices {
            let account = KeychainService.sfccPassword(decoded[i].id)
            if let pw = await keychainService.get(account: account), !pw.isEmpty {
                decoded[i].password = pw
            } else if !decoded[i].password.isEmpty {
                // Legacy plaintext password from an older settings file — move it to the Keychain.
                try? await keychainService.set(decoded[i].password, account: account)
                didMigrate = true
            }
        }
        sfccConnections = decoded
        if didMigrate { persistSFCCConnections() }  // rewrites the JSON without passwords
        restartSFCCAutoUpload()
    }

    /// Writes the current connections to settings (passwords to the Keychain).
    func persistSFCCConnections() {
        let snapshot = sfccConnections
        Task {
            for conn in snapshot {
                try? await keychainService.set(conn.password, account: KeychainService.sfccPassword(conn.id))
            }
            try? await settingsService.setValue(snapshot, for: "sfccConnections")
        }
    }

    /// Makes `id` the single active connection (or deactivates everything
    /// when `active` is false), persists, and re-aims auto-upload.
    func setSFCCConnectionActive(_ id: UUID, active: Bool) {
        for i in sfccConnections.indices {
            sfccConnections[i].isActive = active && sfccConnections[i].id == id
        }
        persistSFCCConnections()
        restartSFCCAutoUpload()
    }

    /// (Re)starts the recursive FSEvents watch over the active connection's
    /// cartridges root. While it runs, every file created/changed under the
    /// root uploads to the sandbox and every file removed is deleted from it
    /// — editor saves included (see the note at the end of `saveTab`). With
    /// no active connection or no workspace the watch stops. No-ops when
    /// already watching the right root; connection details (hostname, code
    /// version, credentials) are re-read per event, so editing those needs
    /// no restart.
    func restartSFCCAutoUpload() {
        guard let conn = sfccConnections.first(where: { $0.isActive }),
              let ws = workspace else {
            stopSFCCAutoUpload()
            return
        }
        let root = SFCCService.cartridgesRoot(connection: conn, workspaceURL: ws.rootURL)
        if sfccWatchTask != nil, sfccWatchRoot == root { return }

        sfccWatchTask?.cancel()
        sfccWatchRoot = root
        sfccWatchTask = Task { [weak self] in
            guard let self else { return }
            let events = await self.sfccWatchService.start(watching: root)
            for await batch in events {
                await self.handleSFCCFileEvents(batch)
            }
        }
        statusMessage = "SFCC auto-upload on: \(root.lastPathComponent)/ → \(conn.hostname)"
    }

    func stopSFCCAutoUpload() {
        sfccWatchTask?.cancel()
        sfccWatchTask = nil
        sfccWatchRoot = nil
        Task { await sfccWatchService.stop() }
    }

    /// True while `uploadAllCartridges()` runs, so the sidebar can show
    /// progress and refuse to start a second pass over the same sandbox.
    var isUploadingCartridges: Bool = false

    /// Re-uploads every cartridge in the workspace to the active sandbox.
    ///
    /// Each cartridge goes up as one archive the server expands, so a full
    /// deploy is a few requests per cartridge instead of thousands. The
    /// remote copy is replaced, not merged: files deleted locally disappear
    /// from the sandbox too, which is the point of a full re-upload.
    func uploadAllCartridges() async {
        guard !isUploadingCartridges, requireTrust(for: .sfccUpload) else { return }
        guard let conn = sfccConnections.first(where: { $0.isActive }) else {
            statusMessage = "No active SFCC sandbox — activate one first."
            return
        }
        guard let ws = workspace else { return }

        let root = SFCCService.cartridgesRoot(connection: conn, workspaceURL: ws.rootURL)
        let cartridges = SFCCService.discoverCartridges(under: root)
            .sorted { $0.key < $1.key }
        guard !cartridges.isEmpty else {
            statusMessage = "No cartridges found under \(root.lastPathComponent)/"
            return
        }

        isUploadingCartridges = true
        defer { isUploadingCartridges = false }

        // A full deploy is long enough to need somewhere to report to. The
        // status bar shows one line and truncates it, so each cartridge's
        // result — above all the reason a failure happened — goes to the
        // Output panel, which is opened for it.
        showBottomPanel = true
        activeBottomPanel = .output
        appendSFCCOutput("")
        appendSFCCOutput("── Uploading \(cartridges.count) cartridge\(cartridges.count == 1 ? "" : "s") to \(conn.hostname) (code version \(conn.codeVersion)) ──")

        var failures = 0
        for (index, entry) in cartridges.enumerated() {
            statusMessage = "Uploading \(entry.key) (\(index + 1)/\(cartridges.count))…"
            let started = ContinuousClock.now
            do {
                try await sfccService.uploadCartridge(
                    name: entry.key, localDirectory: entry.value, connection: conn
                )
                let seconds = Double(started.duration(to: .now).components.seconds)
                appendSFCCOutput(String(format: "  ✓ %@  (%.0fs)", entry.key, seconds))
                appendSFCCUploadRecord(conn, entry.key, kind: .cartridge, status: .success)
            } catch {
                failures += 1
                appendSFCCOutput("  ✗ \(entry.key) — \(error.localizedDescription)")
                appendSFCCUploadRecord(conn, entry.key, kind: .cartridge,
                                       status: .failure(error.localizedDescription))
            }
        }

        appendSFCCOutput(failures == 0
            ? "── Done: \(cartridges.count) uploaded, auto-upload is on ──"
            : "── Done: \(cartridges.count - failures) uploaded, \(failures) failed ──")

        // A full deploy is normally the start of a working session, so make
        // sure saves keep flowing to the sandbox afterwards rather than
        // leaving the sandbox to drift again. Idempotent: a watch already
        // running on this root is left alone.
        restartSFCCAutoUpload()

        statusMessage = failures == 0
            ? "Uploaded \(cartridges.count) cartridge\(cartridges.count == 1 ? "" : "s") to \(conn.hostname) — auto-upload on"
            : "Uploaded \(cartridges.count - failures) of \(cartridges.count) cartridges — \(failures) failed, see Uploads"
    }

    /// Appends one line to the Output panel's buffer — the same sink the npm
    /// script runner writes to.
    private func appendSFCCOutput(_ line: String) {
        scriptOutput += line + "\n"
    }

    func clearSFCCUploadLog() {
        sfccUploadLog = []
    }

    /// Fans a change batch out to uploads/deletes, bounded so a 200-file git
    /// branch switch doesn't open 200 simultaneous connections. Existence at
    /// event time decides the direction — FSEvents flags coalesce and can't
    /// be trusted for it.
    private func handleSFCCFileEvents(_ urls: [URL]) async {
        await withTaskGroup(of: Void.self) { group in
            var remaining = urls.makeIterator()
            var started = 0
            while started < 6, let url = remaining.next() {
                group.addTask { await self.handleSFCCFileEvent(url) }
                started += 1
            }
            while await group.next() != nil {
                if let url = remaining.next() {
                    group.addTask { await self.handleSFCCFileEvent(url) }
                }
            }
        }
    }

    private func handleSFCCFileEvent(_ url: URL) async {
        if FileManager.default.fileExists(atPath: url.path) {
            await sfccUpload(fileURL: url)
        } else {
            await sfccDeleteRemote(fileURL: url)
        }
    }

    /// Uploads `fileURL` to the active sandbox and records the outcome in the
    /// upload log. Silently no-ops for files outside the cartridges root —
    /// those aren't deployable.
    private func sfccUpload(fileURL: URL) async {
        guard isWorkspaceTrusted else { _ = requireTrust(for: .sfccUpload); return }
        guard let (conn, ws, rel) = sfccUploadContext(for: fileURL) else { return }
        do {
            statusMessage = try await sfccService.upload(
                fileURL: fileURL, connection: conn, workspaceURL: ws
            )
            appendSFCCUploadRecord(conn, rel, kind: .upload, status: .success)
        } catch {
            statusMessage = "SFCC: \(error.localizedDescription)"
            appendSFCCUploadRecord(conn, rel, kind: .upload, status: .failure(error.localizedDescription))
        }
    }

    /// Mirrors a local delete to the sandbox, recording the outcome.
    private func sfccDeleteRemote(fileURL: URL) async {
        guard isWorkspaceTrusted else { _ = requireTrust(for: .sfccUpload); return }
        guard let (conn, ws, rel) = sfccUploadContext(for: fileURL) else { return }
        do {
            statusMessage = try await sfccService.deleteRemote(
                fileURL: fileURL, connection: conn, workspaceURL: ws
            )
            appendSFCCUploadRecord(conn, rel, kind: .delete, status: .success)
        } catch {
            statusMessage = "SFCC: \(error.localizedDescription)"
            appendSFCCUploadRecord(conn, rel, kind: .delete, status: .failure(error.localizedDescription))
        }
    }

    private func sfccUploadContext(for fileURL: URL) -> (SFCCConnection, URL, String)? {
        guard let conn = sfccConnections.first(where: { $0.isActive }),
              let ws = workspace,
              let rel = try? SFCCService.cartridgeRelativePath(
                  for: fileURL, connection: conn, workspaceURL: ws.rootURL
              )
        else { return nil }
        return (conn, ws.rootURL, rel)
    }

    private func appendSFCCUploadRecord(_ conn: SFCCConnection, _ relativePath: String,
                                        kind: SFCCUploadKind, status: SFCCUploadStatus) {
        let record = SFCCUploadRecord(
            date: Date(), relativePath: relativePath,
            connectionName: conn.name, codeVersion: conn.codeVersion,
            kind: kind, status: status
        )
        sfccUploadLog.insert(record, at: 0)
        if sfccUploadLog.count > 500 { sfccUploadLog.removeLast(sfccUploadLog.count - 500) }
        Task { await sfccService.appendToUploadLogFile(record) }
    }

    // MARK: - SFCC log viewer

    func refreshSFCCLogs(for connection: SFCCConnection) async {
        do {
            let logs = try await sfccService.listLogs(connection: connection)
            sfccAvailableLogs = logs.sorted()
            if !logs.isEmpty && (sfccSelectedLog.isEmpty || !logs.contains(sfccSelectedLog)) {
                sfccSelectedLog = logs.first(where: { $0.contains("customerror") })
                    ?? logs.first(where: { $0.contains("error") })
                    ?? logs[0]
                sfccLogContent = ""
                sfccLogOffset = 0
            }
        } catch {
            statusMessage = "SFCC logs: \(error.localizedDescription)"
        }
    }

    func startSFCCLogPolling() async {
        guard let conn = sfccConnections.first(where: { $0.isActive }) else { return }
        if sfccAvailableLogs.isEmpty { await refreshSFCCLogs(for: conn) }
        sfccLogTask?.cancel()
        sfccLogTask = Task { [weak self] in
            let clock = ContinuousClock()
            while !Task.isCancelled {
                await self?.pollLogOnce()
                try? await clock.sleep(until: clock.now.advanced(by: .seconds(3)))
            }
        }
    }

    func stopSFCCLogPolling() {
        sfccLogTask?.cancel()
        sfccLogTask = nil
    }

    private func pollLogOnce() async {
        guard let conn = sfccConnections.first(where: { $0.isActive }),
              !sfccSelectedLog.isEmpty else { return }
        do {
            let (text, next) = try await sfccService.fetchLogTail(
                logName: sfccSelectedLog, connection: conn, fromByte: sfccLogOffset
            )
            if !text.isEmpty {
                sfccLogContent += text
                sfccLogOffset = next
            }
        } catch { }   // swallow poll errors silently
    }

    // MARK: - DB Data Browser

    /// The driver actor for an engine, or nil for engines Athena can't speak
    /// (`DBType.isSupported`). All DB browsing goes through this so the
    /// views and the rest of AppState never know which driver is behind a
    /// connection.
    func dbEngine(for type: DBType) -> (any DBEngine)? {
        switch type {
        case .postgresql: return postgresService
        case .sqlite:     return sqliteService
        case .mongodb, .mysql, .oracle, .mariadb: return nil
        }
    }

    /// Connects to `connection` and opens the data-browser sheet for it on
    /// success. Unsupported engines fail loudly here rather than pretending.
    func connectAndBrowse(_ connection: DBConnection) async {
        guard let engine = dbEngine(for: connection.type) else {
            statusMessage = "\(connection.type.rawValue) isn't supported in this version of Athena — PostgreSQL and SQLite are."
            return
        }

        dbBrowserErrorMessage = nil
        dbBrowserIsLoading = true
        defer { dbBrowserIsLoading = false }

        do {
            try await engine.connect(connection)
            if let idx = dbConnections.firstIndex(where: { $0.id == connection.id }) {
                dbConnections[idx].isConnected = true
            }
            dbBrowserConnectionId = connection.id
            dbBrowserTables = try await engine.listTables(connection.id)
            dbBrowserSelectedTable = nil
            dbBrowserTableData = nil
            dbQueryResult = nil
            dbQueryErrorMessage = nil
        } catch {
            // `dbBrowserErrorMessage` only ever renders inside the browse
            // sheet — which a failure here means never opens (see
            // `DBConnectionRow.onBrowse` in DBConnectionsView.swift) — so a
            // connect failure needs `statusMessage` too, or it's completely
            // silent: no sheet, no error, nothing.
            let message = "Couldn't connect to \(connection.name): \(error.localizedDescription)"
            dbBrowserErrorMessage = message
            statusMessage = message
        }
    }

    /// Disconnects `connection` and, if its data-browser sheet is open,
    /// closes it.
    func disconnectDatabase(_ connection: DBConnection) async {
        await dbEngine(for: connection.type)?.disconnect(connection.id)
        if let idx = dbConnections.firstIndex(where: { $0.id == connection.id }) {
            dbConnections[idx].isConnected = false
        }
        if dbBrowserConnectionId == connection.id {
            dbBrowserConnectionId = nil
            dbBrowserTables = []
            dbBrowserSelectedTable = nil
            dbBrowserTableData = nil
            dbQueryResult = nil
            dbQueryErrorMessage = nil
        }
    }

    /// The engine behind the connection whose browser sheet is open.
    private var dbBrowserEngine: (any DBEngine)? {
        guard let id = dbBrowserConnectionId,
              let connection = dbConnections.first(where: { $0.id == id }) else { return nil }
        return dbEngine(for: connection.type)
    }

    /// Runs one statement from the query console against the open browser
    /// connection. After a data-changing statement the browsed table is
    /// reloaded so the grid doesn't show stale rows.
    func runDBQuery(_ sql: String) async {
        let trimmed = sql.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let connectionId = dbBrowserConnectionId, let engine = dbBrowserEngine else { return }
        dbQueryErrorMessage = nil
        dbQueryIsRunning = true
        defer { dbQueryIsRunning = false }
        requestCenter.sqlHistory = SQLHistory.adding(
            SQLHistoryEntry(sql: trimmed, connectionName: dbConnections.first(where: { $0.id == connectionId })?.name ?? "",
                            date: Date()), to: requestCenter.sqlHistory)
        do {
            let result = try await engine.runQuery(connectionId, sql: trimmed, limit: 500)
            dbQueryResult = result
            if result.columns.isEmpty, let table = dbBrowserSelectedTable {
                await loadDBTableData(table)
            }
        } catch {
            dbQueryResult = nil
            dbQueryErrorMessage = error.localizedDescription
        }
    }

    /// Loads (or reloads) `table`'s rows into `dbBrowserTableData`.
    func loadDBTableData(_ table: DBTableRef) async {
        guard let connectionId = dbBrowserConnectionId else { return }
        dbBrowserErrorMessage = nil
        dbBrowserIsLoading = true
        defer { dbBrowserIsLoading = false }

        do {
            guard let engine = dbBrowserEngine else { throw PostgresServiceError.notConnected }
            dbBrowserSelectedTable = table
            dbBrowserTableData = try await engine.fetchRows(connectionId, table: table, limit: 200)
        } catch {
            dbBrowserErrorMessage = error.localizedDescription
        }
    }

    /// Writes one edited cell back to the database, then updates the
    /// in-memory grid to match on success so the UI doesn't need a full
    /// re-fetch for a single-cell edit.
    func updateDBCell(rowId: Int, column: String, newValue: DBValue) async {
        guard let connectionId = dbBrowserConnectionId,
              var data = dbBrowserTableData,
              let rowIndex = data.rows.firstIndex(where: { $0.id == rowId })
        else { return }

        let primaryKeyColumns = data.columns.filter(\.isPrimaryKey).map(\.name)
        let primaryKeyValues = Dictionary(uniqueKeysWithValues: primaryKeyColumns.map {
            ($0, data.rows[rowIndex].values[$0] ?? .null)
        })

        do {
            guard let engine = dbBrowserEngine else { throw PostgresServiceError.notConnected }
            try await engine.updateCell(
                connectionId,
                table: data.table,
                column: column,
                newValue: newValue,
                primaryKeyValues: primaryKeyValues
            )
            data.rows[rowIndex].values[column] = newValue
            dbBrowserTableData = data
        } catch {
            dbBrowserErrorMessage = error.localizedDescription
        }
    }

    /// Refreshes the Git status for the current workspace. Also keeps
    /// `branches` (the `StatusBarView` branch-switcher's data source) fresh
    /// opportunistically — best-effort, so a branch-listing failure doesn't
    /// clobber a successful status refresh's `statusMessage`.
    func refreshGitStatus() async {
        guard let workspace else { return }

        do {
            gitStatus = try await gitService.status(at: workspace.rootURL)
        } catch {
            // Not a repository (or git broke): nothing below can be trusted.
            gitStatus = GitStatus()
            branches = []
            gitStashes = []
            statusMessage = "Git error: \(error.localizedDescription)"
            return
        }

        branches = (try? await gitService.branches(at: workspace.rootURL)) ?? branches
        gitStashes = (try? await gitService.stashList(at: workspace.rootURL)) ?? []
        await refreshGitOperation()
    }

    // MARK: - Commit / sync / stash

    /// Commits the staged changes with `commitMessage`. Failures (hooks,
    /// empty index, identity not configured) surface in the status bar —
    /// the panel used to `try?` this and silently keep the message.
    func commitStaged() async {
        guard let workspace else { return }
        let message = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        do {
            try await gitService.commit(message: message, at: workspace.rootURL)
            commitMessage = ""
            statusMessage = "Committed: \(message.components(separatedBy: "\n").first ?? message)"
        } catch {
            statusMessage = "Commit failed: \(error.localizedDescription)"
        }
        await refreshGitStatus()
    }

    func gitPush() async  { await runGitSync("Push")  { try await $0.push(at: $1) } }
    func gitPull() async  { await runGitSync("Pull")  { try await $0.pull(at: $1) } }
    func gitFetch() async { await runGitSync("Fetch") { try await $0.fetch(at: $1) } }

    private func runGitSync(_ verb: String, _ operation: (GitService, URL) async throws -> Void) async {
        guard let workspace, !isGitSyncing else { return }
        isGitSyncing = true
        defer { isGitSyncing = false }
        statusMessage = "\(verb)ing…"
        do {
            try await operation(gitService, workspace.rootURL)
            statusMessage = "\(verb) complete"
        } catch {
            statusMessage = "\(verb) failed: \(error.localizedDescription)"
        }
        await refreshGitStatus()
        if gitPanelShowsHistory { await refreshCommitHistory() }
    }

    /// Stashes the working tree. Uses the commit message box as the stash
    /// message when it has one, and clears it — the text was describing
    /// exactly the changes that just left the tree.
    func stashChanges(includeUntracked: Bool) async {
        guard let workspace else { return }
        await refreshGitStatus()   // the guard below must not act on a stale tree
        let hasTrackedChanges = !(gitStatus.staged.isEmpty && gitStatus.unstaged.isEmpty && gitStatus.conflicted.isEmpty)
        guard includeUntracked || hasTrackedChanges else {
            statusMessage = "Nothing tracked to stash — use \"Stash Including Untracked\" for new files."
            return
        }
        do {
            try await gitService.stashPush(message: commitMessage, includeUntracked: includeUntracked, at: workspace.rootURL)
            commitMessage = ""
            statusMessage = "Changes stashed"
        } catch {
            statusMessage = "Stash failed: \(error.localizedDescription)"
        }
        await refreshGitStatus()
    }

    /// Stashes are addressed by index, which shifts whenever a stash is
    /// pushed or dropped elsewhere (the integrated terminal, say). Re-list
    /// right before acting and find the entry by message and date so a
    /// stale row never pops or drops a neighbour.
    private func currentStash(matching stash: GitStash, at url: URL) async -> GitStash? {
        let fresh = (try? await gitService.stashList(at: url)) ?? []
        gitStashes = fresh
        return fresh.first { $0.message == stash.message && $0.date == stash.date }
    }

    func applyStash(_ stash: GitStash, pop: Bool) async {
        guard let workspace else { return }
        guard let current = await currentStash(matching: stash, at: workspace.rootURL) else {
            statusMessage = "That stash no longer exists — list refreshed"
            return
        }
        do {
            try await gitService.stashApply(current, pop: pop, at: workspace.rootURL)
            statusMessage = pop ? "Stash popped" : "Stash applied"
        } catch {
            statusMessage = "\(pop ? "Pop" : "Apply") failed: \(error.localizedDescription)"
        }
        await refreshGitStatus()
    }

    func dropStash(_ stash: GitStash) async {
        guard let workspace else { return }
        guard let current = await currentStash(matching: stash, at: workspace.rootURL) else {
            statusMessage = "That stash no longer exists — list refreshed"
            return
        }
        do {
            try await gitService.stashDrop(current, at: workspace.rootURL)
            statusMessage = "Stash dropped"
        } catch {
            statusMessage = "Drop failed: \(error.localizedDescription)"
        }
        await refreshGitStatus()
    }

    // MARK: - Branches

    /// Checks out `name` and refreshes Git status (which also refreshes
    /// `branches`) — the `StatusBarView` branch-switcher's selection action
    /// (plan.md item 20 point 1).
    func checkoutBranch(_ name: String) async {
        guard let workspace else { return }
        do {
            try await gitService.checkout(name, at: workspace.rootURL)
        } catch {
            statusMessage = "Checkout failed: \(error.localizedDescription)"
            return
        }
        await refreshGitStatus()
    }

    /// Creates `name` off HEAD and checks it out in one step
    /// (`git checkout -b`, see `GitService.createBranch`), then refreshes —
    /// the branch-switcher's "Create New Branch…" entry.
    func createAndCheckoutBranch(named name: String) async {
        guard let workspace else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        do {
            try await gitService.createBranch(trimmed, at: workspace.rootURL)
        } catch {
            statusMessage = "Create branch failed: \(error.localizedDescription)"
            return
        }
        await refreshGitStatus()
    }

    // MARK: - Commit History

    /// Results of the most recent `git log`, shown in `CommitHistoryView`
    /// (plan.md item 20 point 2). Populated by `refreshCommitHistory()`.
    var commitHistory: [GitCommit] = []
    var isLoadingCommitHistory: Bool = false
    var commitHistoryErrorMessage: String?
    /// When set, History shows only commits touching this repo-relative
    /// path (File History); nil is the whole repo.
    var commitHistoryPath: String?

    func refreshCommitHistory(limit: Int = 50) async {
        guard let workspace else { return }
        isLoadingCommitHistory = true
        commitHistoryErrorMessage = nil
        defer { isLoadingCommitHistory = false }

        do {
            let graph = gitExtras.showGraph && commitHistoryPath == nil
            commitHistory = try await gitService.log(at: workspace.rootURL, limit: limit, path: commitHistoryPath, allBranches: graph)
            gitExtras.graphRows = graph ? GitGraphLayout.layout(commitHistory) : []
            if commitHistoryPath != nil || !graph { gitExtras.lineHistoryLabel = nil }
        } catch {
            commitHistoryErrorMessage = "Git error: \(error.localizedDescription)"
        }
    }

    /// Switches the Source Control panel to History filtered to `path`.
    func showFileHistory(path: String) async {
        commitHistoryPath = path
        gitPanelShowsHistory = true
        await refreshCommitHistory()
    }

    func clearFileHistoryFilter() async {
        commitHistoryPath = nil
        await refreshCommitHistory()
    }

    // MARK: - Clone Repository

    /// Clones `urlString` into a new folder under `destinationParent` (named
    /// after the repo, via `GitService.repoFolderName(from:)`) and, on
    /// success, opens the cloned folder as the workspace — the Welcome
    /// screen's "Clone Repository" flow (plan.md item 20 point 3). A live
    /// progress bar is out of scope for this pass; progress/failure surface
    /// through `statusMessage` instead, matching every other long-running Git
    /// operation in this class.
    func cloneRepository(urlString: String, destinationParent: URL) async {
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else { return }

        let folderName = GitService.repoFolderName(from: trimmedURL)
        let destination = destinationParent.appendingPathComponent(folderName)
        statusMessage = "Cloning \(trimmedURL)…"

        do {
            try await gitService.clone(url: trimmedURL, into: destination)
        } catch {
            statusMessage = "Clone failed: \(error.localizedDescription)"
            return
        }

        statusMessage = "Cloned \(folderName)"
        await openWorkspace(destination)
    }

    /// Discards unstaged working-tree changes to `path` (relative to the
    /// workspace root), reverting it to its last-committed contents, then
    /// refreshes Git status. Destructive and irreversible — callers must
    /// confirm with the user first.
    ///
    /// If the file is currently open in a tab, its buffer is reloaded from
    /// disk directly (not via `updateTabContent`, which would mark the tab
    /// dirty again and fire an unwanted LSP `didChange`).
    func discardChanges(path: String) async {
        guard let workspace else { return }
        let url = workspace.rootURL.appendingPathComponent(path)

        do {
            try await gitService.restore([path], at: workspace.rootURL)
        } catch {
            statusMessage = "Discard failed: \(error.localizedDescription)"
            return
        }

        await refreshGitStatus()

        if let content = try? await fileService.readFile(url) {
            updateTabs(withFileURL: url) { tab in
                tab.content = content
                tab.isDirty = false
                tab.externallyModified = false
            }
        }
    }

    // MARK: - Diff Viewer

    /// Opens `DiffViewerView` for `change` and loads/parses its diff text.
    ///
    /// Untracked files (`status == "??"`, see `GitService.status`) have no
    /// meaningful `git diff` against `HEAD` — git prints nothing — so those
    /// are rendered as a synthetic all-green "added" hunk of the whole file's
    /// current contents instead (plan.md item 18 point 4), read the same way
    /// `discardChanges`/file-watch reloads read a file directly off disk.
    func openDiffViewer(for change: GitFileChange, staged: Bool) async {
        diffViewerChange       = change
        diffViewerCommit       = nil
        diffViewerStaged       = staged
        diffViewerParsedDiff   = .empty
        diffViewerErrorMessage = nil
        diffViewerIsLoading    = true
        defer { diffViewerIsLoading = false }

        guard let workspace else { return }
        let url = workspace.rootURL.appendingPathComponent(change.path)

        if change.status == "??" {
            do {
                let content = try await fileService.readFile(url)
                diffViewerParsedDiff = .wholeFileAsAdded(content)
            } catch {
                diffViewerErrorMessage = "Unable to read file — it may be binary."
            }
            return
        }

        do {
            let text = try await gitService.diff(path: change.path, staged: staged, at: workspace.rootURL)
            diffViewerParsedDiff = UnifiedDiffParser.parse(text)
        } catch {
            diffViewerErrorMessage = "Git error: \(error.localizedDescription)"
        }
    }

    /// Opens `DiffViewerView` for `commit`'s full changes (`git show <hash>`),
    /// entered from `CommitHistoryView`'s row click (plan.md item 20 point 2).
    /// Reuses the same `ParsedDiff`/`UnifiedDiffParser`/`DiffViewerView`
    /// rendering path as `openDiffViewer(for:staged:)` above rather than a
    /// second diff renderer. A commit can touch multiple files and
    /// `ParsedDiff` doesn't track a file path per hunk, so `DiffViewerView`
    /// renders every hunk without per-file syntax highlighting in this mode.
    func openDiffViewer(forCommit commit: GitCommit) async {
        diffViewerChange       = nil
        diffViewerCommit       = commit
        diffViewerStaged       = false
        diffViewerParsedDiff   = .empty
        diffViewerErrorMessage = nil
        diffViewerIsLoading    = true
        defer { diffViewerIsLoading = false }

        guard let workspace else { return }

        do {
            let text = try await gitService.diff(commit: commit.hash, at: workspace.rootURL)
            diffViewerParsedDiff = UnifiedDiffParser.parse(text)
        } catch {
            diffViewerErrorMessage = "Git error: \(error.localizedDescription)"
        }
    }

    /// Opens `DiffViewerView` showing one merge-conflict region's "ours" vs
    /// "theirs" content as a diff — the gutter menu's "Compare" action
    /// (plan.md item 23, "D5"). Reuses `diffViewerChange`/
    /// `diffViewerParsedDiff` exactly like `openDiffViewer(for:staged:)`
    /// above, so the view's existing filename/path header and per-file
    /// syntax-highlighting language detection come along for free; unlike
    /// that method, this never touches disk or git — `region.compareDiff`
    /// is synthesized entirely from content already parsed out of the live
    /// editor buffer.
    func openDiffViewer(forConflict region: ConflictRegion, in fileURL: URL) {
        diffViewerChange       = GitFileChange(path: fileURL.path, status: "UU")
        diffViewerCommit       = nil
        diffViewerStaged       = false
        diffViewerErrorMessage = nil
        diffViewerIsLoading    = false
        diffViewerParsedDiff   = region.compareDiff
    }

    /// Dismisses the diff viewer overlay.
    func closeDiffViewer() {
        diffViewerChange = nil
        diffViewerCommit = nil
    }

    /// Updates the text content of a tab (in whichever group currently
    /// contains it) and marks it as dirty.
    func updateTabContent(_ id: UUID, content: String) {
        guard let side = side(ofTab: id) else { return }
        var groupTabs = tabs(in: side)
        guard let index = groupTabs.firstIndex(where: { $0.id == id }) else { return }
        groupTabs[index].content = content
        groupTabs[index].isDirty = true
        groupTabs[index].isPreview = false
        setTabs(groupTabs, in: side)

        if let url = groupTabs[index].fileURL {
            let isLarge = isLargeFile(groupTabs[index])
            if isLarge {
                lspSuspendedTabs.insert(id)
            } else if lspSuspendedTabs.remove(id) != nil {
                // Back under the threshold (or the user opted in): the server
                // never saw this document, so open it with the current text.
                Task { await self.lspManager.didOpen(fileURL: url, content: content) }
            } else {
                Task { await self.lspManager.didChange(fileURL: url, content: content) }
            }
            if !isLarge, activeTabId(in: side) == id {
                // Per-URL keyed state (the gutter's change bar) refreshes for
                // either group's visible tab, regardless of focus.
                scheduleGitLineChangesRefresh(tabId: id, fileURL: url)
                // documentSymbols/breadcrumbs are a single global tree — only
                // the FOCUSED group's visible tab may drive them (see
                // `loadDocumentSymbols`'s doc comment).
                if side == focusedGroup {
                    scheduleDocumentSymbolsRefresh(tabId: id, fileURL: url)
                }
            }
        }

        // Auto-save: debounce 1 s after the last keystroke. Targets the
        // EDITED tab directly (not "the active/focused tab") — see
        // `saveTab(id:in:)`'s doc comment.
        if UserDefaults.standard.bool(forKey: "athenaAutoSave") {
            autoSaveTask?.cancel()
            autoSaveTask = Task { [weak self] in
                let clock = ContinuousClock()
                try? await clock.sleep(until: clock.now.advanced(by: .seconds(1)))
                guard !Task.isCancelled else { return }
                await self?.saveTab(id: id, in: side)
            }
        }
    }

    /// Flips a markdown tab's Source/Preview flag (plan.md item 26, "G2") —
    /// looked up by id in whichever group currently holds it, mirroring
    /// `updateTabContent`'s side-resolution. A plain, synchronous mutation:
    /// there's no re-render debounce here (unlike live-as-you-type preview,
    /// out of scope for this pass) — the preview is simply recomputed once,
    /// on the switch itself, from whatever `tab.content` holds right now.
    func toggleMarkdownPreview(_ id: UUID) {
        guard let side = side(ofTab: id) else { return }
        var groupTabs = tabs(in: side)
        guard let index = groupTabs.firstIndex(where: { $0.id == id }) else { return }
        groupTabs[index].isMarkdownPreview.toggle()
        setTabs(groupTabs, in: side)
    }

    // MARK: - Workspace Search & Replace

    /// Replaces every match of `query` with `replacement` across every file
    /// `SearchService` currently reports a hit for, writing each change to
    /// disk via `fileService.writeFile` (not ripgrep's own `--replace`, so
    /// results stay consistent with how the rest of the app writes files).
    ///
    /// Re-runs the search itself (rather than trusting the possibly-stale
    /// `searchResults` the panel already has) so this always acts on the
    /// current contents of the workspace. Any open tab for a touched file is
    /// reloaded directly (the same bypass-`updateTabContent` pattern
    /// `discardChanges` uses) and marked **not** dirty, since the write
    /// already landed on disk. Returns the total occurrences replaced and
    /// the number of files touched, for a status-bar summary — bulk replace
    /// across a workspace is destructive enough to warrant visible feedback.
    func replaceAllInWorkspace(
        query: String,
        replacement: String,
        regex: Bool,
        caseSensitive: Bool,
        wholeWord: Bool,
        filter: SearchFilter = SearchFilter()
    ) async -> (occurrences: Int, files: Int) {
        guard let workspace, !query.isEmpty else { return (0, 0) }
        guard let matcher = TextSearchMatcher(
            query: query, isRegex: regex, caseSensitive: caseSensitive, wholeWord: wholeWord
        ) else {
            statusMessage = "Invalid regular expression"
            return (0, 0)
        }

        var filePaths: [String] = []
        var seen = Set<String>()
        await searchService.cancel()
        let stream = await searchService.search(
            query: query, in: workspace.rootURL,
            regex: regex, caseSensitive: caseSensitive, filter: filter
        )
        for await result in stream where seen.insert(result.filePath).inserted {
            filePaths.append(result.filePath)
        }

        var totalOccurrences = 0
        var filesChanged = 0

        for path in filePaths {
            let url = URL(fileURLWithPath: path)
            guard let original = try? await fileService.readFile(url) else { continue }
            let (replaced, count) = matcher.replacingAll(in: original, with: replacement)
            guard count > 0 else { continue }

            do {
                try await fileService.writeFile(url, content: replaced)
            } catch {
                continue
            }

            totalOccurrences += count
            filesChanged += 1

            updateTabs(withFileURL: url) { tab in
                tab.content = replaced
                tab.isDirty = false
                tab.externallyModified = false
            }
        }

        statusMessage = filesChanged == 0
            ? "No occurrences of \"\(query)\" found"
            : "Replaced \(totalOccurrences) occurrence\(totalOccurrences == 1 ? "" : "s") across \(filesChanged) file\(filesChanged == 1 ? "" : "s")"

        return (totalOccurrences, filesChanged)
    }

    // MARK: - Find All References

    /// Requests `textDocument/references` at (0-based) `line`/`character` in
    /// `fileURL` and populates `referencesResults`/`referencesSymbol`,
    /// showing the References bottom panel. Each result's line content is
    /// read from the corresponding open tab's in-memory content when one
    /// exists (the LSP server's view of an open file is that content, not
    /// necessarily what's on disk) and from `fileService` otherwise.
    func findReferences(fileURL: URL, line: Int, character: Int) async {
        isFindingReferences = true
        showBottomPanel = true
        activeBottomPanel = .references
        referencesResults = []
        // `focusedTab`, not `activeTab` — this is invoked from whichever
        // pane's editor is actually focused (its Coordinator gates
        // `onFindReferences` on `firstResponder`), which may be the
        // secondary group.
        referencesSymbol = Self.identifier(inLine: focusedTab?.content, line: line, character: character)
            ?? fileURL.lastPathComponent

        defer { isFindingReferences = false }

        guard let locations = try? await lspManager.references(
            fileURL: fileURL, line: line, character: character
        ), !locations.isEmpty else {
            statusMessage = "No references found"
            return
        }

        // Cache each file's content the first time it's needed — a symbol
        // commonly has multiple references in the same file, and re-reading
        // (or re-scanning an open tab's content) once per *location* instead
        // of once per *file* would be wasted, repeated I/O.
        var contentCache: [URL: String] = [:]
        var results: [SearchResult] = []

        for location in locations {
            let content: String
            if let cached = contentCache[location.fileURL] {
                content = cached
            } else if let openContent = openTabs.first(where: { $0.fileURL == location.fileURL })?.content {
                content = openContent
                contentCache[location.fileURL] = openContent
            } else if let read = try? await fileService.readFile(location.fileURL) {
                content = read
                contentCache[location.fileURL] = read
            } else {
                continue
            }

            let lines = content.components(separatedBy: "\n")
            let lineIndex = location.line - 1
            guard lineIndex >= 0, lineIndex < lines.count else { continue }

            results.append(SearchResult(
                filePath:    location.fileURL.path,
                lineNumber:  location.line,
                lineContent: lines[lineIndex],
                matchRange:  NSRange(location: max(0, location.character - 1), length: 0)
            ))
        }

        results.sort {
            $0.filePath == $1.filePath ? $0.lineNumber < $1.lineNumber : $0.filePath < $1.filePath
        }
        referencesResults = results
        statusMessage = "\(results.count) reference\(results.count == 1 ? "" : "s") found"
    }

    /// The identifier touching (0-based) `line`/`character` in `content`, or
    /// `nil` when `content` is missing or the position isn't inside a word —
    /// used only to label the References panel's header. Delegates the
    /// actual word-boundary scan to the shared top-level
    /// `identifierWordRange`/`isIdentifierChar` (also used by
    /// `EditorView.Coordinator`) so "what counts as one word" can't drift
    /// between the editor and this panel-labeling code.
    private static func identifier(inLine content: String?, line: Int, character: Int) -> String? {
        guard let content else { return nil }
        let lines = content.components(separatedBy: "\n")
        guard line >= 0, line < lines.count else { return nil }
        let ns = lines[line] as NSString
        guard let range = identifierWordRange(in: ns, around: character) else { return nil }
        return ns.substring(with: range)
    }

    /// Opens `location.fileURL` (activating its tab if already open, else
    /// reading it into a new one) and jumps the editor's caret to
    /// `location.line`/`location.character` once its content is loaded —
    /// used by References panel row clicks. Bridges into the editor from
    /// outside its own view hierarchy via `pendingNavigationTarget`, which
    /// `EditorView`/`Coordinator.consumePendingNavigation` consumes. Wrapped
    /// in a fresh `NavigationRequest` (unique `id` per call) rather than the
    /// bare `DefinitionLocation` so navigating to the *same* location twice
    /// in a row (e.g. clicking the same reference again) still produces a
    /// distinct request the Coordinator recognizes as new — see
    /// `NavigationRequest`'s doc comment in `SharedTypes.swift`.
    func navigateTo(_ location: DefinitionLocation) async {
        pendingNavigationTarget = NavigationRequest(id: UUID(), location: location)
        await openFile(location.fileURL)
    }

    /// Maps a References-panel `SearchResult` row back to the
    /// `DefinitionLocation` it came from (recovering the column from
    /// `matchRange.location`, the same field `findReferences` populated it
    /// with) and navigates to it.
    func navigateToReference(_ result: SearchResult) async {
        await navigateTo(DefinitionLocation(
            fileURL: URL(fileURLWithPath: result.filePath),
            line: result.lineNumber,
            character: result.matchRange.location + 1
        ))
    }

    // MARK: - Rename Symbol

    /// Requests `textDocument/rename` at (0-based) `line`/`character` in
    /// `fileURL`, renaming the symbol there to `newName`, and applies the
    /// resulting workspace edit — reusing `applyLSPTextEdits`, the same pure
    /// offset-conversion function `formattedContent(for:)` uses for
    /// format-on-save, so that logic isn't duplicated here.
    ///
    /// Safety for files with unsaved edits: the LSP server's view of an
    /// *open* file is whatever content `didOpen`/`didChange` last sent it —
    /// the tab's in-memory content, not necessarily what's on disk — so an
    /// open file's edits are always applied there, dirty or not. A **clean**
    /// open tab is then written straight to disk (nothing to lose). A
    /// **dirty** open tab is deliberately *not* written to disk: the rename
    /// is folded into the in-memory buffer alongside the user's unsaved
    /// edits and the tab is left dirty, so a normal Cmd+S persists both
    /// together instead of the rename silently overwriting unsaved work (or
    /// the rename being dropped to avoid that). Files not open in any tab
    /// are read from and written straight back to disk.
    ///
    /// Safety against concurrent edits: `textDocument/rename` is a
    /// round-trip to a subprocess and can take a noticeable moment; nothing
    /// blocks the user from typing into an affected tab while it's in
    /// flight (only the preceding rename-prompt alert blocks, and it's
    /// already dismissed by the time this `await` starts). The server's
    /// edit offsets are computed against whatever content it last saw via
    /// `didOpen`/`didChange` — applying them to a buffer that has since
    /// changed would silently misplace or corrupt text. Each open tab's
    /// content is snapshotted *before* the request goes out, and any tab
    /// whose content no longer matches its snapshot when the response comes
    /// back has its edits skipped (reported in the status message) rather
    /// than applied against stale offsets.
    func renameSymbol(fileURL: URL, line: Int, character: Int, newName: String) async {
        let contentSnapshot: [URL: String] = Dictionary(
            uniqueKeysWithValues: openTabs.compactMap { tab in
                tab.fileURL.map { ($0, tab.content) }
            }
        )

        guard let edits = try? await lspManager.rename(
            fileURL: fileURL, line: line, character: character, newName: newName
        ), !edits.isEmpty else {
            statusMessage = "Rename failed: language server returned no changes"
            return
        }

        var writtenCount = 0
        var bufferOnlyCount = 0
        var staleSkippedCount = 0

        for (url, textEdits) in edits where !textEdits.isEmpty {
            if let index = openTabs.firstIndex(where: { $0.fileURL == url }) {
                guard openTabs[index].content == contentSnapshot[url] else {
                    // The buffer changed while the rename request was in
                    // flight — the server's edit offsets no longer line up
                    // with this content, so applying them now would corrupt
                    // rather than rename.
                    staleSkippedCount += 1
                    continue
                }

                let renamed = applyLSPTextEdits(textEdits, to: openTabs[index].content)
                openTabs[index].content = renamed
                // The server itself dictated this content (it's the rename
                // response), but it still needs to be told the document
                // changed so its own subsequent requests (diagnostics,
                // completions, another rename) see the renamed text —
                // exactly what `updateTabContent` does for every other edit.
                await lspManager.didChange(fileURL: url, content: renamed)

                if openTabs[index].isDirty {
                    bufferOnlyCount += 1
                } else {
                    do {
                        try await fileService.writeFile(url, content: renamed)
                        writtenCount += 1
                    } catch {
                        // Couldn't persist — keep the rename visible in the
                        // buffer rather than silently dropping it, and mark
                        // the tab dirty so the failure is obvious.
                        openTabs[index].isDirty = true
                        bufferOnlyCount += 1
                    }
                }
            } else if let original = try? await fileService.readFile(url) {
                let renamed = applyLSPTextEdits(textEdits, to: original)
                do {
                    try await fileService.writeFile(url, content: renamed)
                    writtenCount += 1
                } catch {
                    continue
                }
            }
        }

        if writtenCount > 0 { await refreshGitStatus() }

        var message = "Renamed to \"\(newName)\""
        if writtenCount > 0 {
            message += " — \(writtenCount) file\(writtenCount == 1 ? "" : "s") saved"
        }
        if bufferOnlyCount > 0 {
            message += (writtenCount > 0 ? ", " : " — ")
                + "\(bufferOnlyCount) applied to unsaved buffer\(bufferOnlyCount == 1 ? "" : "s") (save to persist)"
        }
        if staleSkippedCount > 0 {
            message += " — \(staleSkippedCount) file\(staleSkippedCount == 1 ? "" : "s") skipped (edited during rename; re-run if still needed)"
        }
        statusMessage = message
    }

    // MARK: - LSP

    /// Starts consuming `LSPManager`'s diagnostics stream, populating
    /// `diagnostics` as running servers publish them. Idempotent — call once
    /// at app launch. The Task is created from this MainActor-isolated method
    /// so it inherits MainActor isolation, matching `autoSaveTask`/`sfccLogTask`.
    func startDiagnosticsConsumer() {
        guard diagnosticsTask == nil else { return }
        diagnosticsTask = Task { [weak self] in
            guard let self else { return }
            // Edits a code action's command asks us to make. AppState lives
            // as long as the app, so the handler holds it strongly.
            await self.lspManager.setApplyEditHandler { [self] edits in
                await self.applyWorkspaceEdit(edits)
            }
            let stream = await self.lspManager.diagnosticsStream()
            for await (url, diags) in stream {
                self.diagnostics[url] = diags
            }
        }
    }

    // MARK: - File Watching

    /// Subscribes to `FileWatchService.eventStream()` for the app's lifetime.
    /// Call once at launch, mirroring `startDiagnosticsConsumer()`.
    func startFileWatchConsumer() {
        guard fileWatchTask == nil else { return }
        fileWatchTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.fileWatchService.eventStream()
            for await event in stream {
                await self.handleFileWatchEvent(event)
            }
        }
    }

    private func handleFileWatchEvent(_ event: FileWatchEvent) async {
        switch event {
        case .directoryChanged:
            scheduleFileTreeRebuild()
        case .fileChanged(let url):
            forwardWatchedFile(url, type: 2)
            await handleExternalFileChange(url)
        case .fileDeleted(let url):
            forwardWatchedFile(url, type: 3)
            await handleExternalFileRemoval(url)
        }
    }

    /// Debounces workspace-root directory events ~300ms before rebuilding the
    /// file tree, so a burst of changes (e.g. `git pull`, `npm install`)
    /// triggers one rebuild instead of one per touched file.
    private func scheduleFileTreeRebuild() {
        fileTreeRebuildTask?.cancel()
        fileTreeRebuildTask = Task { [weak self] in
            let clock = ContinuousClock()
            try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(300)))
            guard !Task.isCancelled else { return }
            await self?.refreshFileTree()
        }
    }

    /// Rebuilds `quickOpenIndex` for the current `fileTree` on a background
    /// task; a newer assignment cancels the in-flight one so a burst of tree
    /// mutations (expanding folders, a watcher-driven rebuild) yields one
    /// index, not one per mutation.
    private func scheduleQuickOpenIndexRebuild() {
        quickOpenIndexTask?.cancel()
        let tree = fileTree
        let root = workspace?.rootURL
        quickOpenIndexTask = Task { [weak self] in
            // Coalesce: the sidebar assigns `fileTree` on every expand
            // toggle, and a detached walk can't be cancelled once started.
            let clock = ContinuousClock()
            try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(100)))
            guard !Task.isCancelled else { return }
            let index = await Task.detached(priority: .utility) {
                makeQuickOpenIndex(fileTree: tree, workspaceRootURL: root)
            }.value
                        guard !Task.isCancelled, let self else { return }
            self.quickOpenIndex = index
            self.quickOpenIndexVersion &+= 1
        }
    }

    /// An open tab's backing file changed on disk. If the tab has no unsaved
    /// edits, reload it silently (bypassing `updateTabContent` so this
    /// doesn't re-mark the tab dirty or re-fire LSP `didChange` — same
    /// reasoning as the reload in `discardChanges(path:)`). If the tab has
    /// unsaved edits, don't clobber them — flag the tab so the editor can
    /// show a "file changed on disk" banner instead.
    private func handleExternalFileChange(_ url: URL) async {
        guard isFileOpen(url) else { return }
        let content = try? await fileService.readFile(url)
        updateTabs(withFileURL: url) { tab in
            if tab.isDirty {
                tab.externallyModified = true
            } else if let content {
                tab.content = content
                tab.isDirty = false
                tab.externallyModified = false
            }
        }
    }

    /// `FileWatchService` reports "gone" whenever the descriptor it was
    /// watching stops resolving at `url` — which is ambiguous by itself: a
    /// genuine delete looks identical to an atomic-save tool (`git checkout`,
    /// many editors) that writes a temp file and renames it over the
    /// original for durability. Disambiguate by checking whether the path
    /// still exists: if it does, this was a rename-over — re-arm the watch
    /// (the service already tore down the stale one) and treat it as an
    /// ordinary content change; if it doesn't, the file is genuinely gone.
    private func handleExternalFileRemoval(_ url: URL) async {
        guard isFileOpen(url) else { return }

        if FileManager.default.fileExists(atPath: url.path) {
            await fileWatchService.watchFile(url)
            await handleExternalFileChange(url)
        } else {
            markFileOrphaned(url)
        }
    }

    /// A truly-deleted file's tab(s): force them dirty rather than let a
    /// later save silently fail — the status bar message is the signal for
    /// this pass; the banner is reserved for the "changed while dirty" case
    /// above. Caller (`handleExternalFileRemoval`) already confirmed the
    /// file is open somewhere, so the status message is always relevant.
    private func markFileOrphaned(_ url: URL) {
        updateTabs(withFileURL: url) { tab in tab.isDirty = true }
        statusMessage = "\(url.lastPathComponent) was deleted on disk — save to recreate it."
    }

    /// "Reload" banner action: discards local edits and reloads the tab's
    /// content from disk (whichever group holds it).
    func reloadTabFromDisk(_ id: UUID) async {
        guard let side = side(ofTab: id) else { return }
        var groupTabs = tabs(in: side)
        guard
            let index = groupTabs.firstIndex(where: { $0.id == id }),
            let url = groupTabs[index].fileURL,
            let content = try? await fileService.readFile(url)
        else { return }
        groupTabs[index].content = content
        groupTabs[index].isDirty = false
        groupTabs[index].externallyModified = false
        setTabs(groupTabs, in: side)
    }

    /// "Keep My Changes" banner action: dismisses the notice without
    /// touching the buffer — the next save overwrites the on-disk version.
    func keepLocalChanges(_ id: UUID) {
        guard let side = side(ofTab: id) else { return }
        var groupTabs = tabs(in: side)
        guard let index = groupTabs.firstIndex(where: { $0.id == id }) else { return }
        groupTabs[index].externallyModified = false
        setTabs(groupTabs, in: side)
    }

    // MARK: - Key bindings

    /// Loads persisted overrides and installs the global key event monitor.
    func installKeyMonitor() async {
        keyBindings = await keyBindingService.load()
        guard keyEventMonitor == nil else { return }
        keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let modRaw  = event.modifierFlags.rawValue
            let chars   = event.charactersIgnoringModifiers ?? ""
            let consumed = MainActor.assumeIsolated {
                self?.dispatchKeyInfo(keyCode: keyCode, modRaw: modRaw, chars: chars) ?? false
            }
            return consumed ? nil : event
        }
    }

    /// Updates a single binding and persists the change.
    func setKeyBinding(action: KeyAction, combo: KeyCombo?) async {
        guard let idx = keyBindings.firstIndex(where: { $0.action == action }) else { return }
        let defaultCombo = KeyBinding.vscodeDefaults.first(where: { $0.action == action })?.combo
        keyBindings[idx].combo       = combo
        keyBindings[idx].isCustomized = (combo != defaultCombo)
        await keyBindingService.save(bindings: keyBindings)
    }

    /// Resets a single binding to its VS Code default.
    func resetKeyBinding(action: KeyAction) async {
        let def = KeyBinding.vscodeDefaults.first(where: { $0.action == action })
        await setKeyBinding(action: action, combo: def?.combo)
        if let idx = keyBindings.firstIndex(where: { $0.action == action }) {
            keyBindings[idx].isCustomized = false
        }
        await keyBindingService.save(bindings: keyBindings)
    }

    /// Resets all bindings to VS Code defaults.
    func resetAllKeyBindings() async {
        keyBindings = KeyBinding.vscodeDefaults
        await keyBindingService.save(bindings: keyBindings)
    }

    private func dispatchKeyInfo(keyCode: UInt16, modRaw: UInt, chars: String) -> Bool {
        guard let combo = KeyCombo.from(keyCode: keyCode, modRaw: modRaw, chars: chars) else { return false }

        // ⌘V with a screenshot or copied files attaches them to Claude's message.
        if combo == KeyCombo(key: "v", command: true), claudeComposerHasKeyFocus,
           pasteIntoClaudeComposer() {
            return true
        }

        // Zoom shortcuts accept both Cmd+= and Cmd++ (Shift+=), and Cmd+- and Cmd+_ (Shift+-).
        // Try the base-key (no-shift) variant so either key press fires the registered binding.
        let comboNoShift = KeyCombo(key: combo.key, command: combo.command,
                                    shift: false, option: combo.option, control: combo.control)
        let lookup = combo.shift ? (keyBindings.first(where: { $0.combo == combo })
                                 ?? keyBindings.first(where: { $0.combo == comboNoShift }))
                                 : keyBindings.first(where: { $0.combo == combo })

        guard let binding = lookup else { return false }
        // ⌘↩ belongs to other views (Git commit, DB console) unless the
        // editor on a .http / .rest / .sql file has focus.
        if binding.action == .runRequestOrQuery, !canRunRequestOrQuery { return false }
        // ⌥K mentions the editor's selection; anywhere else it types "˚".
        if binding.action == .claudeInsertMention, !(NSApp.keyWindow?.firstResponder is AthenaTextView) { return false }
        // ⌘K edits with Claude only from the editor; elsewhere (terminal,
        // fields) the key stays theirs.
        if binding.action == .inlineEdit, !(NSApp.keyWindow?.firstResponder is AthenaTextView) { return false }
        // Shift+Tab cycles Claude's mode only from its input; elsewhere it outdents.
        if binding.action == .claudeCycleMode, !claudeComposerHasKeyFocus { return false }
        // ⌃⌥F belongs to Claude only while its panel is open.
        if binding.action == .claudeToggleFocusView, !showClaudePanel { return false }
        Task { await self.perform(binding.action) }
        return true
    }

    /// The single dispatch point for every bindable action. Called both by the
    /// keybinding monitor (keyboard) and by menu commands (clicks), so a binding
    /// and its menu item always do exactly the same thing.
    func perform(_ action: KeyAction) async {
        switch action {
        case .saveFile:
            await saveActiveTab()
        case .newFile:
            // VS Code's enableNewConversationShortcut: ⌘N in Claude starts
            // a new conversation instead of a new file.
            if claudeNewConversationShortcut && claudeComposerHasKeyFocus {
                await perform(.claudeNewConversation)
            } else {
                openNewTab(in: focusedGroup)
            }
        case .closeTab:
            if let id = focusedTab?.id { closeTab(id) }
        case .reopenClosedTab:
            // As the extension: only when a Claude tab was the last thing
            // closed, and its enableReopenClosedSessionShortcut is on.
            if claudeReopenClosedSessionShortcut && claudeLastClosedWasConversation {
                reopenClosedClaudeConversation()
            } else {
                await reopenClosedTab()
            }
        case .showLocalHistory:
            await showLocalHistory()
        case .splitEditorRight:
            splitEditorRight()
        case .toggleZenMode:
            isZenMode.toggle()
        case .toggleSidebar:
            showSidebar.toggle()
        case .toggleTerminal:
            toggleTerminal()
        case .newTerminal:
            newTerminalSession()
            activeBottomPanel = .terminal
            showBottomPanel   = true
        case .showExplorer:
            activateSidebarPanel(.files)
        case .showSourceControl:
            activateSidebarPanel(.git)
        case .showSearch:
            activateSidebarPanel(.search)
        case .searchByMeaning:
            searchByMeaning = true
            activateSidebarPanel(.search)
            searchFocusRequest += 1
        case .showDatabase:
            activateSidebarPanel(.database)
        case .showClaude:
            showClaudePanel.toggle()

        case .claudeAddContext:
            attachFocusedEditorContext()

        case .claudeInterrupt:
            guard claudeIsStreaming else { return }
            interruptClaude()
        case .claudeFocusInput:
            // Toggles between the editor and Claude, as in VS Code.
            if claudeInputFocused && showClaudePanel {
                postEditorCommand(.focusEditor)
            } else {
                showClaudePanel = true
                claudeFocusRequest += 1
            }
        case .claudeNewConversation:
            // "Open in New Tab", as the extension's ⌘⇧Esc.
            showClaudePanel = true
            openClaudeConversationTab()
            claudeFocusRequest += 1
        case .claudeInsertMention:
            attachFocusedEditorContext()
            claudeFocusRequest += 1
        case .claudeCycleMode:
            cycleClaudePermissionMode()
        case .claudeToggleFocusView:
            setClaudeFocusView(!claudeFocusView)
        case .claudeFocusLastMessage:
            showClaudePanel = true
            claudeScrollTarget = claudeTimeline.last?.id
        case .claudeShowLogs:
            showClaudePanel = true
            claudeLogsOpen = true
        case .claudeCreateWorktree:
            showClaudeWorktreeDialog()
        case .newBackgroundAgent:
            showBackgroundAgentDialog()
        case .showBackgroundAgents:
            showBackgroundAgents()
        case .quickOpen:
            presentQuickOpen()
        case .commandPalette:
            presentQuickOpen(prefill: ">")
        case .runTask:
            presentTaskPicker()
        case .trustWorkspace:
            presentTrustPrompt()
        case .exportSettingsProfile:
            exportSettingsProfile()
        case .importSettingsProfile:
            importSettingsProfile()
        case .showLogs:
            CrashLog.showLogsInFinder()
        case .stopTask:
            stopWorkspaceTask()
        case .showTesting:
            activateSidebarPanel(.testing)
            await refreshTests()
        case .runAllTests:
            await refreshTests()
            runAllTests()
        case .rerunFailedTests:
            rerunFailedTests()
        case .runDiagnostics:
            await runWorkspaceDiagnostics()
        case .npmAudit:
            await runNPMAudit()
        case .goToSymbol:
            presentQuickOpen(prefill: "@")
        case .goToWorkspaceSymbol:
            showWorkspaceSymbols = true
        case .organizeImports:
            await organizeImports()
        case .showCallHierarchy:
            await showHierarchy(types: false)
        case .showTypeHierarchy:
            await showHierarchy(types: true)
        case .nextTab:
            cycleTab(forward: true)
        case .previousTab:
            cycleTab(forward: false)
        case .nextProblem:
            await goToAdjacentProblem(forward: true)
        case .previousProblem:
            await goToAdjacentProblem(forward: false)
        // Editor-level actions are forwarded to the active text view, which
        // owns the selection and undo stack.
        case .findInFile:
            postEditorCommand(.find)
        case .findAndReplace:
            postEditorCommand(.findAndReplace)
        case .goToLine:
            postEditorCommand(.goToLine)
        case .toggleComment:
            postEditorCommand(.toggleComment)
        case .indentLine:
            postEditorCommand(.indent)
        case .outdentLine:
            postEditorCommand(.outdent)
        case .selectNextOccurrence:
            // ⌘D in the Claude composer dictates, as in the extension.
            if claudeComposerHasKeyFocus {
                toggleClaudeDictation()
            } else {
                postEditorCommand(.selectNextOccurrence)
            }
        case .findReferences:
            postEditorCommand(.findReferences)
        case .renameSymbol:
            postEditorCommand(.renameSymbol)
        case .inlineEdit:
            postEditorCommand(.inlineEdit)
        case .quickFix:
            postEditorCommand(.quickFix)
        case .refactorThis:    postEditorCommand(.refactor(nil))
        case .refactorExtract: postEditorCommand(.refactor(.extract))
        case .refactorInline:  postEditorCommand(.refactor(.inline))
        case .refactorMove:    postEditorCommand(.refactor(.move))
        case .refactorRewrite: postEditorCommand(.refactor(.rewrite))
        case .safeDelete:
            await safeDeleteAtCaret()
        case .searchEverywhere:
            showSearchEverywhere = true
        case .showRoutes:
            await presentRoutePalette()
        case .showWorkspacePackages:
            presentWorkspacePackagePalette()
        case .moveLineUp:
            postEditorCommand(.moveLineUp)
        case .moveLineDown:
            postEditorCommand(.moveLineDown)
        case .copyLineUp:
            postEditorCommand(.copyLineUp)
        case .copyLineDown:
            postEditorCommand(.copyLineDown)
        case .deleteLine:
            postEditorCommand(.deleteLine)
        case .fold:
            postEditorCommand(.fold)
        case .unfold:
            postEditorCommand(.unfold)
        case .toggleFold:
            postEditorCommand(.toggleFold)
        case .foldAll:
            postEditorCommand(.foldAll)
        case .unfoldAll:
            postEditorCommand(.unfoldAll)
        case .foldLevel1, .foldLevel2, .foldLevel3, .foldLevel4, .foldLevel5, .foldLevel6, .foldLevel7:
            postEditorCommand(.foldLevel(action.foldLevel ?? 1))
        case .goToMatchingBracket:
            postEditorCommand(.goToMatchingBracket)
        case .sortLinesAscending:   postEditorCommand(.transformLines(.sortAscending))
        case .sortLinesDescending:  postEditorCommand(.transformLines(.sortDescending))
        case .reverseLines:         postEditorCommand(.transformLines(.reverse))
        case .removeDuplicateLines: postEditorCommand(.transformLines(.removeDuplicates))
        case .trimTrailingWhitespace: postEditorCommand(.transformLines(.trimTrailingWhitespace))
        case .joinLines:            postEditorCommand(.transformLines(.join))
        case .transformToUppercase: postEditorCommand(.transformLines(.uppercase))
        case .transformToLowercase: postEditorCommand(.transformLines(.lowercase))
        case .transformToTitlecase: postEditorCommand(.transformLines(.titlecase))
        case .insertCursorAbove:    postEditorCommand(.insertCursorAbove)
        case .insertCursorBelow:    postEditorCommand(.insertCursorBelow)
        case .columnSelectUp:       postEditorCommand(.columnSelect(.up))
        case .columnSelectDown:     postEditorCommand(.columnSelect(.down))
        case .columnSelectLeft:     postEditorCommand(.columnSelect(.left))
        case .columnSelectRight:    postEditorCommand(.columnSelect(.right))
        case .expandEmmet:          postEditorCommand(.expandEmmet)
        case .triggerInlineSuggestion:    postEditorCommand(.triggerInlineSuggestion)
        case .acceptInlineSuggestionLine: postEditorCommand(.acceptInlineSuggestionLine)
        case .triggerNextEdit:            postEditorCommand(.triggerNextEdit)
        case .toggleBreakpoint:
            toggleBreakpointAtCursor()
        case .removeAllBreakpoints:
            removeAllBreakpoints()
        case .runRequestOrQuery:
            await runRequestOrQuery()
        case .startOrContinueDebug:
            if case .paused = debugState { await debugContinue() } else { await startDebugging() }
        case .stopDebug:
            await stopDebugging()
        case .debugStepOver:
            await debugStepOver()
        case .debugStepInto:
            await debugStepIn()
        case .debugStepOut:
            await debugStepOut()
        case .sfccUploadAllCartridges:
            await uploadAllCartridges()
        case .zoomIn:
            adjustFontSize(by: 2)
        case .zoomOut:
            adjustFontSize(by: -2)
        case .resetZoom:
            resetFontSize()
        }
    }

    /// Forwards an editor command to the active EditorView's coordinator.
    func postEditorCommand(_ command: EditorCommand) {
        NotificationCenter.default.post(name: .athenaEditorCommand, object: command)
    }

    private func presentQuickOpen(prefill: String = "") {
        quickOpenPrefill = prefill
        showQuickOpen = true
    }

    /// Saves every open tab (in EITHER group) that has unsaved changes,
    /// formatting each one first (per-tab) when `editorFormatOnSave` is on —
    /// same formatters as `saveActiveTab()`. Unlike the other "current file"
    /// commands, Save All isn't group-scoped — there's no per-group "save
    /// all" in VS Code either, it just means "save everything open."
    func saveAllTabs() async {
        for side: EditorGroupSide in [.primary, .secondary] {
            for tab in tabs(in: side) where tab.isDirty {
                guard let url = tab.fileURL else { continue }

                var contentToSave = tab.content
                var tab = tab
                if let fixed = await contentAfterFixAll(for: tab) {
                    tab.content = fixed
                    contentToSave = fixed
                    var groupTabs = tabs(in: side)
                    if let i = groupTabs.firstIndex(where: { $0.id == tab.id }) {
                        groupTabs[i].content = fixed
                        setTabs(groupTabs, in: side)
                    }
                }
                if let formatted = await formattedContent(for: tab) {
                    contentToSave = formatted
                    var groupTabs = tabs(in: side)
                    if let i = groupTabs.firstIndex(where: { $0.id == tab.id }) {
                        groupTabs[i].content = formatted
                        setTabs(groupTabs, in: side)
                    }
                }

                let prepared = contentPreparedForSave(contentToSave, url: url)
                if prepared != contentToSave {
                    contentToSave = prepared
                    var groupTabs = tabs(in: side)
                    if let i = groupTabs.firstIndex(where: { $0.id == tab.id }) {
                        groupTabs[i].content = prepared
                        setTabs(groupTabs, in: side)
                    }
                }

                do {
                    try await fileService.writeFile(url, content: contentToSave)
                    await recordLocalHistory(of: url, content: contentToSave)
                    var groupTabs = tabs(in: side)
                    if let i = groupTabs.firstIndex(where: { $0.id == tab.id }) {
                        groupTabs[i].isDirty = false
                        groupTabs[i].externallyModified = false
                        setTabs(groupTabs, in: side)
                        await refreshGitLineChanges(for: groupTabs[i])
                    }
                } catch {
                    statusMessage = "Error saving \(url.lastPathComponent): \(error.localizedDescription)"
                }
            }
        }
        statusMessage = "Saved all files"
    }

    /// Adjusts the editor font size (zoom in/out) and persists it.
    func adjustFontSize(by delta: CGFloat) {
        editorFontSize = min(48, max(8, editorFontSize + delta))
        persistSetting(editorFontSize, for: "editorFontSize")
    }

    /// Resets the editor font size to the default and persists it.
    func resetFontSize() {
        editorFontSize = 14
        persistSetting(editorFontSize, for: "editorFontSize")
    }

    /// Opens a new blank ("Untitled") tab in `side` and makes it that
    /// group's active tab (and the focused one) — the tab bar's "+" button,
    /// per-pane, and Cmd+N (routed to whichever group is currently focused).
    func openNewTab(in side: EditorGroupSide) {
        let tab = TabModel.untitled()
        var groupTabs = tabs(in: side)
        groupTabs.append(tab)
        setTabs(groupTabs, in: side)
        setActiveTabId(tab.id, in: side)
        focusedGroup = side
        if side == .primary {
            Task { await self.persistSession() }
        }
    }

    // MARK: - Terminal Sessions

    /// Opens a new terminal tab (the "+" button in the bottom panel header)
    /// and makes it active. Titled after the detected `$SHELL` — just the
    /// shell name ("zsh") for the first session created this launch, numbered
    /// ("zsh 2", "zsh 3", …) after that.
    func newTerminalSession(in directory: String? = nil, running command: String? = nil) {
        terminalSessionSequence += 1
        let shellPath = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let shellName = URL(fileURLWithPath: shellPath).lastPathComponent
        let title = terminalSessionSequence == 1 ? shellName : "\(shellName) \(terminalSessionSequence)"
        let session = TerminalSession(title: command == nil ? title : "claude", shell: shellPath,
                                      currentDirectory: directory ?? terminalStartDirectory,
                                      initialCommand: command)
        terminalSessions.append(session)
        activeTerminalSessionId = session.id
    }

    /// Where a new shell starts: the open folder, or the focused file's own
    /// directory when there is no folder open. `nil` only when neither
    /// exists, leaving the shell its own default.
    var terminalStartDirectory: String? {
        if let root = workspace?.rootURL.path { return root }
        return focusedTab?.fileURL?.deletingLastPathComponent().path
    }

    /// Creates the first session the moment the terminal is actually shown,
    /// by which time the workspace has been restored.
    func ensureTerminalSession() {
        guard terminalSessions.isEmpty else { return }
        newTerminalSession()
    }

    /// Closes the terminal session with the given ID, activating an adjacent
    /// session if it was the active one — mirrors `closeTab`'s
    /// adjacent-selection logic via the pure `TerminalSession.nextActiveId`.
    /// Closing the last remaining session leaves `terminalSessions` empty and
    /// `activeTerminalSessionId` nil; `TerminalPanelView` shows a "New
    /// Terminal" empty state in that case, the same way the editor shows the
    /// Welcome screen with zero open tabs.
    func closeTerminalSession(_ id: UUID) {
        guard let index = terminalSessions.firstIndex(where: { $0.id == id }) else { return }
        let newActiveId = TerminalSession.nextActiveId(
            afterClosing: id,
            in: terminalSessions,
            previousActiveId: activeTerminalSessionId
        )
        terminalSessions.remove(at: index)
        activeTerminalSessionId = newActiveId
    }

    /// Renames a terminal session; a blank name keeps the current title.
    func renameTerminalSession(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = terminalSessions.firstIndex(where: { $0.id == id }) else { return }
        terminalSessions[index].title = trimmed
    }

    /// Activates the terminal session with the given ID (a terminal-list click).
    func activateTerminalSession(_ id: UUID) {
        guard terminalSessions.contains(where: { $0.id == id }) else { return }
        activeTerminalSessionId = id
    }

    /// Toggles the integrated terminal panel — shows it (and selects the
    /// Terminal tab) if hidden, hides it if it's already the active panel.
    /// Bound to ⌃` (the VS Code "Toggle Terminal" shortcut).
    func toggleTerminal() {
        toggleBottomPanel(.terminal)
    }

    private func toggleBottomPanel(_ panel: BottomPanel) {
        if showBottomPanel && activeBottomPanel == panel {
            showBottomPanel = false
        } else {
            activeBottomPanel = panel
            showBottomPanel   = true
        }
    }

    private func activateSidebarPanel(_ panel: SidebarPanel) {
        if activeSidebarPanel == panel {
            showSidebar.toggle()
        } else {
            activeSidebarPanel = panel
            showSidebar        = true
        }
    }

    /// Cycles the FOCUSED group's active tab — Next/Previous Editor act on
    /// "the current" tab strip, same as VS Code's per-group tab cycling.
    private func cycleTab(forward: Bool) {
        let side = focusedGroup
        let groupTabs = tabs(in: side)
        guard !groupTabs.isEmpty else { return }
        let current  = groupTabs.firstIndex(where: { $0.id == activeTabId(in: side) }) ?? 0
        let next     = forward
            ? (current + 1) % groupTabs.count
            : (current - 1 + groupTabs.count) % groupTabs.count
        setActiveTabId(groupTabs[next].id, in: side)
        if side == .primary {
            Task { await self.persistSession() }
        }
    }

}
