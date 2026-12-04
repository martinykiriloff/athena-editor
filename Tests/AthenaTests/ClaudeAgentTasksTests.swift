// ClaudeAgentTasksTests.swift
// Athena — subagents and background tasks from the CLI's task frames;
// side questions.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude agents and side questions")
@MainActor
struct ClaudeAgentTasksTests {

    private func frame(_ text: String) -> JSONValue {
        try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    @Test func taskLifecycle() {
        var tasks: [ClaudeAgentTask] = []
        ClaudeAgentTasks.apply("task_started", frame(#"{"task_id":"t1","task_type":"local_agent","tool_use_id":"toolu_1","description":"Explore the cart","subagent_type":"Explore","is_backgrounded":false}"#), to: &tasks)
        #expect(tasks.first?.description == "Explore the cart")
        #expect(tasks.first?.isAgent == true)

        ClaudeAgentTasks.apply("task_progress", frame(#"{"task_id":"t1","usage":{"total_tokens":12345,"tool_uses":8,"duration_ms":62000},"last_tool_name":"Grep"}"#), to: &tasks)
        ClaudeAgentTasks.apply("task_progress", frame(#"{"task_id":"t1","usage":{"total_tokens":13000,"tool_uses":9,"duration_ms":63000},"last_tool_name":"Read"}"#), to: &tasks)
        #expect(tasks[0].recentTools == ["Grep", "Read"])
        #expect(tasks[0].usageLine == "13.0k tokens · 9 tool uses · 1m 3s")

        ClaudeAgentTasks.apply("task_notification", frame(#"{"task_id":"t1","status":"completed","summary":"The total is computed before the discount."}"#), to: &tasks)
        #expect(!tasks[0].isRunning)
        #expect(tasks[0].summary == "The total is computed before the discount.")
    }

    @Test func backgroundTasksComeAndGo() {
        var tasks: [ClaudeAgentTask] = []
        ClaudeAgentTasks.apply("background_tasks_changed", frame(#"{"tasks":[{"task_id":"b1","task_type":"local_bash","description":"npm run dev"}]}"#), to: &tasks)
        #expect(tasks.map(\.description) == ["npm run dev"])
        #expect(tasks[0].isBackgrounded && tasks[0].isRunning)
        ClaudeAgentTasks.apply("background_tasks_changed", frame(#"{"tasks":[]}"#), to: &tasks)
        #expect(!tasks[0].isRunning, "no longer listed: it ended")
    }

    @Test func pillDot() {
        var running = ClaudeAgentTask(id: "a", type: "local_agent", toolUseId: nil, description: "x", subagentType: nil,
                                      isBackgrounded: false, startedAt: .now)
        #expect(ClaudeAgentTasks.dot([running], permissionPending: true) == .waiting)
        #expect(ClaudeAgentTasks.dot([running], permissionPending: false) == .running)
        running.status = "failed"
        #expect(ClaudeAgentTasks.dot([running], permissionPending: false) == .failed)
    }

    @Test func decoderPassesTaskFrames() {
        var decoder = ClaudeStreamDecoder()
        let events = decoder.decode(line: #"{"type":"system","subtype":"task_started","task_id":"t1","task_type":"local_agent"}"#)
        guard case .taskFrame(let subtype, _) = events.first else { Issue.record("no task frame"); return }
        #expect(subtype == "task_started")
    }

    /// /btw with no session running says so in the side thread.
    @Test func sideQuestionWithoutASession() async {
        let state = AppState()
        state.claudeEventTask = Task {}
        state.sendClaudeMessage("/btw what is 2+2?")
        #expect(state.claudeSideQuestionOpen)
        #expect(state.claudeSideThread.first?.question == "what is 2+2?")
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while state.claudeSideThread.first?.isPending == true, clock.now < deadline {
            try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(20)))
        }
        #expect(state.claudeSideThread.first?.error != nil)
        #expect(state.claudeTimeline.isEmpty, "a side question never enters the conversation")
    }
}

@Suite("Claude question previews")
struct ClaudeQuestionPreviewTests {

    @Test func optionsCarryTheirPreview() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"question":"Which layout?","header":"Layout","multiSelect":false,"options":[{"label":"Sidebar","description":"Nav on the left","preview":"```\n| nav | main |\n```"},{"label":"Top bar","description":"Nav on top","preview":""}]}"#.utf8))
        let question = try #require(ClaudeQuestion(json: json))
        #expect(question.options[0].preview?.contains("nav") == true)
        #expect(question.options[1].preview == nil, "an empty preview is no preview")
    }

    /// The CLI is told to send markdown previews, as the extension tells it.
    @Test func previewsAreRequested() {
        let env = ClaudeAgentService.environment(for: ClaudeAgentConfig(), extraPaths: [])
        #expect(env["CLAUDE_CODE_QUESTION_PREVIEW_FORMAT"] == "markdown")
    }
}

@Suite("Claude plan comments")
@MainActor
struct ClaudePlanCommentTests {

    private let rejected = "The user doesn't want to proceed with this tool use. The tool use was rejected (eg. if it was a file edit, the new_string was NOT written to the file). The user provided the following reason for the rejection: "

    @Test func keepPlanningMessagesAreTheExtensions() {
        #expect(AppState.claudeKeepPlanningMessage(feedback: "", comments: [])
                == "User chose to stay in plan mode and continue planning")
        #expect(AppState.claudeKeepPlanningMessage(feedback: "use Redis", comments: []) == rejected + " use Redis")
        let comment = ClaudePlanComment(selectedText: "Store sessions in memory", comment: "Use Redis")
        #expect(AppState.claudeKeepPlanningMessage(feedback: "", comments: [comment])
                == "User chose to stay in plan mode and continue planning\n\nComments on the plan:\n[Re: \"Store sessions in memory\"] Use Redis")
    }

    /// Approving with comments sends them as userFeedback / userComments.
    @Test func approvingCarriesComments() {
        let comment = ClaudePlanComment(id: "c1", selectedText: "# Plan", comment: "Add tests")
        let input = AppState.claudePlanApprovalInput(.object(["plan": .string("# Plan")]), comments: [comment])
        #expect(input["plan"]?.stringValue == "# Plan")
        #expect(input["userFeedback"]?.stringValue == "[Re: \"# Plan\"] Add tests")
        #expect(input["userComments"]?.arrayValue?.first?["comment"]?.stringValue == "Add tests")
        #expect(AppState.claudePlanApprovalInput(.object(["plan": .string("x")]), comments: [])["userFeedback"] == nil)
    }
}

@Suite("Claude composer and timeline extras")
@MainActor
struct ClaudeTimelineExtrasTests {

    @Test func compactionRowWithItsSummary() {
        var decoder = ClaudeStreamDecoder()
        let boundary = decoder.decode(line: #"{"type":"system","subtype":"compact_boundary","compact_metadata":{"trigger":"manual","pre_tokens":42310}}"#)
        #expect(boundary == [.compacted(trigger: "manual", preTokens: 42310)])
        let summary = decoder.decode(line: #"{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"This session is being continued…"}}"#)
        #expect(summary == [.compactSummary("This session is being continued…")])

        let state = AppState()
        state.claudeEventTask = Task {}
        state.apply(boundary[0])
        state.apply(summary[0])
        guard case .compaction(let trigger, let freed, let text) = state.claudeTimeline.last?.kind else {
            Issue.record("no compaction row"); return
        }
        #expect(trigger == "manual" && freed == 42310 && text == "This session is being continued…")
    }

    /// `prompt_suggestion` as claude 2.1.337 sends it with `--prompt-suggestions`.
    @Test func promptSuggestionUntilTheNextSend() {
        var decoder = ClaudeStreamDecoder()
        let events = decoder.decode(line: #"{"type":"prompt_suggestion","suggestion":"write the tests for add","uuid":"62b1","session_id":"d6f9"}"#)
        #expect(events == [.promptSuggestion("write the tests for add")])
        #expect(decoder.decode(line: #"{"type":"prompt_suggestion","suggestion":"  "}"#).isEmpty)
        #expect(ClaudeAgentService.arguments(for: ClaudeAgentConfig()).contains("--prompt-suggestions"))

        let state = AppState()
        state.claudeEventTask = Task {}
        state.apply(events[0])
        #expect(state.claudePromptSuggestion == "write the tests for add")
        state.sendClaudeMessage("write the tests for add")
        #expect(state.claudePromptSuggestion == nil)
        state.resetClaudeSession()
    }

    @Test func tabTitlePrefersYoursThenGenerated() {
        let conversation = ClaudeConversation()
        conversation.claudeTimeline = [.init(id: "u", kind: .user(text: "why does checkout fail when…", attachments: [], contexts: []))]
        #expect(conversation.title == "why does checkout fail when…")
        conversation.generatedTitle = "Checkout failure"
        #expect(conversation.title == "Checkout failure")
        conversation.customTitle = "Bug 412"
        #expect(conversation.title == "Bug 412")
    }

    @Test func focusLastMessageScrollsThere() async {
        let state = AppState()
        state.claudeEventTask = Task {}
        state.showClaudePanel = false
        state.claudeTimeline = [.init(id: "a", kind: .notice(text: "x", level: .info)),
                                .init(id: "b", kind: .notice(text: "y", level: .info))]
        await state.perform(.claudeFocusLastMessage)
        #expect(state.showClaudePanel)
        #expect(state.claudeScrollTarget == "b")
    }
}

@Suite("Claude thinking header")
@MainActor
struct ClaudeThinkingHeaderTests {

    @Test func liveEstimateThenDuration() {
        #expect(ClaudeThinkingRow.label(isStreaming: true, millis: nil, estimate: nil) == "Thinking...")
        #expect(ClaudeThinkingRow.label(isStreaming: true, millis: nil, estimate: 640) == "Thinking... · 640 tokens")
        #expect(ClaudeThinkingRow.label(isStreaming: true, millis: nil, estimate: 1234) == "Thinking... · 1.2k tokens")
        #expect(ClaudeThinkingRow.label(isStreaming: false, millis: 4400, estimate: 900) == "Thought for 4s")
        #expect(ClaudeThinkingRow.label(isStreaming: false, millis: nil, estimate: nil) == "Thinking")
    }

    /// `thinking_tokens` as claude 2.1.337 sends it with thinking on.
    @Test func estimateFromTheCLIAndDurationWhenTheBlockEnds() {
        var decoder = ClaudeStreamDecoder()
        #expect(decoder.decode(line: #"{"type":"system","subtype":"thinking_tokens","estimated_tokens":312,"estimated_tokens_delta":5,"session_id":"s"}"#)
                == [.thinkingTokens(312)])

        let state = AppState()
        state.claudeEventTask = Task {}
        state.apply(.thinkingUpdated(blockId: "b1", text: "Considering…", parentToolUseId: nil))
        state.apply(.thinkingTokens(312))
        #expect(state.claudeThinkingTokenEstimate == 312)
        state.apply(.blockFinished(blockId: "b1"))
        #expect(state.claudeThinkingTokenEstimate == nil)
        #expect(state.claudeTimeline.last?.thinkingMillis != nil)
    }

    @Test func foldSaysHowLongItThought() {
        let fold = ClaudeFold(key: "k", itemIds: ["t"], toolCallCount: 0, errorCount: 0, thinkingOnly: true,
                              thinkingStreaming: false, thinkingMillis: 300, isLive: false,
                              runningToolName: nil, runningToolLabel: nil, permissionPending: false)
        #expect(fold.summary == "Thought for 1s")
    }
}

@Suite("Claude tabs across a relaunch")
@MainActor
struct ClaudeRelaunchTests {

    @Test func snapshotKeepsTabsWithAConversation() throws {
        let state = AppState()
        let first = state.claudeActiveConversation
        first.claudeLastSessionId = "s1"
        first.claudeTimeline = [.init(id: "u", kind: .user(text: "hi", attachments: [], contexts: []))]
        first.claudeIsStreaming = true
        first.customTitle = "Checkout bug"
        let empty = ClaudeConversation()
        state.claudeConversations.append(empty)

        let snap = state.makeSessionSnapshot()
        #expect(snap.claudeTabs == [ClaudeTabState(sessionId: "s1", customTitle: "Checkout bug", wasRunning: true)])
        #expect(snap.claudeActiveIndex == 0)

        // Older snapshots have no Claude tabs and still load.
        let old = try JSONDecoder().decode(SessionSnapshot.self, from: Data(#"{"version":1,"primaryTabs":[],"secondaryFocused":false}"#.utf8))
        #expect(old.claudeTabs == nil)
        first.claudeIsStreaming = false
    }

    @Test func onlyARestoredTurnGetsTheResumeVariables() {
        var config = ClaudeAgentConfig()
        config.resumeSessionId = "s1"
        config.launch = ClaudeLaunchSettings(environmentVariables: [.init(name: "CLAUDE_CODE_RESUME_INTERRUPTED_TURN", value: "1")])
        #expect(ClaudeAgentService.environment(for: config, extraPaths: [])["CLAUDE_CODE_RESUME_INTERRUPTED_TURN"] == "1",
                "the user's own variables still apply")
        config.launch = ClaudeLaunchSettings()
        #expect(ClaudeAgentService.environment(for: config, extraPaths: [])["CLAUDE_CODE_RESUME_INTERRUPTED_TURN"] == nil)
        config.continueInterruptedTurn = true
        let env = ClaudeAgentService.environment(for: config, extraPaths: [])
        #expect(env["CLAUDE_CODE_RESUME_INTERRUPTED_TURN"] == "1")
        #expect(env["CLAUDE_CODE_RESUME_INTERRUPTED_TURN_MAX_AGE_MS"] == "3600000")
    }

    /// Idle tabs come back without starting a CLI; each resumes its own
    /// session when used, even before its history has loaded.
    @Test func idleTabsComeBackOnTheirSessions() async {
        let state = AppState()
        state.claudeRecentSessions = [ClaudeStoredSession(id: "placeholder", cwd: "/", title: "", modifiedAt: .now)]
        await state.restoreClaudeTabs([ClaudeTabState(sessionId: "a"), ClaudeTabState(sessionId: "b", customTitle: "Bug 412")],
                                      activeIndex: 1)
        #expect(state.claudeConversations.count == 2)
        #expect(state.claudeConversations.allSatisfy { $0.claudeEventTask == nil })
        #expect(state.claudeActiveConversation.customTitle == "Bug 412")
        #expect(state.claudeResumableSessionId == "b")
        state.withClaudeConversation(state.claudeConversations[0]) {
            #expect(state.claudeResumableSessionId == "a")
        }
    }
}

@Suite("Claude turns the CLI starts")
@MainActor
struct ClaudeCLIStartedTurnTests {

    @Test func aContinuedTurnShowsAsRunningUntilItsResult() {
        let state = AppState()
        state.claudeEventTask = Task {}
        #expect(!state.claudeIsStreaming)
        state.apply(.textUpdated(blockId: "b", text: "eighty-one", parentToolUseId: nil))
        #expect(state.claudeIsStreaming)
        state.apply(.turnResult(ClaudeTurnResult(subtype: "success", durationMs: 10, numTurns: 1)))
        #expect(!state.claudeIsStreaming)
    }
}

@Suite("Claude onboarding")
@MainActor
struct ClaudeOnboardingTests {

    @Test func whatCompletesEachMilestone() {
        #expect(ClaudeMilestone.all.map(\.id) == ["write-code", "highlight-code", "claude-rules", "auto-accept", "plan-mode"])
        #expect(ClaudeMilestone.completed(byTool: "Edit", filePath: "/r/src/a.ts") == ["write-code"])
        #expect(ClaudeMilestone.completed(byTool: "Write", filePath: "/r/CLAUDE.md") == ["write-code", "claude-rules"])
        #expect(ClaudeMilestone.completed(byTool: "ExitPlanMode", filePath: nil) == ["plan-mode"])
        #expect(ClaudeMilestone.completed(byTool: "Read", filePath: "/r/CLAUDE.md").isEmpty)
        #expect(ClaudeMilestone.completed(bySendingWithSelection: true, mode: .acceptEdits) == ["highlight-code", "auto-accept"])
    }

    @Test func aSuccessfulEditTicksItOffAndFinishingHidesIt() {
        let state = AppState()
        state.claudeEventTask = Task {}
        state.apply(.toolStarted(id: "t1", name: "Write", parentToolUseId: nil))
        state.apply(.toolInputUpdated(id: "t1", input: .object(["file_path": .string("/r/CLAUDE.md")])))
        state.apply(.toolResult(id: "t1", text: "ok", isError: false))
        #expect(state.claudeOnboardingCompleted.isSuperset(of: ["write-code", "claude-rules"]))
        state.claudeOnboardingCompleted = Set(ClaudeMilestone.all.map(\.id))
        state.claudeOnboardingDismissed = true
        #expect(!state.claudeOnboardingVisible)
    }
}
