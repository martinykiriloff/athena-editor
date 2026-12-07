// BottomPanelView.swift
// Athena — bottom panel: Terminal · Problems · Output.
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - BottomPanelView

struct BottomPanelView: View {
    @Environment(AppState.self) private var appState

    private var headerHeight: CGFloat { appState.sf(32) }

    var body: some View {
        VStack(spacing: 0) {
            header
            panelContent
        }
    }

    // MARK: Header

    /// One row, as in VS Code: view tabs on the left, then the active view's
    /// own actions and the panel's maximize/close on the right.
    private var header: some View {
        HStack(spacing: appState.sf(2)) {
            ForEach(BottomPanel.allCases, id: \.self) { panel in
                bottomPanelTab(panel)
            }

            Spacer(minLength: appState.sf(8))

            viewActions

            Divider()
                .frame(height: appState.sf(16))
                .padding(.horizontal, appState.sf(4))

            PanelHeaderButton(
                systemImage: appState.isBottomPanelMaximized
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right",
                help: appState.isBottomPanelMaximized ? "Restore Panel Size" : "Maximize Panel Size"
            ) {
                appState.isBottomPanelMaximized.toggle()
            }

            PanelHeaderButton(systemImage: "xmark", help: "Hide Panel") {
                appState.showBottomPanel = false
            }
        }
        .padding(.horizontal, appState.sf(8))
        .frame(height: headerHeight)
        .background(appState.panelBackground)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Panel header")
    }

    @ViewBuilder
    private var viewActions: some View {
        switch appState.activeBottomPanel {
        case .terminal:
            PanelHeaderButton(systemImage: "plus", help: "New Terminal (⌃⇧`)") {
                appState.newTerminalSession()
            }
            PanelHeaderButton(systemImage: "trash", help: "Kill Terminal") {
                if let id = appState.activeTerminalSessionId {
                    appState.closeTerminalSession(id)
                }
            }
            .disabled(appState.activeTerminalSessionId == nil)
        case .output:
            if appState.taskCenter.runningLabel != nil || !appState.taskCenter.backgroundLabels.isEmpty {
                PanelHeaderButton(systemImage: "stop.fill", help: "Stop Task") {
                    appState.stopWorkspaceTask()
                }
            }
            PanelHeaderButton(systemImage: "trash", help: "Clear Output") {
                appState.scriptOutput = ""
            }
            .disabled(appState.scriptOutput.isEmpty)
        case .debugConsole:
            PanelHeaderButton(systemImage: "trash", help: "Clear Console") {
                appState.debugConsoleEntries = []
            }
            .disabled(appState.debugConsoleEntries.isEmpty)
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func bottomPanelTab(_ panel: BottomPanel) -> some View {
        let isActive = appState.activeBottomPanel == panel
        let shape = RoundedRectangle(cornerRadius: appState.sf(5), style: .continuous)

        Button {
            appState.activeBottomPanel = panel
        } label: {
            HStack(spacing: appState.sf(5)) {
                Text(panelLabel(panel))
                    .font(.system(size: appState.sf(11.5), weight: isActive ? .medium : .regular))
                    .foregroundStyle(isActive ? .primary : .secondary)

                if panel == .problems, problemCount > 0 {
                    Text("\(problemCount)")
                        .font(.system(size: appState.sf(9.5), weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, appState.sf(5))
                        .padding(.vertical, appState.sf(1))
                        .background(Capsule().fill(Color.accentColor))
                }
            }
            .padding(.horizontal, appState.sf(8))
            .padding(.vertical, appState.sf(4))
            .background(shape.fill(Color.primary.opacity(isActive ? 0.1 : 0)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(panelLabel(panel))
        .accessibilityValue(panel == .problems && problemCount > 0 ? "\(problemCount) problems" : "")
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }

    private var problemCount: Int {
        appState.mergedDiagnostics.values.reduce(0) { $0 + $1.count }
    }

    private func panelLabel(_ panel: BottomPanel) -> String {
        switch panel {
        case .terminal:  return "Terminal"
        case .scripts:   return "Scripts"
        case .output:    return "Output"
        case .problems:  return "Problems"
        case .sfcclogs:  return "SFCC Logs"
        case .references: return "References"
        case .debugConsole: return "Debug Console"
        case .hierarchy: return "Hierarchy"
        case .httpResponse: return "HTTP Response"
        case .queryResults: return "Query Results"
        }
    }

    // MARK: Panel Content

    @ViewBuilder
    private var panelContent: some View {
        switch appState.activeBottomPanel {
        case .terminal:  TerminalPanelView()
        case .scripts:   ScriptsPanelView()
        case .output:    OutputView()
        case .problems:  ProblemsView()
        case .sfcclogs:  SFCCLogView()
        case .references: ReferencesPanelView()
        case .debugConsole: DebugConsoleView()
        case .hierarchy: HierarchyPanelView()
        case .httpResponse: HTTPResponseView()
        case .queryResults: QueryResultsPanelView()
        }
    }
}

// MARK: - TerminalPanelView

/// Hosts the terminal panel's session list (right, as in VS Code) plus the stack of every
/// open session's `TerminalView` (plan.md item 21). Every session's view is
/// kept mounted — never conditionally instantiated — so switching sessions only
/// toggles which one is visible/hit-testable rather than tearing down (and
/// killing) a background shell.
private struct TerminalPanelView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        GeometryReader { geo in
            // The list may take up to half the panel (unzoomed points); the
            // stored width is only capped at render time.
            let maxList = max(0, (geo.size.width / 2) / appState.uiScale)
            let listWidth = min(appState.terminalListWidth, maxList)

            HStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if !appState.terminalSessions.isEmpty {
                    // Dragging left (negative translation) widens the list.
                    ResizeDivider(axis: .vertical, size: { listWidth }) { base, t in
                        appState.terminalListWidth = min(max(base - t / appState.uiScale, 60), maxList)
                    }
                    TerminalListView()
                        .frame(width: appState.sf(listWidth))
                }
            }
        }
        // Deferred to here so the shell starts in the open folder: at app
        // init no workspace has been restored yet.
        .onAppear { appState.ensureTerminalSession() }
    }

    @ViewBuilder
    private var content: some View {
        Group {
            if appState.terminalSessions.isEmpty {
                emptyState
            } else {
                ZStack {
                    ForEach(appState.terminalSessions) { session in
                        let isActive = session.id == appState.activeTerminalSessionId
                        TerminalView(session: session, isActive: isActive, fontSize: appState.sf(13), theme: appState.currentTheme)
                            .opacity(isActive ? 1 : 0)
                            .allowsHitTesting(isActive)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: appState.sf(8)) {
            Text("No terminal sessions")
                .font(.system(size: appState.sf(13)))
                .foregroundColor(.secondary)
            Button("New Terminal") {
                appState.newTerminalSession()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

// TerminalView is defined in UI/TerminalView.swift (uses SwiftTerm).

// MARK: - PanelHeaderButton

/// Icon button for the panel header, with a hover plate like VS Code's
/// action bar.
private struct PanelHeaderButton: View {
    @Environment(AppState.self) private var appState
    @Environment(\.isEnabled) private var isEnabled

    let systemImage: String
    let help: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: appState.sf(11.5)))
                .foregroundStyle(isEnabled ? Color.secondary : Color.secondary.opacity(0.4))
                .frame(width: appState.sf(24), height: appState.sf(22))
                .background(
                    RoundedRectangle(cornerRadius: appState.sf(5), style: .continuous)
                        .fill(Color.primary.opacity(isHovered && isEnabled ? 0.1 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - ProblemsView

struct ProblemsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Group {
            if appState.mergedDiagnostics.values.allSatisfy(\.isEmpty) {
                emptyState
            } else {
                diagnosticsList
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var emptyState: some View {
        VStack(spacing: appState.sf(8)) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: appState.sf(28)))
                .foregroundColor(.secondary)
            Text("No problems")
                .font(.system(size: appState.sf(13)))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var diagnosticsList: some View {
        List {
            // Sorted like `sortedDiagnostics` (F8's order) — dictionary key
            // order is arbitrary and reshuffles on every publish.
            let merged = appState.mergedDiagnostics
            ForEach(merged.keys.sorted { $0.path < $1.path }, id: \.self) { fileURL in
                let fileDiagnostics = (merged[fileURL] ?? []).sorted {
                    ($0.line, $0.column) < ($1.line, $1.column)
                }
                if !fileDiagnostics.isEmpty {
                    Section {
                        ForEach(fileDiagnostics) { diagnostic in
                            HStack(spacing: 0) {
                                Button {
                                    Task { await appState.navigateToDiagnostic(diagnostic) }
                                } label: {
                                    DiagnosticRowView(diagnostic: diagnostic)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Go to \(diagnostic.fileURL.lastPathComponent):\(diagnostic.line):\(diagnostic.column)")
                                .accessibilityLabel(String(describing: diagnostic.severity) + " " + diagnostic.message)
                                .accessibilityValue("\(diagnostic.fileURL.lastPathComponent), line \(diagnostic.line), column \(diagnostic.column)")
                                .accessibilityHint("Go to problem")

                                Button {
                                    Task { await appState.askClaude(about: [diagnostic], .fix) }
                                } label: {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: appState.sf(11)))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, appState.sf(6))
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Fix with Claude")
                                .accessibilityLabel("Fix with Claude")
                            }
                            .contextMenu { problemMenu([diagnostic]) }
                        }
                    } header: {
                        Text(fileURL.lastPathComponent)
                            .font(.system(size: appState.sf(11), weight: .semibold))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .contextMenu {
                                Button("Fix All in File with Claude") {
                                    Task { await appState.askClaude(about: fileDiagnostics, .fix) }
                                }
                                Button("Explain All in File with Claude") {
                                    Task { await appState.askClaude(about: fileDiagnostics, .explain) }
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    @ViewBuilder
    private func problemMenu(_ diagnostics: [Diagnostic]) -> some View {
        Button("Fix with Claude") {
            Task { await appState.askClaude(about: diagnostics, .fix) }
        }
        Button("Explain with Claude") {
            Task { await appState.askClaude(about: diagnostics, .explain) }
        }
        Divider()
        Button("Copy Message") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(diagnostics.map(\.message).joined(separator: "\n"), forType: .string)
        }
    }
}

// MARK: - DiagnosticRowView

private struct DiagnosticRowView: View {
    let diagnostic: Diagnostic
    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(alignment: .top, spacing: appState.sf(8)) {
            severityIcon
                .font(.system(size: appState.sf(13)))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: appState.sf(2)) {
                Text(diagnostic.message)
                    .font(.system(size: appState.sf(12)))
                    .foregroundColor(.primary)

                Text("\(diagnostic.fileURL.lastPathComponent):\(diagnostic.line):\(diagnostic.column)"
                     + (diagnostic.source.map { " · \($0)" } ?? ""))
                    .font(.system(size: appState.sf(11)))
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(.vertical, appState.sf(2))
    }

    @ViewBuilder
    private var severityIcon: some View {
        switch diagnostic.severity {
        case .error:
            Image(systemName: "xmark.circle.fill")
                .foregroundColor(.red)
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(.yellow)
        case .information:
            Image(systemName: "info.circle.fill")
                .foregroundColor(.blue)
        case .hint:
            Image(systemName: "lightbulb.fill")
                .foregroundColor(.secondary)
        }
    }
}

// MARK: - OutputView

struct OutputView: View {
    @Environment(AppState.self) private var appState

    // Clear lives in the panel header (`BottomPanelView.viewActions`).
    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    Text(appState.scriptOutput.isEmpty
                         ? "[Athena] Output log initialised.\n[Athena] Run a script to see output…"
                         : appState.scriptOutput)
                        .font(.system(size: appState.sf(12), design: .monospaced))
                        .foregroundColor(appState.scriptOutput.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(appState.sf(8))
                        .id("bottom")
                }
                .onChange(of: appState.scriptOutput) { _, _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
                .onAppear {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }
}
