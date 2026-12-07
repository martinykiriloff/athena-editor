// EditorView.swift
// Athena — NSViewRepresentable wrapping NSTextView for the code editor pane.
// Swift 6, strict concurrency.

import SwiftUI
import AppKit

// MARK: - EditorView

struct EditorView: NSViewRepresentable {

    // MARK: Bindings & callbacks

    @Binding var content: String
    var language: Language
    var theme: EditorTheme = .athenaDracula
    /// False in large-file mode (`LargeFilePolicy`): syntax highlighting is
    /// skipped so typing and scrolling stay responsive on huge files.
    var highlightingEnabled: Bool = true
    /// Indent guides, bracket-pair colours and sticky scroll (Settings →
    /// Editor). All are suppressed in large-file mode regardless.
    var indentGuides: Bool = true
    var bracketPairColorization: Bool = true
    var stickyScroll: Bool = true
    /// 0-based header lines of the regions to re-fold when this document is
    /// loaded, and the callback reporting later changes.
    var foldedLines: [Int] = []
    var onFoldedLinesChange: ([Int]) -> Void = { _ in }
    /// `textDocument/foldingRange` for this file; nil falls back to the
    /// editor's own brace/indentation ranges.
    var onRequestFoldingRanges: () async -> [FoldRange]? = { nil }
    var fontSize:       CGFloat = 14
    var fontFamily:     String  = "JetBrains Mono"
    var fontLigatures:  Bool    = true
    var lineHeight:     CGFloat = 1.5
    var wordWrap:       Bool    = false
    var renderWhitespace: Bool  = true
    var tabSize:        Int     = 4
    var insertSpaces:   Bool    = true
    var autoIndent:     Bool    = true
    /// Match the open file's own indentation instead of the global setting
    /// (Settings → Editor → Detect Indentation).
    var detectIndentation: Bool = true
    var blameInfo: [Int: BlameLine] = [:]
    /// Live LSP diagnostics for the file being edited (`AppState.diagnostics[fileURL]`),
    /// used to paint squiggle underlines and feed the gutter's error/warning
    /// dots and the hover tooltip's "show the diagnostic message" priority path.
    var diagnostics: [Diagnostic] = []
    /// Per-line git change classification for the file being edited
    /// (`AppState.gitLineChanges[fileURL]`), feeding the gutter's colored
    /// change bar (plan.md item 19, "D4").
    var gitLineChanges: [Int: GitLineChangeType] = [:]
    /// Whether `ConflictParser`'s raw marker-text scan should be trusted for
    /// this file (`AppState.isConflictScanTrusted(for:)`) — gates the
    /// merge-conflict resolution UI against a false positive on a file that
    /// merely *contains* the literal marker strings for an unrelated reason
    /// (plan.md item 23, "D5"). Defaults `true` so standalone editing with
    /// no workspace/git context still works off the scan alone.
    var isConflictScanTrusted: Bool = true
    /// The URL of the file being edited — used for import path resolution.
    var fileURL: URL? = nil
    /// The tab this editor shows: an accepted ⌘K edit is applied only by
    /// the editor of the tab it was made in.
    var tabId: UUID? = nil
    /// When set, drives LSP inlay hints, code lens, semantic tokens and linked editing.
    var overlayAppState: AppState? = nil
    /// True when this instance's editor GROUP is the one the user last
    /// interacted with — always `true` in single-pane/unsplit mode (plan.md
    /// item 22). Gates `.find`/`.findAndReplace` in `Coordinator.handle`,
    /// which deliberately bypass the `firstResponder` check every other
    /// editor command uses (so ⌘F can summon Find even when focus is
    /// elsewhere in the window) — without this, BOTH panes' Coordinators
    /// would receive the same `.athenaEditorCommand` notification and pop
    /// open their own find bar simultaneously once a split exists.
    var isFocusedGroup: Bool = true
    var onCursorMove: (Int, Int) -> Void = { _, _ in }
    /// Called with the 1-based line span of the current selection, or `nil`
    /// when the selection is an empty caret. Feeds the Claude panel's
    /// "add selection as context" affordance.
    var onSelectionChange: (ClosedRange<Int>?) -> Void = { _ in }
    var onContentChange: (String) -> Void = { _ in }
    /// Called whenever the scroll position changes. (fraction 0‥1, visible ratio 0‥1)
    var onScrollChange: (Double, Double) -> Void = { _, _ in }
    /// Called when the user clicks on a quoted import path string.
    /// First argument is the raw path (e.g. `"./configs"`), second is the current file URL.
    var onImportClick: (String, URL?) -> Void = { _, _ in }
    /// Requests `textDocument/definition` for the given 1-based line/column —
    /// the Cmd+Click fallback used when the click isn't on a recognized
    /// import path. Returns `nil` when there's no server running or result.
    var onRequestDefinition: (Int, Int) async -> DefinitionLocation? = { _, _ in nil }
    /// Parameter hints for the call at a 1-based line/column. The third
    /// argument is the character that triggered the request ("(" or ","),
    /// or nil when the caret moved into a call on its own.
    var onRequestSignatureHelp: (Int, Int, String?) async -> SignatureHelp? = { _, _, _ in nil }
    /// Opens `url` in the editor (e.g. the target of a cross-file "Go to
    /// Definition" jump) so this view's `fileURL`/`content` bindings update.
    var onOpenDefinitionFile: (URL) async -> Void = { _ in }
    /// Requests LSP hover text (markdown/plaintext, already flattened to a
    /// plain string) for the given 1-based line/column.
    var onRequestHover: (Int, Int) async -> String? = { _, _ in nil }
    /// LSP `documentHighlight` ranges (0-based line/character) for the symbol
    /// at a 1-based line/column.
    var onRequestDocumentHighlights: (Int, Int) async -> [DocumentHighlight] = { _, _ in [] }
    /// True while the debugger is paused (`AppState.debugState` is
    /// `.paused`) — a plain value, not a closure, so checking it is free
    /// (mirrors `breakpoints`/`debugLine` below). Gates the hover chain's
    /// third tier (plan.md item 25, "F4"): only when this is `true` does
    /// hovering a plain identifier attempt a DAP `evaluate` round-trip
    /// instead of falling straight through to LSP hover.
    var isDebugPaused: Bool = false
    /// Requests a live debug-expression evaluation of `expression` (the
    /// identifier text under the cursor) against the selected stack frame,
    /// DAP `context: "hover"` — the standard convention for this exact
    /// use case, distinct from watch expressions' `"watch"` and the debug
    /// console's `"repl"` (plan.md item 24). Returns `nil` when evaluation
    /// fails (out of scope, evaluation error) or no debug session is
    /// active, which falls the hover chain through to LSP hover rather than
    /// showing an error tooltip that could be mistaken for a real value.
    var onRequestDebugHover: (String) async -> DAPEvaluateResult? = { _ in nil }
    /// Requests `textDocument/references` for the given 1-based line/column
    /// (⌥⇧F12, "Find All References") and hands the results off to
    /// `AppState` to populate the References panel.
    var onFindReferences: (Int, Int) async -> Void = { _, _ in }
    /// "Fix / Explain with Claude" from the ⌘. menu: the problems on the
    /// caret's line.
    var onAskClaudeAboutProblems: ([Diagnostic], ProblemRequest) -> Void = { _, _ in }
    /// ⌘K in this editor: the selection (or caret) to edit with Claude.
    var onInlineEditRequest: (InlineEditTarget) -> Void = { _ in }
    /// Whether an accepted ⌘K edit could be applied.
    var onInlineEditApplied: (Bool) -> Void = { _ in }
    /// Requests `textDocument/rename` for the given 1-based line/column,
    /// renaming the symbol there to `newName` (F2, "Rename Symbol"), and
    /// applies the resulting workspace edit.
    var onRenameSymbol: (Int, Int, String) async -> Void = { _, _, _ in }
    /// Requests LSP code actions for the 1-based selection start and end
    /// (⌘., "Quick Fix").
    var onRequestCodeActions: ((line: Int, column: Int), (line: Int, column: Int)) async -> [CodeAction] = { _, _ in [] }
    /// Runs a chosen code action. The URL, when set, is this file, whose
    /// edits the coordinator already applied through the text view.
    var onPerformCodeAction: (CodeAction, URL?) async -> Void = { _, _ in }
    /// A pending cross-view "jump to this location" request set by `AppState`
    /// (e.g. a References panel row click) — consumed once this file's
    /// content is the target's, then cleared via `onNavigationConsumed`.
    var pendingNavigationTarget: NavigationRequest? = nil
    /// Clears `pendingNavigationTarget` on `AppState` once consumed.
    var onNavigationConsumed: () -> Void = {}
    /// Set by the representable so external callers can scroll the editor.
    var scrollProxy: Binding<EditorScrollProxy?>? = nil
    /// Set by the representable so the SwiftUI find/replace bar can drive
    /// (and observe match state from) this editor's text view.
    var findReplaceProxy: Binding<FindReplaceController?>? = nil
    /// Breakpoints for the current file (1-based line numbers).
    var breakpoints: Set<Int> = []
    /// Current debug line to highlight (1-based, nil when not debugging).
    var debugLine: Int? = nil
    /// Called when the user clicks in the gutter to toggle a breakpoint.
    var onToggleBreakpoint: (Int) -> Void = { _ in }
    /// Test/suite declaration lines -> state, and the gutter run-icon click.
    var testMarks: [Int: TestStatus] = [:]
    var onRunTest: (Int) -> Void = { _ in }
    /// Per-line glyph style (conditional / logpoint / disabled) for the gutter.
    var breakpointStyles: [Int: BreakpointGlyphStyle] = [:]
    /// Gutter right-click menu actions on a breakpoint line.
    var onBreakpointEdit: (Int, BreakpointEditKind) -> Void = { _, _ in }
    /// Virtual end-of-line text (inline debug values, "Send Request" link),
    /// drawn by `AthenaLayoutManager` without touching the text storage.
    var lineAnnotations: [Int: VirtualAnnotation] = [:]
    /// Fired with the 1-based line when an action annotation is clicked.
    var onAnnotationClick: (Int) -> Void = { _ in }
    /// Opens the diff viewer comparing one conflict region's "ours" vs
    /// "theirs" content — the gutter menu's "Compare" action (plan.md item
    /// 23, "D5").
    var onCompareConflict: (ConflictRegion) -> Void = { _ in }
    /// Called when Escape reaches the bottom of the in-editor priority chain
    /// (`Coordinator.handleKeyDown` case 53) with nothing left to dismiss —
    /// popup/ghost-text/find-bar/multi-cursor/snippet were all already given
    /// their chance and passed. Zen mode's "Escape exits" (plan.md item 28,
    /// "C8") hooks in here, deliberately LAST in that chain, so it never
    /// steals Escape from any of those higher-priority in-editor dismissals.
    /// Return `true` to consume the event (this call exited Zen mode),
    /// `false` to let it fall through to `super.keyDown` unchanged — same
    /// return convention as every other entry in the chain.
    var onEscapeUnhandled: () -> Bool = { false }

    /// Returns merged completion items (LSP + Drizzle) for the given 1-based
    /// line/col; `String?` is the trigger character (e.g. "." right before
    /// the cursor) or nil for a plain invoked completion.
    var onRequestCompletion: (Int, Int, String?) async -> [CompletionItem] = { _, _, _ in [] }
    /// Resolves documentation for one completion item (by id) via
    /// `completionItem/resolve`. Returns nil when there's nothing more to add.
    var onResolveCompletionDoc: (UUID) async -> String? = { _ in nil }
    /// Streams an AI ghost-text suggestion for the text around the caret.
    /// Finishing the stream ends the request; cancelling the consuming task
    /// cancels it.
    var onRequestGhostText: @MainActor (InlineCompletionQuery) -> AsyncStream<InlineCompletionEvent> = { _ in
        AsyncStream { $0.finish() }
    }
    /// Session counters for Settings (suggestions shown / accepted).
    var onGhostTextShown: () -> Void = {}
    var onGhostTextAccepted: () -> Void = {}
    /// Asks for the edit the user will most likely make next (Claude only).
    var onRequestNextEdit: @MainActor (NextEditQuery) async -> NextEditCandidate? = { _ in nil }
    /// Whether next-edit prediction is on (Settings → AI, Claude provider).
    var isNextEditEnabled: Bool = false
    /// User-tunable delay (Settings → AI) before a ghost-text request fires
    /// after the last keystroke — mirrors the completion popup's fixed 150ms
    /// debounce just below, but configurable since local-LLM latency varies
    /// far more than an LSP server's.
    var ghostTextDebounceMs: Int = 700

    // MARK: NSViewRepresentable

    func makeNSView(context: Context) -> NSScrollView {
        // Build the scrollable-text-view stack manually so we can use our
        // AthenaTextView subclass (which overrides mouseDown for Cmd+Click).
        let textStorage  = NSTextStorage()
        let layoutMgr    = NSLayoutManager()
        textStorage.addLayoutManager(layoutMgr)
        let inf = CGFloat.greatestFiniteMagnitude
        let container = NSTextContainer(size: NSSize(width: 0, height: inf))
        container.widthTracksTextView = true
        layoutMgr.addTextContainer(container)

        let textView = AthenaTextView(frame: .zero, textContainer: container)
        textView.minSize                  = NSSize(width: 0, height: 0)
        textView.maxSize                  = NSSize(width: inf, height: inf)
        textView.isVerticallyResizable    = true
        textView.isHorizontallyResizable  = false
        textView.autoresizingMask         = NSView.AutoresizingMask.width

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller   = true
        scrollView.hasHorizontalScroller = false
        scrollView.autoresizingMask      = [NSView.AutoresizingMask.width, NSView.AutoresizingMask.height]
        scrollView.documentView          = textView

        // Install breakpoint / line-number gutter.
        let gutter = GutterView(scrollView: scrollView, orientation: .verticalRuler)
        gutter.clientView = textView
        gutter.breakpoints = breakpoints
        gutter.debugLine   = debugLine
        gutter.diagnostics = Self.gutterDiagnosticSeverities(from: diagnostics)
        gutter.gitLineChanges = gitLineChanges
        gutter.theme = theme
        gutter.fontSize = fontSize
        scrollView.verticalRulerView = gutter
        scrollView.hasVerticalRuler  = true
        scrollView.rulersVisible     = true
        context.coordinator.gutterView = gutter
        let coordinator = context.coordinator
        gutter.onToggleBreakpoint = { [weak coordinator] line in
            coordinator?.parent.onToggleBreakpoint(line)
        }
        gutter.onGitHunkAction = { [weak coordinator] line, action in
            guard let path = coordinator?.parent.fileURL?.path else { return }
            NotificationCenter.default.post(name: .athenaGitHunkAction, object: nil, userInfo: [
                "path": path, "line": line, "action": action.notificationName
            ])
        }
        gutter.testMarks = testMarks
        gutter.onRunTest = { [weak coordinator] line in coordinator?.parent.onRunTest(line) }
        gutter.breakpointStyles = breakpointStyles
        gutter.onBreakpointEdit = { [weak coordinator] line, kind in
            coordinator?.parent.onBreakpointEdit(line, kind)
        }
        (textView.layoutManager as? AthenaLayoutManager)?.setVirtualAnnotations(lineAnnotations)
        textView.onAnnotationClick = { [weak coordinator] line in
            coordinator?.parent.onAnnotationClick(line)
        }
        gutter.onConflictResolve = { [weak coordinator] region, choice in
            coordinator?.resolveConflict(region, choice: choice)
        }
        gutter.onConflictCompare = { [weak coordinator] region in
            coordinator?.parent.onCompareConflict(region)
        }
        gutter.installObservers(textView: textView)
        gutter.onToggleFold = { [weak coordinator] line in coordinator?.decorations.toggleFold(atGutterLine: line) }

        configureTextView(textView, coordinator: context.coordinator)

        textView.string = content
        let deco = context.coordinator.decorations
        deco.textView = textView
        deco.scrollView = scrollView
        deco.gutter = gutter
        deco.requestServerFoldRanges = { [weak coordinator] in await coordinator?.parent.onRequestFoldingRanges() }
        deco.onFoldedLinesChange = { [weak coordinator] lines in coordinator?.parent.onFoldedLinesChange(lines) }
        textView.onFoldChipClick = { [weak deco] range in deco?.unfoldChip(range) }
        deco.configure(enabled: highlightingEnabled, indentGuides: indentGuides, bracketColors: bracketPairColorization,
                       stickyScroll: stickyScroll, language: language, tabSize: tabSize, theme: theme)
        deco.documentReplaced(foldedLines: foldedLines)
        context.coordinator.refreshDetectedIndentation(from: content)
        context.coordinator.applyHighlighting(to: textView)
        context.coordinator.currentDiagnostics = diagnostics
        context.coordinator.updateDiagnosticHighlights(in: textView)
        context.coordinator.currentGitLineChanges = gitLineChanges
        context.coordinator.currentConflictScanTrusted = isConflictScanTrusted
        context.coordinator.updateConflictHighlights(in: textView)

        // Inline blame annotation label.
        let blameLabel = NSTextField(labelWithString: "")
        blameLabel.isEditable     = false
        blameLabel.isBordered     = false
        blameLabel.drawsBackground = false
        blameLabel.isSelectable   = false
        blameLabel.alphaValue     = 0
        textView.addSubview(blameLabel)
        context.coordinator.blameAnnotationLabel = blameLabel

        // AI ghost text overlay — positioned after cursor, scrolls with content.
        let ghostLabel = NSTextField(labelWithString: "")
        ghostLabel.isEditable      = false
        ghostLabel.isBordered      = false
        ghostLabel.drawsBackground = false
        ghostLabel.isSelectable    = false
        ghostLabel.alphaValue      = 0
        textView.addSubview(ghostLabel)
        context.coordinator.ghostController.install(label: ghostLabel)
        let driver = context.coordinator.inlineDriver
        driver.textView = textView
        driver.debounceMs = ghostTextDebounceMs
        driver.requestStream = { [weak coord = context.coordinator] query in
            coord?.parent.onRequestGhostText(query) ?? AsyncStream { $0.finish() }
        }
        driver.isPopupVisible = { [weak coord = context.coordinator] in
            coord?.completionController.isVisible ?? false
        }
        driver.onShown = { [weak coord = context.coordinator] in coord?.parent.onGhostTextShown() }
        driver.onAccepted = { [weak coord = context.coordinator] in coord?.parent.onGhostTextAccepted() }
        let nextEdit = context.coordinator.nextEditDriver
        nextEdit.textView = textView
        nextEdit.isEnabled = { [weak coord = context.coordinator] in coord?.parent.isNextEditEnabled ?? false }
        nextEdit.isGhostVisible = { [weak coord = context.coordinator] in coord?.ghostController.hasSuggestion ?? false }
        nextEdit.requestCandidate = { [weak coord = context.coordinator] query in
            await coord?.parent.onRequestNextEdit(query)
        }

        // Expose scroll view via proxy so the minimap can drive scrolling.
        let proxy = EditorScrollProxy()
        proxy.scrollView = scrollView
        scrollProxy?.wrappedValue = proxy
        context.coordinator.scrollProxy = proxy

        // Observe live scroll notifications to feed the minimap.
        context.coordinator.installScrollObserver(on: scrollView)

        // Expose the find/replace controller via proxy so the SwiftUI find
        // bar can drive this editor's text view, mirroring `scrollProxy` above.
        let findController = FindReplaceController()
        findController.textView = textView
        findReplaceProxy?.wrappedValue = findController
        // Writing @State while SwiftUI is still creating this view can be
        // dropped, leaving the bar overlay with no controller to observe
        // (⌘F then "does nothing"). Re-publish once the update has finished.
        if let proxy = findReplaceProxy {
            Task { @MainActor in
                if proxy.wrappedValue !== findController { proxy.wrappedValue = findController }
            }
        }
        context.coordinator.findReplaceController = findController

        // Let the keybinding system reach this editor (find, comment, indent…).
        context.coordinator.textView = textView
        context.coordinator.installCommandObserver()

        // Wire Cmd+Click: import paths resolve locally (fast, no round-trip);
        // anything else falls through to an LSP "Go to Definition" lookup.
        let coord = context.coordinator
        textView.onCmdClick = { [weak coord, weak textView] (charIdx: Int) in
            guard let coord, let tv = textView else { return }
            if let path = coord.importPath(from: tv.string, at: charIdx) {
                coord.parent.onImportClick(path, coord.parent.fileURL)
                return
            }
            coord.requestDefinition(at: charIdx)
        }

        // Option+Click adds an empty caret at the click point (multi-cursor).
        // Cmd+Click is already Go to Definition/import-nav (above), so this
        // deviates from VS Code's own Cmd+Click-for-multi-cursor convention
        // to avoid colliding with it — see plan.md item 11.
        textView.onOptionClick = { [weak coord, weak textView] (charIdx: Int) in
            guard let coord, let tv = textView else { return }
            coord.addCursor(at: charIdx, in: tv)
        }

        // Option+Shift+drag: box (column) selection.
        textView.onColumnDrag = { [weak coord, weak textView] (anchor: Int, head: Int) in
            guard let coord, let tv = textView else { return }
            coord.columnDrag(anchor: anchor, head: head, in: tv)
        }

        // Switch to the pointing-hand cursor while Cmd-hovering a clickable target.
        textView.isClickableTarget = { [weak coord, weak textView] (charIdx: Int) in
            guard let coord, let tv = textView else { return false }
            return coord.isCmdClickable(in: tv.string, at: charIdx)
        }

        // Hover tooltip: after a dwell (and only when Cmd isn't held), show
        // LSP hover info near the mouse; cancel/dismiss on move-away.
        textView.onHoverMove = { [weak coord] charIdx in
            coord?.scheduleHover(at: charIdx)
        }
        textView.onHoverExit = { [weak coord] in
            coord?.cancelHover()
        }

        // Wire key interception for completion popup and ghost text accept.
        textView.onKeyDown = { [weak coord] event in
            coord?.handleKeyDown(event) ?? false
        }

        // Wire bracket/quote auto-close, type-through, and wrap-selection.
        textView.onInsertText = { [weak coord] str in
            coord?.handleInsertText(str) ?? false
        }

        // Dismiss popup, ghost text, and hover tooltip on any click so they
        // don't block Cmd+Click.
        textView.onMouseDown = { [weak coord] in
            coord?.completionController.dismiss()
            coord?.inlineDriver.mouseDown()
            coord?.cancelHover()
        }

        if let overlayAppState {
            coord.lspOverlay = LSPOverlayController(
                textView: textView, appState: overlayAppState,
                fileURL: { [weak coord] in coord?.parent.fileURL },
                theme: { [weak coord] in coord?.parent.theme ?? .athenaDracula })
        }

        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? NSTextView else { return }

        // AppKit clears `rulersVisible` again after `makeNSView` sets it —
        // measured at runtime as `rulersVisible=false` with the ruler laid
        // out at zero size — which is why the editor had no line numbers and
        // no breakpoint column to click. Re-asserting it here, once the view
        // is in a window, is what actually makes the gutter appear.
        if !nsView.rulersVisible {
            nsView.hasVerticalRuler = true
            nsView.rulersVisible = true
            nsView.tile()
        }

        let coord = context.coordinator
        coord.parent = self          // keep fileURL and callbacks fresh on every render
        coord.inlineDriver.debounceMs = ghostTextDebounceMs
        (textView.layoutManager as? AthenaLayoutManager)?.tailwindSwatches = TailwindSupport.supportsSwatches(fileURL: fileURL)
        coord.currentTabSize      = tabSize
        coord.currentInsertSpaces = insertSpaces
        coord.currentDetectIndentation = detectIndentation
        coord.currentAutoIndent   = autoIndent
        let themeChanged = coord.currentTheme != theme
        let langChanged  = coord.currentLanguage != language
        let fontChanged  = coord.currentFontSize != fontSize
                        || coord.currentFontFamily != fontFamily
                        || coord.currentFontLigatures != fontLigatures
                        || coord.currentLineHeight != lineHeight
        let wrapChanged  = coord.currentWordWrap != wordWrap
        let wsChanged    = coord.currentRenderWhitespace != renderWhitespace
        let conflictTrustChanged = coord.currentConflictScanTrusted != isConflictScanTrusted
        coord.currentConflictScanTrusted = isConflictScanTrusted
        let highlightingToggled = coord.currentHighlightingEnabled != highlightingEnabled
        coord.currentHighlightingEnabled = highlightingEnabled

        if themeChanged {
            coord.currentTheme = theme
            applyTheme(theme, to: textView)
            if let gutter = coord.gutterView {
                gutter.theme = theme
                gutter.needsDisplay = true
            }
        }

        if fontChanged {
            coord.currentFontSize      = fontSize
            coord.currentFontFamily    = fontFamily
            coord.currentFontLigatures = fontLigatures
            coord.currentLineHeight    = lineHeight
            coord.gutterView?.fontSize = fontSize
        }

        if themeChanged || langChanged || fontChanged {
            coord.currentLanguage = language
            coord.highlighter = SyntaxHighlighter(
                language: language, theme: theme,
                fontSize: fontSize, fontFamily: fontFamily,
                fontLigatures: fontLigatures, lineHeight: lineHeight
            )
        }

        if wrapChanged {
            coord.currentWordWrap = wordWrap
            applyWordWrap(wordWrap, to: textView)
        }

        if wsChanged {
            coord.currentRenderWhitespace = renderWhitespace
            if let lm = textView.layoutManager as? AthenaLayoutManager {
                lm.showWhitespace = renderWhitespace
                textView.layoutManager?.invalidateDisplay(forCharacterRange:
                    NSRange(location: 0, length: (textView.string as NSString).length))
            }
        }

        coord.decorations.configure(enabled: highlightingEnabled, indentGuides: indentGuides,
                                    bracketColors: bracketPairColorization, stickyScroll: stickyScroll,
                                    language: language, tabSize: tabSize, theme: theme)

        if textView.string != content {
            textView.string = content
            coord.decorations.documentReplaced(foldedLines: foldedLines)
            // A different document (tab switch, reload, revert) has its own
            // indentation; re-read it here rather than per keystroke.
            coord.refreshDetectedIndentation(from: content)
            coord.applyHighlighting(to: textView)
            coord.consumePendingDefinitionScroll()
            coord.cancelActiveSnippet()
            coord.updateConflictHighlights(in: textView)
        } else if themeChanged || fontChanged || highlightingToggled {
            coord.applyHighlighting(to: textView)
            coord.updateConflictHighlights(in: textView)   // tint colors are theme-derived
        } else if conflictTrustChanged {
            coord.updateConflictHighlights(in: textView)
        }

        // A "Find All References" panel click (or other cross-view jump)
        // targeting this file — consume it once the content above matches.
        coord.consumePendingNavigation(
            pendingNavigationTarget, currentFileURL: fileURL, onConsumed: onNavigationConsumed
        )

        if coord.currentBlameInfo != blameInfo {
            coord.currentBlameInfo = blameInfo
            coord.updateBlameLabel(in: textView, fontSize: fontSize, fontFamily: fontFamily, theme: theme)
        }

        // Sync gutter breakpoints / debug line.
        if let gutter = coord.gutterView {
            if gutter.testMarks != testMarks {
                gutter.testMarks = testMarks
                gutter.needsDisplay = true
            }
            if gutter.breakpoints != breakpoints || gutter.debugLine != debugLine
                || gutter.breakpointStyles != breakpointStyles {
                gutter.breakpoints = breakpoints
                gutter.debugLine   = debugLine
                gutter.breakpointStyles = breakpointStyles
                gutter.needsDisplay = true
            }
        }
        (textView.layoutManager as? AthenaLayoutManager)?.setVirtualAnnotations(lineAnnotations)

        // Fresh diagnostics from AppState (a new LSP `publishDiagnostics`
        // batch) — recompute squiggle underlines and the gutter's
        // error/warning dots. `Diagnostic.==` compares by content, not `id`,
        // so this only fires when something actually changed.
        if coord.currentDiagnostics != diagnostics {
            coord.currentDiagnostics = diagnostics
            coord.updateDiagnosticHighlights(in: textView)
            if let gutter = coord.gutterView {
                gutter.diagnostics = Self.gutterDiagnosticSeverities(from: diagnostics)
                gutter.needsDisplay = true
            }
        }

        // Fresh git-change classification (a new `git diff` result from
        // `AppState.refreshGitLineChanges`/`scheduleGitLineChangesRefresh`)
        // — recompute the gutter's change bar.
        if coord.currentGitLineChanges != gitLineChanges {
            coord.currentGitLineChanges = gitLineChanges
            if let gutter = coord.gutterView {
                gutter.gitLineChanges = gitLineChanges
                gutter.needsDisplay = true
            }
        }
    }

    /// Reduces the full diagnostics list to one highest-severity entry per
    /// line, `.error`/`.warning` only — the subset `GutterView` draws a dot
    /// for (see its `diagnostics` doc comment for why `.information`/`.hint`
    /// are excluded).
    private static func gutterDiagnosticSeverities(from diagnostics: [Diagnostic]) -> [Int: DiagnosticSeverity] {
        var result: [Int: DiagnosticSeverity] = [:]
        for diagnostic in diagnostics {
            switch diagnostic.severity {
            case .error:
                result[diagnostic.line] = .error
            case .warning:
                if result[diagnostic.line] != .error {
                    result[diagnostic.line] = .warning
                }
            case .information, .hint:
                continue
            }
        }
        return result
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    // MARK: Private configuration

    private func configureTextView(_ textView: NSTextView, coordinator: Coordinator) {
        textView.isEditable    = true
        textView.isRichText    = false
        textView.allowsUndo    = true
        textView.usesFontPanel = false

        textView.isAutomaticQuoteSubstitutionEnabled  = false
        textView.isAutomaticDashSubstitutionEnabled   = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled    = false
        textView.isAutomaticLinkDetectionEnabled      = false

        applyWordWrap(wordWrap, to: textView)
        applyTheme(theme, to: textView)
        installLayoutManager(theme: theme, in: textView)

        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.delegate = coordinator

        // Suppress the default blue-underline link styling so import paths
        // look like normal code. Cmd+Click still fires textView(_:clickedOnLink:at:).
        textView.linkTextAttributes = [:]
    }

    private func applyWordWrap(_ wrap: Bool, to textView: NSTextView) {
        if wrap {
            textView.isHorizontallyResizable          = false
            textView.autoresizingMask                 = [.width]
            textView.textContainer?.widthTracksTextView = true
            textView.textContainer?.containerSize =
                CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        } else {
            textView.isHorizontallyResizable          = false
            textView.autoresizingMask                 = [.width]
            textView.textContainer?.widthTracksTextView = true
        }
    }

    private func applyTheme(_ t: EditorTheme, to textView: NSTextView) {
        textView.backgroundColor = t.background
        textView.textColor       = t.foreground
        textView.insertionPointColor = t.cursor
        textView.selectedTextAttributes = [.backgroundColor: t.selectionColor(increaseContrast: AccessibilityPrefs.increaseContrast)]
        if let lm = textView.layoutManager as? AthenaLayoutManager {
            lm.dotColor       = t.whitespace
            lm.showWhitespace = renderWhitespace
        }
    }

    private func installLayoutManager(theme: EditorTheme, in textView: NSTextView) {
        guard let textStorage = textView.textStorage,
              let textContainer = textView.textContainer,
              let oldLM = textView.layoutManager else { return }
        let lm = AthenaLayoutManager()
        lm.dotColor = theme.whitespace
        oldLM.removeTextContainer(at: 0)
        textStorage.removeLayoutManager(oldLM)
        lm.addTextContainer(textContainer)
        textStorage.addLayoutManager(lm)
    }
}

// MARK: - Hover chain priority (plan.md item 25, "F4")

/// Which of the hover chain's three sources should win at a given hover
/// position. Not declared inside `Coordinator` (an `@MainActor` type, whose
/// `static` members would inherit that isolation) so it stays a plain,
/// synchronously-testable function — the pure "which tier wins" seam,
/// separate from the async I/O (`diagnostic(at:)`'s array scan, the DAP
/// `evaluate` round-trip, the LSP hover round-trip) around it.
enum HoverTier: Equatable {
    case diagnostic
    case debugValue
    case lsp
}

/// Decides `Coordinator.triggerHover`'s tier ordering: a diagnostic squiggle
/// right at the hovered position always wins first — it needs urgent
/// attention regardless of debug state, and was already the top priority
/// before item 25 (plan.md item 15, step 3). Otherwise, while the debugger
/// is paused and the hovered position sits on a plain identifier, a live
/// debug value wins over LSP hover — LSP would only show the identifier's
/// static type/doc, not its current runtime value, which is almost always
/// less useful mid-pause. Otherwise LSP hover is the fallback, same as
/// before item 25 existed.
func hoverTier(
    hasDiagnosticAtPosition: Bool,
    isDebuggerPaused: Bool,
    isIdentifierAtPosition: Bool
) -> HoverTier {
    if hasDiagnosticAtPosition { return .diagnostic }
    if isDebuggerPaused && isIdentifierAtPosition { return .debugValue }
    return .lsp
}

// MARK: - Coordinator

extension EditorView {

    /// Live state for a snippet that's "active" after a snippet-shaped
    /// completion was accepted: its ordered tab stops (absolute document
    /// `NSRange`s, kept in sync with edits by
    /// `Coordinator.textView(_:shouldChangeTextIn:replacementString:)`) plus
    /// which one the caret is currently sitting in. Tab advances
    /// `currentIndex`; landing on the last stop (`$0`) ends tracking.
    private struct ActiveSnippet {
        var stops: [SnippetTabStop]
        var currentIndex: Int

        var currentRange: NSRange { stops[currentIndex].range }
        var isOnFinalStop: Bool { currentIndex == stops.count - 1 }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {

        /// Folding, bracket colours, indent guides and sticky scroll.
        let decorations = EditorDecorationController()

        var parent: EditorView
        var highlighter: SyntaxHighlighter
        var currentLanguage: Language
        var currentTheme: EditorTheme
        var currentFontSize:      CGFloat = 14
        var currentFontFamily:    String  = "JetBrains Mono"
        var currentFontLigatures: Bool    = true
        var currentLineHeight:    CGFloat = 1.5
        var currentWordWrap:      Bool    = false
        var currentRenderWhitespace: Bool = true
        var currentTabSize:       Int     = 4
        var currentInsertSpaces:  Bool    = true
        var currentDetectIndentation: Bool = true
        /// The open file's own style, or nil when it has no indentation yet.
        private(set) var detectedIndentStyle: IndentationStyle?
        var currentAutoIndent:    Bool    = true
        var scrollProxy: EditorScrollProxy?
        var findReplaceController: FindReplaceController?
        weak var textView: NSTextView?
        /// Tag link / column-selection state (see EditorCoordinator+Editing.swift).
        let editingState = EditingState()
        nonisolated(unsafe) private var scrollObserver: NSObjectProtocol?
        nonisolated(unsafe) private var commandObserver: NSObjectProtocol?
        // no mouseMonitor needed — using NSClickGestureRecognizer instead

        // Incremental highlighting
        var currentHighlightingEnabled = true
        /// Recorded by `textView(_:shouldChangeTextIn:replacementString:)` and
        /// consumed by the next `textDidChange`; `nil` means "unknown edit".
        private var pendingHighlightEdit: PendingHighlightEdit?

        private struct PendingHighlightEdit {
            var affected: NSRange
            var deletedText: String
            var replacementLength: Int
            var lengthBefore: Int
            var isMultiRange: Bool
        }

        // Blame annotation
        var blameAnnotationLabel: NSTextField?
        var currentBlameInfo: [Int: BlameLine] = [:]

        // Gutter (line numbers + breakpoints)
        weak var gutterView: GutterView?

        // Bracket-pair match highlight — the temporary layout-manager ranges
        // currently painted, so the next selection change can clear exactly
        // those without touching unrelated attributes (e.g. find-match highlights).
        private var highlightedBracketRanges: [NSRange] = []

        // Diagnostic squiggle underlines — same temporary-layout-manager-attribute
        // mechanism as bracket-pair matching above (`highlightedDiagnosticRanges`
        // mirrors `highlightedBracketRanges`), and reapplied from the same
        // `textViewDidChangeSelection` hook for the same reason: `applyHighlighting`'s
        // per-keystroke `textStorage.setAttributedString` invalidates every
        // temporary attribute in the edited range, and NSTextView always moves
        // the selection when a character is typed, so that hook gets the
        // "reapply after every edit" behavior for free. `currentDiagnostics` is
        // the file's most recent `AppState.diagnostics` batch (kept in sync by
        // `EditorView.updateNSView`/`makeNSView`), also consulted by the hover
        // tooltip to prioritize a diagnostic's message over an LSP hover call.
        var currentDiagnostics: [Diagnostic] = []
        private var highlightedDiagnosticRanges: [NSRange] = []

        // Git gutter change indicators — mirrors `currentDiagnostics` above,
        // gating `GutterView.gitLineChanges` re-sync to only fire when
        // `AppState.gitLineChanges[fileURL]` actually changed.
        var currentGitLineChanges: [Int: GitLineChangeType] = [:]

        // Merge-conflict resolution UI (plan.md item 23, "D5") — same
        // clear-then-repaint temporary-attribute mechanism as
        // `highlightedBracketRanges`/`highlightedDiagnosticRanges` above,
        // reapplied from the same three spots: initial load, a fresh file
        // swapped into this `NSTextView` (`updateNSView`'s content-changed
        // branch), and `textViewDidChangeSelection` (typing always moves
        // the caret, so this gets the "reapply after every edit" behavior
        // those two get for free).
        private(set) var currentConflictRegions: [ConflictRegion] = []
        private var highlightedConflictRanges: [NSRange] = []
        /// Mirrors `currentDiagnostics`'s "only reapply on real change" gate
        /// — set from `EditorView.isConflictScanTrusted` (see its doc
        /// comment for why a file git doesn't consider unmerged shouldn't
        /// show this UI even if its text happens to contain marker-like lines).
        var currentConflictScanTrusted: Bool = true

        // Completion popup and ghost text
        let completionController = CompletionWindowController()
        /// Ghost text: request timing, staleness, type-through, partial
        /// accept and alternatives (see `InlineSuggestionDriver`).
        let inlineDriver         = InlineSuggestionDriver()
        var ghostController: GhostTextController { inlineDriver.ghost }
        /// Next-edit prediction (see `NextEditDriver`).
        let nextEditDriver       = NextEditDriver()
        @ObservationIgnored private var completionDebounce: Task<Void, Never>?
        let signatureController = SignatureHelpController()
        @ObservationIgnored private var signatureDebounce: Task<Void, Never>?
        /// The call the panel is currently describing, so a comma can move
        /// the highlight locally and a new call can be told apart from a
        /// caret still inside the old one.
        private var signatureCall: (openParen: Int, help: SignatureHelp)?

        /// Labels currently on screen, so the semantic pass can skip a
        /// re-show that would change nothing.
        private var shownCompletionLabels: [String] = []
        /// Set when the user dismisses the popup with Escape; cleared on the
        /// next edit, so a late language-server reply can't pop it back up.
        private var completionSuppressed = false

        // Completion-item documentation panel — a dedicated HoverWindowController
        // instance (not the mouse-hover one below) so resolving docs for a
        // highlighted completion row never fights the mouse-hover tooltip's
        // own show/dismiss state.
        let completionDocController = HoverWindowController()
        @ObservationIgnored private var completionResolveDebounce: Task<Void, Never>?

        // Snippet tab-stop tracking (plan.md item 16, "B5") — set when a
        // snippet-shaped completion (`$1`/`${1:placeholder}`/`$0`) is
        // accepted in `insertCompletion`; cleared on Escape, on landing on
        // the final stop, or when the selection moves outside the current
        // stop's range by any means other than our own `advanceSnippet`.
        private var activeSnippet: ActiveSnippet?

        // Hover tooltip
        let hoverController = HoverWindowController()
        @ObservationIgnored private var hoverDebounce: Task<Void, Never>?
        private var hoverPendingCharIndex: Int?

        // A cross-file "Go to Definition" jump in flight: the target this
        // view's `fileURL` must match before `updateNSView` can safely
        // scroll to it — the previous tab's content is still loaded into
        // this same, reused text view until `AppState.openFile` switches the
        // active tab and SwiftUI re-renders with the new file's content.
        private var pendingDefinitionScroll: DefinitionLocation?

        // The `id` of the last externally-driven navigation request consumed
        // via `consumePendingNavigation` (e.g. a References panel row
        // click) — guards against re-jumping/re-clearing on every
        // `updateNSView` call while that same request's asynchronous
        // `AppState` clear is still in flight. Keyed by request `id` (not
        // the `DefinitionLocation` itself) so clicking the *same* reference
        // twice — a new request, same location — still triggers a fresh jump.
        private var lastConsumedNavigationRequestId: UUID?

        init(_ parent: EditorView) {
            self.parent              = parent
            self.currentLanguage     = parent.language
            self.currentHighlightingEnabled = parent.highlightingEnabled
            self.currentTheme        = parent.theme
            self.currentFontSize     = parent.fontSize
            self.currentFontFamily   = parent.fontFamily
            self.currentFontLigatures = parent.fontLigatures
            self.currentLineHeight   = parent.lineHeight
            self.currentWordWrap     = parent.wordWrap
            self.currentRenderWhitespace = parent.renderWhitespace
            self.currentTabSize      = parent.tabSize
            self.currentInsertSpaces = parent.insertSpaces
            self.currentDetectIndentation = parent.detectIndentation
            self.currentAutoIndent   = parent.autoIndent
            self.highlighter = SyntaxHighlighter(
                language: parent.language, theme: parent.theme,
                fontSize: parent.fontSize, fontFamily: parent.fontFamily,
                fontLigatures: parent.fontLigatures, lineHeight: parent.lineHeight
            )
        }

        func installScrollObserver(on scrollView: NSScrollView) {
            scrollView.contentView.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self, weak scrollView] _ in
                MainActor.assumeIsolated {
                    guard let self, let scrollView,
                          let docView = scrollView.documentView else { return }
                    let contentH = docView.frame.height
                    let visibleH = scrollView.contentView.bounds.height
                    let offsetY  = scrollView.contentView.bounds.origin.y
                    let fraction = contentH > visibleH
                        ? Double(offsetY / (contentH - visibleH))
                        : 0
                    let visible  = contentH > 0
                        ? Double(visibleH / contentH)
                        : 1
                    self.parent.onScrollChange(
                        max(0, min(1, fraction)),
                        max(0, min(1, visible))
                    )
                }
            }
        }

        deinit {
            if let obs = scrollObserver {
                NotificationCenter.default.removeObserver(obs)
            }
            if let obs = commandObserver {
                NotificationCenter.default.removeObserver(obs)
            }
        }

        // MARK: Editor commands (find / go-to-line / comment / indent)

        func installCommandObserver() {
            commandObserver = NotificationCenter.default.addObserver(
                forName: .athenaEditorCommand,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let command = note.object as? EditorCommand else { return }
                MainActor.assumeIsolated {
                    self?.handle(command)
                }
            }
        }

        // MARK: Import click — wired via AthenaTextView.onCmdClick in makeNSView

        /// Returns the last quoted string on the import/require line that contains
        /// `charIndex`. Works when clicked anywhere on the line, not just on the path.
        func importPath(from text: String, at charIndex: Int) -> String? {
            let ns = text as NSString
            guard charIndex < ns.length else { return nil }

            let lineRange = ns.lineRange(for: NSRange(location: charIndex, length: 0))
            let line      = ns.substring(with: lineRange)

            let keywords  = ["import ", "require(", " from ", "@import", "#include", "export "]
            guard keywords.contains(where: { line.contains($0) }) else { return nil }

            // Collect all quoted strings on the line; return the last one.
            // For `import X from './path'` the path is always the last quoted token.
            let lineStart = lineRange.location
            let lineEnd   = NSMaxRange(lineRange)
            var i         = lineStart
            var lastPath: String?

            while i < lineEnd {
                let c = ns.character(at: i)
                if c == 34 || c == 39 || c == 96 {     // " ' `
                    let openQuote = c
                    let openPos   = i + 1
                    i += 1
                    while i < lineEnd {
                        if ns.character(at: i) == openQuote {
                            let path = ns.substring(with: NSRange(location: openPos, length: i - openPos))
                            if !path.isEmpty { lastPath = path }
                            i += 1
                            break
                        }
                        i += 1
                    }
                } else {
                    i += 1
                }
            }
            return lastPath
        }

        /// Whether the character at `charIndex` is a Cmd-clickable navigation
        /// target: anywhere on an import line, or any code identifier (so
        /// methods/functions also show the pointing-hand cursor).
        func isCmdClickable(in text: String, at charIndex: Int) -> Bool {
            if importPath(from: text, at: charIndex) != nil { return true }
            let ns = text as NSString
            guard charIndex >= 0, charIndex < ns.length else { return false }
            return isIdentifierChar(ns.character(at: charIndex))
        }

        // MARK: - Go to Definition — LSP fallback when Cmd+Click isn't on an import path

        /// Looks up `textDocument/definition` at `charIndex` and navigates to
        /// the result. Called from `AthenaTextView.onCmdClick` (wired in
        /// `makeNSView`) only after `importPath(from:at:)` finds nothing —
        /// import-path resolution stays the fast, no-round-trip first check.
        func requestDefinition(at charIndex: Int) {
            guard let tv = textView else { return }
            let (line, col) = position(in: tv.string, at: charIndex)
            Task { [weak self] in
                guard let self, let target = await self.parent.onRequestDefinition(line, col) else { return }
                self.navigate(to: target)
            }
        }

        /// Same-file targets scroll immediately; cross-file targets ask
        /// `AppState` (via `onOpenDefinitionFile`) to open the file first —
        /// `consumePendingDefinitionScroll` finishes the jump once that
        /// file's content lands in this same, reused text view.
        private func navigate(to target: DefinitionLocation) {
            if target.fileURL.path == parent.fileURL?.path {
                scrollProxy?.jumpTo(line: target.line, column: target.character)
                return
            }
            pendingDefinitionScroll = target
            Task { [weak self] in
                await self?.parent.onOpenDefinitionFile(target.fileURL)
            }
        }

        /// Called by `updateNSView` right after it loads a newly-activated
        /// tab's content into the text view — completes a cross-file
        /// "Go to Definition" jump if the loaded file is the one it was
        /// waiting on.
        func consumePendingDefinitionScroll() {
            guard let target = pendingDefinitionScroll, target.fileURL.path == parent.fileURL?.path else { return }
            pendingDefinitionScroll = nil
            scrollProxy?.jumpTo(line: target.line, column: target.character)
        }

        /// Consumes an externally-set "jump to location" request — e.g. a
        /// "Find All References" panel row click, routed here via
        /// `AppState.pendingNavigationTarget` since that click originates
        /// outside this view's own hierarchy (unlike Cmd+Click, which starts
        /// inside this same Coordinator) — once this file's content is the
        /// request's target file. Idempotent *per request* (keyed by
        /// `request.id`, not the location it points at): a burst of
        /// `updateNSView` calls before `onConsumed`'s asynchronous `AppState`
        /// clear lands won't re-jump or double-clear for the *same* request,
        /// but a fresh request to the exact same location (e.g. clicking the
        /// same reference twice) still gets a new `id` and so still jumps —
        /// comparing by location alone would wrongly swallow that repeat
        /// click. Clearing happens on a later run-loop turn
        /// (`Task { onConsumed() }`) rather than synchronously here, since
        /// this runs from within `updateNSView` itself — mutating
        /// `@Observable` `AppState` state synchronously mid view-update is
        /// undefined behavior in SwiftUI.
        func consumePendingNavigation(
            _ request: NavigationRequest?,
            currentFileURL: URL?,
            onConsumed: @escaping () -> Void
        ) {
            guard let request, request.location.fileURL.path == currentFileURL?.path,
                  request.id != lastConsumedNavigationRequestId
            else { return }
            lastConsumedNavigationRequestId = request.id
            scrollProxy?.jumpTo(line: request.location.line, column: request.location.character)
            Task { onConsumed() }
        }

        // MARK: - Hover tooltip

        /// Schedules a hover lookup after a short dwell (matching the
        /// debounce style already used for ghost text / completion). Ignores
        /// repeat calls for the same character, and cancels/hides an
        /// in-flight or visible tooltip when the hovered character changes
        /// so the tooltip tracks the token under the mouse.
        func scheduleHover(at charIndex: Int) {
            guard hoverPendingCharIndex != charIndex else { return }
            hoverDebounce?.cancel()
            hoverController.dismiss()
            hoverPendingCharIndex = charIndex
            hoverDebounce = Task { [weak self] in
                let clock = ContinuousClock()
                try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(500)))
                guard !Task.isCancelled, let self else { return }
                await self.triggerHover(at: charIndex)
            }
        }

        /// Cancels any pending hover lookup and hides the tooltip — called
        /// on mouse-move-away, Cmd being held (navigate mode), any click, or
        /// any keystroke (see `handleKeyDown`/`textDidChange` below).
        func cancelHover() {
            hoverDebounce?.cancel()
            hoverDebounce = nil
            hoverPendingCharIndex = nil
            hoverController.dismiss()
        }

        /// Three-tier hover chain, in `hoverTier`'s priority order:
        /// 1. A diagnostic squiggle at this exact position — a cheap local
        ///    array lookup, checked first regardless of debug state since it
        ///    needs urgent attention (plan.md item 15, step 3).
        /// 2. A live debug value (plan.md item 25, "F4") — only attempted
        ///    while paused (`parent.isDebugPaused`, a cheap bool, no I/O) and
        ///    only over a plain identifier, so the DAP `evaluate` round-trip
        ///    never fires while running/not debugging (step 3 of the task).
        /// 3. LSP hover — the original, still-only tier before item 25, and
        ///    also where tier 2 falls through to if the debug evaluation
        ///    fails (out of scope, evaluation error) — an error tooltip
        ///    there could be mistaken for a real value, so it's suppressed
        ///    rather than shown (step 2 of the task).
        private func triggerHover(at charIndex: Int) async {
            guard let tv = textView else { return }
            let ns = tv.string as NSString
            guard charIndex >= 0, charIndex < ns.length else { return }

            let diag = diagnostic(at: charIndex, in: ns)
            let wordRange = identifierWordRange(in: ns, around: charIndex)

            switch hoverTier(
                hasDiagnosticAtPosition: diag != nil,
                isDebuggerPaused: parent.isDebugPaused,
                isIdentifierAtPosition: wordRange != nil
            ) {
            case .diagnostic:
                guard let diag else { return }
                showHoverTooltip(diag.message, at: charIndex, in: tv)

            case .debugValue:
                guard let wordRange else { return }
                let expression = ns.substring(with: wordRange)
                guard let evaluated = await parent.onRequestDebugHover(expression),
                      !evaluated.result.isEmpty
                else {
                    await showLSPHover(at: charIndex, in: tv)
                    return
                }
                showHoverTooltip(debugHoverText(for: evaluated), at: charIndex, in: tv)

            case .lsp:
                await showLSPHover(at: charIndex, in: tv)
            }
        }

        /// Tier 3 — the original (pre-item-25) LSP hover round-trip, also
        /// reused as tier 2's fallback when a debug evaluation isn't
        /// available.
        private func showLSPHover(at charIndex: Int, in tv: NSTextView) async {
            let (line, col) = position(in: tv.string, at: charIndex)
            guard let text = await parent.onRequestHover(line, col), !text.isEmpty else { return }
            showHoverTooltip(text, at: charIndex, in: tv)
        }

        /// Formats a DAP/CDP `evaluate` result for the hover tooltip —
        /// `"value: Type"` when a type came back, else just the value.
        /// `DAPEvaluateResult` and the evaluate round-trip itself are reused
        /// as-is from `DebugService.evaluate`/watch expressions (plan.md
        /// item 24) rather than re-derived; this is the one small piece of
        /// display formatting item 24 didn't already need, since neither the
        /// Watch row nor the console transcript shows `type` alongside the
        /// value.
        private func debugHoverText(for result: DAPEvaluateResult) -> String {
            guard let type = result.type, !type.isEmpty else { return result.result }
            return "\(result.result): \(type)"
        }

        private func showHoverTooltip(_ text: String, at charIndex: Int, in tv: NSTextView) {
            var actual = NSRange()
            let rect = tv.firstRect(forCharacterRange: NSRange(location: charIndex, length: 1), actualRange: &actual)
            hoverController.fontSize = max(parent.fontSize - 2, 9)
            hoverController.show(text: text, near: rect)
        }

        private func handle(_ command: EditorCommand) {
            guard let tv = textView else { return }
            switch command {
            // Find/Replace can be summoned even when focus is elsewhere in the
            // window (e.g. the search field of an already-open bar, or the
            // terminal) — matching VS Code, where ⌘F/⌥⌘F always reach the
            // active editor. Every other editor command still requires the
            // text view itself to be focused, matching VS Code semantics.
            // Gated on `isFocusedGroup` instead (rather than firstResponder)
            // so that with a split editor, only the FOCUSED pane's find bar
            // opens — both panes' Coordinators receive this notification.
            case .find:           guard parent.isFocusedGroup else { return }; findReplaceController?.present(withReplace: false)
            case .focusEditor:    guard parent.isFocusedGroup else { return }; tv.window?.makeFirstResponder(tv)
            case .findAndReplace: guard parent.isFocusedGroup else { return }; findReplaceController?.present(withReplace: true)
            case .fold, .unfold, .toggleFold, .foldAll, .unfoldAll, .foldLevel, .goToMatchingBracket:
                guard tv.window?.firstResponder === tv else { return }
                decorations.perform(command)
            case .goToLine, .toggleComment, .indent, .outdent, .selectNextOccurrence,
                 .findReferences, .renameSymbol, .quickFix, .refactor,
                 .moveLineUp, .moveLineDown, .copyLineUp, .copyLineDown, .deleteLine:
                guard tv.window?.firstResponder === tv else { return }
                switch command {
                case .refactor(let group): requestQuickFix(tv, refactorGroup: group, refactorOnly: true)
                case .goToLine:      promptGoToLine(tv)
                case .toggleComment: toggleComment(tv)
                case .indent:        shiftIndent(tv, indent: true)
                case .outdent:       shiftIndent(tv, indent: false)
                case .selectNextOccurrence: selectNextOccurrence(tv)
                case .findReferences: requestFindReferences(tv)
                case .renameSymbol:   promptRenameSymbol(tv)
                case .quickFix:       requestQuickFix(tv)
                case .moveLineUp:    applyLineEdit(LineOperations.moveUp(text: tv.string, selection: tv.selectedRange()), in: tv)
                case .moveLineDown:  applyLineEdit(LineOperations.moveDown(text: tv.string, selection: tv.selectedRange()), in: tv)
                case .copyLineUp:    applyLineEdit(LineOperations.copyUp(text: tv.string, selection: tv.selectedRange()), in: tv)
                case .copyLineDown:  applyLineEdit(LineOperations.copyDown(text: tv.string, selection: tv.selectedRange()), in: tv)
                case .deleteLine:    applyLineEdit(LineOperations.deleteLines(text: tv.string, selection: tv.selectedRange()), in: tv)
                default: break // handled above or below
                }
            case .transformLines(let transform):
                guard tv.window?.firstResponder === tv else { return }
                applyTransform(transform, in: tv)
            case .insertCursorAbove, .insertCursorBelow:
                guard tv.window?.firstResponder === tv else { return }
                insertCursor(above: command == .insertCursorAbove, in: tv)
            case .columnSelect(let direction):
                guard tv.window?.firstResponder === tv else { return }
                columnSelect(direction, in: tv)
            case .expandEmmet:
                guard tv.window?.firstResponder === tv else { return }
                _ = expandEmmetAbbreviation(in: tv)
            case .triggerInlineSuggestion:
                guard tv.window?.firstResponder === tv else { return }
                inlineDriver.triggerManually()
            case .acceptInlineSuggestionLine:
                guard tv.window?.firstResponder === tv else { return }
                inlineDriver.acceptNextLine()
            case .triggerNextEdit:
                guard tv.window?.firstResponder === tv else { return }
                nextEditDriver.trigger()
            case .inlineEdit:
                guard tv.window?.firstResponder === tv else { return }
                let range = tv.selectedRange()
                parent.onInlineEditRequest(InlineEditTarget(
                    fileName: parent.fileURL?.lastPathComponent ?? "Untitled",
                    language: parent.language.displayName,
                    documentText: tv.string,
                    location: range.location,
                    length: range.length))
            case .applyInlineEdit(let edit):
                guard let tabId = parent.tabId, edit.tabId == tabId else { return }
                parent.onInlineEditApplied(InlineEditApplier.apply(edit, in: tv))
            }
        }

        /// The file's own indentation when it has any and detection is on,
        /// otherwise the editor's setting. Matching the file matters more
        /// than matching a preference: inserting four spaces into a
        /// two-space file is a diff nobody asked for.
        private var indentStyle: IndentationStyle {
            if currentDetectIndentation, let detected = detectedIndentStyle { return detected }
            return IndentationStyle(usesSpaces: currentInsertSpaces, width: currentTabSize)
        }

        private var indentUnit: String { indentStyle.unit }

        /// Re-detected when the document is replaced (open, reload, revert),
        /// not on every keystroke — a file's style doesn't change as it is
        /// typed, and scanning on each edit would be wasted work.
        func refreshDetectedIndentation(from text: String) {
            detectedIndentStyle = IndentationStyle.detect(in: text)
        }

        private func promptGoToLine(_ tv: NSTextView) {
            let alert = NSAlert()
            alert.messageText = "Go to Line"
            alert.informativeText = "Enter a line number:"
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
            alert.accessoryView = field
            alert.addButton(withTitle: "Go")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn,
                  let line = Int(field.stringValue.trimmingCharacters(in: .whitespaces)),
                  line >= 1
            else { return }

            let ns = tv.string as NSString
            var idx = 0
            var current = 1
            while current < line && idx < ns.length {
                let r = ns.range(of: "\n", options: [],
                                 range: NSRange(location: idx, length: ns.length - idx))
                if r.location == NSNotFound { break }
                idx = r.location + 1
                current += 1
            }
            let range = NSRange(location: min(idx, ns.length), length: 0)
            tv.setSelectedRange(range)
            tv.scrollRangeToVisible(range)
        }

        // MARK: - Find All References (⌥⇧F12)

        /// Looks up `textDocument/references` at the caret and hands the
        /// result off to `AppState` (via `onFindReferences`) to populate the
        /// References panel. Unlike Cmd+Click "Go to Definition", this
        /// doesn't scroll this text view itself — the panel drives
        /// navigation for whichever result the user picks.
        private func requestFindReferences(_ tv: NSTextView) {
            let (line, col) = position(in: tv.string, at: tv.selectedRange().location)
            Task { [weak self] in
                await self?.parent.onFindReferences(line, col)
            }
        }

        // MARK: - Rename Symbol (F2)

        /// Prompts for a new name — mirroring `promptGoToLine`'s
        /// NSAlert-with-accessory-`NSTextField` modal exactly — pre-filled
        /// with the identifier touching the caret (found via the shared
        /// top-level `identifierWordRange`, also used by ⌘D's "select next
        /// occurrence" below, since it correctly grows in both directions
        /// from the caret rather than only backward like the
        /// completion-prefix helpers). Confirming invokes
        /// `onRenameSymbol` with the *start* of that identifier, the
        /// position convention LSP servers expect a rename request to point at.
        private func promptRenameSymbol(_ tv: NSTextView) {
            let ns = tv.string as NSString
            guard let word = identifierWordRange(in: ns, around: tv.selectedRange().location) else { return }
            let currentName = ns.substring(with: word)

            let alert = NSAlert()
            alert.messageText = "Rename Symbol"
            alert.informativeText = "Enter the new name for \"\(currentName)\":"
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
            field.stringValue = currentName
            alert.accessoryView = field
            alert.addButton(withTitle: "Rename")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return }

            let newName = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !newName.isEmpty, newName != currentName else { return }

            let (line, col) = position(in: tv.string, at: word.location)
            Task { [weak self] in
                await self?.parent.onRenameSymbol(line, col, newName)
            }
        }

        // MARK: - Quick Fix (⌘.)

        /// Actions behind the open Quick Fix menu, indexed by item tag.
        private var pendingCodeActions: [CodeAction] = []

        /// Asks the language server for code actions at the selection and
        /// pops a menu of them at the caret. A reply that arrives after the
        /// text or selection changed is dropped rather than shown stale.
        private func requestQuickFix(_ tv: NSTextView, refactorGroup: RefactorGroup? = nil, refactorOnly: Bool = false) {
            let selection = tv.selectedRange()
            let text = tv.string
            let start = position(in: text, at: selection.location)
            let end = position(in: text, at: NSMaxRange(selection))
            Task { [weak self] in
                guard let self else { return }
                let actions = await self.parent.onRequestCodeActions(start, end)
                guard tv.string == text, tv.selectedRange() == selection else { return }
                if refactorOnly {
                    self.showRefactorMenu(actions, group: refactorGroup, in: tv)
                } else {
                    self.showQuickFixMenu(actions, in: tv)
                }
            }
        }

        /// The Refactor menu (⌃T): only `refactor*` actions, under a header
        /// per family. Choosing one goes through `codeActionChosen`, the
        /// same path as Quick Fix.
        private func showRefactorMenu(_ actions: [CodeAction], group: RefactorGroup?, in tv: NSTextView) {
            let sections = CodeAction.refactorMenu(actions, only: group)
            pendingCodeActions = sections.flatMap(\.actions)
            let menu = NSMenu()
            menu.autoenablesItems = false
            if sections.isEmpty {
                let item = NSMenuItem(title: "No refactorings available here", action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
            var tag = 0
            for section in sections {
                menu.addItem(NSMenuItem.sectionHeader(title: section.group.title))
                for action in section.actions {
                    let item = NSMenuItem(title: action.title, action: #selector(codeActionChosen(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = tag
                    tag += 1
                    menu.addItem(item)
                }
            }
            menu.popUp(positioning: nil, at: caretMenuPoint(in: tv), in: tv)
        }

        /// Problems the ⌘. menu's Claude items act on.
        private var pendingClaudeProblems: [Diagnostic] = []

        private func showQuickFixMenu(_ actions: [CodeAction], in tv: NSTextView) {
            pendingCodeActions = actions
            let menu = NSMenu()
            menu.autoenablesItems = false

            pendingClaudeProblems = Self.diagnostics(parent.diagnostics, onLineOf: tv.selectedRange().location, in: tv.string)
            if actions.isEmpty, pendingClaudeProblems.isEmpty {
                let item = NSMenuItem(title: "No code actions available", action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
            for (index, action) in actions.enumerated() {
                // Quick fixes first (see `LSPManager.parseCodeActions`), then
                // a separator before refactorings and source actions.
                if index > 0, actions[index - 1].isQuickFix, !action.isQuickFix {
                    menu.addItem(.separator())
                }
                let item = NSMenuItem(title: action.title, action: #selector(codeActionChosen(_:)), keyEquivalent: "")
                item.target = self
                item.tag = index
                if action.isQuickFix {
                    item.image = NSImage(systemSymbolName: "lightbulb.fill", accessibilityDescription: nil)
                }
                menu.addItem(item)
            }
            if !pendingClaudeProblems.isEmpty {
                if !actions.isEmpty { menu.addItem(.separator()) }
                let fix = NSMenuItem(title: "Fix with Claude", action: #selector(claudeProblemChosen(_:)), keyEquivalent: "")
                fix.target = self
                fix.tag = 0
                fix.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
                menu.addItem(fix)
                let explain = NSMenuItem(title: "Explain with Claude", action: #selector(claudeProblemChosen(_:)), keyEquivalent: "")
                explain.target = self
                explain.tag = 1
                menu.addItem(explain)
            }

            menu.popUp(positioning: nil, at: caretMenuPoint(in: tv), in: tv)
        }

        @objc private func claudeProblemChosen(_ sender: NSMenuItem) {
            let problems = pendingClaudeProblems
            pendingClaudeProblems = []
            parent.onAskClaudeAboutProblems(problems, sender.tag == 0 ? .fix : .explain)
        }

        /// The diagnostics on the (1-based) line holding `location`.
        static func diagnostics(_ all: [Diagnostic], onLineOf location: Int, in text: String) -> [Diagnostic] {
            guard !all.isEmpty else { return [] }
            let ns = text as NSString
            let end = min(max(location, 0), ns.length)
            var line = 1
            var search = NSRange(location: 0, length: end)
            while true {
                let found = ns.range(of: "\n", options: .literal, range: search)
                guard found.location != NSNotFound else { break }
                line += 1
                search = NSRange(location: NSMaxRange(found), length: end - NSMaxRange(found))
            }
            return all.filter { $0.line == line }
        }

        /// Just below the caret, in the text view's coordinates.
        private func caretMenuPoint(in tv: NSTextView) -> NSPoint {
            guard let layoutManager = tv.layoutManager, let container = tv.textContainer else { return .zero }
            let caret = NSRange(location: tv.selectedRange().location, length: 0)
            let glyphs = layoutManager.glyphRange(forCharacterRange: caret, actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: container)
            let origin = tv.textContainerOrigin
            return NSPoint(x: rect.minX + origin.x, y: rect.maxY + origin.y + 2)
        }

        /// Applies this file's part of the chosen action through the text
        /// view — one undo step — and hands the rest (other files, the
        /// command) to `AppState`.
        @objc private func codeActionChosen(_ sender: NSMenuItem) {
            guard pendingCodeActions.indices.contains(sender.tag), let tv = textView else { return }
            let action = pendingCodeActions[sender.tag]
            pendingCodeActions = []

            var handledURL: URL?
            if let url = parent.fileURL, let edits = action.edits[url] {
                let original = tv.string
                let updated = applyLSPTextEdits(edits, to: original)
                if let (range, replacement) = Self.changedRange(from: original, to: updated) {
                    replace(range, with: replacement, in: tv)
                    tv.setSelectedRange(NSRange(location: range.location + (replacement as NSString).length, length: 0))
                }
                handledURL = url
            }
            Task { [weak self] in
                await self?.parent.onPerformCodeAction(action, handledURL)
            }
        }

        /// The smallest UTF-16 range of `old` that, replaced by the returned
        /// string, turns it into `new` — so an edit replaces only what
        /// changed instead of the whole document. Nil when they're equal.
        nonisolated static func changedRange(from old: String, to new: String) -> (NSRange, String)? {
            let a = old as NSString, b = new as NSString
            guard !a.isEqual(to: new as String) else { return nil }
            var prefix = 0
            let maxPrefix = min(a.length, b.length)
            while prefix < maxPrefix, a.character(at: prefix) == b.character(at: prefix) { prefix += 1 }
            var suffix = 0
            let maxSuffix = min(a.length, b.length) - prefix
            while suffix < maxSuffix,
                  a.character(at: a.length - 1 - suffix) == b.character(at: b.length - 1 - suffix) { suffix += 1 }
            // Don't split a surrogate pair at either boundary.
            var start = prefix, oldEnd = a.length - suffix, newEnd = b.length - suffix
            if start > 0, UTF16.isTrailSurrogate(a.character(at: start)) { start -= 1 }
            if oldEnd < a.length, UTF16.isTrailSurrogate(a.character(at: oldEnd)) { oldEnd += 1; newEnd += 1 }
            return (
                NSRange(location: start, length: oldEnd - start),
                b.substring(with: NSRange(location: start, length: newEnd - start))
            )
        }

        /// Comment token for the current language, or "" if line comments
        /// aren't well-defined for it.
        private var lineCommentToken: String {
            currentLanguage.lineCommentToken
        }

        private func toggleComment(_ tv: NSTextView) {
            let token = lineCommentToken
            guard !token.isEmpty else { return }

            let ns = tv.string as NSString
            let lineRange = ns.lineRange(for: tv.selectedRange())
            let block = ns.substring(with: lineRange)
            let hadTrailingNewline = block.hasSuffix("\n")
            var lines = block.components(separatedBy: "\n")
            if hadTrailingNewline { lines.removeLast() }

            let nonBlank = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let allCommented = !nonBlank.isEmpty && nonBlank.allSatisfy {
                $0.trimmingCharacters(in: .whitespaces).hasPrefix(token)
            }

            let newLines = lines.map { line -> String in
                if line.trimmingCharacters(in: .whitespaces).isEmpty { return line }
                if allCommented {
                    return Self.uncomment(line, token: token)
                } else {
                    let indent = line.prefix { $0 == " " || $0 == "\t" }
                    let rest   = line[indent.endIndex...]
                    return "\(indent)\(token) \(rest)"
                }
            }

            var newBlock = newLines.joined(separator: "\n")
            if hadTrailingNewline { newBlock += "\n" }
            replace(lineRange, with: newBlock, in: tv)
        }

        private static func uncomment(_ line: String, token: String) -> String {
            guard let r = line.range(of: token) else { return line }
            let before = line[..<r.lowerBound]
            var after  = line[r.upperBound...]
            // Drop a single space that followed the token, if any.
            if after.first == " " { after = after.dropFirst() }
            return String(before) + String(after)
        }

        private func shiftIndent(_ tv: NSTextView, indent: Bool) {
            let ns = tv.string as NSString
            let lineRange = ns.lineRange(for: tv.selectedRange())
            let block = ns.substring(with: lineRange)
            let hadTrailingNewline = block.hasSuffix("\n")
            var lines = block.components(separatedBy: "\n")
            if hadTrailingNewline { lines.removeLast() }

            let unit = indentUnit
            let newLines = lines.map { line -> String in
                if indent {
                    return line.isEmpty ? line : unit + line
                }
                // Outdent: remove one leading tab, or up to `tabSize` spaces.
                if line.hasPrefix("\t") { return String(line.dropFirst()) }
                var removed = 0
                var s = Substring(line)
                while removed < max(1, indentStyle.width), s.first == " " {
                    s = s.dropFirst()
                    removed += 1
                }
                return String(s)
            }

            var newBlock = newLines.joined(separator: "\n")
            if hadTrailingNewline { newBlock += "\n" }
            replace(lineRange, with: newBlock, in: tv, selectWhole: true)
        }

        // MARK: - Line operations (move/copy/delete) — plan.md item 17 ("B7")

        /// Applies a `LineOperations.Edit` — computed as a pure function
        /// from the current text + selection — through the same undo-aware
        /// `replace` path as every other editor command. `nil` (Move Line
        /// Up/Down at a document boundary) is silently a no-op.
        private func applyLineEdit(_ edit: LineOperations.Edit?, in tv: NSTextView) {
            guard let edit else { return }
            replace(edit.range, with: edit.replacement, in: tv, selecting: edit.newSelection)
        }

        // MARK: - Option+Click add cursor

        /// Adds an empty range (a bare caret, no selection) at `charIndex` to
        /// the existing `selectedRanges` — wired from `AthenaTextView.onOptionClick`.
        /// A no-op if a caret already sits there. Typing afterward replaces
        /// at every caret at once via the same native AppKit multi-range
        /// editing that powers ⌘D (see `selectNextOccurrence` above).
        func addCursor(at charIndex: Int, in tv: NSTextView) {
            let maxLocation = (tv.string as NSString).length
            guard charIndex >= 0, charIndex <= maxLocation else { return }

            var ranges = tv.selectedRanges.map(\.rangeValue)
            let newRange = NSRange(location: charIndex, length: 0)
            guard !ranges.contains(where: { NSEqualRanges($0, newRange) }) else { return }

            ranges.append(newRange)
            ranges.sort { $0.location < $1.location }
            tv.setSelectedRanges(ranges.map { NSValue(range: $0) }, affinity: .downstream, stillSelecting: false)
        }

        // MARK: - Select Next Occurrence (⌘D)

        /// `KeyAction.selectNextOccurrence` (⌘D). With a single empty caret,
        /// selects the word touching it. With any active selection(s) —
        /// typically already grown by a previous ⌘D — finds the next
        /// occurrence (case-sensitive, wrapping around the document) of the
        /// last range's exact text and adds it as another discontiguous
        /// range in `selectedRanges`. AppKit's native multi-range editing
        /// then replaces every selected range at once on the next keystroke;
        /// no hand-rolled multi-caret typing is needed (see `applyHighlighting`
        /// and `handleInsertText` for the places that had to be made
        /// multi-range-safe so they don't clobber this). No-op when there's
        /// no word under the caret, or no further occurrence exists.
        private func selectNextOccurrence(_ tv: NSTextView) {
            let ns = tv.string as NSString
            guard ns.length > 0 else { return }

            let ranges = tv.selectedRanges.map(\.rangeValue).sorted { $0.location < $1.location }
            guard !ranges.isEmpty else { return }

            // No selection yet: select the word under/touching the caret.
            if ranges.count == 1, ranges[0].length == 0 {
                guard let word = identifierWordRange(in: ns, around: ranges[0].location) else { return }
                tv.setSelectedRange(word)
                tv.scrollRangeToVisible(word)
                return
            }

            // Grow the chain: search for the next occurrence of the
            // last (highest-location) range's text, forward from its end,
            // wrapping around but stopping before the first occurrence in
            // the chain so a full circle with nothing new reports `nil`.
            guard let anchor = ranges.last, anchor.length > 0 else { return }
            let target = ns.substring(with: anchor)
            guard !target.isEmpty else { return }

            guard let found = nextOccurrence(
                of: target, in: ns,
                searchFrom: NSMaxRange(anchor),
                wrapLimit: ranges.first!.location
            ) else { return }

            var newRanges = ranges
            newRanges.append(found)
            newRanges.sort { $0.location < $1.location }
            tv.setSelectedRanges(newRanges.map { NSValue(range: $0) }, affinity: .downstream, stillSelecting: false)
            tv.scrollRangeToVisible(found)
        }


        /// Case-sensitive, literal search for `target` starting at `location`
        /// and running to the document end, then wrapping around to the
        /// document start — but only up to (excluding) `wrapLimit`, the
        /// chain's first occurrence, so wrapping all the way around without a
        /// *new* match correctly reports `nil` instead of re-finding a range
        /// that's already selected.
        private func nextOccurrence(of target: String, in ns: NSString, searchFrom location: Int, wrapLimit: Int) -> NSRange? {
            if location < ns.length {
                let tail = NSRange(location: location, length: ns.length - location)
                let r = ns.range(of: target, options: [.literal], range: tail)
                if r.location != NSNotFound { return r }
            }
            guard wrapLimit > 0 else { return nil }
            let head = NSRange(location: 0, length: min(wrapLimit, ns.length))
            let r = ns.range(of: target, options: [.literal], range: head)
            return r.location == NSNotFound ? nil : r
        }

        /// Inserts a newline followed by the same leading indentation as the
        /// current line, bumped one level deeper when the character just
        /// before the cursor opens a block (`{`, `(`, `[`, `:`). Returns `true`
        /// having consumed the event, so callers should suppress the default
        /// NSTextView newline handling.
        private func handleAutoIndentReturn(in tv: NSTextView) -> Bool {
            let range = tv.selectedRange()
            let ns = tv.string as NSString
            let cursor = range.location

            // Walk back to the start of the current line.
            var lineStart = cursor
            while lineStart > 0, ns.character(at: lineStart - 1) != 0x0A /* \n */ {
                lineStart -= 1
            }

            // Leading whitespace of the current line, up to the cursor.
            var indentEnd = lineStart
            while indentEnd < cursor {
                let c = ns.character(at: indentEnd)
                guard c == 0x20 /* space */ || c == 0x09 /* tab */ else { break }
                indentEnd += 1
            }
            let currentIndent = ns.substring(with: NSRange(location: lineStart, length: indentEnd - lineStart))

            // One extra indent level after an opening bracket or a trailing colon.
            var newIndent = currentIndent
            if cursor > 0 {
                switch ns.character(at: cursor - 1) {
                case 0x7B, 0x28, 0x5B, 0x3A: // { ( [ :
                    newIndent += indentUnit
                default:
                    break
                }
            }

            replace(range, with: "\n" + newIndent, in: tv)
            return true
        }

        /// Replaces `range` with `text` through the undo-aware path and keeps
        /// highlighting and the bound content in sync.
        private func replace(_ range: NSRange, with text: String, in tv: NSTextView, selectWhole: Bool = false) {
            guard tv.shouldChangeText(in: range, replacementString: text) else { return }
            tv.replaceCharacters(in: range, with: text)
            tv.didChangeText()
            if selectWhole {
                tv.setSelectedRange(NSRange(location: range.location, length: (text as NSString).length))
            }
        }

        /// Same undo-aware replace path, for callers (line move/copy/delete)
        /// that already computed an exact post-edit selection rather than
        /// "select the whole replacement" — e.g. Move Line Up's selection
        /// tracks the moved content at its new offset, not the combined
        /// swapped range.
        private func replace(_ range: NSRange, with text: String, in tv: NSTextView, selecting newSelection: NSRange) {
            guard tv.shouldChangeText(in: range, replacementString: text) else { return }
            tv.replaceCharacters(in: range, with: text)
            tv.didChangeText()
            tv.setSelectedRange(newSelection)
        }

        // MARK: Bracket/quote auto-close, type-through, wrap-selection

        /// Opening bracket → its closer. Shared with bracket-pair match
        /// highlighting and the Backspace pair-delete below.
        private static let bracketOpeners: [unichar: unichar] = [
            0x28: 0x29,  // ( -> )
            0x5B: 0x5D,  // [ -> ]
            0x7B: 0x7D,  // { -> }
        ]
        /// Closing bracket → its opener (inverse of `bracketOpeners`).
        private static let bracketClosers: [unichar: unichar] = [
            0x29: 0x28, 0x5D: 0x5B, 0x7D: 0x7B,
        ]
        /// Quote characters, where the same glyph opens and closes a pair.
        private static let quoteChars: Set<unichar> = [0x22, 0x27, 0x60]  // " ' `

        /// Called by `AthenaTextView.insertText` before AppKit inserts typed
        /// text. VS Code-style pairing:
        /// - Typing an opener around a selection wraps the selection in the
        ///   pair, preserving it inside.
        /// - Typing an opener with no selection inserts the pair and leaves
        ///   the caret between the two characters.
        /// - Typing a closer (bracket or quote) "types through" when the very
        ///   next character is already that exact closer, instead of
        ///   inserting a duplicate.
        /// Returns `true` to consume the insertion; `false` lets AppKit's
        /// default `insertText` handle it (plain characters, multi-char
        /// paste/IME commits are never routed here — see `AthenaTextView`).
        func handleInsertText(_ string: String) -> Bool {
            guard let tv = textView, string.utf16.count == 1, let ch = string.utf16.first else { return false }

            // Multi-range selections (a ⌘D chain, or ⌥Click carets) must fall
            // through to AppKit's native multi-range `insertText` — every
            // check below only reasons about `tv.selectedRange()` (the
            // primary range), so handling it here would apply the pairing
            // logic to just one range and silently drop the others.
            guard tv.selectedRanges.count <= 1 else { return false }

            if ch == 0x3E, handleTagAutoClose(in: tv) { return true }

            let selection = tv.selectedRange()

            // Wrap a non-empty selection in the pair rather than replacing it.
            if selection.length > 0 {
                if let closer = Self.bracketOpeners[ch] {
                    wrapSelection(selection, opener: ch, closer: closer, in: tv)
                    return true
                }
                if Self.quoteChars.contains(ch) {
                    wrapSelection(selection, opener: ch, closer: ch, in: tv)
                    return true
                }
                return false
            }

            let ns = tv.string as NSString
            let cursor = selection.location
            let nextChar: unichar? = cursor < ns.length ? ns.character(at: cursor) : nil

            if let closer = Self.bracketOpeners[ch] {
                insertPair(opener: ch, closer: closer, at: cursor, in: tv)
                return true
            }
            if Self.quoteChars.contains(ch) {
                if nextChar == ch {
                    tv.setSelectedRange(NSRange(location: cursor + 1, length: 0))
                    return true
                }
                insertPair(opener: ch, closer: ch, at: cursor, in: tv)
                return true
            }
            if Self.bracketClosers[ch] != nil, nextChar == ch {
                tv.setSelectedRange(NSRange(location: cursor + 1, length: 0))
                return true
            }
            return false
        }

        /// Inserts `opener`+`closer` at `cursor` and leaves the caret between them.
        private func insertPair(opener: unichar, closer: unichar, at cursor: Int, in tv: NSTextView) {
            let text  = String(utf16CodeUnits: [opener, closer], count: 2)
            let range = NSRange(location: cursor, length: 0)
            guard tv.shouldChangeText(in: range, replacementString: text) else { return }
            tv.replaceCharacters(in: range, with: text)
            tv.didChangeText()
            tv.setSelectedRange(NSRange(location: cursor + 1, length: 0))
        }

        /// Wraps `range` in `opener`/`closer`, keeping the original selection
        /// preserved (now shifted one character in) inside the new pair.
        private func wrapSelection(_ range: NSRange, opener: unichar, closer: unichar, in tv: NSTextView) {
            let ns    = tv.string as NSString
            let inner = ns.substring(with: range)
            let text  = String(utf16CodeUnits: [opener], count: 1) + inner + String(utf16CodeUnits: [closer], count: 1)
            guard tv.shouldChangeText(in: range, replacementString: text) else { return }
            tv.replaceCharacters(in: range, with: text)
            tv.didChangeText()
            tv.setSelectedRange(NSRange(location: range.location + 1, length: range.length))
        }

        /// Deletes both characters of an auto-inserted empty pair (`()`,
        /// `""`, …) in one step when the caret sits directly between them, so
        /// Backspace doesn't leave a dangling closer behind. Called from
        /// `handleKeyDown` on the Backspace key. Returns `true` if handled.
        private func deleteEmptyPairIfPresent(in tv: NSTextView) -> Bool {
            // As in `handleInsertText`: bail out to native multi-range
            // Backspace when more than one range/caret is selected, rather
            // than acting only on the primary one and swallowing the event.
            guard tv.selectedRanges.count <= 1 else { return false }
            let selection = tv.selectedRange()
            guard selection.length == 0, selection.location > 0 else { return false }
            let ns = tv.string as NSString
            let cursor = selection.location
            guard cursor < ns.length else { return false }
            let before = ns.character(at: cursor - 1)
            let after  = ns.character(at: cursor)
            let isEmptyPair = Self.bracketOpeners[before] == after
                || (Self.quoteChars.contains(before) && before == after)
            guard isEmptyPair else { return false }

            let range = NSRange(location: cursor - 1, length: 2)
            guard tv.shouldChangeText(in: range, replacementString: "") else { return false }
            tv.replaceCharacters(in: range, with: "")
            tv.didChangeText()
            return true
        }

        // MARK: Highlighting

        /// Whole-document pass, applied in place.
        func applyHighlighting(to textView: NSTextView) {
            applyHighlighting(to: textView, edit: nil)
        }

        /// Re-highlights in place - the text storage is never replaced, so
        /// every selected range (a Cmd+D chain, Option+Click carets) and the
        /// undo stack are untouched. With an `edit`, only a small window
        /// around it is re-highlighted unless `HighlightPlanner` says the
        /// edit may affect multi-line tokens, in which case the whole
        /// document is.
        private func applyHighlighting(to textView: NSTextView, edit: HighlightEdit?) {
            guard let ts = textView.textStorage, ts.length > 0 else { return }
            let fullRange = NSRange(location: 0, length: ts.length)

            guard currentHighlightingEnabled else {
                // Large-file mode: no tokenising. Only (re)stamp the base
                // font/colour on a whole-document pass; typed text inherits it.
                guard edit == nil else { return }
                ts.beginEditing()
                ts.setAttributes(highlighter.baseAttributes(), range: fullRange)
                ts.endEditing()
                return
            }

            var range = fullRange
            if let edit {
                let base = highlighter.baseForeground
                let plan = HighlightPlanner.plan(
                    text: ts.mutableString,
                    edit: edit,
                    language: currentLanguage,
                    isNewlineColored: { index in
                        guard index >= 0, index < ts.length,
                              let color = ts.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor
                        else { return false }
                        return color != base
                    }
                )
                if case .window(let window) = plan { range = window }
            }

            highlighter.apply(to: ts, range: range)

            // `setAttributes` cleared the range's links; re-stamp import paths
            // with NSLinkAttributeName so Cmd+Click fires textView(_:clickedOnLink:at:).
            addImportLinkAttributes(to: textView, range: range)
        }

        private func addImportLinkAttributes(to textView: NSTextView, range: NSRange) {
            guard let ts = textView.textStorage else { return }
            let text     = ts.mutableString
            let keywords = ["import ", "require(", " from ", "@import", "#include", "export "]
            var pos      = range.location
            let limit    = min(NSMaxRange(range), text.length)
            ts.beginEditing()
            while pos < limit {
                let lineRange = text.lineRange(for: NSRange(location: pos, length: 0))
                let line      = text.substring(with: lineRange)
                if keywords.contains(where: { line.contains($0) }) {
                    var i       = lineRange.location
                    let lineEnd = NSMaxRange(lineRange)
                    while i < lineEnd {
                        let c = text.character(at: i)
                        if c == 34 || c == 39 || c == 96 {   // " ' `
                            let openQ    = c
                            let pathStart = i + 1
                            i += 1
                            while i < lineEnd {
                                if text.character(at: i) == openQ {
                                    let r    = NSRange(location: pathStart, length: i - pathStart)
                                    let path = text.substring(with: r)
                                    if !path.isEmpty {
                                        ts.addAttribute(.link, value: path, range: r)
                                    }
                                    i += 1
                                    break
                                }
                                i += 1
                            }
                        } else { i += 1 }
                    }
                }
                let next = NSMaxRange(lineRange)
                guard next > pos else { break }
                pos = next
            }
            ts.endEditing()
        }

        // MARK: NSTextViewDelegate

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.onContentChange(textView.string)
            decorations.textChanged()
            applyHighlighting(to: textView, edit: consumePendingHighlightEdit(for: textView))

            // Ghost text either advances (the keystroke typed through the
            // suggestion) or is dismissed and rescheduled by the driver.
            let typedThrough = inlineDriver.textDidChange()
            nextEditDriver.textDidChange()
            completionDebounce?.cancel()
            cancelHover()
            completionSuppressed = false
            updateSignatureHelp(in: textView, allowShow: true)

            if typedThrough {
                // Typing what the suggestion already says: keep it, and keep
                // the popup out of the way so Tab still means "accept".
                completionController.dismiss()
            } else {
                completionDebounce = Task { [weak self] in
                    let clock = ContinuousClock()
                    try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(150)))
                    guard !Task.isCancelled, let self else { return }
                    await self.triggerCompletion()
                }
            }
            applyLinkedTagRename(in: textView)
        }

        // Called by NSTextView when Cmd+Click lands on a .link attribute (editable TV).
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let path = link as? String else { return false }
            parent.onImportClick(path, parent.fileURL)
            return true   // handled — don't let NSTextView try to open it as a URL
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let (line, col) = cursorPosition(in: textView)
            parent.onCursorMove(line, col)
            parent.onSelectionChange(selectedLineRange(in: textView))
            updateBlameLabel(
                in: textView,
                fontSize: parent.fontSize,
                fontFamily: parent.fontFamily,
                theme: parent.theme
            )
            updateSignatureHelp(in: textView, allowShow: false)
            decorations.selectionChanged()
            updateBracketMatchHighlight(in: textView)
            updateDiagnosticHighlights(in: textView)
            updateConflictHighlights(in: textView)
            updateActiveSnippetTracking(for: textView)
            scheduleSymbolHighlights(in: textView)
            inlineDriver.selectionDidChange()
        }

        // MARK: Symbol occurrence highlight (LSP documentHighlight)

        /// Inlay hints / code lens / semantic tokens / linked editing driver.
        var lspOverlay: LSPOverlayController?
        private var symbolHighlightTask: Task<Void, Never>?
        private var symbolHighlightGeneration = 0

        /// Clears the current occurrence highlight immediately, then after a
        /// short pause asks the server for the new caret's occurrences.
        /// Generation-checked on return so a slow reply for an old caret or
        /// edited text can't paint over a newer state.
        func scheduleSymbolHighlights(in textView: NSTextView) {
            symbolHighlightTask?.cancel()
            symbolHighlightGeneration &+= 1
            let generation = symbolHighlightGeneration
            (textView.layoutManager as? AthenaLayoutManager)?.setSymbolHighlights([])
            guard textView.selectedRange().length == 0, parent.fileURL != nil else { return }
            let (line, col) = cursorPosition(in: textView)
            let textLength = (textView.string as NSString).length
            symbolHighlightTask = Task { [weak self] in
                let clock = ContinuousClock()
                try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(250)))
                guard !Task.isCancelled, let self else { return }
                let highlights = await self.parent.onRequestDocumentHighlights(line, col)
                guard !Task.isCancelled, generation == self.symbolHighlightGeneration,
                      let tv = self.textView, (tv.string as NSString).length == textLength else { return }
                let ns = tv.string as NSString
                let lineStarts = Self.lineStartOffsets(ns)
                func offset(_ l: Int, _ c: Int) -> Int? {
                    guard lineStarts.indices.contains(l) else { return nil }
                    return min(lineStarts[l] + c, ns.length)
                }
                let ranges: [NSRange] = highlights.compactMap { h in
                    guard let s = offset(h.startLine, h.startCharacter),
                          let e = offset(h.endLine, h.endCharacter), e > s else { return nil }
                    return NSRange(location: s, length: e - s)
                }
                // A lone occurrence is just the symbol itself; skip the noise.
                (tv.layoutManager as? AthenaLayoutManager)?.setSymbolHighlights(ranges.count > 1 ? ranges : [])
            }
        }

        private static func lineStartOffsets(_ text: NSString) -> [Int] {
            var starts = [0]
            var i = 0
            while i < text.length {
                let c = text.character(at: i)
                if c == 0x0A { starts.append(i + 1) }
                i += 1
            }
            return starts
        }

        /// Keeps the active snippet's tab-stop ranges correct as edits land
        /// in the buffer: shrinks/grows the current stop in place when the
        /// edit falls inside it, and shifts every later stop by the same
        /// length delta — the same offset bookkeeping `applyLSPTextEdits`
        /// does for a batch of edits, applied here to one live edit at a
        /// time. Always returns `true`; this hook only tracks state; it
        /// never blocks an edit. Runs for every text change (typed, pasted,
        /// or programmatic via `shouldChangeText(in:replacementString:)` —
        /// e.g. bracket auto-close), which is harmless since it's a no-op
        /// whenever no snippet is active.
        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            recordPendingHighlightEdit(in: textView, affected: affectedCharRange, replacement: replacementString)
            inlineDriver.willChangeText(range: affectedCharRange, replacement: replacementString)
            nextEditDriver.willChangeText(range: affectedCharRange)
            recordLinkedTagEdit(in: textView, affected: affectedCharRange, replacement: replacementString)
            guard var snippet = activeSnippet else { return true }
            let delta = (replacementString?.utf16.count ?? 0) - affectedCharRange.length
            guard delta != 0 else { return true }

            for i in snippet.stops.indices {
                var range = snippet.stops[i].range
                if i == snippet.currentIndex,
                   affectedCharRange.location >= range.location,
                   NSMaxRange(affectedCharRange) <= NSMaxRange(range) {
                    range.length += delta
                } else if range.location >= NSMaxRange(affectedCharRange) {
                    range.location += delta
                }
                snippet.stops[i].range = range
            }
            activeSnippet = snippet
            return true
        }

        // MARK: Pending edit bookkeeping (incremental highlighting)

        private func recordPendingHighlightEdit(in textView: NSTextView, affected: NSRange, replacement: String?) {
            guard let ts = textView.textStorage, let replacement,
                  NSMaxRange(affected) <= ts.length else {
                pendingHighlightEdit = nil
                return
            }
            pendingHighlightEdit = PendingHighlightEdit(
                affected: affected,
                deletedText: ts.mutableString.substring(with: affected),
                replacementLength: (replacement as NSString).length,
                lengthBefore: ts.length,
                isMultiRange: textView.selectedRanges.count > 1
            )
        }

        /// The edit that produced the current `textDidChange`, or `nil` when
        /// it can't be trusted (multi-range, programmatic edit that bypassed
        /// `shouldChangeText`, or a length mismatch) - callers then do a full pass.
        private func consumePendingHighlightEdit(for textView: NSTextView) -> HighlightEdit? {
            defer { pendingHighlightEdit = nil }
            guard let pending = pendingHighlightEdit, !pending.isMultiRange,
                  textView.selectedRanges.count <= 1,
                  let ts = textView.textStorage,
                  ts.length == pending.lengthBefore - pending.affected.length + pending.replacementLength
            else { return nil }
            return HighlightEdit(
                range: NSRange(location: pending.affected.location, length: pending.replacementLength),
                deletedText: pending.deletedText
            )
        }

        // MARK: Blame annotation

        func updateBlameLabel(in textView: NSTextView, fontSize: CGFloat, fontFamily: String, theme: EditorTheme) {
            guard let label = blameAnnotationLabel else { return }

            let cursorIdx = textView.selectedRange().location
            guard let layoutManager = textView.layoutManager,
                  textView.textContainer != nil
            else { label.alphaValue = 0; return }

            // Compute current 1-based line number
            let nsString = textView.string as NSString
            let safeIdx  = min(cursorIdx, nsString.length)
            var line = 1
            for i in 0..<safeIdx {
                if nsString.character(at: i) == 0x0A { line += 1 }
            }

            guard let blameLine = currentBlameInfo[line] else {
                label.alphaValue = 0
                return
            }

            // Position: find the last glyph on this line's fragment, then place label after it.
            let lineCharRange = nsString.lineRange(for: NSRange(location: safeIdx, length: 0))
            let glyphRange    = layoutManager.glyphRange(forCharacterRange: lineCharRange,
                                                         actualCharacterRange: nil)
            guard glyphRange.location != NSNotFound, glyphRange.length > 0 else {
                label.alphaValue = 0
                return
            }

            let usedRect = layoutManager.lineFragmentUsedRect(forGlyphAt: glyphRange.location,
                                                              effectiveRange: nil)
            let fragmentRect = layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location,
                                                              effectiveRange: nil)
            let glyphLocation = layoutManager.location(forGlyphAt: glyphRange.location)

            label.attributedStringValue = blameAttributedString(
                blameLine, fontSize: fontSize - 1, theme: theme
            )
            label.sizeToFit()
            // Size first: `firstBaselineOffsetFromTop` reflects the string
            // and font just assigned.
            label.frame.origin = Self.blameLabelOrigin(
                lineUsedRect: usedRect,
                lineFragmentRect: fragmentRect,
                glyphBaselineInFragment: glyphLocation.y,
                labelBaselineFromTop: label.firstBaselineOffsetFromTop,
                textContainerInset: textView.textContainerInset
            )
            label.alphaValue = 1
        }

        /// Where the inline blame annotation sits: after the line's last
        /// glyph, with its own text baseline on the code's baseline.
        ///
        /// The label draws one point smaller than the code, so it is shorter
        /// than the line it annotates. Pinning its top to the line fragment's
        /// top — what this did before — therefore left the blame text
        /// floating above the code baseline, and a line-height multiple above
        /// 1 widened that gap further. `lineFragmentRect.minY + glyphBaseline`
        /// is the same baseline `AthenaLayoutManager` uses to place
        /// whitespace markers, so both stay aligned however line height is set.
        /// Pure geometry — no coordinator state, so it stays off the main actor
        /// and is testable without a text view.
        nonisolated static func blameLabelOrigin(
            lineUsedRect: CGRect,
            lineFragmentRect: CGRect,
            glyphBaselineInFragment: CGFloat,
            labelBaselineFromTop: CGFloat,
            textContainerInset: CGSize,
            gap: CGFloat = 20
        ) -> CGPoint {
            let codeBaselineY = lineFragmentRect.minY + glyphBaselineInFragment + textContainerInset.height
            return CGPoint(
                x: lineUsedRect.maxX + textContainerInset.width + gap,
                y: codeBaselineY - labelBaselineFromTop
            )
        }

        private func blameAttributedString(_ b: BlameLine, fontSize: CGFloat, theme: EditorTheme) -> NSAttributedString {
            let font  = NSFont.monospacedSystemFont(ofSize: max(fontSize, 10), weight: .regular)
            let color = NSColor(white: 0.55, alpha: 0.75)
            let attrs: [NSAttributedString.Key: Any] = [
                .font:           font,
                .foregroundColor: color,
            ]
            let summary = b.summary.count > 60 ? String(b.summary.prefix(57)) + "…" : b.summary
            let text    = "\(b.author)  ·  \(relativeDate(b.date))  ·  \(summary)"
            return NSAttributedString(string: text, attributes: attrs)
        }

        private func relativeDate(_ date: Date) -> String {
            let seconds = Int(-date.timeIntervalSinceNow)
            switch seconds {
            case ..<60:          return "just now"
            case 60..<3600:      return "\(seconds / 60)m ago"
            case 3600..<86400:   return "\(seconds / 3600)h ago"
            case 86400..<604800: return "\(seconds / 86400)d ago"
            case 604800..<2592000: return "\(seconds / 604800)w ago"
            case 2592000..<31536000: return "\(seconds / 2592000)mo ago"
            default:             return "\(seconds / 31536000)y ago"
            }
        }

        // MARK: - Bracket-pair match highlighting

        /// Finds the bracket touching the caret — checking just after it,
        /// then just before — and its matching partner via a simple
        /// depth-counting scan (not a full parser: differently-typed nested
        /// brackets aren't tracked), then paints a subtle background on both
        /// via temporary layout-manager attributes. Mirrors
        /// `FindReplaceController`'s match highlighting so it can't be
        /// clobbered by, or clobber, syntax highlighting or the undo stack.
        /// Called on every selection change; only the two previously-painted
        /// ranges are cleared, so unrelated highlights (e.g. find matches)
        /// are left alone.
        private func updateBracketMatchHighlight(in textView: NSTextView) {
            guard let lm = textView.layoutManager else { return }
            let textLength = (textView.string as NSString).length
            for r in highlightedBracketRanges where NSMaxRange(r) <= textLength {
                lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: r)
            }
            highlightedBracketRanges = []

            let selection = textView.selectedRange()
            guard selection.length == 0 else { return }

            let ns = textView.string as NSString
            guard let (openIdx, closeIdx) = matchingBracketPair(in: ns, atCursor: selection.location) else { return }

            let color  = currentTheme.selection.withAlphaComponent(0.55)
            let ranges = [NSRange(location: openIdx, length: 1), NSRange(location: closeIdx, length: 1)]
            for r in ranges { lm.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: r) }
            highlightedBracketRanges = ranges
        }

        /// Looks at the characters immediately after, then before, the caret;
        /// if either is a bracket, scans for its matching partner and returns
        /// both indices (opener first, closer second).
        private func matchingBracketPair(in ns: NSString, atCursor cursor: Int) -> (Int, Int)? {
            for idx in [cursor, cursor - 1] where idx >= 0 && idx < ns.length {
                let c = ns.character(at: idx)
                if let closer = Self.bracketOpeners[c],
                   let match = scanForBracketMatch(in: ns, from: idx + 1, same: c, other: closer, step: 1) {
                    return (idx, match)
                }
                if let opener = Self.bracketClosers[c],
                   let match = scanForBracketMatch(in: ns, from: idx - 1, same: c, other: opener, step: -1) {
                    return (match, idx)
                }
            }
            return nil
        }

        /// Depth-counting scan in `step` direction (±1) from `start`: `same`
        /// (the bracket kind scanned from) increments depth, `other` (its
        /// partner) decrements it, and the index where depth returns to zero
        /// is the match.
        private func scanForBracketMatch(in ns: NSString, from start: Int, same: unichar, other: unichar, step: Int) -> Int? {
            var depth = 1
            var i = start
            while i >= 0, i < ns.length {
                let c = ns.character(at: i)
                if c == same {
                    depth += 1
                } else if c == other {
                    depth -= 1
                    if depth == 0 { return i }
                }
                i += step
            }
            return nil
        }

        // MARK: - Diagnostic squiggle underlines

        /// Reapplies squiggle-underline temporary attributes for every entry
        /// in `currentDiagnostics` — see the property's doc comment for why
        /// this must be re-run after every keystroke (hooked into
        /// `textViewDidChangeSelection` above) as well as whenever a fresh
        /// diagnostics batch arrives from `AppState` (`EditorView.updateNSView`).
        /// Mirrors `updateBracketMatchHighlight`'s clear-then-repaint shape.
        /// Severity → style: `.error`/`.warning` get a themed dotted
        /// underline; `.information` gets a thin, low-alpha one; `.hint` gets
        /// none at all (plan.md item 15: "no underline, or a very subtle one,
        /// for .information/.hint").
        func updateDiagnosticHighlights(in textView: NSTextView) {
            guard let lm = textView.layoutManager else { return }
            let textLength = (textView.string as NSString).length
            for r in highlightedDiagnosticRanges where NSMaxRange(r) <= textLength {
                lm.removeTemporaryAttribute(.underlineStyle, forCharacterRange: r)
                lm.removeTemporaryAttribute(.underlineColor, forCharacterRange: r)
            }
            highlightedDiagnosticRanges = []
            guard !currentDiagnostics.isEmpty else { return }

            let ns = textView.string as NSString
            var newRanges: [NSRange] = []
            for diagnostic in currentDiagnostics {
                guard diagnostic.severity != .hint,
                      let range = diagnosticRange(for: diagnostic, in: ns),
                      NSMaxRange(range) <= textLength
                else { continue }

                let color: NSColor
                let style: Int
                switch diagnostic.severity {
                case .error:
                    color = currentTheme.diagnosticError
                    style = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue
                case .warning:
                    color = currentTheme.diagnosticWarning
                    style = NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue
                case .information:
                    color = currentTheme.diagnosticInfo.withAlphaComponent(0.5)
                    style = NSUnderlineStyle.single.rawValue
                case .hint:
                    continue  // excluded above; unreachable
                }
                lm.addTemporaryAttribute(.underlineStyle, value: style, forCharacterRange: range)
                lm.addTemporaryAttribute(.underlineColor, value: color, forCharacterRange: range)
                newRanges.append(range)
            }
            highlightedDiagnosticRanges = newRanges
        }

        /// Converts a diagnostic's 1-based line/column point into the
        /// `NSRange` to underline. `Diagnostic` (see `SharedTypes.swift`)
        /// carries only a point from the LSP, not an explicit end — so this
        /// underlines the identifier/word touching that point
        /// (`identifierWordRange`, shared with Cmd+Click/rename/⌘D) when
        /// there is one, falling back to the whole line (minus its line
        /// terminator) when the point doesn't land on an identifier.
        private func diagnosticRange(for diagnostic: Diagnostic, in ns: NSString) -> NSRange? {
            guard ns.length > 0 else { return nil }
            let charIndex = characterIndex(forLine: diagnostic.line, column: diagnostic.column, in: ns)
            guard charIndex >= 0, charIndex < ns.length else { return nil }

            if let wordRange = identifierWordRange(in: ns, around: charIndex) {
                return wordRange
            }

            let lineRange = ns.lineRange(for: NSRange(location: charIndex, length: 0))
            var length = lineRange.length
            if length > 0, ns.character(at: lineRange.location + length - 1) == 0x0A {
                length -= 1
                if length > 0, ns.character(at: lineRange.location + length - 1) == 0x0D { length -= 1 }
            }
            guard length > 0 else { return nil }
            return NSRange(location: lineRange.location, length: length)
        }

        /// 1-based line/column → character offset. Same line-walking
        /// convention as `EditorScrollProxy.jumpTo`/`promptGoToLine` (the
        /// reverse of `position(in:at:)` below), duplicated here rather than
        /// shared since none of those call sites have a common seam today.
        private func characterIndex(forLine line: Int, column: Int, in ns: NSString) -> Int {
            var idx = 0
            var current = 1
            while current < line && idx < ns.length {
                let r = ns.range(of: "\n", options: [], range: NSRange(location: idx, length: ns.length - idx))
                if r.location == NSNotFound { break }
                idx = r.location + 1
                current += 1
            }
            let lineRange = ns.lineRange(for: NSRange(location: min(idx, ns.length), length: 0))
            return min(idx + max(1, column) - 1, NSMaxRange(lineRange))
        }

        /// The diagnostic (if any) whose squiggle range contains `charIndex` —
        /// computed from the same `diagnosticRange` used to paint the
        /// underlines, so "hovering the squiggle" can't disagree with where
        /// it's actually drawn. Excludes `.hint` (never underlined, so never
        /// hover-prioritized either). Checked first, and prioritized over an
        /// LSP hover round-trip, from `triggerHover` below — it's just a
        /// local array scan, no I/O.
        private func diagnostic(at charIndex: Int, in ns: NSString) -> Diagnostic? {
            for diagnostic in currentDiagnostics where diagnostic.severity != .hint {
                if let range = diagnosticRange(for: diagnostic, in: ns), NSLocationInRange(charIndex, range) {
                    return diagnostic
                }
            }
            return nil
        }

        // MARK: - Merge-conflict resolution UI (plan.md item 23, "D5")

        /// Recomputes conflict regions from the live buffer and repaints
        /// their ours/theirs background tints — mirrors
        /// `updateBracketMatchHighlight`/`updateDiagnosticHighlights`'s
        /// clear-then-repaint shape exactly, called from the same spots
        /// (see `currentConflictRegions`'s doc comment). Also pushes the
        /// region list to `GutterView` so its marker glyph and click menu
        /// stay in sync — when `currentConflictScanTrusted` is `false`
        /// (git itself doesn't consider this file unmerged), both the
        /// overlay and the gutter's regions are cleared instead, even if
        /// the raw text still contains marker-like lines.
        func updateConflictHighlights(in textView: NSTextView) {
            guard let lm = textView.layoutManager else { return }
            let textLength = (textView.string as NSString).length
            for r in highlightedConflictRanges where NSMaxRange(r) <= textLength {
                lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: r)
            }
            highlightedConflictRanges = []

            guard currentConflictScanTrusted else {
                currentConflictRegions = []
                gutterView?.conflictRegions = []
                gutterView?.needsDisplay = true
                return
            }

            let regions = ConflictParser.parse(textView.string)
            currentConflictRegions = regions
            gutterView?.conflictRegions = regions
            gutterView?.needsDisplay = true
            guard !regions.isEmpty else { return }

            // Treats the conflict the same way the diff viewer treats an
            // old/new pair — "ours" as the losing/old side, "theirs" as the
            // incoming/new side — reusing `diffRemoved`/`diffAdded` rather
            // than adding two more theme colors (plan.md item 23 point 3
            // explicitly allows either).
            let oursColor   = currentTheme.diffRemoved.withAlphaComponent(0.15)
            let theirsColor = currentTheme.diffAdded.withAlphaComponent(0.15)
            var newRanges: [NSRange] = []
            for region in regions {
                if region.oursRange.length > 0, NSMaxRange(region.oursRange) <= textLength {
                    lm.addTemporaryAttribute(.backgroundColor, value: oursColor, forCharacterRange: region.oursRange)
                    newRanges.append(region.oursRange)
                }
                if region.theirsRange.length > 0, NSMaxRange(region.theirsRange) <= textLength {
                    lm.addTemporaryAttribute(.backgroundColor, value: theirsColor, forCharacterRange: region.theirsRange)
                    newRanges.append(region.theirsRange)
                }
            }
            highlightedConflictRanges = newRanges
        }

        /// Applies one `ConflictRegion` resolution through the same
        /// undo-aware `replace(_:with:in:)` path as every other editor
        /// command (line move/copy, indent, comment…) — resolving a
        /// conflict is a normal, undoable edit. Replaces the ENTIRE region
        /// (all three marker lines included) with just the chosen content;
        /// `textDidChange`/`textViewDidChangeSelection` re-run
        /// `updateConflictHighlights` afterward, so a file with no regions
        /// left simply stops showing this UI (plan.md item 23 point 4) with
        /// no separate bookkeeping needed here.
        func resolveConflict(_ region: ConflictRegion, choice: ConflictResolutionChoice) {
            guard let tv = textView else { return }
            replace(region.range, with: region.resolvedText(for: choice), in: tv)
        }

        /// Escape with multiple ranges/carets selected: drop back to a single
        /// cursor at the last (highest-location) range, mirroring VS Code's
        /// "remove secondary cursors" behavior.
        private func collapseToSingleCursor(_ tv: NSTextView) {
            guard let last = tv.selectedRanges.map(\.rangeValue).max(by: { $0.location < $1.location }) else { return }
            tv.setSelectedRange(last)
        }

        // MARK: - Key interception (completion popup + ghost text)

        /// Called by `AthenaTextView.keyDown` before AppKit processes the event.
        /// Returns `true` to consume the event.
        func handleKeyDown(_ event: NSEvent) -> Bool {
            // Any keystroke dismisses a pending/visible hover tooltip —
            // including Escape (case 53 below also dismisses the popup,
            // ghost text, and find bar).
            cancelHover()

            switch event.keyCode {
            case 36:  // Return — accept completion, or auto-indent the new line
                if completionController.isVisible {
                    return completionController.confirmSelection()
                }
                // Multi-range selections fall through to native multi-range
                // Return handling (a plain "\n" at every range) rather than
                // this single-range indent computation.
                if currentAutoIndent, let tv = textView, tv.selectedRanges.count <= 1 {
                    return handleAutoIndentReturn(in: tv)
                }
                return false
            case 48:  // Tab — accept completion, accept ghost text, or advance snippet tab stop
                if completionController.isVisible {
                    return completionController.confirmSelection()
                }
                // Accepting goes through shouldChangeText/didChangeText, so
                // textDidChange already updates content and highlighting.
                if inlineDriver.handleKey(event) { return true }
                if let tv = textView, advanceSnippet(in: tv) {
                    return true
                }
                // Next edit: first Tab jumps to it, the second applies it.
                if event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                   nextEditDriver.handleTab() {
                    return true
                }
                if let tv = textView, expandEmmetAbbreviation(in: tv) {
                    return true
                }
                return false
            case 51:  // Backspace — delete an auto-inserted empty pair as a unit
                if let tv = textView, deleteEmptyPairIfPresent(in: tv) { return true }
                return false
            case 53:  // Escape — dismiss popup, ghost text, the find/replace bar, multi-cursor, or a snippet
                if completionController.isVisible {
                    completionController.dismiss()
                    completionSuppressed = true
                    shownCompletionLabels = []
                    return true
                }
                if inlineDriver.handleKey(event) { return true }
                if nextEditDriver.handleEscape() { return true }
                if signatureController.isVisible {
                    signatureDebounce?.cancel()
                    signatureController.dismiss()
                    signatureCall = nil
                    return true
                }
                if findReplaceController?.isVisible == true { findReplaceController?.dismiss(); return true }
                if let tv = textView, tv.selectedRanges.count > 1 {
                    collapseToSingleCursor(tv)
                    return true
                }
                if activeSnippet != nil {
                    activeSnippet = nil
                    return true
                }
                // Lowest priority: nothing in-editor was left to dismiss —
                // let Zen mode's Escape-to-exit have it (plan.md item 28).
                return parent.onEscapeUnhandled()
            case 125: // Down arrow — navigate popup
                if completionController.isVisible  { completionController.moveDown(); return true }
                return false
            case 126: // Up arrow — navigate popup
                if completionController.isVisible  { completionController.moveUp();   return true }
                return false
            default:
                // ⌘→ (accept next word) and ⌥] / ⌥[ (alternatives) — only
                // while ghost text is showing; otherwise the keys keep
                // their normal meaning.
                return inlineDriver.handleKey(event)
            }
        }

        // MARK: - Completion trigger

        private func triggerCompletion() async {
            guard let tv = textView else { return }
            let (line, col) = cursorPosition(in: tv)
            let word = currentWord(in: tv)

            // Trigger only when the cursor is in a word or immediately after "."
            let nsStr = tv.string as NSString
            let idx   = tv.selectedRange().location
            let prev  = idx > 0 ? nsStr.character(at: idx - 1) : 0
            let isDotTrigger = prev == 46 /* "." */
            guard !word.isEmpty || isDotTrigger else {
                completionController.dismiss()
                return
            }

            let wRange   = currentWordRange(in: tv)
            let language = parent.fileURL.map { Language.detect(from: $0) }

            // Buffer identifiers are available synchronously, so they show
            // immediately. A language server that is slow, still starting,
            // or wedged must never be what stands between a keystroke and a
            // suggestion: `LSPManager.sendRequest` waits on a reply that a
            // hung server never sends, and awaiting it first meant the popup
            // never appeared at all. A "." is member access, which only a
            // semantic source can answer, so the buffer stays out of that.
            var bufferItems: [CompletionItem] = []
            if !isDotTrigger, BufferCompletionProvider.isEnabled(for: language) {
                bufferItems = BufferCompletionProvider.items(in: nsStr, cursor: idx, wordRange: wRange)
                present(rank(bufferItems, matching: word), wordRange: wRange, in: tv)
            }

            // Semantic items land later and win the merge; buffer words only
            // fill the gaps they leave.
            let items = await parent.onRequestCompletion(line, col, isDotTrigger ? "." : nil)
            guard !Task.isCancelled, let tv = textView,
                  tv.selectedRange().location == idx else { return }

            var seen = Set(items.map(\.label))
            let merged = items + bufferItems.filter { seen.insert($0.label).inserted }
            present(rank(merged, matching: word), wordRange: wRange, in: tv)
        }

        /// Orders candidates against the partial word under the caret.
        private func rank(_ items: [CompletionItem], matching word: String) -> [CompletionItem] {
            // No partial word to rank against (e.g. right after "."): keep
            // the merge's own order as-is — Drizzle's curated items first,
            // then LSP's response order. Re-sorting by `sortText` here would
            // compare LSP's real rank strings against Drizzle's
            // label-as-sortText fallback and, since digits sort before
            // letters, silently bury Drizzle's items under any
            // digit-prefixed LSP sortText.
            guard !word.isEmpty else { return Array(items.prefix(20)) }
            return items
                .compactMap { item -> (item: CompletionItem, score: Int)? in
                    guard let score = fuzzyNameScore(query: word, target: item.filterText ?? item.label) else { return nil }
                    return (item, score)
                }
                // Higher fuzzy score first; the server's own `sortText`
                // (falling back to label) breaks ties so equally-fuzzy-
                // matched items don't reorder unpredictably between keystrokes.
                .sorted {
                    $0.score != $1.score
                        ? $0.score > $1.score
                        : ($0.item.sortText ?? $0.item.label) < ($1.item.sortText ?? $1.item.label)
                }
                .prefix(20)
                .map { $0.item }
        }

        /// Shows `items`, or dismisses when nothing matches.
        ///
        /// Called twice per keystroke — once with buffer words, once with the
        /// semantic merge — so it skips a redundant re-show: reissuing an
        /// identical list would reset a selection the user has already moved
        /// with the arrow keys, and Escape stays honoured until the next edit.
        private func present(_ items: [CompletionItem], wordRange: NSRange, in tv: NSTextView) {
            guard !completionSuppressed else { return }
            guard !items.isEmpty else {
                completionController.dismiss()
                shownCompletionLabels = []
                return
            }
            let labels = items.map(\.label)
            if completionController.isVisible, labels == shownCompletionLabels { return }
            shownCompletionLabels = labels

            var actual  = NSRange()
            let screenRect = tv.firstRect(
                forCharacterRange: NSRange(location: wordRange.location, length: 0),
                actualRange: &actual
            )

            completionController.fontSize = max(parent.fontSize - 2, 9)
            completionController.show(items: items, wordRange: wordRange, screenRect: screenRect)
            completionController.onAccept = { [weak self, weak tv] item, range in
                guard let self, let textView = tv else { return }
                self.insertCompletion(item, wordRange: range, in: textView)
            }
            completionController.onDismiss = { [weak self] in
                self?.completionResolveDebounce?.cancel()
                self?.completionDocController.dismiss()
            }
            completionController.onSelectionChange = { [weak self] item in
                self?.scheduleCompletionDocResolve(for: item)
            }
        }

        /// Debounced `completionItem/resolve` for the currently-highlighted
        /// popup row — only the highlighted item is ever resolved, not the
        /// full list, and arrow-key repeats cancel the previous request the
        /// same way `scheduleHover` debounces mouse movement.
        private func scheduleCompletionDocResolve(for item: CompletionItem) {
            completionResolveDebounce?.cancel()
            completionDocController.dismiss()

            // Nothing to resolve for non-LSP items (Drizzle's static
            // snippets) or items whose initial response already included docs.
            if let doc = item.documentation, !doc.isEmpty {
                showCompletionDoc(doc)
                return
            }

            completionResolveDebounce = Task { [weak self] in
                let clock = ContinuousClock()
                try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(150)))
                guard !Task.isCancelled, let self else { return }
                guard let doc = await self.parent.onResolveCompletionDoc(item.id), !doc.isEmpty else { return }
                self.showCompletionDoc(doc)
            }
        }

        private func showCompletionDoc(_ text: String) {
            guard completionController.isVisible else { return }
            completionDocController.fontSize = max(parent.fontSize - 2, 9)
            completionDocController.show(text: text, near: completionController.screenFrame, placement: .rightOf)
        }

        // MARK: - Signature help (parameter hints)

        /// Keeps the parameter-hint panel in step with the caret.
        ///
        /// The call the caret is inside is computed locally
        /// (`SignatureHelpTrigger`), so leaving a call hides the panel and
        /// typing a comma moves the emphasis immediately. The language
        /// server is only asked when the caret enters a *different* call —
        /// one request per call, not per keystroke.
        /// `allowShow` is false for caret movement: moving into a call — or
        /// merely reopening a file with the caret already inside one — must
        /// not conjure the panel. Hints appear when the user types an
        /// argument list and follow the caret from there, which is when they
        /// are wanted and not before.
        private func updateSignatureHelp(in textView: NSTextView, allowShow: Bool) {
            let text = textView.string as NSString
            let cursor = textView.selectedRange().location
            guard textView.selectedRange().length == 0,
                  let context = SignatureHelpTrigger.callContext(text: text, cursor: cursor) else {
                signatureDebounce?.cancel()
                signatureController.dismiss()
                signatureCall = nil
                return
            }

            if let current = signatureCall, current.openParen == context.openParen {
                let updated = current.help.withActiveParameter(context.argumentIndex)
                signatureCall = (context.openParen, updated)
                // Only keep an already-visible panel in step; don't revive a
                // dismissed one just because the caret moved.
                if signatureController.isVisible {
                    presentSignature(updated, in: textView)
                }
                return
            }

            guard allowShow else {
                signatureDebounce?.cancel()
                signatureController.dismiss()
                signatureCall = nil
                return
            }

            let trigger: String? = cursor > 0
                ? (text.character(at: cursor - 1) == 0x28 ? "(" : text.character(at: cursor - 1) == 0x2C ? "," : nil)
                : nil
            let (line, col) = cursorPosition(in: textView)
            signatureDebounce?.cancel()
            signatureDebounce = Task { [weak self] in
                let clock = ContinuousClock()
                try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(90)))
                guard !Task.isCancelled, let self, let tv = self.textView else { return }
                guard let help = await self.parent.onRequestSignatureHelp(line, col, trigger) else {
                    self.signatureController.dismiss()
                    self.signatureCall = nil
                    return
                }
                // The caret may have moved on while the server answered.
                guard !Task.isCancelled,
                      let now = SignatureHelpTrigger.callContext(text: tv.string as NSString,
                                                                 cursor: tv.selectedRange().location),
                      now.openParen == context.openParen else { return }
                let ranked = help.withActiveParameter(now.argumentIndex)
                self.signatureCall = (context.openParen, ranked)
                self.presentSignature(ranked, in: tv)
            }
        }

        private func presentSignature(_ help: SignatureHelp, in textView: NSTextView) {
            guard !help.label.isEmpty else {
                signatureController.dismiss()
                return
            }
            var actual = NSRange()
            let screenRect = textView.firstRect(
                forCharacterRange: NSRange(location: textView.selectedRange().location, length: 0),
                actualRange: &actual
            )
            signatureController.show(help, near: screenRect, fontSize: parent.fontSize)
        }

        // MARK: - Completion helpers

        private func currentWord(in textView: NSTextView) -> String {
            let idx  = textView.selectedRange().location
            let text = textView.string as NSString
            var start = idx
            while start > 0 {
                let c = text.character(at: start - 1)
                if c == 95 || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) {
                    start -= 1
                } else { break }
            }
            return text.substring(with: NSRange(location: start, length: idx - start))
        }

        private func currentWordRange(in textView: NSTextView) -> NSRange {
            let idx  = textView.selectedRange().location
            let text = textView.string as NSString
            var start = idx
            while start > 0 {
                let c = text.character(at: start - 1)
                if c == 95 || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) {
                    start -= 1
                } else { break }
            }
            return NSRange(location: start, length: idx - start)
        }

        /// Inserts the completion's text, expanding it as a snippet
        /// (`$1`/`${1:placeholder}`/`$0`) via `SnippetEngine` when it's
        /// shaped like one. A snippet with two or more tab stops becomes
        /// "active" — its first stop's range is selected (placeholder text
        /// selected so typing overwrites it, mirroring `wrapSelection`'s
        /// post-insertion selection above) and Tab (see `handleKeyDown`)
        /// cycles through the rest. Plain text (no `$`-markers, the common
        /// case) or a snippet with only an implicit/explicit `$0` behaves
        /// exactly as before: caret placed at the single relevant point, no
        /// tracking set up.
        private func insertCompletion(_ item: CompletionItem, wordRange: NSRange, in textView: NSTextView) {
            guard let ts = textView.textStorage else { return }
            let raw      = item.insertText.isEmpty ? item.label : item.insertText
            let expanded = SnippetEngine.expand(raw)
            ts.beginEditing()
            ts.replaceCharacters(in: wordRange, with: expanded.text)
            ts.endEditing()

            switch expanded.tabStops.count {
            case 0:
                textView.setSelectedRange(NSRange(location: wordRange.location + (expanded.text as NSString).length, length: 0))
                activeSnippet = nil
            case 1:
                // Only the (implicit or explicit) final stop — nothing to
                // Tab-cycle; just land the caret there.
                let stop = expanded.tabStops[0]
                textView.setSelectedRange(NSRange(location: stop.range.location + wordRange.location, length: stop.range.length))
                activeSnippet = nil
            default:
                let stops = expanded.tabStops.map {
                    SnippetTabStop(index: $0.index, range: NSRange(location: $0.range.location + wordRange.location, length: $0.range.length))
                }
                activeSnippet = ActiveSnippet(stops: stops, currentIndex: 0)
                textView.setSelectedRange(stops[0].range)
            }

            parent.onContentChange(textView.string)
            applyHighlighting(to: textView)
            completionController.dismiss()
        }

        /// Advances the active snippet to its next tab stop, selecting that
        /// stop's range. Returns `false` when no snippet is active (so the
        /// caller — Tab's priority chain in `handleKeyDown` — falls through
        /// to normal Tab handling); otherwise returns `true`, consuming the
        /// keystroke even when this was the final stop (landing on `$0`
        /// ends tracking, but the Tab that got you there is still handled,
        /// not passed through as a literal tab character).
        /// Starts tab-stop tracking for externally expanded snippets (Emmet):
        /// selects the first stop; Tab then advances through the rest.
        func beginSnippet(stops: [SnippetTabStop], in tv: NSTextView) {
            guard let first = stops.first else { activeSnippet = nil; return }
            activeSnippet = stops.count > 1 ? ActiveSnippet(stops: stops, currentIndex: 0) : nil
            tv.setSelectedRange(first.range)
        }

        private func advanceSnippet(in tv: NSTextView) -> Bool {
            guard var snippet = activeSnippet else { return false }
            let nextIndex = snippet.currentIndex + 1
            guard nextIndex < snippet.stops.count else { return true }

            snippet.currentIndex = nextIndex
            activeSnippet = snippet
            tv.setSelectedRange(snippet.stops[nextIndex].range)
            if snippet.isOnFinalStop {
                activeSnippet = nil
            }
            return true
        }

        /// Cancels the active snippet's tracking when the selection moves
        /// outside the current stop's range — a mouse click elsewhere, or
        /// an arrow-key move out of the placeholder. Typing inside the
        /// current stop keeps it alive: `shouldChangeTextIn` below grows/
        /// shrinks that stop's tracked range in lockstep with the edit
        /// before this runs, so the resulting caret position still falls
        /// within it.
        private func updateActiveSnippetTracking(for textView: NSTextView) {
            guard let snippet = activeSnippet else { return }
            let current   = snippet.currentRange
            let selection = textView.selectedRange()
            let withinCurrentStop = selection.location >= current.location
                && NSMaxRange(selection) <= NSMaxRange(current)
            if !withinCurrentStop {
                activeSnippet = nil
            }
        }

        /// Cancels any active snippet's tab-stop tracking. Called by
        /// `EditorView.updateNSView` whenever the reused text view's content
        /// is swapped for a different tab/file (`textView.string != content`)
        /// — a snippet's ranges are only meaningful against the document
        /// they were created in, and that swap happens via a direct
        /// `textView.string =` assignment that (deliberately, like
        /// `textDidChange`) never reaches `shouldChangeTextIn`/
        /// `textViewDidChangeSelection`, so nothing else would clear it.
        func cancelActiveSnippet() {
            activeSnippet = nil
        }

        // MARK: Private

        /// Computes 1-based line and column numbers for the current cursor offset.
        private func cursorPosition(in textView: NSTextView) -> (line: Int, column: Int) {
            position(in: textView.string, at: textView.selectedRange().location)
        }

        /// The 1-based line span covered by a non-empty selection. A bare
        /// caret returns `nil` — there is nothing to share as context.
        private func selectedLineRange(in textView: NSTextView) -> ClosedRange<Int>? {
            let range = textView.selectedRange()
            guard range.length > 0 else { return nil }
            let text = textView.string
            let start = position(in: text, at: range.location).line
            // A selection ending exactly at a line start visually covers the
            // lines above it, not the empty one below.
            let rawEnd = position(in: text, at: range.location + range.length).line
            let end = max(start, rawEnd - ((text as NSString).character(at: max(0, range.location + range.length - 1)) == 10 ? 1 : 0))
            return start...end
        }

        /// Computes 1-based line/column for an arbitrary character offset —
        /// not necessarily the current selection. Shared by `cursorPosition`
        /// above and by Cmd+Click "Go to Definition" / hover-dwell lookups,
        /// which both need the position of the *clicked/hovered* index.
        private func position(in text: String, at charIndex: Int) -> (line: Int, column: Int) {
            let nsString = text as NSString
            let safeOffset = min(max(charIndex, 0), nsString.length)

            var line = 1
            var lineStartOffset = 0

            for i in 0..<safeOffset {
                if nsString.character(at: i) == 0x0A { // newline
                    line += 1
                    lineStartOffset = i + 1
                }
            }

            let column = safeOffset - lineStartOffset + 1
            return (line, column)
        }
    }
}
