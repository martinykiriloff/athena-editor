// ClaudeConversation.swift
// Athena — one Claude conversation: its CLI process and everything the panel
// shows for it. Several can be open at once, as tabs.
// Swift 6, strict concurrency.

import Foundation

@Observable
@MainActor
final class ClaudeConversation: Identifiable {
    let id = UUID()
    /// This conversation's own CLI process.
    let service: ClaudeAgentService
    /// A name the user gave the tab, if any.
    var customTitle: String?
    /// The CLI's title for it, generated from the first prompt.
    var generatedTitle: String?
    /// Finished a turn while another tab was on screen.
    var hasUnseenCompletion: Bool = false
    /// What was typed in this tab's composer but not sent.
    var unsentText: String = ""
    /// Subagents and background tasks, oldest first.
    var claudeAgentTasks: [ClaudeAgentTask] = []
    /// The side-question thread (/btw) and whether it's shown.
    var claudeSideThread: [ClaudeSideExchange] = []
    var claudeSideQuestionOpen: Bool = false
    /// Diagnostics of a file just before Claude edits it, by path.
    @ObservationIgnored var claudeDiagnosticsBaseline: [String: [Diagnostic]] = [:]

    init(service: ClaudeAgentService = ClaudeAgentService()) {
        self.service = service
    }

    /// The conversation as rendered: user turns, assistant prose, thinking,
    /// tool calls, permission prompts and turn summaries, in arrival order.
    var claudeTimeline: [ClaudeTimelineItem] = []
    /// True while the agent is mid-turn (thinking, calling tools, or writing).
    var claudeIsStreaming: Bool = false
    /// The CLI's current activity ("requesting", "compacting"…), shown while
    /// the agent works and no text has arrived yet.
    var claudeStatus: String = ""
    /// Metadata from the session's `system`/`init` frame.
    var claudeSessionInfo: ClaudeSessionInfo?
    /// The live command catalogue from the CLI's `initialize` handshake —
    /// this machine's real skills, plugins and project commands.
    var claudeSlashCommands: [ClaudeSlashCommand] = []
    /// Permission prompts waiting on the user, oldest first.
    var claudePendingPermissions: [ClaudePermissionRequest] = []
    /// Comments on a pending plan's passages, by permission request id —
    /// made on the plan in the conversation, sent with the card's answer.
    var claudePlanComments: [String: [ClaudePlanComment]] = [:]
    /// Turns typed while the agent was busy; flushed when it goes idle.
    var claudeQueuedMessages: [String] = []
    /// An @codebase lookup runs before the turn is sent; Stop during it
    /// cancels the send.
    @ObservationIgnored var codebaseLookupPending = false
    @ObservationIgnored var codebaseLookupStopped = false
    var claudeModel: ClaudeModelOption = .auto
    var claudePermissionMode: ClaudePermissionMode = .normal
    /// Accumulated spend and token usage for this session.
    var claudeSessionCostUSD: Double = 0
    var claudeSessionTokens: Int = 0
    /// Files staged via the paperclip button or drag-and-drop, attached to
    /// the next outgoing message then cleared.
    var claudePendingAttachments: [ClaudeAttachment] = []
    /// Workspace files (and editor selections) attached to the next message,
    /// sent as `@path` mentions the agent resolves itself.
    var claudePendingContexts: [ClaudeContextRef] = []
    /// Consumes the agent's event stream; cancelled when the session is
    /// replaced or the app tears down.
    @ObservationIgnored var claudeEventTask: Task<Void, Never>?
    /// Text block id → timeline item id, so streaming deltas update in place.
    @ObservationIgnored var claudeBlockIndex: [String: String] = [:]
    /// Tool use id → timeline item id, for the same reason.
    @ObservationIgnored var claudeToolIndex: [String: String] = [:]
    /// Paths the agent wrote during the current turn; open tabs showing them
    /// are refreshed once the turn ends.
    @ObservationIgnored var claudeTouchedPaths: Set<String> = []
    /// True while a reopened conversation's earlier turns are being read.
    var claudeIsLoadingHistory: Bool = false
    /// Bumped on every session start. A consumer task that finds the counter
    /// moved on knows a newer session replaced it and must not touch state —
    /// two rapid starts otherwise let the older task clear the newer one's
    /// session info as its stream finishes.
    @ObservationIgnored var claudeSessionGeneration: Int = 0
    /// How full the context window is, refreshed after every turn.
    var claudeContextUsage: ClaudeContextUsage?
    /// Extended thinking on (model default) or off, like VS Code's switch.
    var claudeThinkingEnabled: Bool = true
    /// The most recent main-loop assistant message — the fork point of the
    /// next turn sent.
    @ObservationIgnored var claudeLastAssistantUuid: String?
    /// Turns sent but not yet echoed back with their transcript uuid.
    @ObservationIgnored var claudeAwaitingReplay: [ClaudeAwaitingReplay] = []
    /// Notes prepended to the next turn — e.g. that the user changed a
    /// proposed edit, which Claude would otherwise assume landed as written.
    @ObservationIgnored var claudeNextTurnNotes: [String] = []
    /// The session id of the conversation on screen. If its process exits,
    /// the next message resumes it rather than silently starting over.
    @ObservationIgnored var claudeLastSessionId: String?
    /// The edit prompt being reviewed side by side over the editor, if any.
    var claudeEditReview: ClaudeEditReview?
    /// Text for the composer to adopt — a forked turn being re-asked. The
    /// panel takes it and clears it.
    var claudeComposerDraft: String?
    /// Thumbs given this session, by reply uuid (`message_rated`).
    var claudeRatings: [String: ClaudeRating] = [:]
    /// Where feedback goes, from `initialize` (`feedback_mode`).
    var claudeFeedbackMode: ClaudeFeedbackMode = .post
    /// The bookmarked replies of the conversation on screen, oldest first.
    var claudeBookmarks: [ClaudeBookmark] = []
    /// Folds opened in Focus view, by fold key.
    var claudeExpandedFolds: Set<String> = []
    /// The CLI's models (`initialize`); the built-in three until it answers.
    var claudeModels: [ClaudeModelOption] = ClaudeModelOption.all
    /// Output styles the CLI offers, and the one in use (`initialize`).
    var claudeOutputStyles: [String] = []
    var claudeOutputStyle: String?
    /// The session's effort level ("low"…"max"), as the CLI applied it.
    var claudeEffortLevel: String?
    /// The CLI's own status word ("compacting"), for the working indicator.
    var claudeCLIStatus: String?
    /// The CLI's guess at the next prompt; shown in an empty composer while
    /// Claude is idle, Tab takes it. Cleared on send and restart.
    var claudePromptSuggestion: String?
    /// Reopened after a relaunch: the session to carry on in, even before
    /// its history has loaded.
    var claudeRestoredSessionId: String?
    /// Runs in a worktree instead of the workspace root ("Create Worktree").
    var workingDirectory: URL?
    /// The thinking block being written: the CLI's token estimate so far.
    var claudeThinkingTokenEstimate: Int?
    /// The prompt cache's last known state, for the footer's clock.
    var claudePromptCache: ClaudePromptCacheRecord?
    /// When the prompt or tool results the next response answers were sent.
    var claudePromptCacheRequestAt: Date?
    var claudeMCPServers: [ClaudeMCPServer] = []

    /// The tab's name: the user's, else the first prompt, else "Untitled" (as the extension).
    var title: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        if let generatedTitle, !generatedTitle.isEmpty { return generatedTitle }
        for item in claudeTimeline {
            if case .user(let text, _, _) = item.kind, !text.isEmpty {
                let line = text.split(separator: "\n").first.map(String.init) ?? text
                return line.count > 40 ? String(line.prefix(39)) + "…" : line
            }
        }
        return "Untitled"
    }

    /// Waiting on the user: a permission, question or plan.
    var needsInput: Bool { !claudePendingPermissions.isEmpty }
}
