// ClaudeCommandMenuTests.swift
// Athena — the Claude command menu ("/"): contents, order, filtering, actions.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude command menu")
@MainActor
struct ClaudeCommandMenuTests {

    private let cli = [
        ClaudeSlashCommand(name: "compact", description: "Clear history but keep a summary", argumentHint: ""),
        ClaudeSlashCommand(name: "feedback", description: "CLI's own", argumentHint: ""),
        ClaudeSlashCommand(name: "review", description: "Review a pull request", argumentHint: "<pr>"),
    ]

    private func items() -> [ClaudeMenuItem] {
        ClaudeCommandMenu.items(thinkingOn: true, focusViewOn: false, cliCommands: cli)
    }

    /// Sections come in the extension's order.
    @Test func sectionsInTheExtensionsOrder() {
        let sections = ClaudeCommandMenu.filter(items(), query: "").map(\.section)
        #expect(sections == sections.sorted())
        #expect(sections.first == .context)
        #expect(Set(sections) == [.context, .model, .customize, .settings, .slashCommands, .support])
    }

    /// The CLI's commands are listed, except those the panel answers itself.
    @Test func cliCommandsJoinSlashCommands() {
        let labels = items().filter { $0.section == .slashCommands }.map(\.label)
        #expect(labels.contains("/compact"))
        #expect(labels.contains("/review"))
        #expect(labels.filter { $0 == "/feedback" }.count == 1, "the panel's /feedback, not a duplicate")
    }

    @Test func switchesShowTheirState() {
        let thinking = items().first { $0.kind == .action(.thinking) }
        #expect(thinking?.isOn == true)
        let focus = items().first { $0.kind == .action(.focusView) }
        #expect(focus?.isOn == false)
    }

    /// Typing after "/" filters labels and descriptions.
    @Test func filtersByLabelAndDescription() {
        #expect(ClaudeCommandMenu.filter(items(), query: "export").map(\.label) == ["Export conversation"])
        #expect(ClaudeCommandMenu.filter(items(), query: "comp").map(\.label).contains("/compact"))
        #expect(ClaudeCommandMenu.filter(items(), query: "pull request").map(\.label) == ["/review"])
        #expect(ClaudeCommandMenu.filter(items(), query: "zzz").isEmpty)
    }

    /// The extension's order within its sections, and New / Resume
    /// conversation only once a filter is typed.
    @Test func itemsInTheExtensionsOrder() {
        let shown = ClaudeCommandMenu.filter(items(), query: "")
        #expect(shown.filter { $0.section == .context }.map(\.label) == [
            "Attach file…", "Mention file from this project…", "Clear conversation", "Rewind", "Bookmarks",
            "Export conversation",
        ])
        #expect(shown.filter { $0.section == .settings }.map(\.label) == ["Switch account", "General config…", "Focus view"])
        #expect(ClaudeCommandMenu.filter(items(), query: "resume").map(\.label) == ["Resume conversation"])
    }

    // MARK: Actions

    private func makeState() -> AppState {
        let state = AppState()
        state.claudeEventTask = Task {}
        return state
    }

    @Test func actionsDoWhatTheySay() {
        let state = makeState()
        #expect(state.performClaudeMenuAction(.bookmarks))
        #expect(state.claudeShowBookmarks)
        #expect(state.performClaudeMenuAction(.rewind))
        #expect(state.claudeRewindPickerOpen)
        state.claudeFocusView = false
        #expect(state.performClaudeMenuAction(.focusView))
        #expect(state.claudeFocusView)
        state.claudeThinkingEnabled = true
        #expect(state.performClaudeMenuAction(.thinking))
        #expect(!state.claudeThinkingEnabled)
    }

    /// Pickers, file dialogs and Settings belong to the panel.
    @Test func viewActionsAreLeftToThePanel() {
        let state = makeState()
        for action in [ClaudeMenuAction.attachFile, .mentionFile, .switchModel, .resumeConversation, .generalConfig] {
            #expect(!state.performClaudeMenuAction(action), "\(action)")
        }
    }

    /// "Open Claude in Terminal": a new terminal tab running the CLI, with
    /// the account's config folder, then an interactive shell.
    @Test func opensClaudeInATerminal() {
        let state = makeState()
        state.activeClaudeAccount = ClaudeAccount(id: "w", name: "Work", binaryName: "claude",
                                                  configDirectory: "/Users/me/.claude-work")
        state.openClaudeInTerminal()
        let session = state.terminalSessions.last
        #expect(session?.initialCommand == "CLAUDE_CONFIG_DIR='/Users/me/.claude-work' 'claude'")
        #expect(session?.shellArguments.prefix(3) == ["-i", "-l", "-c"])
        let shell = try! #require(session).shell
        #expect(session?.shellArguments.last
                == "CLAUDE_CONFIG_DIR='/Users/me/.claude-work' 'claude'; exec \(TerminalSession.shellQuoted(shell)) -i -l")
        #expect(state.showBottomPanel)
    }

    @Test func shellQuotingSurvivesQuotes() {
        #expect(TerminalSession.shellQuoted("it's") == "'it'\\''s'")
        #expect(TerminalSession(title: "zsh", shell: "/bin/zsh").shellArguments == ["-i", "-l"])
    }
}
