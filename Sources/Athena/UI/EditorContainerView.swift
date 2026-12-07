// EditorContainerView.swift
// Athena — central editor area: tab bar(s) + active editor(s) or welcome screen.
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - EditorContainerView

/// Renders one editor pane (single-pane, today's default) or two side-by-side
/// panes once `AppState.secondaryGroup` exists (plan.md item 22, "Split
/// Editor Right" — ⌘\). A single shared breadcrumb bar sits above whichever
/// layout is active, reflecting `AppState.focusedTab` (the pane last
/// interacted with) rather than a per-pane bar — the smallest architectural
/// footprint for a feature VS Code itself renders per-group, matching this
/// codebase's existing "smallest slice first" precedent (see plan.md item 18).
struct EditorContainerView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 0) {
            // Show debug toolbar whenever a session is active.
            if appState.debugState != .idle && appState.debugState != .stopped {
                DebugToolbarView()
            }

            if appState.focusedTab != nil {
                BreadcrumbBarView()
            }

            editorPanes
        }
        // Single source of truth for `documentSymbols`/breadcrumbs/Outline/Go
        // to Symbol — see `AppState.loadDocumentSymbols(for:)`'s doc comment
        // for why only ONE fetch site may exist once there are two panes.
        // Keyed on (focusedGroup, focusedTab.id) rather than just the tab id
        // so a focus change between panes with no tab switch still refetches.
        .task(id: DocumentSymbolsTaskKey(group: appState.focusedGroup, tabId: appState.focusedTab?.id)) {
            if let tab = appState.focusedTab {
                await appState.loadDocumentSymbols(for: tab)
            } else {
                appState.documentSymbols = []
            }
        }
    }

    @ViewBuilder
    private var editorPanes: some View {
        if appState.secondaryGroup != nil {
            SplitEditorPanesView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            EditorPaneView(side: .primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Identifies "which tab's document symbols should currently be loaded" —
/// see `EditorContainerView`'s centralized `.task(id:)` above.
private struct DocumentSymbolsTaskKey: Equatable {
    let group: EditorGroupSide
    let tabId: UUID?
}

// MARK: - SplitEditorPanesView

/// Two side-by-side editor panes with a basic draggable splitter between
/// them (plan.md item 22 point 3: "a simple fixed-ratio or basic-draggable-
/// width split is fine" — this isn't pixel-perfect resizable, just a
/// `GeometryReader`-driven width fraction of the available width).
private struct SplitEditorPanesView: View {
    @Environment(AppState.self) private var appState
    /// Primary pane's fraction of the total available width.
    @State private var splitFraction: CGFloat = 0.5

    private var handleWidth: CGFloat { appState.sf(4) }

    var body: some View {
        GeometryReader { geo in
            let totalWidth = max(1, geo.size.width - handleWidth)
            HStack(spacing: 0) {
                EditorPaneView(side: .primary)
                    .frame(width: totalWidth * splitFraction)
                    .clipped()
                SplitterHandleView(fraction: $splitFraction, totalWidth: totalWidth)
                EditorPaneView(side: .secondary)
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
        }
    }
}

/// A narrow draggable divider between the two editor panes. Reports the
/// primary pane's fraction of `totalWidth` (0–1: either pane may be
/// dragged down to nothing) back to the parent via `fraction`.
private struct SplitterHandleView: View {
    @Binding var fraction: CGFloat
    let totalWidth: CGFloat
    @Environment(AppState.self) private var appState
    @State private var isHovering = false
    @State private var dragStartFraction: CGFloat?

    var body: some View {
        Rectangle()
            .fill(isHovering ? Color.accentColor.opacity(0.6) : Color(nsColor: .separatorColor))
            .frame(width: appState.sf(4))
            // Widen the actual hit target beyond the thin visible line
            // (dragging a literal 4pt strip is fiddly) without affecting
            // layout — `.overlay` content isn't clipped to the base view.
            .overlay(
                Color.clear
                    .frame(width: appState.sf(10))
                    .contentShape(Rectangle())
            )
            .onHover { isHovering = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let base = dragStartFraction ?? fraction
                        dragStartFraction = base
                        guard totalWidth > 0 else { return }
                        let delta = value.translation.width / totalWidth
                        fraction = min(1, max(0, base + delta))
                    }
                    .onEnded { _ in dragStartFraction = nil }
            )
    }
}

// MARK: - EditorPaneView

/// One editor group's pane: its own tab bar + active tab's editor (or the
/// Welcome screen, primary only, when nothing is open). `side` is fixed at
/// construction, so a pane never has to ask "which side am I" — its own
/// tabs/active tab/cursor writes are always unambiguous even with a second
/// pane mounted simultaneously (plan.md item 22).
private struct EditorPaneView: View {
    let side: EditorGroupSide
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 0) {
            // Zen mode (plan.md item 28, "C8") hides the tab bar too — just
            // the editor content should remain.
            if !appState.isZenMode {
                TabBarView(side: side)
                Divider()
            }
            if let tab = appState.activeTab(in: side) {
                // Image tabs (plan.md item 26, "G1") bypass `CodeEditorView`
                // entirely — there's no text to edit, no diagnostics/blame/
                // LSP/minimap machinery applicable, just the file's bytes
                // rendered as a picture. Still a normal closable tab: only
                // the content area differs.
                if tab.language == .image {
                    ImagePreviewView(fileURL: tab.fileURL)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    CodeEditorView(tab: tabBinding(for: tab), side: side)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if side == .primary {
                WelcomeView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Unreachable in practice: `AppState.closeTab` collapses
                // `secondaryGroup` back to `nil` (removing this pane
                // entirely) in the same call that would otherwise leave it
                // empty. Kept as a harmless fallback rather than force-
                // unwrapping — an empty second pane, not the Welcome screen
                // (which reads as "open a workspace," the wrong invitation
                // for a second editor group).
                Color(nsColor: .textBackgroundColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// A binding to `side`'s active tab's content that round-trips writes
    /// through `AppState.updateTabContent` (which resolves the correct
    /// group from the tab's id) so the dirty flag is maintained correctly.
    private func tabBinding(for tab: TabModel) -> Binding<TabModel> {
        Binding {
            appState.activeTab(in: side) ?? tab
        } set: { updated in
            appState.updateTabContent(updated.id, content: updated.content)
        }
    }
}

// MARK: - CodeEditorView

/// Bridges an editor group's active-tab binding to the NSTextView-based
/// EditorView. `side` identifies which group this instance belongs to —
/// needed only for cursor-position writes (`AppState.setCursorPosition`,
/// which also updates `AppState.focusedGroup`) and to gate Find/Replace
/// (`isFocusedGroup`, see `EditorView`'s doc comment) so a still-mounted,
/// non-focused pane doesn't also react — everything else this view reads
/// (diagnostics, blame, git line changes, breakpoints, debug line) is keyed
/// by file URL, not by group, and "just works" unchanged for either pane.
struct CodeEditorView: View {
    @Binding var tab: TabModel
    var side: EditorGroupSide = .primary
    @Environment(AppState.self) private var appState

    @State private var scrollFraction:  Double = 0
    @State private var visibleFraction: Double = 0.2
    @State private var scrollProxy:     EditorScrollProxy? = nil
    @State private var findReplaceController: FindReplaceController? = nil

    private var blameInfo: [Int: BlameLine] {
        guard let url = tab.fileURL, !isLargeFile else { return [:] }
        return appState.blameCache[url.path] ?? [:]
    }

    /// Large-file mode: highlighting, minimap, blame and LSP sync are off.
    private var isLargeFile: Bool { appState.isLargeFile(tab) }

    /// Virtual end-of-line text: the stopped line's variable values while
    /// debugging, and "Send Request" links in .http / .rest files.
    private var lineAnnotations: [Int: VirtualAnnotation] {
        var out = appState.httpAnnotations(for: tab)
        if let path = tab.fileURL?.path, appState.debugCurrentFile?.path == path {
            for (line, text) in appState.breakpointCenter.inlineValues { out[line] = VirtualAnnotation(text: text) }
        }
        return out
    }

    private var fileBreakpoints: Set<Int> {
        guard let path = tab.fileURL?.path else { return [] }
        return appState.debugBreakpoints[path] ?? []
    }

    private var fileDiagnostics: [Diagnostic] {
        guard let url = tab.fileURL else { return [] }
        return appState.allDiagnostics(for: url)
    }

    private var fileGitLineChanges: [Int: GitLineChangeType] {
        guard let url = tab.fileURL else { return [:] }
        return appState.gitLineChanges[url] ?? [:]
    }

    /// Gates the editor's merge-conflict resolution UI (plan.md item 23,
    /// "D5") — `true` (trust the raw marker scan) for an unsaved/untitled
    /// buffer with no file URL to check git status against.
    private var fileIsConflictScanTrusted: Bool {
        guard let url = tab.fileURL else { return true }
        return appState.isConflictScanTrusted(for: url)
    }

    private var fileDebugLine: Int? {
        guard let path = tab.fileURL?.path,
              appState.debugCurrentFile?.path == path else { return nil }
        return appState.debugCurrentLine
    }

    /// Gates the hover chain's third tier (plan.md item 25, "F4") — a plain
    /// bool, not a closure, so `EditorView`/`Coordinator` can check it for
    /// free on every hover before deciding whether the DAP `evaluate`
    /// round-trip (`onRequestDebugHover` below) is even worth attempting.
    private var isDebuggerPaused: Bool {
        if case .paused = appState.debugState { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            if tab.externallyModified {
                ExternalChangeBanner(tab: tab)
            }
            if isLargeFile, !appState.largeFileBannerDismissed.contains(tab.id) {
                LargeFileBanner(tab: tab)
            }
            if tab.language == .markdown {
                markdownToolbar
            }
            if let edit = appState.inlineEdit, edit.tabId == tab.id {
                InlineEditBar(session: edit)
            }
            if tab.language == .markdown, tab.isMarkdownPreview {
                MarkdownPreviewView(markdown: tab.content)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                editorRow
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Source/Preview toggle for markdown tabs (plan.md item 26, "G2") —
    /// mirrors `GitPanelView.gitHeader`'s Changes/History toggle button
    /// exactly (icon swap + `.help` tooltip on a plain hover button, same
    /// row height/background), the closest existing precedent in this
    /// codebase for "one view, two mutually-exclusive render modes."
    private var markdownToolbar: some View {
        HStack(spacing: appState.sf(6)) {
            Text(tab.isMarkdownPreview ? "PREVIEW" : "SOURCE")
                .font(.system(size: appState.sf(10), weight: .semibold))
                .foregroundStyle(.secondary)
                .tracking(appState.sf(0.5))

            Spacer()

            Button {
                appState.toggleMarkdownPreview(tab.id)
            } label: {
                Image(systemName: tab.isMarkdownPreview ? "pencil" : "eye")
                    .font(.system(size: appState.sf(12)))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(tab.isMarkdownPreview ? "Show Source" : "Show Preview")
        }
        .padding(.horizontal, appState.sf(10))
        .padding(.vertical, appState.sf(4))
        .frame(height: appState.sf(26))
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
    }

    private var editorConfig: EditorConfigSettings { appState.editorConfig(for: tab.fileURL) }

    private var editorRow: some View {
        HStack(spacing: 0) {
            EditorView(
                content: $tab.content,
                language: tab.language,
                theme: appState.currentTheme,
                highlightingEnabled: !isLargeFile,
                indentGuides:     appState.editorIndentGuides,
                bracketPairColorization: appState.editorBracketPairColorization,
                stickyScroll:     appState.editorStickyScroll,
                foldedLines:      tab.foldedLines,
                onFoldedLinesChange: { lines in
                    appState.setFoldedLines(tabId: tab.id, in: side, lines: lines)
                },
                onRequestFoldingRanges: {
                    guard let fileURL = tab.fileURL else { return nil }
                    return await appState.lspManager.foldingRanges(fileURL: fileURL)
                },
                fontSize:         appState.editorFontSize,
                fontFamily:       appState.editorFontFamily,
                fontLigatures:    appState.editorFontLigatures,
                lineHeight:       appState.editorLineHeight,
                wordWrap:         appState.editorWordWrap,
                renderWhitespace: appState.editorRenderWhitespace,
                tabSize:          editorConfig.effectiveIndentWidth ?? appState.editorTabSize,
                insertSpaces:     editorConfig.indentStyleSpaces ?? appState.editorInsertSpaces,
                autoIndent:       appState.editorAutoIndent,
                detectIndentation: appState.editorDetectIndentation && !editorConfig.specifiesIndentation,
                blameInfo:        blameInfo,
                diagnostics:      fileDiagnostics,
                gitLineChanges:   fileGitLineChanges,                isConflictScanTrusted: fileIsConflictScanTrusted,
                fileURL:          tab.fileURL,
                tabId:            tab.id,
                overlayAppState:  appState,
                isFocusedGroup:   appState.focusedGroup == side,
                onCursorMove: { line, col in
                    appState.setCursorPosition(tabId: tab.id, in: side, line: line, column: col)
                },
                onSelectionChange: { range in
                    appState.setClaudeEditorSelection(
                        url: range == nil ? nil : tab.fileURL,
                        startLine: range?.lowerBound ?? 0,
                        endLine: range?.upperBound ?? 0
                    )
                },
                onContentChange: { newContent in
                    appState.updateTabContent(tab.id, content: newContent)
                },
                onScrollChange: { fraction, visible in
                    scrollFraction  = fraction
                    visibleFraction = visible
                },
                onImportClick: { importPath, fileURL in
                    guard let fileURL else { return }
                    Task { await appState.openImportedFile(importPath, from: fileURL) }
                },
                onRequestDefinition: { line, col in
                    guard let fileURL = tab.fileURL else { return nil }
                    return try? await appState.lspManager.definition(
                        fileURL: fileURL, line: line - 1, character: col - 1
                    )
                },
                onRequestSignatureHelp: { line, col, trigger in
                    guard let fileURL = tab.fileURL else { return nil }
                    return try? await appState.lspManager.signatureHelp(
                        fileURL: fileURL, line: line - 1, character: col - 1, triggerCharacter: trigger
                    )
                },
                onOpenDefinitionFile: { url in
                    await appState.openFile(url)
                },
                onRequestHover: { line, col in
                    guard let fileURL = tab.fileURL else { return nil }
                    if let text = await appState.packageJSONHover(fileURL: fileURL, content: tab.content, line: line) {
                        return text
                    }
                    return try? await appState.lspManager.hover(
                        fileURL: fileURL, line: line - 1, character: col - 1
                    )
                },
                onRequestDocumentHighlights: { line, col in
                    guard let fileURL = tab.fileURL else { return [] }
                    return await appState.lspManager.documentHighlights(
                        fileURL: fileURL, line: line - 1, character: col - 1
                    )
                },
                isDebugPaused: isDebuggerPaused,
                onRequestDebugHover: { expression in
                    guard case .paused = appState.debugState else { return nil }
                    return try? await appState.debugService.evaluate(
                        expression: expression, frameId: appState.selectedFrameId, context: "hover"
                    )
                },
                onFindReferences: { line, col in
                    guard let fileURL = tab.fileURL else { return }
                    await appState.findReferences(fileURL: fileURL, line: line - 1, character: col - 1)
                },
                onAskClaudeAboutProblems: { problems, request in
                    Task { await appState.askClaude(about: problems, request) }
                },
                onInlineEditRequest: { target in
                    appState.beginInlineEdit(tabId: tab.id, target: target)
                },
                onInlineEditApplied: { applied in
                    appState.inlineEditApplied(applied)
                },
                onRenameSymbol: { line, col, newName in
                    guard let fileURL = tab.fileURL else { return }
                    await appState.renameSymbol(
                        fileURL: fileURL, line: line - 1, character: col - 1, newName: newName
                    )
                },
                onRequestCodeActions: { start, end in
                    guard let fileURL = tab.fileURL else { return [] }
                    return await appState.codeActions(fileURL: fileURL, start: start, end: end)
                },
                onPerformCodeAction: { action, handledURL in
                    await appState.performCodeAction(action, skipping: handledURL)
                },
                pendingNavigationTarget: appState.pendingNavigationTarget,
                onNavigationConsumed: { appState.pendingNavigationTarget = nil },
                scrollProxy: $scrollProxy,
                findReplaceProxy: $findReplaceController,
                breakpoints: fileBreakpoints,
                debugLine:   fileDebugLine,
                onToggleBreakpoint: { line in
                    guard let path = tab.fileURL?.path else { return }
                    appState.toggleBreakpoint(filePath: path, line: line)
                },
                testMarks: isLargeFile ? [:] : appState.testGutterMarks(for: tab),
                onRunTest: { line in appState.runTest(at: line, in: tab) },
                breakpointStyles: tab.fileURL.map { appState.breakpointStyles(for: $0.path) } ?? [:],
                onBreakpointEdit: { line, kind in
                    guard let path = tab.fileURL?.path else { return }
                    appState.editBreakpoint(filePath: path, line: line, kind: kind)
                },
                lineAnnotations: lineAnnotations,
                onAnnotationClick: { line in
                    Task { await appState.sendHTTPRequest(inText: tab.content, atLine: line) }
                },
                onCompareConflict: { region in
                    guard let url = tab.fileURL else { return }
                    appState.openDiffViewer(forConflict: region, in: url)
                },
                onEscapeUnhandled: {
                    guard appState.isZenMode else { return false }
                    appState.isZenMode = false
                    return true
                },
                onRequestCompletion: { line, col, triggerCharacter in
                    // LSP completions (0-indexed internally)
                    let lspItems: [CompletionItem]
                    if let fileURL = tab.fileURL {
                        lspItems = (try? await appState.lspManager.complete(
                            fileURL: fileURL, line: line - 1, character: col - 1, triggerCharacter: triggerCharacter
                        )) ?? []
                    } else {
                        lspItems = []
                    }
                    // Drizzle ORM completions
                    let drizzleItems: [CompletionItem]
                    if let fileURL = tab.fileURL {
                        drizzleItems = await appState.drizzleService.complete(
                            text: tab.content, line: line, col: col, fileURL: fileURL
                        )
                    } else {
                        drizzleItems = []
                    }
                    // Merge: SQL schema, alias, Tailwind, Drizzle, then LSP; deduplicate by label
                    // SQL files: schema-aware table / column completions from the open DB connection.
                    let sqlItems: [CompletionItem]
                    if tab.fileURL?.pathExtension.lowercased() == "sql" {
                        sqlItems = await appState.sqlCompletions(text: tab.content, line: line, col: col)
                    } else {
                        sqlItems = []
                    }
                    let tailwindItems = appState.tailwindCompletions(content: tab.content, line: line, col: col)
                    let aliasItems = tab.fileURL.map {
                        appState.importAliasCompletions(content: tab.content, line: line, col: col, fileURL: $0)
                    } ?? []
                    var seen = Set<String>()
                    return (sqlItems + aliasItems + tailwindItems + drizzleItems + lspItems).filter { seen.insert($0.label).inserted }
                },
                onResolveCompletionDoc: { itemID in
                    guard let fileURL = tab.fileURL else { return nil }
                    let language = Language.detect(from: fileURL)
                    return try? await appState.lspManager.resolve(itemID: itemID, language: language)
                },
                onRequestGhostText: { query in
                    appState.inlineCompletionStream(query, tab: tab)
                },
                onGhostTextShown: { appState.recordGhostTextShown() },
                onGhostTextAccepted: { appState.recordGhostTextAccepted() },
                onRequestNextEdit: { query in
                    await appState.predictNextEdit(query, tab: tab)
                },
                isNextEditEnabled: appState.isNextEditPredictionActive,
                ghostTextDebounceMs: appState.ghostTextDebounceMs
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: tab.id) { await appState.loadBlame(for: tab) }
            .task(id: tab.id) { await appState.refreshGitLineChanges(for: tab) }
            .onReceive(NotificationCenter.default.publisher(for: .athenaGitHunkAction)) { note in
                // Several containers may be alive; only the focused tab's acts.
                guard appState.focusedTab?.id == tab.id, let fileURL = tab.fileURL,
                      let path = note.userInfo?["path"] as? String, path == fileURL.path,
                      let line = note.userInfo?["line"] as? Int,
                      let name = note.userInfo?["action"] as? String,
                      let action = GitHunkAction(notificationName: name) else { return }
                Task { await appState.applyGitHunk(action, fileURL: fileURL, line: line) }
            }
            .overlay(alignment: .topTrailing) {
                if let controller = findReplaceController, controller.isVisible {
                    FindReplaceBarView(controller: controller)
                        .padding(.top, appState.sf(8))
                        .padding(.trailing, appState.sf(16))
                }
            }
            .overlay(alignment: .top) {
                StickyScrollBarView(tab: tab, scrollFraction: scrollFraction, visibleFraction: visibleFraction)
            }

            if appState.editorMinimapEnabled, !isLargeFile {
                MinimapView(
                    content: tab.content,
                    language: tab.language,
                    theme: appState.currentTheme,
                    scrollFraction: scrollFraction,
                    visibleFraction: visibleFraction,
                    onJump: { fraction in
                        scrollProxy?.scrollTo(fraction: fraction)
                    }
                )
                .frame(width: appState.sf(100))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - BreadcrumbBarView

/// Thin bar above the editor showing the chain of symbols containing the
/// cursor's current line (e.g. "ClassName › methodName"), derived from
/// `AppState.breadcrumbPath` — itself computed from the same document-symbol
/// tree that feeds Go to Symbol (⇧⌘O) and the Outline panel, kept current by
/// the existing `onCursorMove`/`setCursorPosition` wiring in
/// `CodeEditorView.editorRow` (no extra plumbing needed — `breadcrumbPath`
/// recomputes whenever `focusedTab`'s `cursorLine` or `documentSymbols`
/// changes). Renders nothing when there's no path to show (no symbols loaded
/// yet, or the cursor sits outside every symbol's range). Reflects whichever
/// pane is FOCUSED (plan.md item 22), not necessarily the primary one.
/// Clicking a segment jumps to that symbol via the same `jumpTo` mechanism
/// every other cross-view navigation uses (`AppState.navigateTo`).
private struct BreadcrumbBarView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let path = appState.breadcrumbPath
        if !path.isEmpty {
            HStack(spacing: appState.sf(4)) {
                ForEach(Array(path.enumerated()), id: \.element.id) { index, symbol in
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: appState.sf(9)))
                            .foregroundStyle(.tertiary)
                    }
                    Button {
                        jump(to: symbol)
                    } label: {
                        HStack(spacing: appState.sf(3)) {
                            Image(systemName: symbol.iconName)
                                .font(.system(size: appState.sf(10)))
                            Text(symbol.name)
                                .font(.system(size: appState.sf(11)))
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(index == path.count - 1 ? Color.primary : Color.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, appState.sf(10))
            .frame(height: appState.sf(22))
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .controlBackgroundColor))
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    private func jump(to symbol: DocumentSymbol) {
        guard let fileURL = appState.focusedTab?.fileURL else { return }
        Task { await appState.navigateTo(DefinitionLocation(fileURL: fileURL, line: symbol.line, character: symbol.character)) }
    }
}

// MARK: - StickyScrollBarView

/// Thin strip pinned to the TOP of the editor's own viewport while scrolling
/// through a long nested function/class (plan.md item 28, "G3" — VS Code's
/// "sticky scroll") — one row per enclosing scope whose own opening line has
/// scrolled out of view. Unlike `BreadcrumbBarView` (cursor-position-driven,
/// a real layout row that pushes content down), this is scroll-position-
/// driven and rendered as an `.overlay(alignment: .top)` over the editor's
/// content in `CodeEditorView.editorRow` — it needs to float ON TOP of
/// whatever's scrolled beneath it, exactly like VS Code's own sticky rows
/// visually cover the lines they're standing in for.
///
/// Reuses the exact same `documentSymbols` tree and containment logic
/// (`breadcrumbSymbolPath`, via the pure `stickyScrollRows(in:topVisibleLine:maxLevels:)`)
/// backing the breadcrumbs bar/Outline/Go to Symbol above — just keyed on
/// the top-VISIBLE line (derived from `scrollFraction`/`visibleFraction`,
/// the same scroll-tracking state `MinimapView` already consumes, via the
/// pure `firstVisibleLine(lineCount:scrollFraction:visibleFraction:)`)
/// instead of the cursor's line.
///
/// `AppState.documentSymbols` only ever holds the FOCUSED tab's tree (see
/// `EditorContainerView`'s centralized fetch) — so, like the breadcrumbs
/// bar, this renders nothing for a non-focused split pane rather than
/// showing another file's (or stale) symbols.
private struct StickyScrollBarView: View {
    let tab: TabModel
    let scrollFraction: Double
    let visibleFraction: Double
    @Environment(AppState.self) private var appState

    private static let maxLevels = 4
    private var rowHeight: CGFloat { appState.sf(20) }

    private var rows: [DocumentSymbol] {
        guard tab.id == appState.focusedTab?.id, !tab.content.isEmpty else { return [] }
        let lineCount = tab.content.components(separatedBy: "\n").count
        let topLine = firstVisibleLine(
            lineCount: lineCount, scrollFraction: scrollFraction, visibleFraction: visibleFraction
        )
        return stickyScrollRows(in: appState.documentSymbols, topVisibleLine: topLine, maxLevels: Self.maxLevels)
    }

    var body: some View {
        let symbols = rows
        if !symbols.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(symbols.enumerated()), id: \.element.id) { index, symbol in
                    Button {
                        jump(to: symbol)
                    } label: {
                        HStack(spacing: appState.sf(4)) {
                            Image(systemName: symbol.iconName)
                                .font(.system(size: appState.sf(10)))
                            Text(symbol.name)
                                .font(.system(size: appState.sf(11)))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, appState.sf(10 + CGFloat(index) * 12))
                        .padding(.trailing, appState.sf(10))
                        .frame(height: rowHeight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.secondary)
                    .background(Color(nsColor: .controlBackgroundColor))
                }
            }
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    private func jump(to symbol: DocumentSymbol) {
        guard let fileURL = tab.fileURL else { return }
        Task { await appState.navigateTo(DefinitionLocation(fileURL: fileURL, line: symbol.line, character: symbol.character)) }
    }
}

// MARK: - ExternalChangeBanner

/// Shown above the editor when `tab`'s backing file changed on disk while the
/// tab had unsaved edits (see `AppState.handleExternalFileChange`) — the
/// silent-reload path can't run without discarding those edits, so this asks
/// the user instead.
private struct ExternalChangeBanner: View {
    let tab: TabModel
    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(spacing: appState.sf(10)) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
            Text("\(tab.title) changed on disk.")
                .font(.system(size: appState.sf(12)))
                .lineLimit(1)

            Spacer()

            Button("Keep My Changes") {
                appState.keepLocalChanges(tab.id)
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
            .font(.system(size: appState.sf(12)))

            Button("Reload") {
                Task { await appState.reloadTabFromDisk(tab.id) }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, appState.sf(10))
        .frame(height: appState.sf(32))
        .background(Color.orange.opacity(0.15))
        .overlay(alignment: .bottom) { Divider() }
    }
}

// MARK: - LargeFileBanner

/// Shown above an editor in large-file mode; dismissible, with an opt-in to
/// re-enable the disabled features for this tab.
private struct LargeFileBanner: View {
    let tab: TabModel
    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(spacing: appState.sf(10)) {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .foregroundColor(.orange)
            Text("\(tab.title) is large (over \(appState.largeFileThresholdKB) KB): syntax highlighting, minimap, blame and language server are off.")
                .font(.system(size: appState.sf(12)))
                .lineLimit(1)

            Spacer()

            Button("Enable Anyway") {
                appState.enableFeaturesForLargeFile(tab)
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
            .font(.system(size: appState.sf(12)))

            Button("Dismiss") {
                appState.dismissLargeFileBanner(tab.id)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, appState.sf(10))
        .frame(height: appState.sf(32))
        .background(Color.orange.opacity(0.15))
        .overlay(alignment: .bottom) { Divider() }
    }
}

// WelcomeView is defined in UI/WelcomeView.swift.
