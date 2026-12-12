// ClaudePanelSnapshotTests.swift
// Athena — renders the real Claude panel offscreen to PNGs for visual review.
// Swift 6, strict concurrency.

import Testing
import AppKit
import SwiftUI
@testable import Athena

/// Opt-in: `ATHENA_SNAPSHOT_DIR=/some/dir make test` writes one PNG per
/// scenario there. Nothing is asserted about pixels — the images are for a
/// person (or agent) to look at after a UI change.
@Suite(
    "Claude panel snapshots",
    .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["ATHENA_SNAPSHOT_DIR"] != nil)
)
@MainActor
struct ClaudePanelSnapshotTests {

    private var outputDirectory: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["ATHENA_SNAPSHOT_DIR"] ?? NSTemporaryDirectory())
    }

    /// A state whose panel won't launch the CLI: the panel only starts a
    /// session when no event task exists.
    private func makeState() -> AppState {
        let state = AppState()
        state.claudeEventTask = Task {}
        state.showClaudePanel = true
        return state
    }

    private func render<V: View>(_ view: V, state: AppState, name: String, size: CGSize = CGSize(width: 380, height: 760),
                                 settle: Int = 400) async throws {
        let host = NSHostingView(rootView: view.environment(state).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        // As the app does: the window's appearance follows the theme.
        window.appearance = NSAppearance(named: state.currentTheme.isDark ? .darkAqua : .aqua)
        window.makeKeyAndOrderFront(nil)
        let clock = ContinuousClock()
        try await clock.sleep(until: clock.now.advanced(by: .milliseconds(settle)))
        host.layoutSubtreeIfNeeded()

        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        let url = outputDirectory.appending(path: "\(name).png")
        try rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }

    private func permission(_ tool: String, input: JSONValue, suggestions: [ClaudePermissionSuggestion] = []) -> ClaudeTimelineItem {
        ClaudeTimelineItem(id: "permission:\(tool)", kind: .permission(ClaudePermissionRequest(
            id: "req-\(tool)", toolUseId: "toolu-\(tool)", toolName: tool, displayName: tool,
            input: input, reason: nil, suggestions: suggestions, requiresUserInteraction: true
        )))
    }

    @Test func questionAndPlanCards() async throws {
        let state = makeState()
        state.claudeTimeline = [
            .init(id: "u1", kind: .user(text: "Add a dark mode toggle", attachments: [], contexts: [])),
            permission("AskUserQuestion", input: .object([
                "questions": .array([.object([
                    "question": .string("Where should the toggle live?"),
                    "header": .string("Placement"),
                    "multiSelect": .bool(false),
                    "options": .array([
                        .object(["label": .string("Settings page"), "description": .string("Alongside the other appearance options")]),
                        .object(["label": .string("Header"), "description": .string("Always visible, one click away")]),
                    ]),
                ])]),
            ])),
        ]
        try await render(ClaudePanel(), state: state, name: "question-card")

        state.claudeTimeline = [
            .init(id: "u1", kind: .user(text: "Plan the dark mode work", attachments: [], contexts: [])),
            permission("ExitPlanMode", input: .object([
                "plan": .string("# Plan: dark mode\n\n## Steps\n1. Add a `theme` setting\n2. Read it in `App.tsx`\n3. Add the toggle to Settings\n\n## Tests\n- Toggle flips the class on `<html>`"),
                "planFilePath": .string("/tmp/plan.md"),
            ])),
        ]
        try await render(ClaudePanel(), state: state, name: "plan-card")
    }

    @Test func editReview() async throws {
        let state = makeState()
        let original = "import { useState } from 'react'\n\nexport function Toggle() {\n  const [on, setOn] = useState(false)\n  return <button onClick={() => setOn(!on)}>{on ? 'On' : 'Off'}</button>\n}\n"
        let request = ClaudePermissionRequest(
            id: "req-edit", toolUseId: "toolu-edit", toolName: "MultiEdit", displayName: "MultiEdit",
            input: .object([
                "file_path": .string("/w/src/Toggle.tsx"),
                "edits": .array([
                    .object(["old_string": .string("useState(false)"), "new_string": .string("useState(() => localStorage.dark === '1')")]),
                    .object(["old_string": .string("{on ? 'On' : 'Off'}"), "new_string": .string("{on ? 'Dark' : 'Light'}")]),
                ]),
            ]),
            reason: nil,
            suggestions: [ClaudePermissionSuggestion(id: 0, label: "Yes, and allow all edits this session",
                                                     raw: .object(["type": .string("setMode"), "mode": .string("acceptEdits"), "destination": .string("session")]))]
        )
        state.claudePendingPermissions = [request]
        state.claudeEditReview = ClaudeEditReview(request: request, currentContent: original)
        try await render(ClaudeEditReviewView(), state: state, name: "edit-review", size: CGSize(width: 980, height: 420))

        state.claudeEditReview?.proposal += "// tweaked by me\n"
        try await render(ClaudeEditReviewView(), state: state, name: "edit-review-modified", size: CGSize(width: 980, height: 420))
    }

    @Test func composerExtras() async throws {
        let state = makeState()
        var todo = ClaudeToolCall(id: "t1", name: "TodoWrite")
        todo.input = .object(["todos": .array([
            .object(["content": .string("Add theme setting"), "status": .string("completed")]),
            .object(["content": .string("Wire the toggle into Settings"), "status": .string("in_progress")]),
            .object(["content": .string("Write tests"), "status": .string("pending")]),
        ])])
        state.claudeTimeline = [
            .init(id: "u1", kind: .user(text: "Add dark mode", attachments: [], contexts: []), messageUuid: "u-1"),
            .init(id: "tool:t1", kind: .tool(todo)),
            .init(id: "a1", kind: .assistant(text: "Working on the Settings toggle now.", isStreaming: false)),
        ]
        state.claudeContextUsage = ClaudeContextUsage(totalTokens: 412_000, maxTokens: 1_000_000)
        state.claudeEditorSelection = ClaudeContextRef(url: URL(fileURLWithPath: "/w/src/Settings.tsx"), lineRange: 12...18, kind: .selection)
        try await render(ClaudePanel(), state: state, name: "composer-extras")
    }

    @Test func assistantReplyIsOneSelectableText() async throws {
        let state = makeState()
        let reply = """
        ## Dark mode

        Add a **toggle** that reads `localStorage` and *remembers* the choice:

        1. Read the stored value.
        2. Apply the class.
           - nested point

        ```tsx
        export function Toggle() {
          const [on, setOn] = useState(false) // persisted
          return <button onClick={() => setOn(!on)}>{on ? 'Dark' : 'Light'}</button>
        }
        ```

        See [the docs](https://example.com) for more.
        """
        let view = ScrollView { AssistantTextRow(text: reply, isStreaming: false) }
        try await render(view, state: state, name: "assistant-reply", size: CGSize(width: 380, height: 420))
        let streaming = ScrollView { AssistantTextRow(text: "Working on it", isStreaming: true) }
        try await render(streaming, state: state, name: "assistant-streaming", size: CGSize(width: 380, height: 80))
    }

    @Test func replyActionsAndBookmarks() async throws {
        let state = makeState()
        state.claudeSessionInfo = ClaudeSessionInfo()
        state.claudeTimeline = [
            .init(id: "u1", kind: .user(text: "How do I add dark mode?", attachments: [], contexts: []), messageUuid: "m-u1"),
            .init(id: "a1", kind: .assistant(text: "Add a **toggle** and persist it in `localStorage`.", isStreaming: false), messageUuid: "m-a1"),
        ]
        state.claudeRatings["m-a1"] = .positive
        state.claudeBookmarks = [ClaudeBookmark(uuid: "m-a1", addedAt: .now)]
        state.claudeShowBookmarks = true
        try await render(ClaudePanel(), state: state, name: "reply-actions", size: CGSize(width: 380, height: 420))
    }

    @Test func focusViewTimestampsAndSpinner() async throws {
        let state = makeState()
        state.claudeSessionInfo = ClaudeSessionInfo()
        let start = Date(timeIntervalSince1970: 1_796_396_709)
        func tool(_ id: String, _ name: String, _ status: ClaudeToolStatus) -> ClaudeTimelineItem {
            var call = ClaudeToolCall(id: id, name: name)
            call.status = status
            return .init(id: "tool:\(id)", kind: .tool(call))
        }
        state.claudeTimeline = [
            .init(id: "u1", kind: .user(text: "Why does checkout fail?", attachments: [], contexts: []), timestamp: start),
            tool("t1", "Read", .success), tool("t2", "Grep", .success), tool("t3", "Bash", .failed),
            .init(id: "a1", kind: .assistant(text: "The cart total is computed **before** the discount.", isStreaming: false),
                  messageUuid: "m1", timestamp: start.addingTimeInterval(42)),
            .init(id: "u2", kind: .user(text: "Fix it", attachments: [], contexts: []), timestamp: start.addingTimeInterval(90_000)),
            .init(id: "a2", kind: .assistant(text: "On it.", isStreaming: false), timestamp: start.addingTimeInterval(90_010)),
            tool("t4", "Edit", .running),
        ]
        state.claudeIsStreaming = true
        state.claudeFocusView = true
        try await render(ClaudePanel(), state: state, name: "focus-view", size: CGSize(width: 380, height: 520))
        state.claudeFocusView = false
        try await render(ClaudePanel(), state: state, name: "timestamps", size: CGSize(width: 380, height: 640))
    }

    @Test func rewindPickerAndDialog() async throws {
        let state = makeState()
        state.claudeTimeline = [
            .init(id: "u1", kind: .user(text: "Add dark mode", attachments: [], contexts: []), messageUuid: "m1", timestamp: .now),
            .init(id: "u2", kind: .user(text: "Now persist it in localStorage", attachments: [], contexts: []), messageUuid: "m2", timestamp: .now),
        ]
        try await render(ClaudeRewindPicker(), state: state, name: "rewind-picker", size: CGSize(width: 520, height: 260))
        try await render(ClaudeRewindDialog(request: .init(itemId: "u2", mode: .choose)), state: state,
                         name: "rewind-dialog", size: CGSize(width: 440, height: 260))
    }

    @Test func mcpDialog() async throws {
        let state = makeState()
        func server(_ text: String) -> ClaudeMCPServer {
            ClaudeMCPServer(json: try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))
        }
        state.claudeMCPServers = [
            server(#"{"name":"db","status":"connected","config":{"type":"stdio","command":"npx","args":["-y","pg-mcp"]},"scope":"local","transport":"stdio","tools":[{},{},{}]}"#),
            server(#"{"name":"plugin:vercel:vercel","status":"needs-auth","config":{"type":"http","url":"https://mcp.vercel.com"},"transport":"http","scope":"dynamic","source":"plugin"}"#),
            server(#"{"name":"search","status":"failed","error":"Connection refused","config":{"type":"sse","url":"http://localhost:9000/sse"},"transport":"sse","scope":"user"}"#),
        ]
        state.claudeMCPAwaitingAuth = "plugin:vercel:vercel"
        try await render(ClaudeMCPDialog(), state: state, name: "mcp-dialog", size: CGSize(width: 520, height: 520))
    }

    @Test func permissionsDialog() async throws {
        let state = makeState()
        state.claudePermissionRules = ClaudePermissionRules(json: try JSONDecoder().decode(JSONValue.self, from: Data(#"""
        {"state":{"rules":[
          {"behavior":"allow","source":"userSettings","rule":"Bash(npm test)","description":{"prefix":"The Bash command ","emphasis":"npm test"},"editability":"persistent"},
          {"behavior":"allow","source":"localSettings","rule":"Read(./src/**)","editability":"persistent"},
          {"behavior":"allow","source":"policySettings","rule":"WebSearch","editability":"readonly"}
        ],"workspaceDirectories":["/Users/me/shop"]}}
        """#.utf8)))
        try await render(ClaudePermissionsDialog(), state: state, name: "permissions-dialog", size: CGSize(width: 540, height: 540))
    }

    @Test func customizeDialogs() async throws {
        let state = makeState()
        func json(_ text: String) -> JSONValue { try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        state.claudeHooks = ClaudeHooksListing(json: json(#"{"hooks":[{"event":"PreToolUse","matcher":"Edit|Write","source":"userSettings","sourceLabel":"User settings (~/.claude/settings.json)","type":"command","displayText":"~/hooks/enforce-layer-rules.sh","editable":{"matcher":"Edit|Write","config":{"type":"command","command":"x"}}},{"event":"Stop","matcher":"","source":"pluginHook","sourceLabel":"Plugin: centric","type":"command","displayText":"notify.sh"}],"eventCatalog":[{"name":"PreToolUse","summary":"Before tool execution","supportsMatcher":true}],"policy":{}}"#))
        state.claudeMemory = ClaudeMemoryDialog(json: json(#"{"files":[{"kind":"user","path":"/u/CLAUDE.md","label":"User instructions","description":"Saved in ~/.claude/CLAUDE.md","exists":true},{"kind":"project","path":"/p/CLAUDE.md","label":"Project instructions","description":"Saved in ./CLAUDE.md","exists":false}],"folders":[{"kind":"auto","path":"/u/.claude/projects/p/memory/","label":"Open auto-memory folder"}],"auto_memory":{"enabled":true,"toggleable":true},"auto_dream":{"shown":false,"enabled":false,"toggleable":false,"detail":"can't be turned on here; use a session started outside Claude Code"}}"#))
        state.claudeSkills = [
            ClaudeSkill(json: json(#"{"name":"review","display_name":"review","description":"Review a pull request","source":"user","tokens":120,"state":"on"}"#)),
            ClaudeSkill(json: json(#"{"name":"vercel:deploy","display_name":"vercel:deploy","description":"Deploy to Vercel","source":"plugin","tokens":300,"state":"user-invocable-only","lock":"plugin"}"#)),
        ]
        for dialog in [ClaudeCustomizeDialog.hooks, .memory, .skills] {
            try await render(ClaudeCustomizeDialogHost(dialog: dialog), state: state, name: "customize-\(dialog.rawValue)",
                             size: CGSize(width: 540, height: 540))
        }
    }

    @Test func conversationTabs() async throws {
        let state = makeState()
        // One conversation: the tab bar and its "+" are there already.
        try await render(ClaudePanel(), state: state, name: "tabs-single", size: CGSize(width: 380, height: 200))

        state.claudeTimeline = [.init(id: "u1", kind: .user(text: "Why does checkout fail?", attachments: [], contexts: []))]
        let second = ClaudeConversation()
        second.claudeEventTask = Task {}
        second.claudeTimeline = [.init(id: "u2", kind: .user(text: "Add dark mode to the settings page", attachments: [], contexts: []))]
        second.claudeIsStreaming = true
        let third = ClaudeConversation()
        third.claudeEventTask = Task {}
        third.claudePendingPermissions = [ClaudePermissionRequest(id: "r", toolUseId: nil, toolName: "Bash", displayName: "Bash",
                                                                   input: .object([:]), reason: nil, suggestions: [])]
        third.customTitle = "Release"
        state.claudeConversations += [second, third]
        try await render(ClaudePanel(), state: state, name: "tabs", size: CGSize(width: 380, height: 200))

        // More tabs than fit: they scroll, "+" stays at the end.
        for name in ["Payments", "Search", "Onboarding"] {
            let more = ClaudeConversation()
            more.claudeEventTask = Task {}
            more.customTitle = name
            state.claudeConversations.append(more)
        }
        try await render(ClaudePanel(), state: state, name: "tabs-overflow", size: CGSize(width: 380, height: 200))
    }

    @Test func sessionManager() async throws {
        let state = makeState()
        func session(_ id: String, _ title: String, _ hoursAgo: Double) -> ClaudeStoredSession {
            ClaudeStoredSession(id: id, cwd: "/w", title: title, modifiedAt: Date().addingTimeInterval(-hoursAgo * 3600))
        }
        state.claudeRecentSessions = [session("s1", "Fix the checkout total", 1), session("s2", "Add dark mode", 5),
                                      session("s3", "Release notes for 1.2", 30), session("s4", "Why is CI slow?", 50)]
        state.claudeSessionLibrary.newGroup(named: "Release 1.2", with: "s3")
        state.claudeSessionLibrary.unread = ["s2"]
        state.claudeLastSessionId = "s1"
        state.claudeIsStreaming = true
        state.claudeSessionManagerOpen = true
        try await render(ClaudePanel(), state: state, name: "session-manager", size: CGSize(width: 380, height: 420))
    }

    @Test func agentsAndSideQuestion() async throws {
        let state = makeState()
        func frame(_ text: String) -> JSONValue { try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        var tasks: [ClaudeAgentTask] = []
        ClaudeAgentTasks.apply("task_started", frame(#"{"task_id":"t1","task_type":"local_agent","description":"Explore the checkout code","subagent_type":"Explore"}"#), to: &tasks)
        ClaudeAgentTasks.apply("task_progress", frame(#"{"task_id":"t1","usage":{"total_tokens":12345,"tool_uses":8,"duration_ms":62000},"last_tool_name":"Grep"}"#), to: &tasks)
        ClaudeAgentTasks.apply("background_tasks_changed", frame(#"{"tasks":[{"task_id":"b1","task_type":"local_bash","description":"npm run dev"}]}"#), to: &tasks)
        state.claudeAgentTasks = tasks
        state.claudeTimeline = [.init(id: "u1", kind: .user(text: "Why does checkout fail?", attachments: [], contexts: []))]
        state.claudeIsStreaming = true
        var exchange = ClaudeSideExchange(question: "What does `cartTotal` return?")
        exchange.answer = "The **pre-discount** total, in cents."
        state.claudeSideThread = [exchange]
        state.claudeSideQuestionOpen = true
        try await render(ClaudePanel(), state: state, name: "side-question", size: CGSize(width: 380, height: 460))
        try await render(ClaudeAgentMap(), state: state, name: "agent-map", size: CGSize(width: 520, height: 480))
    }

    @Test func questionTabsAndPreview() async throws {
        let state = makeState()
        func question(_ text: String) -> ClaudeQuestion { ClaudeQuestion(json: try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))! }
        let questions = [
            question(#"{"question":"Which layout should the settings page use?","header":"Layout","options":[{"label":"Sidebar","description":"Sections listed on the left","preview":"```\n┌──────┬─────────────┐\n│ Nav  │  Settings   │\n└──────┴─────────────┘\n```"},{"label":"Tabs","description":"Sections as tabs on top"}]}"#),
            question(#"{"question":"Persist the theme where?","header":"Storage","options":[{"label":"localStorage"},{"label":"Cookie"}]}"#),
            question(#"{"question":"Which browsers?","header":"Browsers","multiSelect":true,"options":[{"label":"Chrome"},{"label":"Safari"}]}"#),
        ]
        let request = ClaudePermissionRequest(id: "q", toolUseId: nil, toolName: "AskUserQuestion", displayName: "AskUserQuestion",
                                              input: .object([:]), reason: nil, suggestions: [])
        try await render(ClaudeQuestionPrompt(request: request, questions: questions) { _ in }, state: state, name: "question-tabs",
                         size: CGSize(width: 380, height: 520), settle: 900)
        try await render(ClaudeQuestionPrompt(request: request, questions: questions) { _ in }, state: state, name: "question-tabs-wide",
                         size: CGSize(width: 640, height: 460), settle: 900)
    }

    @Test func attachmentPills() async throws {
        let state = makeState()
        // A 64×40 PNG, drawn here.
        let image = NSImage(size: NSSize(width: 64, height: 40), flipped: false) { rect in
            NSColor.systemTeal.setFill(); rect.fill()
            NSColor.systemOrange.setFill(); NSRect(x: 8, y: 8, width: 24, height: 24).fill()
            return true
        }
        let png = outputDirectory.appending(path: "screenshot.png")
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 40, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: 64, height: 40))
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])?.write(to: png)
        let notes = outputDirectory.appending(path: "notes.txt")
        try "notes".write(to: notes, atomically: true, encoding: .utf8)

        state.claudePendingAttachments = [ClaudeAttachment(url: png), ClaudeAttachment(url: notes)]
        state.claudeTimeline = [
            .init(id: "u1", kind: .user(text: "What's wrong with this layout?",
                                        attachments: [ClaudeAttachment(url: png)], contexts: [])),
        ]
        try await render(ClaudePanel(), state: state, name: "attachment-pills")
    }

    @Test func worktreeBannerAndDialog() async throws {
        let state = makeState()
        state.claudeActiveConversation.workingDirectory = URL(fileURLWithPath: "/repo/.claude/worktrees/my-feature")
        state.claudeTimeline = [.init(id: "u1", kind: .user(text: "Try the new checkout flow here", attachments: [], contexts: []))]
        try await render(ClaudePanel(), state: state, name: "worktree-banner", size: CGSize(width: 380, height: 300))
        state.claudeWorktreeError = "Cannot create worktree: the branch worktree-my-feature is already checked out elsewhere in this repository. Use another name for this worktree."
        try await render(ClaudeWorktreeDialog(), state: state, name: "worktree-dialog", size: CGSize(width: 380, height: 170))
    }

    @Test func onboardingChecklist() async throws {
        let state = makeState()
        state.claudeOnboardingCompleted = ["write-code", "auto-accept"]
        try await render(ClaudePanel(), state: state, name: "onboarding", size: CGSize(width: 380, height: 640))
    }

    @Test func usageAttribution() async throws {
        let state = makeState()
        let day = ClaudeUsage.Attribution(
            recommendations: [
                .init(key: "long_context", pct: 90, title: "Start fresh when you switch tasks", detail: "run /clear"),
                .init(key: "always_on_context", pct: 17, title: "Turn off skills you don't use", detail: "17k tokens per request"),
            ],
            fix: .init(keys: ["always_on_context"], messages: ["Find the skills I have not used…"]),
            skills: [.init(name: "claude-api", pct: 1.2)],
            mcpServers: [.init(name: "claude-in-chrome", pct: 3.6), .init(name: "linear", pct: 12)])
        let view = ClaudeUsageAttributionView(behaviors: .init(day: day, week: .init()), loading: false)
            .padding(18)
            .frame(width: 420, alignment: .topLeading)
        try await render(view, state: state, name: "usage-attribution", size: CGSize(width: 420, height: 420))
    }

    @Test func chromeDialog() async throws {
        let state = makeState()
        var dialog = ClaudeChromeDialog(json: .object([
            "allowed": .bool(true), "subscriber": .bool(true), "installed": .bool(true), "connected": .bool(true),
            "paired_browser": .string("Work Chrome"), "enabled_by_default": .bool(true), "at_startup": .bool(true),
        ]))
        dialog.enabledByDefault = true
        state.claudeChrome = dialog
        state.claudeChromeBrowsers = [
            ClaudeChromeBrowser(deviceId: "d1", name: "Work Chrome", osPlatform: "macOS", current: true),
            ClaudeChromeBrowser(deviceId: "d2", name: "Home Chrome", osPlatform: "macOS", current: false),
        ]
        try await render(ClaudeChromeDialogView(), state: state, name: "chrome-dialog", size: CGSize(width: 520, height: 520))
    }

    /// The panel showing a recorded session, for side-by-side comparison with
    /// the Claude Code extension rendering the same transcript. Opt-in:
    /// `ATHENA_PARITY_TRANSCRIPT` names a CLI transcript (.jsonl).
    @Test func parityTranscript() async throws {
        guard let path = ProcessInfo.processInfo.environment["ATHENA_PARITY_TRANSCRIPT"] else { return }
        let state = makeState()
        state.claudeSessionInfo = ClaudeSessionInfo()
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let history = ClaudeSessionStore.history(fromTranscript: data, workspaceRoot: nil)
        state.claudeTimeline = history.items
        state.claudePromptCache = history.promptCache
        if let note = ClaudePromptCacheWindow(history.promptCache, now: Date()).resumeNote {
            state.claudeTimeline.append(.init(id: UUID().uuidString, kind: .notice(text: note, level: .info)))
        }
        state.claudeSessionInfo?.model = "claude-sonnet-5-5"
        // The extension harness's model list.
        let models = try JSONDecoder().decode(JSONValue.self, from: Data(Self.parityModels.utf8))
        state.claudeModels = ClaudeModelOption.list(fromInitialize: models)
        let size = CGSize(width: 500, height: Double(ProcessInfo.processInfo.environment["ATHENA_PARITY_HEIGHT"] ?? "1400") ?? 1400)
        try await render(ClaudePanel().island(), state: state, name: "parity-transcript", size: size)
        // The footer's menus, as they open over a 466pt-wide composer.
        let menuSize = CGSize(width: 466, height: 380)
        try await render(ClaudeCommandMenuView(content: .menu(ClaudeCommandMenu.filter(state.claudeCommandMenuItems, query: "")),
                                               selectedIndex: -1, filter: .constant(""), onHover: { _ in },
                                               onSelectItem: { _ in }, onSelectFile: { _ in })
                            .frame(maxHeight: .infinity, alignment: .bottom),
                         state: state, name: "parity-menu-slash", size: menuSize)
        try await render(ClaudeModelMenu { }.frame(maxHeight: .infinity, alignment: .bottom),
                         state: state, name: "parity-menu-model", size: CGSize(width: 466, height: 420))
        try await render(ClaudeModeMenu { }.frame(width: 300).frame(maxHeight: .infinity, alignment: .bottom),
                         state: state, name: "parity-menu-mode", size: CGSize(width: 320, height: 240))
        let empty = makeState()
        try await render(ClaudePanel().island(), state: empty, name: "parity-onboarding", size: CGSize(width: 500, height: 900))
        empty.claudeHideOnboarding = true
        try await render(ClaudePanel().island(), state: empty, name: "parity-empty", size: CGSize(width: 500, height: 900))
        empty.claudeFirstRunBypassed = true
        try await render(ClaudePanel().island(), state: empty, name: "parity-empty-tip", size: CGSize(width: 500, height: 900))
    }

    /// The harness's permission prompts (host.js `perm=bash|edit|write|fetch`),
    /// at the bottom of the parity transcript.
    @Test func parityPermissions() async throws {
        func json(_ text: String) -> JSONValue { try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        let fixtures: [(String, String, String, String)] = [
            ("bash", "Bash", #"{"command":"npm test -- --watch=false","description":"Run the test suite"}"#,
             #"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"npm test:*"}],"behavior":"allow","destination":"localSettings"}]"#),
            ("edit", "Edit", #"{"file_path":"/tmp/probe/math.js","old_string":"export function add(a, b) {\n  return a + b\n}","new_string":"export function add(a, b) {\n  return a + b\n}\n\nexport function subtract(a, b) {\n  return a - b\n}"}"#,
             #"[{"type":"setMode","mode":"acceptEdits","destination":"session"}]"#),
            ("write", "Write", ##"{"file_path":"/tmp/probe/notes.md","content":"# Notes\n\nSubtract and multiply were added.\n"}"##, "[]"),
            ("question", "AskUserQuestion", #"{"questions":[{"question":"Which test runner should I use?","header":"Runner","multiSelect":false,"options":[{"label":"Vitest","description":"Fast, Vite-native"},{"label":"Jest","description":"The classic"}]}]}"#, "[]"),
            ("plan", "ExitPlanMode", ##"{"plan":"# Plan\n\n1. Add `subtract` to math.js\n2. Add `multiply` to math.js\n3. Run the tests"}"##, "[]"),
            ("fetch", "WebFetch", #"{"url":"https://example.com/docs","prompt":"Summarise the page"}"#,
             #"[{"type":"addRules","rules":[{"toolName":"WebFetch","ruleContent":"domain:example.com"}],"behavior":"allow","destination":"localSettings"}]"#),
        ]
        for (name, tool, input, suggestions) in fixtures {
            let state = makeState()
            state.claudeSessionInfo = ClaudeSessionInfo()
            let request = ClaudePermissionRequest(
                id: "perm-1", toolUseId: "toolu_perm", toolName: tool, displayName: tool, input: json(input), reason: nil,
                suggestions: (json(suggestions).arrayValue ?? []).enumerated().map {
                    ClaudePermissionSuggestion(id: $0.offset, label: "", raw: $0.element)
                }
            )
            var call = request.previewCall
            call.status = .awaitingPermission
            state.claudeTimeline = [
                .init(id: "u", kind: .user(text: "Run the tests", attachments: [], contexts: [])),
                .init(id: "toolu_perm", kind: .tool(call)),
                .init(id: "permission:perm-1", kind: .permission(request)),
            ]
            state.claudePendingPermissions = [request]
            try await render(ClaudePanel().island(), state: state, name: "parity-perm-\(name)",
                             size: CGSize(width: 500, height: 700), settle: 900)
            if name == "plan" {
                state.claudePlanComments[request.id] = [ClaudePlanComment(selectedText: "Run the tests", comment: "Use vitest")]
                try await render(ClaudePanel().island(), state: state, name: "parity-perm-plan-comments",
                                 size: CGSize(width: 500, height: 900), settle: 900)
            }
        }
    }

    @Test func wordSuggestionBar() async throws {
        let state = makeState()
        let bar = ClaudeWordSuggestionBar(
            suggestions: [.init(word: "tests", typedLength: 0), .init(word: "build", typedLength: 0),
                          .init(word: "ClaudePanel.swift", typedLength: 0)],
            onAccept: { _ in })
            .padding(20)
        try await render(bar, state: state, name: "word-suggestions", size: CGSize(width: 380, height: 80))
    }

    private static let parityModels = #"{"models": [{"value": "default", "resolvedModel": "claude-opus-5-5", "displayName": "Default (recommended)", "description": "Opus 5.5 \u00b7 Best for everyday, complex tasks", "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "xhigh", "max"], "supportsAdaptiveThinking": true, "supportsFastMode": true, "supportsAutoMode": true, "supportsThinkingOff": false}, {"value": "opus", "resolvedModel": "claude-opus-5-5", "displayName": "Opus 5.5", "description": "For complex work and everyday tasks", "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "xhigh", "max"], "supportsAdaptiveThinking": true, "supportsFastMode": true, "supportsAutoMode": true, "supportsThinkingOff": false}, {"value": "fable", "resolvedModel": "claude-fable-5-2", "displayName": "Fable 5.2", "description": "For your toughest challenges", "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "xhigh", "max"], "supportsAdaptiveThinking": true, "supportsFastMode": true, "supportsAutoMode": true, "supportsThinkingOff": false}, {"value": "sonnet", "resolvedModel": "claude-sonnet-5-5", "displayName": "Sonnet 5.5", "description": "Most efficient for simpler tasks", "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "xhigh", "max"], "supportsAdaptiveThinking": true, "supportsAutoMode": true, "supportsThinkingOff": false}, {"value": "haiku", "resolvedModel": "claude-haiku-5-5", "displayName": "Haiku 5.5", "description": "Fastest for quick answers", "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "xhigh", "max"], "supportsAdaptiveThinking": true, "supportsAutoMode": true, "supportsThinkingOff": false}, {"value": "claude-fable-5-1", "resolvedModel": "claude-fable-5-1", "displayName": "Fable 5.1", "description": "Most capable for your hardest and longest-running tasks", "overflow": true, "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "xhigh", "max"], "supportsAdaptiveThinking": true, "supportsAutoMode": true, "supportsThinkingOff": false}, {"value": "claude-haiku-4-5-20251001", "resolvedModel": "claude-haiku-4-5-20251001", "displayName": "Haiku 4.5", "description": "Fastest for quick answers", "overflow": true, "supportsThinkingOff": true}, {"value": "claude-sonnet-5", "resolvedModel": "claude-sonnet-5", "displayName": "Sonnet 5", "description": "Efficient for routine tasks", "overflow": true, "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "xhigh", "max"], "supportsAdaptiveThinking": true, "supportsAutoMode": true, "supportsThinkingOff": true}, {"value": "claude-opus-5", "resolvedModel": "claude-opus-5", "displayName": "Opus 5", "description": "Best for everyday, complex tasks", "overflow": true, "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "xhigh", "max"], "supportsAdaptiveThinking": true, "supportsFastMode": true, "supportsAutoMode": true, "supportsThinkingOff": true}, {"value": "claude-fable-5", "resolvedModel": "claude-fable-5", "displayName": "Fable 5", "description": "Most capable for your hardest and longest-running tasks", "overflow": true, "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "xhigh", "max"], "supportsAdaptiveThinking": true, "supportsAutoMode": true, "supportsThinkingOff": false}, {"value": "claude-opus-4-8", "resolvedModel": "claude-opus-4-8", "displayName": "Opus 4.8", "description": "Best for everyday, complex tasks", "overflow": true, "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "xhigh", "max"], "supportsAdaptiveThinking": true, "supportsFastMode": true, "supportsAutoMode": true, "supportsThinkingOff": true}, {"value": "claude-opus-4-7", "resolvedModel": "claude-opus-4-7", "displayName": "Opus 4.7", "description": "Best for everyday, complex tasks", "overflow": true, "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "xhigh", "max"], "supportsAdaptiveThinking": true, "supportsAutoMode": true, "supportsThinkingOff": true}, {"value": "claude-opus-4-6", "resolvedModel": "claude-opus-4-6", "displayName": "Opus 4.6", "description": "Best for everyday, complex tasks", "overflow": true, "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "max"], "supportsAdaptiveThinking": true, "supportsAutoMode": true, "supportsThinkingOff": true}, {"value": "claude-sonnet-4-6", "resolvedModel": "claude-sonnet-4-6", "displayName": "Sonnet 4.6", "description": "Efficient for routine tasks", "overflow": true, "supportsEffort": true, "supportedEffortLevels": ["low", "medium", "high", "max"], "supportsAdaptiveThinking": true, "supportsAutoMode": true, "supportsThinkingOff": true}]}"#
}
