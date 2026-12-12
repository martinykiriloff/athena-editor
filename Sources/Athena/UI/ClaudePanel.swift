// ClaudePanel.swift — Claude Code agent sidebar: session controls, tool
// timeline, permission prompts and the composer.
// Swift 6, strict concurrency.

import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - ClaudePanel

struct ClaudePanel: View {
    @Environment(AppState.self) private var appState

    @State private var inputText: String = ""
    @State private var selectedCompletionIndex: Int = 0
    @State private var isDropTargeted: Bool = false
    /// Bumped by the command menu to open these pickers.
    @State private var modelMenuRequest = 0
    @FocusState private var inputFocused: Bool
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 0) {
            viewTitle
            // As in the extension's sidebar, the panel shows one session;
            // the others stay open and are reached from Session history.
            if appState.claudeLoginStep == nil {
                header
            }
            if appState.claudeLoginStep != nil {
                // Signed out, or Switch account: the sign-in screen stands
                // in for the conversation, as in the extension.
                ClaudeLoginView()
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                if let worktree = appState.claudeActiveConversation.workingDirectory {
                    ClaudeWorktreeBanner(directory: worktree)
                }
                if appState.claudeSessionManagerOpen {
                    ClaudeSessionManager()
                        .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    if appState.claudeShowBookmarks {
                        ClaudeBookmarksPane()
                    }
                    timeline
                }
                if appState.claudeSideQuestionOpen {
                    ClaudeSideQuestionPane()
                }
                composer
            }
        }
        .sheet(isPresented: Binding(
            get: { appState.claudeFeedbackFormOpen },
            set: { appState.claudeFeedbackFormOpen = $0 }
        )) {
            ClaudeFeedbackForm().environment(appState)
        }
        .sheet(isPresented: Binding(
            get: { appState.claudeExport != nil },
            set: { if !$0 { appState.claudeExport = nil } }
        )) {
            ClaudeExportDialog().environment(appState)
        }
        .sheet(item: Binding(
            get: { appState.claudeRewindRequest },
            set: { appState.claudeRewindRequest = $0 }
        )) { request in
            ClaudeRewindDialog(request: request).environment(appState)
        }
        .sheet(item: Binding(
            get: { appState.claudeInfoDialog },
            set: { appState.claudeInfoDialog = $0 }
        )) { dialog in
            ClaudeInfoDialogHost(dialog: dialog).environment(appState)
        }
        .sheet(item: Binding(
            get: { appState.claudeCustomizeDialog },
            set: { appState.claudeCustomizeDialog = $0 }
        )) { dialog in
            ClaudeCustomizeDialogHost(dialog: dialog).environment(appState)
        }
        .sheet(isPresented: Binding(
            get: { appState.claudePermissionsDialogOpen },
            set: { appState.claudePermissionsDialogOpen = $0 }
        )) {
            ClaudePermissionsDialog().environment(appState)
        }
        .sheet(isPresented: Binding(get: { appState.claudeWorktreeDialogOpen },
                                    set: { appState.claudeWorktreeDialogOpen = $0 })) {
            ClaudeWorktreeDialog().environment(appState)
        }
        .sheet(isPresented: Binding(get: { appState.backgroundAgentDialogOpen },
                                    set: { appState.backgroundAgentDialogOpen = $0 })) {
            BackgroundAgentDialog().environment(appState)
        }
        .sheet(isPresented: Binding(get: { appState.backgroundAgentsOpen },
                                    set: { appState.backgroundAgentsOpen = $0 })) {
            BackgroundAgentsView().environment(appState)
        }
        .sheet(isPresented: Binding(get: { appState.claudeLogsOpen }, set: { appState.claudeLogsOpen = $0 })) {
            ClaudeLogView()
        }
        .sheet(isPresented: Binding(get: { appState.claudeChromeOpen }, set: { appState.claudeChromeOpen = $0 })) {
            ClaudeChromeDialogView().environment(appState)
        }
        .sheet(isPresented: Binding(get: { appState.claudeSandboxOpen }, set: { appState.claudeSandboxOpen = $0 })) {
            ClaudeSandboxDialogView().environment(appState)
        }
        .sheet(isPresented: Binding(get: { appState.claudePluginsOpen }, set: { appState.claudePluginsOpen = $0 })) {
            ClaudePluginsDialogView().environment(appState)
        }
        .sheet(isPresented: Binding(
            get: { appState.claudeAgentMapOpen },
            set: { appState.claudeAgentMapOpen = $0 }
        )) {
            ClaudeAgentMap().environment(appState)
        }
        .sheet(isPresented: Binding(
            get: { appState.claudeMCPDialogOpen },
            set: { appState.claudeMCPDialogOpen = $0 }
        )) {
            ClaudeMCPDialog().environment(appState)
        }
        .sheet(isPresented: Binding(
            get: { appState.claudeOutputStylePickerOpen },
            set: { open in
                appState.claudeOutputStylePickerOpen = open
                if !open { appState.claudeOutputStyleBuilderOpen = false }
            }
        )) {
            // The builder stands in for the menu in the same sheet.
            Group {
                if appState.claudeOutputStyleBuilderOpen {
                    ClaudeOutputStyleBuilder()
                } else {
                    ClaudeOutputStylePicker()
                }
            }
            .environment(appState)
        }
        .sheet(isPresented: Binding(
            get: { appState.claudeRewindPickerOpen },
            set: { appState.claudeRewindPickerOpen = $0 }
        )) {
            ClaudeRewindPicker().environment(appState)
        }
        .overlay(alignment: .leading) { Divider() }
        .claudeDropdownHost()
        .overlay {
            if isDropTargeted {
                Rectangle()
                    .strokeBorder(Color.accentColor, lineWidth: appState.sf(2))
                    .background(Color.accentColor.opacity(0.06))
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in appState.addClaudeAttachments([url]) }
                }
            }
            return true
        }
        .task {
            let state = appState
            state.claudeTranscriptSelection.items = { [weak state] in state?.claudeTimeline ?? [] }
            // Bring the agent up as soon as the panel is first shown, so the
            // command palette and session info are populated before the user
            // types anything.
            if appState.claudeSessionInfo == nil && appState.claudeEventTask == nil {
                // A restored tab carries on in its own session.
                appState.startClaudeSession(resuming: appState.claudeResumableSessionId)
            }
            if appState.claudeAuthStatus == nil { appState.refreshClaudeAuthStatus() }
        }
        .onAppear { appState.claudeFinishedWhileHidden = false }
        .onChange(of: appState.claudeFocusRequest) { _, _ in inputFocused = true }
        .onChange(of: inputFocused, initial: true) { _, focused in
            appState.claudeInputFocused = focused
            if !focused { appState.claudeDictationActive = false }
        }
        .onDisappear { appState.claudeInputFocused = false }
        // Each tab keeps its own unsent text.
        .onChange(of: appState.activeClaudeConversationId) { oldId, _ in
            appState.claudeConversations.first { $0.id == oldId }?.unsentText = inputText
            inputText = appState.claudeActiveConversation.unsentText
            selectedCompletionIndex = 0
        }
        // A forked turn comes back to the composer to be re-asked.
        .onChange(of: appState.claudeComposerDraft, initial: true) { _, draft in
            guard let draft else { return }
            inputText = draft
            appState.claudeComposerDraft = nil
            inputFocused = true
        }
    }

    // MARK: - Header

    /// VS Code's view title above the extension's webview: the view's name,
    /// with Athena's own panel actions (account, background agents, close).
    private var viewTitle: some View {
        HStack(spacing: appState.sf(4)) {
            Text("CLAUDE CODE")
                .font(.system(size: appState.sf(11)))
                .foregroundStyle(appState.claudeStyle.foreground)
                .help(connectionLabel)
            if ClaudeAccount.available.count > 1 {
                accountMenu
            }
            Spacer(minLength: appState.sf(4))
            BackgroundAgentsButton()
            PanelIconButton(systemImage: "xmark", help: "Close Claude (⇧⌘A)") {
                appState.showClaudePanel = false
            }
        }
        .padding(.leading, appState.sf(20))
        .padding(.trailing, appState.sf(8))
        .frame(height: appState.sf(35))
    }

    /// The extension's header: the session's title (click to rename), then
    /// Bookmarks, Session history and New session.
    private var header: some View {
        HStack(spacing: appState.sf(4)) {
            ClaudeSessionTitle()
            Spacer(minLength: 0)
            if appState.claudeOnboardingVisible {
                ClaudeLearnButton { suggestion in useStarter(suggestion) }
            }
            ClaudeHeaderButton(icon: .bookmark, help: "Bookmarks", isOn: appState.claudeShowBookmarks) {
                appState.claudeShowBookmarks.toggle()
            }
            ClaudeHeaderButton(icon: .history, help: "Session history", isOn: appState.claudeSessionManagerOpen) {
                if appState.claudeSessionManagerOpen {
                    appState.claudeSessionManagerOpen = false
                } else {
                    appState.openClaudeSessionManager()
                }
            }
            ClaudeHeaderButton(icon: .newSession, help: "New session") {
                appState.openClaudeConversationTab()
                appState.claudeFocusRequest += 1
            }
        }
        .padding(appState.sf(6))
        .background(appState.claudeStyle.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(appState.claudeStyle.border).frame(height: 1)
        }
    }

    private var accountMenu: some View {
        ClaudePickerButton(
            label: appState.activeClaudeAccount.name,
            header: "Account",
            options: ClaudeAccount.available.map {
                ClaudePickerOption(id: $0.id, title: $0.name, icon: "person.crop.circle")
            },
            selection: appState.activeClaudeAccount.id,
            width: 200,
            help: "Claude account"
        ) { id in
            guard let account = ClaudeAccount.all.first(where: { $0.id == id }) else { return }
            appState.switchClaudeAccount(account)
        }
    }

    private var connectionLabel: String {
        guard let info = appState.claudeSessionInfo else {
            return appState.claudeEventTask == nil ? "Not connected" : "Connecting…"
        }
        let model = info.model.isEmpty ? appState.claudeModel.name : info.model
        return "Connected · \(model) · \(URL(fileURLWithPath: info.cwd).lastPathComponent)"
    }

    private var modelMenu: some View {
        ClaudePickerButton(
            label: modelPillLabel,
            header: "Model",
            options: appState.claudeModels.map {
                ClaudePickerOption(id: $0.id, title: $0.name, detail: $0.detail, icon: $0.icon)
            },
            selection: appState.claudeModel.id,
            opensUpward: true,
            help: "Model for this session",
            openRequest: modelMenuRequest
        ) { id in
            appState.setClaudeModel(appState.claudeModels.first { $0.id == id } ?? .option(id: id))
        }
    }

    /// "Opus 5.5 · High", "· Fast" when fast mode is on.
    private var modelPillLabel: String {
        var label = appState.claudeModel.name
        if !appState.claudeEffortLevels.isEmpty, let level = appState.claudeEffortLevel {
            label += " · " + ClaudeCommandMenu.effortName(level)
        }
        if appState.claudeSessionInfo?.fastModeState == "on" { label += " · Fast" }
        return label
    }

    private var permissionModeMenu: some View {
        let current = appState.claudePermissionMode
        return ClaudePickerButton(
            label: current.shortTitle,
            icon: current.icon,
            labelTint: current.isDangerous ? .orange : .secondary,
            header: "Permissions",
            options: (appState.claudeAvailablePermissionModes.contains(current)
                      ? appState.claudeAvailablePermissionModes
                      : [current] + appState.claudeAvailablePermissionModes).map {
                ClaudePickerOption(
                    id: $0, title: $0.title, detail: $0.detail, icon: $0.icon,
                    tint: $0.isDangerous ? .orange : .accentColor
                )
            },
            selection: current,
            opensUpward: true,
            help: "Permission mode — what Claude may do without asking (⇧⇥ cycles)"
        ) { mode in
            appState.setClaudePermissionMode(mode)
        }
    }

    /// Past conversations for this workspace, read from the CLI's own
    /// transcript store so the list matches `claude --resume` exactly.
    // MARK: - Timeline

    @ViewBuilder
    private var timeline: some View {
        if appState.claudeTimeline.isEmpty && !appState.claudeIsLoadingHistory && !appState.claudeIsStreaming {
            ClaudeEmptyState { suggestion in useStarter(suggestion) }
        } else {
            scrollingTimeline
        }
    }

    private var scrollingTimeline: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // `.messagesContainer.stickyMode`: 20px sides, 40px below;
                // each prompt sticks at the top while its turn scrolls.
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Color.clear.frame(height: appState.sf(20))
                    if appState.claudeTimeline.isEmpty && appState.claudeIsLoadingHistory {
                        historyLoadingRow
                    } else if appState.claudeFocusView {
                        focusTimeline
                    } else {
                        let dayLines = appState.claudeDayLines
                        let rail = ClaudeTimelineTurns.railPositions(appState.claudeTimeline)
                        ForEach(ClaudeTimelineTurns.turns(appState.claudeTimeline)) { turn in
                            if let user = turn.user, let line = dayLines[user.id] {
                                ClaudeDayLine(text: line)
                            }
                            Section {
                                ForEach(Array(turn.items.enumerated()), id: \.element.id) { index, item in
                                    VStack(alignment: .leading, spacing: 0) {
                                        if let line = dayLines[item.id] { ClaudeDayLine(text: line) }
                                        row(for: item, rail: rail[item.id],
                                            firstInTurn: turn.user == nil && index == 0)
                                    }
                                    .id(item.id)
                                }
                            } header: {
                                if let user = turn.user {
                                    row(for: user, rail: nil, firstInTurn: false)
                                        .id(user.id)
                                }
                            }
                        }
                    }
                    if appState.claudeIsStreaming {
                        ClaudeWorkingIndicator()
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, appState.sf(ClaudeStyle.sidePadding))
                .padding(.bottom, appState.sf(40))
            }
            .onChange(of: appState.claudeTimeline.count) { _, _ in
                // A sent prompt leaves the view where it was when
                // `scrollToBottomOnSend` is off.
                if case .user = appState.claudeTimeline.last?.kind, !appState.claudeScrollToBottomOnSend { return }
                withAnimation(AccessibilityPrefs.animation(.easeOut(duration: 0.15))) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: appState.claudeTimeline.last?.kind) { _, _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            // Bookmarks and the rewind picker jump to a row.
            .onChange(of: appState.claudeScrollTarget) { _, target in
                guard let target else { return }
                withAnimation(AccessibilityPrefs.animation(.easeOut(duration: 0.2))) { proxy.scrollTo(target, anchor: .top) }
                appState.claudeScrollTarget = nil
            }
        }
    }

    /// Focus view: prompts and replies, with each run of activity folded.
    @ViewBuilder
    private var focusTimeline: some View {
        let byId = Dictionary(appState.claudeTimeline.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let dayLines = appState.claudeDayLines
        let entries = appState.claudeFocusEntries
        // Folds and Claude's rows share the rail.
        let onRail: (ClaudeFocusEntry) -> Bool = { entry in
            switch entry {
            case .fold: return true
            case .item(let id): return byId[id].map(ClaudeTimelineTurns.isOnRail) ?? false
            }
        }
        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
            let position = ClaudeTimelineTurns.RailPosition(
                isFirst: index == 0 || !onRail(entries[index - 1]),
                isLast: index == entries.count - 1 || !onRail(entries[index + 1]))
            switch entry {
            case .item(let id):
                if let item = byId[id], ClaudeTimelineTurns.isShown(item) {
                    VStack(alignment: .leading, spacing: 0) {
                        if let line = dayLines[id] { ClaudeDayLine(text: line) }
                        row(for: item, rail: ClaudeTimelineTurns.isOnRail(item) ? position : nil, firstInTurn: false)
                    }
                    .id(id)
                }
            case .fold(let fold):
                let open = appState.claudeExpandedFolds.contains(fold.key)
                let rail = ClaudeTimelineTurns.railPositions(fold.itemIds.compactMap { byId[$0] })
                VStack(alignment: .leading, spacing: 0) {
                    ClaudeFoldRow(fold: fold, isExpanded: open)
                        .claudeRail(fold.state == .progress ? .progress : fold.state == .failure ? .failure : .success,
                                    position)
                    if open {
                        ForEach(fold.itemIds, id: \.self) { id in
                            if let item = byId[id], ClaudeTimelineTurns.isShown(item) {
                                row(for: item, rail: rail[id], firstInTurn: false).id(id)
                            }
                        }
                        ClaudeFoldEndRow(fold: fold)
                    }
                }
                .id(entry.id)
            }
        }
    }

    @ViewBuilder
    private func row(for item: ClaudeTimelineItem, rail: ClaudeTimelineTurns.RailPosition?, firstInTurn: Bool) -> some View {
        let railPosition = rail ?? .init(isFirst: true, isLast: true)
        let top: CGFloat = firstInTurn ? 0 : 8
        switch item.kind {
        case .user(let text, let attachments, let contexts):
            UserTurnRow(item: item, text: text, attachments: attachments, contexts: contexts)

        case .assistant(let text, let isStreaming):
            ClaudeReplyRow(item: item, text: text, isStreaming: isStreaming, rail: railPosition, top: top)

        case .thinking(let text, let isStreaming):
            ClaudeThinkingRow(text: text, isStreaming: isStreaming, thinkingMillis: item.thinkingMillis)
                .claudeRail(ClaudeTimelineTurns.dot(for: item), railPosition, top: top)

        case .tool(let call):
            ClaudeToolRow(call: call) { path in
                Task { await appState.openFile(URL(fileURLWithPath: path)) }
            }
            .claudeRail(ClaudeTimelineTurns.dot(for: item), railPosition, top: top)

        case .permission(let request):
            Group {
                if let questions = request.questions {
                    ClaudeQuestionCard(questions: questions) { answers in
                        appState.resolveClaudePermission(
                            request,
                            decision: answers.map { .allowEdited(input: ClaudeQuestion.answeredInput(request.input, answers: $0)) }
                                ?? .deny(message: "The user skipped these questions. Continue without the answers.")
                        )
                    }
                } else if let plan = request.plan {
                    ClaudePlanCard(plan: plan) { decision in
                        appState.resolveClaudePlan(request, decision: decision)
                    }
                } else {
                    ClaudePermissionCard(
                        request: request,
                        onDecision: { decision in appState.resolveClaudePermission(request, decision: decision) },
                        onReview: request.previewCall.isMutating
                            ? { appState.openClaudeEditReview(for: request) }
                            : nil
                    )
                }
            }
            .padding(.horizontal, -appState.sf(10))

        case .notice(let text, let level):
            ClaudeNoticeRow(text: text, level: level)

        case .summary:
            EmptyView()

        case .compaction(let trigger, let freed, let summary):
            ClaudeCompactionRow(trigger: trigger, freedTokens: freed, summary: summary)
        }
    }

    /// Shown while a reopened conversation's earlier turns are read.
    private var historyLoadingRow: some View {
        HStack(spacing: appState.sf(8)) {
            ProgressView().controlSize(.small)
            Text("Loading conversation…")
                .font(.system(size: appState.sf(12)))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, appState.sf(40))
        .accessibilityElement(children: .combine)
    }

    private func useStarter(_ prompt: String) {
        if appState.focusedTab != nil, let ref = appState.focusedTabContextRef(),
           !appState.claudePendingContexts.contains(ref) {
            appState.addClaudeContext(ref)
        }
        inputText = prompt
        inputFocused = true
    }

    // MARK: - Composer

    private var composer: some View {
        VStack(spacing: 0) {
            if let completion = activeCompletion {
                CompletionList(
                    completion: completion,
                    selectedIndex: selectedCompletionIndex,
                    onSelect: accept
                )
                Divider()
            }
            todoBar
            queueBar
            inputCard
        }
        .overlay(alignment: .topLeading) {
            let suggestions = wordSuggestions
            if !suggestions.isEmpty {
                let gap = appState.sf(4)
                ClaudeWordSuggestionBar(suggestions: suggestions, onAccept: acceptWordSuggestion)
                    .padding(.leading, appState.sf(14))
                    .padding(.trailing, appState.sf(10))
                    .alignmentGuide(.top) { $0[.bottom] + gap }
            }
        }
    }

    // MARK: Pinned tasks

    @State private var todosExpanded = false

    /// Claude's current to-do list stays in view while it works.
    @ViewBuilder
    private var todoBar: some View {
        let todos = appState.claudeActiveTodos
        if !todos.isEmpty {
            let done = todos.filter(\.isDone).count
            let current = todos.first(where: \.isInProgress) ?? todos.first { !$0.isDone }
            VStack(alignment: .leading, spacing: appState.sf(6)) {
                Button {
                    todosExpanded.toggle()
                } label: {
                    HStack(spacing: appState.sf(6)) {
                        Image(systemName: "checklist")
                            .font(.system(size: appState.sf(10)))
                            .foregroundStyle(Color.accentColor)
                        Text("Tasks \(done)/\(todos.count)")
                            .font(.system(size: appState.sf(10.5), weight: .semibold).monospacedDigit())
                        if !todosExpanded, let current {
                            Text(current.content)
                                .font(.system(size: appState.sf(10.5)))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: todosExpanded ? "chevron.down" : "chevron.up")
                            .font(.system(size: appState.sf(8), weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if todosExpanded {
                    ClaudeTodoList(items: todos)
                }
            }
            .padding(.horizontal, appState.sf(10))
            .padding(.vertical, appState.sf(6))
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: appState.sf(7)))
            .padding(.horizontal, appState.sf(10))
            .padding(.top, appState.sf(6))
        }
    }

    // MARK: Input card

    /// One bordered box holding everything that shapes the next message —
    /// context, text and session options — so it reads as a single control.
    private var inputCard: some View {
        let shape = RoundedRectangle(cornerRadius: appState.sf(8), style: .continuous)

        return VStack(alignment: .leading, spacing: 0) {
            contextBar
            inputField
            composerToolbar
        }
        .background(shape.fill(Color(nsColor: .textBackgroundColor)))
        .overlay(
            shape.strokeBorder(
                inputFocused ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.14),
                lineWidth: 1
            )
        )
        .padding(.horizontal, appState.sf(10))
        .padding(.top, appState.sf(6))
        .padding(.bottom, appState.sf(10))
    }

    // MARK: Queue

    @ViewBuilder
    private var queueBar: some View {
        if !appState.claudeQueuedMessages.isEmpty {
            VStack(alignment: .leading, spacing: appState.sf(3)) {
                HStack(spacing: appState.sf(6)) {
                    Image(systemName: "clock")
                        .font(.system(size: appState.sf(9)))
                    Text("\(appState.claudeQueuedMessages.count) message\(appState.claudeQueuedMessages.count == 1 ? "" : "s") queued")
                        .font(.system(size: appState.sf(10)))
                    Spacer()
                    Button("Clear") { appState.claudeQueuedMessages = [] }
                        .buttonStyle(.plain)
                        .font(.system(size: appState.sf(10)))
                        .foregroundStyle(Color.accentColor)
                }
                // Each queued message, removable before it's sent.
                ForEach(Array(appState.claudeQueuedMessages.enumerated()), id: \.offset) { index, message in
                    HStack(spacing: appState.sf(4)) {
                        Text(message).font(.system(size: appState.sf(10.5))).lineLimit(1).truncationMode(.tail)
                        Spacer()
                        Button {
                            if appState.claudeQueuedMessages.indices.contains(index) {
                                appState.claudeQueuedMessages.remove(at: index)
                            }
                        } label: { Image(systemName: "xmark").font(.system(size: appState.sf(8))) }
                        .buttonStyle(.plain)
                        .help("Remove from queue")
                    }
                    .padding(.leading, appState.sf(15))
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, appState.sf(10))
            .padding(.top, appState.sf(6))
        }
    }

    // MARK: Context chips

    @ViewBuilder
    private var contextBar: some View {
        let autoContext = appState.claudeAutoContext
        let hasChips = !appState.claudePendingContexts.isEmpty
            || !appState.claudePendingAttachments.isEmpty
            || autoContext != nil

        if hasChips {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: appState.sf(6)) {
                    if let autoContext {
                        AutoContextChip(ref: autoContext) { appState.dismissClaudeAutoContext() }
                    }

                    ForEach(appState.claudePendingContexts) { ref in
                        ContextChip(ref: ref) { appState.removeClaudeContext(ref.id) }
                    }

                    ForEach(appState.claudePendingAttachments) { attachment in
                        ClaudeAttachmentPill(attachment: attachment) {
                            appState.removeClaudeAttachment(attachment.id)
                        }
                    }
                }
                .padding(.horizontal, appState.sf(8))
            }
            .padding(.top, appState.sf(8))
        }
    }

    // MARK: Input

    private var inputField: some View {
        TextField(placeholder, text: $inputText, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: appState.sf(13)))
            .lineLimit(2...10)
            .focused($inputFocused)
            .onChange(of: inputText) { _, _ in
                selectedCompletionIndex = 0
                if mentionToken != nil { appState.refreshClaudeMentionIndex() }
                appState.refreshClaudeWordModel()
            }
            .onKeyPress(.upArrow) { moveCompletionSelection(-1) }
            .onKeyPress(.downArrow) { moveCompletionSelection(1) }
            .onKeyPress(.tab, phases: .down) { press in
                // ⇧⇥ cycles the permission mode (key binding layer).
                guard !press.modifiers.contains(.shift) else { return .ignored }
                if activeCompletion != nil { return acceptSelectedCompletion() }
                if let first = wordSuggestions.first, caretIsAtEnd { acceptWordSuggestion(first); return .handled }
                return acceptPromptSuggestion()
            }
            .onKeyPress(.return, phases: .down) { press in
                // "Use Ctrl/⌘+Enter to send": then Return breaks the line
                // and ⌘↩ / ⌃↩ sends, as in the extension.
                if appState.claudeUseCtrlEnterToSend {
                    if !press.modifiers.isDisjoint(with: [.command, .control]) {
                        return activeCompletion != nil ? acceptSelectedCompletion() : sendIfPossible()
                    }
                    if press.modifiers.isDisjoint(with: [.shift, .option]) {
                        if activeCompletion != nil { return acceptSelectedCompletion() }
                        NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                        return .handled
                    }
                    return .ignored
                }
                // Modified Return is left to the field so it can break lines.
                guard press.modifiers.isDisjoint(with: [.shift, .option, .command, .control]) else {
                    return .ignored
                }
                return handleReturn()
            }
            .onKeyPress(.escape) { handleEscape() }
            .padding(.horizontal, appState.sf(10))
            .padding(.top, appState.sf(9))
            .padding(.bottom, appState.sf(4))
    }

    private var placeholder: String {
        if let suggestion = shownPromptSuggestion { return suggestion }
        return appState.claudeIsStreaming ? "Queue another message…" : "Ask Claude to explain, fix or build something…"
    }

    /// The CLI's predicted next prompt, offered only in an empty composer
    /// while Claude is idle — as the extension does.
    private var shownPromptSuggestion: String? {
        guard !appState.claudeIsStreaming, inputText.isEmpty else { return nil }
        return appState.claudePromptSuggestion
    }

    /// The next words on offer: only while typing in the composer, with no
    /// `/` or `@` picker open.
    private var wordSuggestions: [ClaudeWordSuggestion] {
        guard inputFocused, activeCompletion == nil, !inputText.isEmpty else { return [] }
        return appState.claudeWordSuggestions(for: inputText)
    }

    private func acceptWordSuggestion(_ suggestion: ClaudeWordSuggestion) {
        inputText = suggestion.applied(to: inputText)
        inputFocused = true
    }

    /// Suggestions are for the end of the draft; with the caret elsewhere
    /// Tab is left alone. The focused composer's editor is the window's
    /// first responder.
    private var caretIsAtEnd: Bool {
        guard let editor = NSApp?.keyWindow?.firstResponder as? NSTextView else { return true }
        let selection = editor.selectedRange()
        return selection.length == 0 && selection.location == (editor.string as NSString).length
    }

    /// Tab in an empty composer takes the suggestion as the draft.
    private func acceptPromptSuggestion() -> KeyPress.Result {
        guard let suggestion = shownPromptSuggestion else { return .ignored }
        inputText = suggestion
        return .handled
    }

    /// Attach, permission mode and model live beside the text they apply to;
    /// Send is where the eye ends up after typing.
    private var composerToolbar: some View {
        HStack(spacing: appState.sf(4)) {
            commandMenuButton
            attachMenu
            permissionModeMenu
            modelMenu
            thinkingToggle

            Spacer(minLength: appState.sf(4))

            if !appState.claudeAgentTasks.isEmpty {
                ClaudeAgentPill()
            }
            if let usage = appState.claudeContextUsage {
                ContextUsageRing(usage: usage)
            }
            ClaudeMicButton()
            sendButton
        }
        .padding(.leading, appState.sf(4))
        .padding(.trailing, appState.sf(6))
        .padding(.bottom, appState.sf(6))
    }

    /// Opens the command menu, as typing "/" does.
    private var commandMenuButton: some View {
        Button {
            inputText = inputText.hasPrefix("/") ? "" : "/"
            inputFocused = true
        } label: {
            Text("/")
                .font(.system(size: appState.sf(12), weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: appState.sf(22), height: appState.sf(22))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show command menu (/)")
        .accessibilityLabel("Show command menu")
    }

    private var attachMenu: some View {
        Menu {
            Button("Attach files…") { presentAttachmentPicker() }
            Button("Paste image from clipboard") {
                if !appState.attachClaudeClipboardImage() {
                    appState.appendClaudeNotice("There's no image on the clipboard.", level: .info)
                }
            }
            if let ref = appState.focusedTabContextRef() {
                Button("Add \(ref.fileName)") { appState.addClaudeContext(ref) }
            }
        } label: {
            Image(systemName: "paperclip")
                .font(.system(size: appState.sf(11)))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: appState.sf(22), height: appState.sf(22))
        .help("Attach files or an image (⌘V pastes a screenshot or copied files; drag & drop works too)")
    }

    private var thinkingToggle: some View {
        let on = appState.claudeThinkingEnabled
        return Button {
            appState.setClaudeThinking(!on)
        } label: {
            Image(systemName: on ? "brain.fill" : "brain")
                .font(.system(size: appState.sf(10.5)))
                .foregroundStyle(on ? Color.accentColor : Color.secondary)
                .frame(width: appState.sf(22), height: appState.sf(22))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "Thinking on — click to turn off" : "Thinking off — click to turn on")
    }

    private var sendButton: some View {
        Button {
            if appState.claudeIsStreaming && inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                appState.interruptClaude()
            } else {
                submit()
            }
        } label: {
            Image(systemName: isStopButton ? "stop.fill" : "arrow.up")
                .font(.system(size: appState.sf(isStopButton ? 9 : 11), weight: .bold))
                .foregroundStyle(canSubmit || isStopButton ? Color.white : Color.secondary)
                .frame(width: appState.sf(24), height: appState.sf(24))
                .background(Circle().fill(sendButtonColor))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isStopButton && !canSubmit)
        .help(isStopButton ? "Stop (Esc or ⌘.)" : "Send (↩)")
    }

    private var isStopButton: Bool {
        appState.claudeIsStreaming && inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSubmit: Bool {
        !inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !appState.claudePendingContexts.isEmpty
            || !appState.claudePendingAttachments.isEmpty
    }

    private var sendButtonColor: Color {
        if isStopButton { return .red }
        return canSubmit ? .accentColor : Color.secondary.opacity(0.18)
    }

    // MARK: - Completions

    /// What the composer is currently offering, derived from the caret token.
    enum CompletionKind {
        /// The command menu: "/" then a filter, as in the extension.
        case menu([ClaudeMenuItem])
        case files([QuickOpenEntry], token: String)

        var count: Int {
            switch self {
            case .menu(let items):       return items.count
            case .files(let items, _):   return items.count
            }
        }
    }

    private var activeCompletion: CompletionKind? {
        // `/…` only counts while it is the whole message — the CLI treats a
        // slash command as the entire turn.
        if inputText.hasPrefix("/"), !inputText.contains(" ") {
            let matches = ClaudeCommandMenu.filter(appState.claudeCommandMenuItems, query: String(inputText.dropFirst()))
            return matches.isEmpty ? nil : .menu(matches)
        }

        guard let token = mentionToken else { return nil }
        let entries = matchingFiles(for: token)
        return entries.isEmpty ? nil : .files(entries, token: token)
    }

    /// The `@…` fragment the caret sits in, if any.
    private var mentionToken: String? {
        guard let at = inputText.lastIndex(of: "@") else { return nil }
        let after = inputText[inputText.index(after: at)...]
        guard !after.contains(" "), !after.contains("\n") else { return nil }
        // Only treat it as a mention at a word boundary.
        if at > inputText.startIndex {
            let before = inputText[inputText.index(before: at)]
            guard before == " " || before == "\n" else { return nil }
        }
        return String(after)
    }

    private func matchingFiles(for token: String) -> [QuickOpenEntry] {
        let index = appState.claudeMentionIndex.isEmpty ? appState.quickOpenIndex : appState.claudeMentionIndex
        return ClaudeMentionFileService.matches(index, query: token)
    }

    private func moveCompletionSelection(_ delta: Int) -> KeyPress.Result {
        guard let completion = activeCompletion, completion.count > 0 else { return .ignored }
        selectedCompletionIndex = (selectedCompletionIndex + delta + completion.count) % completion.count
        return .handled
    }

    private func acceptSelectedCompletion() -> KeyPress.Result {
        guard let completion = activeCompletion else { return .ignored }
        switch completion {
        case .menu(let items):
            guard items.indices.contains(selectedCompletionIndex) else { return .ignored }
            accept(.menuItem(items[selectedCompletionIndex]))
        case .files(let items, _):
            guard items.indices.contains(selectedCompletionIndex) else { return .ignored }
            accept(.file(items[selectedCompletionIndex]))
        }
        return .handled
    }

    /// Esc closes an open picker first, then stops a running turn — matching
    /// the Stop button's tooltip.
    private func handleEscape() -> KeyPress.Result {
        if activeCompletion != nil {
            inputText = ""
            return .handled
        }
        guard appState.claudeIsStreaming else { return .ignored }
        appState.interruptClaude()
        return .handled
    }

    private func sendIfPossible() -> KeyPress.Result {
        guard canSubmit else { return .ignored }
        submit()
        return .handled
    }

    private func handleReturn() -> KeyPress.Result {
        if activeCompletion != nil { return acceptSelectedCompletion() }
        guard canSubmit else { return .ignored }
        submit()
        return .handled
    }

    /// One accepted completion.
    enum CompletionChoice {
        case menuItem(ClaudeMenuItem)
        case file(QuickOpenEntry)
    }

    private func accept(_ choice: CompletionChoice) {
        switch choice {
        case .menuItem(let item):
            switch item.kind {
            case .command(let command):
                // Leave the trailing space so an argument hint can be typed
                // straight away; commands without arguments send as-is.
                inputText = command.argumentHint.isEmpty ? command.trigger : command.trigger + " "
            case .action(let action):
                // Switches keep the menu open, as in the extension.
                if item.isOn == nil { inputText = "" }
                perform(action)
            }

        case .file(let entry):
            appState.addClaudeContext(ClaudeContextRef(url: entry.file.url, lineRange: nil,
                                                       kind: entry.file.isDirectory ? .folder : .file))
            // Drop the `@token` — the chip now represents it.
            if let at = inputText.lastIndex(of: "@") {
                inputText = String(inputText[inputText.startIndex..<at])
            }
        }
        selectedCompletionIndex = 0
    }

    // MARK: - Actions

    /// A command-menu action: the app's own, or one needing this view.
    private func perform(_ action: ClaudeMenuAction) {
        guard !appState.performClaudeMenuAction(action) else { return }
        switch action {
        case .attachFile:         presentAttachmentPicker()
        case .mentionFile:        inputText = "@"; inputFocused = true
        case .switchModel:        modelMenuRequest += 1
        case .resumeConversation: appState.openClaudeSessionManager()
        case .generalConfig:      openSettings()
        default:                  break
        }
    }

    private func submit() {
        let text = inputText
        inputText = ""
        selectedCompletionIndex = 0
        appState.sendClaudeMessage(text)
    }

    private func presentAttachmentPicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.title = "Attach Files to Claude"
        panel.message = "Choose files to attach — images, video, documents or code."

        guard panel.runModal() == .OK else { return }
        appState.addClaudeAttachments(panel.urls)
    }
}

// MARK: - CompletionList

/// The `/command` and `@file` picker shown above the composer.
private struct CompletionList: View {
    @Environment(AppState.self) private var appState

    let completion: ClaudePanel.CompletionKind
    let selectedIndex: Int
    let onSelect: (ClaudePanel.CompletionChoice) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    switch completion {
                    case .menu(let items):
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index == 0 || items[index - 1].section != item.section {
                                sectionHeader(item.section.title)
                            }
                            menuRow(item, isSelected: index == selectedIndex)
                                .id(item.id)
                        }
                    case .files(let entries, _):
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            fileRow(entry, isSelected: index == selectedIndex)
                                .id(entry.id)
                        }
                    }
                }
            }
            .frame(maxHeight: appState.sf(260))
            .background(Color(nsColor: .controlBackgroundColor))
            .onChange(of: selectedIndex) { _, _ in
                guard let id = selectedId else { return }
                proxy.scrollTo(id, anchor: .center)
            }
        }
    }

    private var selectedId: String? {
        switch completion {
        case .menu(let items): return items.indices.contains(selectedIndex) ? items[selectedIndex].id : nil
        case .files(let items, _): return items.indices.contains(selectedIndex) ? items[selectedIndex].id : nil
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: appState.sf(9), weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, appState.sf(10))
            .padding(.top, appState.sf(6))
            .padding(.bottom, appState.sf(2))
    }

    private func menuRow(_ item: ClaudeMenuItem, isSelected: Bool) -> some View {
        Button {
            onSelect(.menuItem(item))
        } label: {
            HStack(spacing: appState.sf(8)) {
                Text(item.label)
                    .font(.system(size: appState.sf(11), design: isCommand(item) ? .monospaced : .default))
                    .foregroundStyle(.primary)
                    .layoutPriority(1)
                Text(item.detail)
                    .font(.system(size: appState.sf(10)))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let on = item.isOn {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: appState.sf(10)))
                        .foregroundStyle(on ? Color.accentColor : Color.secondary)
                        .accessibilityLabel(on ? "On" : "Off")
                }
            }
            .padding(.horizontal, appState.sf(10))
            .padding(.vertical, appState.sf(4))
            .contentShape(Rectangle())
            .background(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
        }
        .buttonStyle(.plain)
    }

    private func isCommand(_ item: ClaudeMenuItem) -> Bool {
        if case .command = item.kind { return true }
        return item.label.hasPrefix("/")
    }

    private func fileRow(_ entry: QuickOpenEntry, isSelected: Bool) -> some View {
        Button {
            onSelect(.file(entry))
        } label: {
            HStack(spacing: appState.sf(8)) {
                Image(systemName: entry.file.isDirectory ? "folder" : "doc")
                    .font(.system(size: appState.sf(10)))
                    .foregroundStyle(.secondary)
                Text(entry.file.isDirectory ? entry.name + "/" : entry.name)
                    .font(.system(size: appState.sf(11)))
                    .foregroundStyle(.primary)
                Text(entry.relativePath)
                    .font(.system(size: appState.sf(9.5)))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, appState.sf(10))
            .padding(.vertical, appState.sf(4))
            .contentShape(Rectangle())
            .background(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - UserTurnRow

private struct UserTurnRow: View {
    @Environment(AppState.self) private var appState

    let item: ClaudeTimelineItem
    let text: String
    let attachments: [ClaudeAttachment]
    let contexts: [ClaudeContextRef]

    @State private var isHovered = false
    @State private var menuOpen = false

    /// `.turnHeader.stickyHeader`: 14px above, 12 below, the panel's
    /// background fading out over its last 12px as rows scroll under it.
    var body: some View {
        let style = appState.claudeStyle
        VStack(alignment: .trailing, spacing: 0) {
            if appState.claudeShowMessageTimestamps, let date = item.timestamp {
                ClaudeMessageStamp(date: date)
                    .padding(.bottom, appState.sf(2))
            }
            bubble(style: style)
        }
        .padding(.top, appState.sf(14))
        .padding(.bottom, appState.sf(12))
        .background {
            GeometryReader { geometry in
                let fade = min(1, appState.sf(12) / max(geometry.size.height, 1))
                LinearGradient(stops: [.init(color: style.background, location: 0),
                                       .init(color: style.background, location: 1 - fade),
                                       .init(color: style.background.opacity(0), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .zIndex(menuOpen ? 3 : 2)
    }

    private var canUseCheckpoints: Bool {
        !appState.claudeIsStreaming && appState.claudeEventTask != nil
            && (item.messageUuid != nil || appState.claudeTimeline.first?.id == item.id)
    }

    // MARK: Bubble

    /// `.userMessage`: the input's colours, a 1px border, 6px corners.
    private func bubble(style: ClaudeStyle) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !contexts.isEmpty || !attachments.isEmpty {
                HStack(spacing: appState.sf(4)) {
                    ForEach(contexts) { ref in
                        tag(ref.label, icon: ref.kind == .selection ? "text.viewfinder" : "doc")
                    }
                    ForEach(attachments) { attachment in
                        ClaudeAttachmentPill(attachment: attachment)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, appState.sf(6))
            }

            if !text.isEmpty {
                // Native text like the replies, so one drag can select
                // from a prompt into the answer and on.
                ClaudeMessageTextView(
                    markdown: text,
                    style: ClaudeRichText.Style(fontSize: appState.sf(ClaudeStyle.fontSize), theme: appState.currentTheme,
                                                monoFamily: appState.editorFontFamily),
                    isPlain: true,
                    transcript: (appState.claudeTranscriptSelection, item.id)
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, appState.sf(4))
        .padding(.horizontal, appState.sf(6))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.inputBackground, in: RoundedRectangle(cornerRadius: appState.sf(6)))
        .overlay(RoundedRectangle(cornerRadius: appState.sf(6)).strokeBorder(style.inputBorder, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            if canUseCheckpoints { messageActions(style: style) }
        }
        .onHover { isHovered = $0 }
    }

    // MARK: Message actions

    /// The round "Message actions" button on the box's corner, and its menu.
    private func messageActions(style: ClaudeStyle) -> some View {
        ZStack(alignment: .topTrailing) {
            Button { menuOpen.toggle() } label: {
                ClaudeIconView(icon: .messageActions, size: appState.sf(12.6))
                    .foregroundStyle(style.secondaryForeground)
                    .frame(width: appState.sf(20), height: appState.sf(20))
                    .background(Circle().fill(style.secondaryBackground.opacity(1)).background(Circle().fill(style.background)))
                    .overlay(Circle().strokeBorder(style.secondaryForeground, lineWidth: 0.5))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(menuOpen ? 1 : isHovered ? 0.7 : 0)
            .help("Message actions")
            .accessibilityLabel("Message actions")

            if menuOpen {
                VStack(alignment: .leading, spacing: 0) {
                    option("Fork conversation from here") {
                        let itemId = item.id
                        Task { await appState.forkClaudeConversation(from: itemId, rewindingCode: false) }
                    }
                    if item.messageUuid != nil {
                        Rectangle().fill(style.border).frame(height: 1)
                        option("Rewind code to here") { confirmRewind(forks: false) }
                        Rectangle().fill(style.border).frame(height: 1)
                        option("Fork conversation and rewind code") { confirmRewind(forks: true) }
                    }
                }
                .frame(minWidth: appState.sf(200))
                .fixedSize()
                .background(style.background, in: RoundedRectangle(cornerRadius: appState.sf(8)))
                .overlay(RoundedRectangle(cornerRadius: appState.sf(8)).strokeBorder(style.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: appState.sf(8)))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
                .offset(y: appState.sf(24))
            }
        }
        .offset(x: appState.sf(10), y: -appState.sf(10))
    }

    private func option(_ title: String, perform: @escaping () -> Void) -> some View {
        ClaudeMenuOption(title: title) {
            menuOpen = false
            perform()
        }
    }

    /// The extension's rewind dialog: a dry run of what would change first.
    private func confirmRewind(forks: Bool) {
        appState.claudeRewindRequest = ClaudeRewindRequest(itemId: item.id, mode: forks ? .forkAndRewind : .rewindCode)
    }

    private func tag(_ label: String, icon: String) -> some View {
        HStack(spacing: appState.sf(3)) {
            Image(systemName: icon).font(.system(size: appState.sf(9)))
            Text(label).font(.system(size: appState.sf(ClaudeStyle.smallFontSize)))
        }
        .foregroundStyle(appState.claudeStyle.secondaryForeground)
        .padding(.horizontal, appState.sf(5))
        .padding(.vertical, appState.sf(2))
        .background(appState.claudeStyle.pillBackground, in: RoundedRectangle(cornerRadius: appState.sf(3)))
    }
}

// MARK: - ClaudeMenuOption

/// `.popupOption`: 13px grey text, 10/12 padding, the border colour on hover.
struct ClaudeMenuOption: View {
    @Environment(AppState.self) private var appState

    let title: String
    let perform: () -> Void

    @State private var isHovered = false

    var body: some View {
        let style = appState.claudeStyle
        Button(action: perform) {
            Text(title)
                .font(.system(size: appState.sf(ClaudeStyle.fontSize)))
                .foregroundStyle(style.secondaryForeground)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, appState.sf(10))
                .padding(.horizontal, appState.sf(12))
                .background(isHovered ? style.border : .clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - AssistantTextRow

/// Claude's prose as rendered markdown — also used for plans awaiting review.
struct AssistantTextRow: View {
    @Environment(AppState.self) private var appState

    let text: String
    let isStreaming: Bool
    var onSelectionChange: ((String) -> Void)? = nil
    /// The timeline item it shows, so a selection can run on into the
    /// messages around it.
    var transcriptId: String? = nil

    var body: some View {
        // One native text view per reply: it selects across paragraphs and
        // code, ⌘C copies, and every code block has a copy button.
        ClaudeMessageTextView(
            markdown: text,
            style: ClaudeRichText.Style(fontSize: appState.sf(ClaudeStyle.fontSize), theme: appState.currentTheme,
                                        monoFamily: appState.editorFontFamily),
            isStreaming: isStreaming,
            onSelectionChange: onSelectionChange,
            transcript: transcriptId.map { (appState.claudeTranscriptSelection, $0) }
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - ClaudeMarkdownBlock

/// The block-level markdown Claude's replies use: fenced code, headings
/// (ATX and setext), list items, tables, block quotes, rules and paragraphs.
enum ClaudeMarkdownBlock: Equatable {
    case paragraph(String)
    case heading(level: Int, text: String)
    case listItem(marker: String, text: String)
    case code(String)
    /// GFM table: header cells, alignments ("left", "center", "right" or
    /// nil), and body rows.
    case table(header: [String], alignments: [String?], rows: [[String]])
    case quote(String)
    case rule

    static func parse(_ text: String) -> [ClaudeMarkdownBlock] {
        var blocks: [ClaudeMarkdownBlock] = []
        var paragraph: [String] = []
        var quote: [String] = []
        var code: [String]? = nil
        let lines = text.components(separatedBy: "\n")

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(paragraph.joined(separator: "\n")))
            paragraph = []
        }
        func flushQuote() {
            guard !quote.isEmpty else { return }
            blocks.append(.quote(quote.joined(separator: "\n")))
            quote = []
        }

        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            index += 1

            if trimmed.hasPrefix("```") {
                if let open = code {
                    blocks.append(.code(open.joined(separator: "\n")))
                    code = nil
                } else {
                    flushParagraph()
                    flushQuote()
                    code = []
                }
                continue
            }
            if code != nil {
                code?.append(line)
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                var rest = trimmed.dropFirst()
                if rest.first == " " { rest = rest.dropFirst() }
                quote.append(String(rest))
                continue
            }
            flushQuote()

            if trimmed.isEmpty {
                flushParagraph()
            } else if !paragraph.isEmpty, let level = setextLevel(trimmed) {
                // A line of = or - under text makes it a heading.
                blocks.append(.heading(level: level, text: paragraph.joined(separator: " ")))
                paragraph = []
            } else if isRule(trimmed) {
                flushParagraph()
                blocks.append(.rule)
            } else if let heading = heading(trimmed) {
                flushParagraph()
                blocks.append(heading)
            } else if let item = listItem(line) {
                flushParagraph()
                blocks.append(item)
            } else if trimmed.contains("|"), index < lines.count,
                      let alignments = delimiterRow(lines[index]),
                      alignments.count == cells(trimmed).count {
                flushParagraph()
                index += 1
                var rows: [[String]] = []
                while index < lines.count {
                    let row = lines[index].trimmingCharacters(in: .whitespaces)
                    guard !row.isEmpty, row.contains("|") else { break }
                    var values = cells(row)
                    if values.count < alignments.count {
                        values += Array(repeating: "", count: alignments.count - values.count)
                    }
                    rows.append(Array(values.prefix(alignments.count)))
                    index += 1
                }
                blocks.append(.table(header: cells(trimmed), alignments: alignments, rows: rows))
            } else {
                paragraph.append(line)
            }
        }

        flushParagraph()
        flushQuote()
        // A fence still open mid-stream renders as code so far.
        if let open = code {
            blocks.append(.code(open.joined(separator: "\n")))
        }
        return blocks
    }

    private static func heading(_ line: String) -> ClaudeMarkdownBlock? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        return .heading(level: hashes, text: rest.trimmingCharacters(in: .whitespaces))
    }

    private static func setextLevel(_ line: String) -> Int? {
        if line.allSatisfy({ $0 == "=" }) { return 1 }
        if line.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    /// `---`, `***` or `___`, spaces allowed between.
    private static func isRule(_ line: String) -> Bool {
        let marks = line.filter { $0 != " " }
        guard marks.count >= 3, let first = marks.first, "-*_".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    /// `- x`, `* x`, `+ x` and `1. x`, keeping nesting as leading indent.
    private static func listItem(_ line: String) -> ClaudeMarkdownBlock? {
        let indentWidth = line.prefix { $0 == " " }.count
        let indent = String(repeating: "  ", count: indentWidth / 2)
        let trimmed = line.drop { $0 == " " }

        if let first = trimmed.first, "-*+".contains(first), trimmed.dropFirst().first == " " {
            return .listItem(marker: indent + "•", text: String(trimmed.dropFirst(2)))
        }

        let digits = trimmed.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 3 {
            let rest = trimmed.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") {
                return .listItem(marker: indent + digits + ".", text: String(rest.dropFirst(2)))
            }
        }
        return nil
    }

    /// A table row's cells, without the outer pipes; `\|` stays a pipe.
    static func cells(_ row: String) -> [String] {
        var body = row.trimmingCharacters(in: .whitespaces)
        if body.hasPrefix("|") { body.removeFirst() }
        if body.hasSuffix("|") && !body.hasSuffix("\\|") { body.removeLast() }
        var cells: [String] = []
        var current = ""
        var escaped = false
        var inCode = false
        for character in body {
            if escaped { current.append(character); escaped = false; continue }
            if character == "\\" { escaped = true; current.append(character); continue }
            if character == "`" { inCode.toggle() }
            if character == "|" && !inCode {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells.map { $0.replacingOccurrences(of: "\\|", with: "|") }
    }

    /// `| --- | :-: | --: |` → its alignments; nil when it isn't one.
    private static func delimiterRow(_ line: String) -> [String?]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-") else { return nil }
        var alignments: [String?] = []
        for cell in cells(trimmed) {
            let left = cell.hasPrefix(":"), right = cell.hasSuffix(":")
            let dashes = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            guard !dashes.isEmpty, dashes.allSatisfy({ $0 == "-" }) else { return nil }
            alignments.append(left && right ? "center" : right ? "right" : left ? "left" : nil)
        }
        return alignments
    }
}

// MARK: - PanelIconButton

/// Icon-only header/toolbar button with the same hover circle as the
/// picker triggers, so every control in the panel reads as clickable.
private struct PanelIconButton: View {
    @Environment(AppState.self) private var appState

    let systemImage: String
    let help: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: appState.sf(11)))
                .foregroundStyle(.secondary)
                .frame(width: appState.sf(22), height: appState.sf(22))
                .background(Circle().fill(Color.primary.opacity(isHovered ? 0.07 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
    }
}

// MARK: - ContextChip

private struct ContextChip: View {
    @Environment(AppState.self) private var appState

    let ref: ClaudeContextRef
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: appState.sf(4)) {
            Image(systemName: ref.kind == .selection ? "text.viewfinder" : "doc")
                .font(.system(size: appState.sf(9)))
            Text(ref.label)
                .font(.system(size: appState.sf(10)))
                .lineLimit(1)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: appState.sf(7), weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, appState.sf(6))
        .padding(.vertical, appState.sf(3))
        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: appState.sf(4)))
    }
}

// MARK: - AutoContextChip

/// The selection or open file the editor shares on its own — VS Code's
/// prompt-box indicator, with an X to leave it out of this message.
private struct AutoContextChip: View {
    @Environment(AppState.self) private var appState

    let ref: ClaudeContextRef
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: appState.sf(4)) {
            Image(systemName: ref.lineRange == nil ? "eye" : "text.viewfinder")
                .font(.system(size: appState.sf(9)))
            Text(label)
                .font(.system(size: appState.sf(10)))
                .lineLimit(1)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: appState.sf(7), weight: .bold))
            }
            .buttonStyle(.plain)
            .help("Don't share this with the next message")
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, appState.sf(6))
        .padding(.vertical, appState.sf(3))
        .overlay(
            RoundedRectangle(cornerRadius: appState.sf(4))
                .strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        )
        .help(ref.lineRange == nil
              ? "Claude sees which file is open"
              : "Claude sees the selected lines")
    }

    private var label: String {
        guard let lines = ref.lineRange else { return ref.fileName }
        let count = lines.upperBound - lines.lowerBound + 1
        return "\(ref.fileName) · \(count) line\(count == 1 ? "" : "s") selected"
    }
}

// MARK: - ContextUsageRing

/// How full the context window is, from the CLI's own accounting.
private struct ContextUsageRing: View {
    @Environment(AppState.self) private var appState

    let usage: ClaudeContextUsage

    var body: some View {
        HStack(spacing: appState.sf(3)) {
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.25), lineWidth: appState.sf(2))
                Circle()
                    .trim(from: 0, to: usage.fraction)
                    .stroke(tint, style: StrokeStyle(lineWidth: appState.sf(2), lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: appState.sf(11), height: appState.sf(11))
            Text("\(Int((usage.fraction * 100).rounded()))%")
                .font(.system(size: appState.sf(9.5)).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, appState.sf(4))
        .contentShape(Rectangle())
        .onTapGesture { appState.claudeInfoDialog = .context }
        .help(tooltip)
        .accessibilityLabel("Context \(Int((usage.fraction * 100).rounded())) percent used")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { appState.claudeInfoDialog = .context }
    }

    private var tint: Color {
        usage.fraction > 0.85 ? .red : usage.fraction > 0.65 ? .orange : .secondary
    }

    private var tooltip: String {
        let used = usage.categories.filter { $0.kind == "used" && $0.tokens > 0 }
            .sorted { $0.tokens > $1.tokens }
            .map { "\($0.name): \($0.tokens.formatted())" }
        return (["Context: \(usage.totalTokens.formatted()) of \(usage.maxTokens.formatted()) tokens"] + used
                + ["Click to see what fills it, or to compact now."])
            .joined(separator: "\n")
    }
}

// MARK: - AttachmentChip

