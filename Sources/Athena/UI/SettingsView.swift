// SettingsView.swift
// Athena — application preferences window, VS Code parity.
// All controls write directly to AppState; changes take effect immediately.

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppState.self)      private var appState
    @Environment(UpdateService.self) private var updateService

    @State private var query = ""

    private var filter: SettingsFilter { SettingsFilter(query: query) }

    var body: some View {
        VStack(spacing: 0) {
            TextField("Search settings", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 4)

            if filter.isActive {
                searchResults
            } else {
                TabView {
                    editorTab
                        .tabItem { Label("Editor", systemImage: "doc.text") }
                    appearanceTab
                        .tabItem { Label("Appearance", systemImage: "paintbrush") }
                    aiTab
                        .tabItem { Label("AI", systemImage: "sparkles") }
                    KeybindingsView()
                        .tabItem { Label("Keybindings", systemImage: "keyboard") }
                    updatesTab
                        .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
                    aboutTab
                        .tabItem { Label("About", systemImage: "info.circle") }
                }
            }
        }
        .environment(\.settingsFilter, filter)
        .frame(width: 680, height: 560)
        // Loaded here rather than on the AI tab so its fields are filled in
        // when they first appear as search results too.
        .task {
            guard !aiLoaded else { return }
            aiLoaded = true
            apiKey      = appState.claudeAPIKey
            claudeModel = await appState.settingsService.value(for: "claudeModel",  default: "claude-opus-4-5")
        }
    }

    // MARK: - Search

    /// Every searchable setting in one form, narrowed by `filter`.
    @ViewBuilder
    private var searchResults: some View {
        if SettingsIndex.all.contains(where: { filter.matches([$0.title] + $0.labels) }) {
            let state = Bindable(appState)
            Form {
                editorSections(state: state)
                appearanceSections(state: state)
                aiSections
            }
            .formStyle(.grouped)
        } else {
            VStack(spacing: 6) {
                Text("No settings match \u{201C}\(query)\u{201D}")
                    .foregroundStyle(.secondary)
                Text("Keybindings have their own search in the Keybindings tab.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Editor Tab

    private var editorTab: some View {
        let state = Bindable(appState)
        return editorTabContent(state: state)
    }

    private func editorTabContent(state: Bindable<AppState>) -> some View {
        ScrollView {
            Form {
                editorSections(state: state)
            }
            .formStyle(.grouped)
        }
    }

    @ViewBuilder
    private func editorSections(state: Bindable<AppState>) -> some View {
        // ── Font ──────────────────────────────────────────────────
        SettingsSection(SettingsIndex.font) {
            SettingRow("Font Family") {
                HStack {
                    Text("Font Family")
                    Spacer()
                    TextField("e.g. JetBrains Mono", text: state.editorFontFamily)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onChange(of: appState.editorFontFamily) { _, v in
                            appState.persistSetting(v, for: "editorFontFamily")
                        }
                }
            }

            SettingRow("Font Size") {
                HStack {
                    Text("Font Size")
                    Spacer()
                    Stepper(
                        value: state.editorFontSize,
                        in: 8...32, step: 1,
                        label: {
                            Text("\(Int(appState.editorFontSize)) pt")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 36, alignment: .trailing)
                        }
                    )
                    .onChange(of: appState.editorFontSize) { _, v in
                        appState.persistSetting(v, for: "editorFontSize")
                    }
                    Slider(value: state.editorFontSize, in: 8...32, step: 1)
                        .frame(width: 140)
                        .onChange(of: appState.editorFontSize) { _, v in
                            appState.persistSetting(v, for: "editorFontSize")
                        }
                }
            }

            SettingRow("Font Ligatures") {
                Toggle("Font Ligatures", isOn: state.editorFontLigatures)
                    .onChange(of: appState.editorFontLigatures) { _, v in
                        appState.persistSetting(v, for: "editorFontLigatures")
                    }
                    .help("Enable programming ligatures (→, !=, ===, etc.)")
            }

            SettingRow("Line Height") {
                HStack {
                    Text("Line Height")
                    Spacer()
                    Text(String(format: "%.1f×", appState.editorLineHeight))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                    Slider(value: state.editorLineHeight, in: 1.0...3.0, step: 0.1)
                        .frame(width: 140)
                        .onChange(of: appState.editorLineHeight) { _, v in
                            appState.persistSetting(v, for: "editorLineHeight")
                        }
                }
            }
        }

        // ── Indentation ───────────────────────────────────────────
        SettingsSection(SettingsIndex.indentation) {
            SettingRow("Tab Size") {
                HStack {
                    Text("Tab Size")
                    Spacer()
                    Picker("", selection: state.editorTabSize) {
                        Text("1").tag(1)
                        Text("2").tag(2)
                        Text("4").tag(4)
                        Text("8").tag(8)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 160)
                    .labelsHidden()
                    .onChange(of: appState.editorTabSize) { _, v in
                        appState.persistSetting(v, for: "editorTabSize")
                    }
                }
            }

            SettingRow("Insert Spaces") {
                Toggle("Insert Spaces", isOn: state.editorInsertSpaces)
                    .onChange(of: appState.editorInsertSpaces) { _, v in
                        appState.persistSetting(v, for: "editorInsertSpaces")
                    }
                    .help("Tab key inserts spaces instead of a tab character")
            }

            SettingRow("Detect Indentation") {
                Toggle("Detect Indentation", isOn: state.editorDetectIndentation)
                    .onChange(of: appState.editorDetectIndentation) { _, v in
                        appState.persistSetting(v, for: "editorDetectIndentation")
                    }
                    .help("Auto-detect tab size and insert spaces from file content")
            }

            SettingRow("Large File Threshold") {
                Stepper(
                    appState.largeFileThresholdKB > 0 ? "\(appState.largeFileThresholdKB) KB" : "Off",
                    value: state.largeFileThresholdKB,
                    in: 0...102_400, step: 256
                )
                .onChange(of: appState.largeFileThresholdKB) { _, v in
                    appState.persistSetting(v, for: "largeFileThresholdKB")
                }
                .help("Files above this size open without highlighting, minimap, blame or language server. 0 turns it off.")
            }

            SettingRow("Auto Indent") {
                Toggle("Auto Indent", isOn: state.editorAutoIndent)
                    .onChange(of: appState.editorAutoIndent) { _, v in
                        appState.persistSetting(v, for: "editorAutoIndent")
                    }
            }
        }

        // ── Display ───────────────────────────────────────────────
        SettingsSection(SettingsIndex.display) {
            SettingRow("Word Wrap") {
                Toggle("Word Wrap", isOn: state.editorWordWrap)
                    .onChange(of: appState.editorWordWrap) { _, v in
                        appState.persistSetting(v, for: "editorWordWrap")
                    }
            }

            SettingRow("Line Numbers") {
                Toggle("Line Numbers", isOn: state.editorLineNumbers)
                    .onChange(of: appState.editorLineNumbers) { _, v in
                        appState.persistSetting(v, for: "editorLineNumbers")
                    }
            }

            SettingRow("Render Whitespace") {
                Toggle("Render Whitespace", isOn: state.editorRenderWhitespace)
                    .onChange(of: appState.editorRenderWhitespace) { _, v in
                        appState.persistSetting(v, for: "editorRenderWhitespace")
                    }
                    .help("Show · for spaces and → for tabs")
            }

            SettingRow("Indent Guides") {
                Toggle("Indent Guides", isOn: state.editorIndentGuides)
                    .onChange(of: appState.editorIndentGuides) { _, v in
                        appState.persistSetting(v, for: "editorIndentGuides")
                    }
                    .help("Vertical lines at each indentation level. Off in large-file mode.")
            }

            SettingRow("Bracket Pair Colorization") {
                Toggle("Bracket Pair Colorization", isOn: state.editorBracketPairColorization)
                    .onChange(of: appState.editorBracketPairColorization) { _, v in
                        appState.persistSetting(v, for: "editorBracketPairColorization")
                    }
                    .help("Colour matching brackets by nesting depth. Off in large-file mode.")
            }

            SettingRow("Sticky Scroll") {
                Toggle("Sticky Scroll", isOn: state.editorStickyScroll)
                    .onChange(of: appState.editorStickyScroll) { _, v in
                        appState.persistSetting(v, for: "editorStickyScroll")
                    }
                    .help("Pin the lines of the enclosing scopes to the top of the editor. Off in large-file mode.")
            }

            SettingRow("Scroll Beyond Last Line") {
                Toggle("Scroll Beyond Last Line", isOn: state.editorScrollBeyondLastLine)
                    .onChange(of: appState.editorScrollBeyondLastLine) { _, v in
                        appState.persistSetting(v, for: "editorScrollBeyondLastLine")
                    }
            }
        }

        // ── Cursor ────────────────────────────────────────────────
        SettingsSection(SettingsIndex.cursor) {
            SettingRow("Cursor Style") {
                Picker("Cursor Style", selection: state.editorCursorStyle) {
                    Text("Line").tag("line")
                    Text("Block").tag("block")
                    Text("Underline").tag("underline")
            }
            .onChange(of: appState.editorCursorStyle) { _, v in
                appState.persistSetting(v, for: "editorCursorStyle")
            }
            }

            SettingRow("Cursor Blinking") {
                Picker("Cursor Blinking", selection: state.editorCursorBlink) {
                    Text("Blink").tag("blink")
                    Text("Smooth").tag("smooth")
                    Text("Phase").tag("phase")
                    Text("Solid").tag("solid")
            }
            .onChange(of: appState.editorCursorBlink) { _, v in
                appState.persistSetting(v, for: "editorCursorBlink")
            }
            }
        }

        // ── Files ─────────────────────────────────────────────────
        SettingsSection(SettingsIndex.files) {
            SettingRow("Format on Save") {
                Toggle("Format on Save", isOn: state.editorFormatOnSave)
                    .onChange(of: appState.editorFormatOnSave) { _, v in
                        appState.persistSetting(v, for: "editorFormatOnSave")
                    }
            }
            SettingRow("Fix All on Save") {
                Toggle("Fix All on Save", isOn: state.editorFixAllOnSave)
                    .onChange(of: appState.editorFixAllOnSave) { _, v in
                        appState.persistSetting(v, for: "editorFixAllOnSave")
                    }
            }
            SettingRow("Inlay Hints") {
                Toggle("Inlay Hints", isOn: state.editorInlayHints)
                    .onChange(of: appState.editorInlayHints) { _, v in
                        appState.persistSetting(v, for: "editorInlayHints")
                    }
            }
            SettingRow("Semantic Highlighting") {
                Toggle("Semantic Highlighting", isOn: state.editorSemanticTokens)
                    .onChange(of: appState.editorSemanticTokens) { _, v in
                        appState.persistSetting(v, for: "editorSemanticTokens")
                    }
            }
            SettingRow("Code Lens") {
                Toggle("Code Lens", isOn: state.editorCodeLens)
                    .onChange(of: appState.editorCodeLens) { _, v in
                        appState.persistSetting(v, for: "editorCodeLens")
                    }
            }
            SettingRow("Linked Editing") {
                Toggle("Linked Editing", isOn: state.editorLinkedEditing)
                    .onChange(of: appState.editorLinkedEditing) { _, v in
                        appState.persistSetting(v, for: "editorLinkedEditing")
                    }
            }
            SettingRow("Trim Trailing Whitespace") {
                Toggle("Trim Trailing Whitespace", isOn: state.editorTrimTrailingWhitespace)
                    .onChange(of: appState.editorTrimTrailingWhitespace) { _, v in
                        appState.persistSetting(v, for: "editorTrimTrailingWhitespace")
                    }
            }
            SettingRow("Insert Final Newline") {
                Toggle("Insert Final Newline", isOn: state.editorInsertFinalNewline)
                    .onChange(of: appState.editorInsertFinalNewline) { _, v in
                        appState.persistSetting(v, for: "editorInsertFinalNewline")
                    }
            }
            SettingRow("Use .editorconfig") {
                Toggle("Use .editorconfig", isOn: state.editorUseEditorConfig)
                    .onChange(of: appState.editorUseEditorConfig) { _, v in
                        appState.persistSetting(v, for: "editorUseEditorConfig")
                        appState.editorConfigCache.removeAll()
                    }
            }
        }

        // ── Language Servers ──────────────────────────────────────
        SettingsSection(SettingsIndex.languageServers) {
            ForEach(LanguageServerCatalog.configurableLanguages, id: \.self) { language in
                SettingRow(SettingsIndex.languageServerLabel(language)) {
                    LanguageServerOverrideRow(language: language)
                }
            }
        }

        // ── Diagnostics (ESLint / Biome / tsc / ruff / pyright / cargo) ────
        let lint = Bindable(appState.diagnosticsCenter)
        SettingsSection(SettingsIndex.diagnostics) {
            SettingRow("ESLint on Save") {
                Toggle("ESLint on Save", isOn: lint.eslintOnSave)
                    .onChange(of: appState.diagnosticsCenter.eslintOnSave) { _, v in
                        appState.persistSetting(v, for: "lintEslintOnSave")
                    }
            }
            SettingRow("Biome on Save") {
                Toggle("Biome on Save", isOn: lint.biomeOnSave)
                    .onChange(of: appState.diagnosticsCenter.biomeOnSave) { _, v in
                        appState.persistSetting(v, for: "lintBiomeOnSave")
                    }
            }
            SettingRow("tsc on Save") {
                Toggle("tsc on Save", isOn: lint.tscOnSave)
                    .onChange(of: appState.diagnosticsCenter.tscOnSave) { _, v in
                        appState.persistSetting(v, for: "lintTscOnSave")
                    }
            }
            SettingRow("ruff on Save (Python)") {
                Toggle("ruff on Save (Python)", isOn: lint.ruffOnSave)
                    .onChange(of: appState.diagnosticsCenter.ruffOnSave) { _, v in
                        appState.persistSetting(v, for: "lintRuffOnSave")
                    }
            }
            SettingRow("pyright on Save (Python, whole project)") {
                Toggle("pyright on Save (Python, whole project)", isOn: lint.pyrightOnSave)
                    .onChange(of: appState.diagnosticsCenter.pyrightOnSave) { _, v in
                        appState.persistSetting(v, for: "lintPyrightOnSave")
                    }
            }
            SettingRow("cargo check on Save (Rust)") {
                Toggle("cargo check on Save (Rust)", isOn: lint.cargoOnSave)
                    .onChange(of: appState.diagnosticsCenter.cargoOnSave) { _, v in
                        appState.persistSetting(v, for: "lintCargoOnSave")
                    }
            }
            SettingRow("Report Unused Imports (tsc)") {
                Toggle("Report Unused Imports (tsc)", isOn: lint.tscReportUnused)
                    .onChange(of: appState.diagnosticsCenter.tscReportUnused) { _, v in
                        appState.persistSetting(v, for: "lintTscUnused")
                    }
            }
            SettingRow("Fix on Save (ESLint --fix, Biome --write, ruff --fix)") {
                Toggle("Fix on Save (ESLint --fix, Biome --write, ruff --fix)", isOn: lint.fixOnSave)
                    .onChange(of: appState.diagnosticsCenter.fixOnSave) { _, v in
                        appState.persistSetting(v, for: "lintFixOnSave")
                    }
            }
        }
    }

    // MARK: - Appearance Tab

    private var appearanceTab: some View {
        let state = Bindable(appState)
        return appearanceTabContent(state: state)
    }

    private func appearanceTabContent(state: Bindable<AppState>) -> some View {
        Form {
            appearanceSections(state: state)
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func appearanceSections(state: Bindable<AppState>) -> some View {
        SettingsSection(SettingsIndex.theme) {
            SettingRow("Color Theme") {
                ThemePickerView()
            }

            SettingRow("Import VS Code Theme") {
                Button("Import VS Code Theme…") {
                    importVSCodeTheme()
            }
            .help("Pick a VS Code theme JSON file (colors + tokenColors) to add it to the list above")
            }
        }

        SettingsSection(SettingsIndex.minimap) {
            SettingRow("Enable Minimap") {
                Toggle("Enable Minimap", isOn: state.editorMinimapEnabled)
                    .onChange(of: appState.editorMinimapEnabled) { _, v in
                        appState.persistSetting(v, for: "editorMinimapEnabled")
                    }
                    .help("Show a scaled-down overview of the file to the right of the editor")
            }
        }
    }

    /// `NSOpenPanel` file-picker filtered to JSON, matching
    /// `WelcomeView.cloneRepository()`'s folder-picker pattern — runs
    /// modally (this is a Settings sheet, already modal-ish in feel) then
    /// hands the chosen file to `AppState.importVSCodeTheme(from:)`.
    private func importVSCodeTheme() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        panel.title = "Import VS Code Theme"
        panel.message = "Choose a VS Code theme JSON file"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        Task {
            await appState.importVSCodeTheme(from: url)
        }
    }

    // MARK: - AI Tab

    @State private var apiKey: String = ""
    @State private var showApiKey: Bool = false
    @State private var claudeModel: String = "claude-opus-4-5"
    @State private var aiLoaded: Bool = false
    @State private var ollamaModels: [String] = []
    @State private var isFetchingOllamaModels: Bool = false
    /// Warning when the selected Ollama model can't fill in the middle.
    @State private var ollamaModelNote: String?

    private let availableModels = [
        "claude-opus-4-8",
        "claude-sonnet-4-6",
        "claude-haiku-4-5",
    ]

    private var aiTab: some View {
        Form {
            aiSections
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var aiSections: some View {
        SettingsSection(SettingsIndex.api) {
            SettingRow("Claude API Key") {
                HStack {
                    Text("Claude API Key")
                    Spacer()
                    Group {
                        if showApiKey {
                            TextField("sk-ant-…", text: $apiKey)
                        } else {
                            SecureField("sk-ant-…", text: $apiKey)
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                    .onChange(of: apiKey) { _, v in
                        appState.setClaudeAPIKey(v)
                    }
                    Button {
                        showApiKey.toggle()
                    } label: {
                        Image(systemName: showApiKey ? "eye.slash" : "eye")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            SettingRow("Default Model") {
                Picker("Default Model", selection: $claudeModel) {
                    ForEach(availableModels, id: \.self) { Text($0).tag($0) }
            }
            .onChange(of: claudeModel) { _, v in
                appState.persistSetting(v, for: "claudeModel")
            }
            }
        }

        SettingsSection(SettingsIndex.claudeCode) {
            SettingRow("Share Selection with Claude") {
                Toggle("Share Selection with Claude", isOn: Bindable(appState).claudeAttachSelection)
                    .onChange(of: appState.claudeAttachSelection) { _, v in
                        appState.persistSetting(v, for: "claudeAttachSelection")
                    }
            }
            SettingRow("Share Open File with Claude") {
                Toggle("Share Open File with Claude", isOn: Bindable(appState).claudeAttachOpenFile)
                    .onChange(of: appState.claudeAttachOpenFile) { _, v in
                        appState.persistSetting(v, for: "claudeAttachOpenFile")
                    }
            }
            SettingRow("Initial Permission Mode") {
                Picker("Initial Permission Mode", selection: Bindable(appState).claudeInitialPermissionMode) {
                    ForEach(ClaudePermissionMode.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: appState.claudeInitialPermissionMode) { _, v in
                    appState.persistSetting(v.rawValue, for: "claudeInitialPermissionMode")
                }
            }
            SettingRow("Allow Bypass Permissions Mode") {
                Toggle("Allow Bypass Permissions Mode", isOn: Bindable(appState).claudeAllowBypassPermissions)
                    .onChange(of: appState.claudeAllowBypassPermissions) { _, v in
                        appState.persistSetting(v, for: "claudeAllowBypassPermissions")
                    }
            }
            SettingRow("Archive Inactive Sessions (days)") {
                Stepper(value: Binding(
                    get: { appState.claudeArchiveInactiveDays },
                    set: { appState.claudeArchiveInactiveDays = $0; appState.persistSetting($0, for: "claudeArchiveInactiveDays") }
                ), in: 0...365) {
                    Text(appState.claudeArchiveInactiveDays == 0 ? "Never" : "\(appState.claudeArchiveInactiveDays)")
                }
            }
            SettingRow("Autosave Before Claude Reads or Writes") {
                Toggle("Autosave Before Claude Reads or Writes", isOn: Bindable(appState).claudeAutosaveEnabled)
                    .onChange(of: appState.claudeAutosaveEnabled) { _, v in appState.persistSetting(v, for: "claudeAutosave") }
            }
            SettingRow("Use Ctrl/Cmd+Enter to Send") {
                Toggle("Use Ctrl/Cmd+Enter to Send", isOn: Bindable(appState).claudeUseCtrlEnterToSend)
                    .onChange(of: appState.claudeUseCtrlEnterToSend) { _, v in appState.persistSetting(v, for: "claudeUseCtrlEnterToSend") }
            }
            SettingRow("Suggest Words While Typing") {
                HStack {
                    Toggle("Suggest Words While Typing", isOn: Binding(
                        get: { appState.claudeWordSuggestionsEnabled },
                        set: { appState.setClaudeWordSuggestionsEnabled($0) }))
                    Button("Forget Learnt Words") { appState.clearClaudePromptHistory() }
                        .help("Delete the sent prompts suggestions are learnt from. They are kept only on this Mac.")
                }
            }
            SettingRow("Show Message Timestamps") {
                Toggle("Show Message Timestamps", isOn: Bindable(appState).claudeShowMessageTimestamps)
                    .onChange(of: appState.claudeShowMessageTimestamps) { _, v in
                        appState.persistSetting(v, for: "claudeShowMessageTimestamps")
                    }
            }
            SettingRow("Focus View") {
                Toggle("Focus View", isOn: Binding(
                    get: { appState.claudeFocusView },
                    set: { appState.setClaudeFocusView($0) }
                ))
            }
            SettingRow("Scroll to Bottom on Send") {
                Toggle("Scroll to Bottom on Send", isOn: Bindable(appState).claudeScrollToBottomOnSend)
                    .onChange(of: appState.claudeScrollToBottomOnSend) { _, v in
                        appState.persistSetting(v, for: "claudeScrollToBottomOnSend")
                    }
            }
            SettingRow("Spinner Verbs") {
                TextField("Comma-separated, e.g. Shipping, Polishing", text: Binding(
                    get: { appState.claudeSpinnerVerbs.joined(separator: ", ") },
                    set: { text in
                        let verbs = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        appState.claudeSpinnerVerbs = verbs
                        appState.persistSetting(verbs.filter { !$0.isEmpty }, for: "claudeSpinnerVerbs")
                    }
                ))
                .frame(width: 260)
            }
            SettingRow("Use Only My Spinner Verbs") {
                Toggle("Use Only My Spinner Verbs", isOn: Bindable(appState).claudeSpinnerVerbsReplace)
                    .onChange(of: appState.claudeSpinnerVerbsReplace) { _, v in
                        appState.persistSetting(v, for: "claudeSpinnerVerbsReplace")
                    }
            }
            SettingRow("Use ⌘N for a New Conversation") {
                Toggle("Use ⌘N for a New Conversation", isOn: Bindable(appState).claudeNewConversationShortcut)
                    .onChange(of: appState.claudeNewConversationShortcut) { _, v in
                        appState.persistSetting(v, for: "claudeNewConversationShortcut")
                    }
            }
            SettingRow("Use ⇧⌘T to Reopen a Closed Claude Tab") {
                Toggle("Use ⇧⌘T to Reopen a Closed Claude Tab", isOn: Bindable(appState).claudeReopenClosedSessionShortcut)
                    .onChange(of: appState.claudeReopenClosedSessionShortcut) { _, v in
                        appState.persistSetting(v, for: "claudeReopenClosedSessionShortcut")
                    }
            }
            SettingRow("Hide Onboarding") {
                Toggle("Hide Onboarding", isOn: Bindable(appState).claudeHideOnboarding)
                    .onChange(of: appState.claudeHideOnboarding) { _, v in
                        appState.persistSetting(v, for: "claudeHideOnboarding")
                    }
            }
            SettingRow("Continue After Reload") {
                Toggle("Continue After Reload", isOn: Bindable(appState).claudeContinueAfterReload)
                    .onChange(of: appState.claudeContinueAfterReload) { _, v in
                        appState.persistSetting(v, for: "claudeContinueAfterReload")
                    }
            }
            SettingRow("Respect .gitignore in @-Mentions") {
                Toggle("Respect .gitignore in @-Mentions", isOn: Bindable(appState).claudeRespectGitIgnore)
                    .onChange(of: appState.claudeRespectGitIgnore) { _, v in
                        appState.persistSetting(v, for: "claudeRespectGitIgnore")
                    }
            }
            SettingRow("Never Prompt for Sign-in") {
                Toggle("Never Prompt for Sign-in", isOn: Bindable(appState).claudeDisableLoginPrompt)
                    .onChange(of: appState.claudeDisableLoginPrompt) { _, v in
                        appState.persistSetting(v, for: "claudeDisableLoginPrompt")
                    }
            }
            SettingRow("Environment Variables") {
                ClaudeEnvironmentVariablesEditor()
            }
            SettingRow("Claude Process Wrapper") {
                ClaudeProcessWrapperField()
            }
            Text("The selection, or else the open file's name, goes with each message to the Claude panel. Remove it for one message with the X beside it. Focus view (⌃⌥F) shows only your prompts and Claude's replies; activity folds into one line per run. Message times follow the CLI's timeFormat and timeZone settings. Environment variables and the process wrapper (run as wrapper <claude> <arguments>) apply to sessions started after a change; prefer the env block of Claude's settings.json.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        SettingsSection(SettingsIndex.ghostText) {
            SettingRow("Provider") {
                Picker("Provider", selection: Bindable(appState).ghostTextProvider) {
                    ForEach(GhostTextProvider.allCases, id: \.self) { p in
                        Text(p.displayName).tag(p)
                    }
            }
            .onChange(of: appState.ghostTextProvider) { _, v in
                appState.persistSetting(v.rawValue, for: "ghostTextProvider")
            }
            }

            // Provider-specific rows appear together: an endpoint without
            // its model is no use on its own.
            if appState.ghostTextProvider == .ollama {
                HStack {
                    Text("Endpoint")
                    Spacer()
                    TextField("http://127.0.0.1:11434", text: Bindable(appState).ollamaEndpoint)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onChange(of: appState.ollamaEndpoint) { _, v in
                            appState.persistSetting(v, for: "ollamaEndpoint")
                            ollamaModels = []  // stale for the old endpoint
                        }
                }
                HStack {
                    Text("Model")
                    Spacer()
                    if ollamaModels.isEmpty {
                        TextField("qwen2.5-coder:7b", text: Bindable(appState).ollamaModel)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 220)
                            .onChange(of: appState.ollamaModel) { _, v in
                                appState.persistSetting(v, for: "ollamaModel")
                            }
                    } else {
                        Picker("", selection: Bindable(appState).ollamaModel) {
                            ForEach(ollamaModels, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                        .onChange(of: appState.ollamaModel) { _, v in
                            appState.persistSetting(v, for: "ollamaModel")
                        }
                    }
                    Button {
                        Task {
                            isFetchingOllamaModels = true
                            ollamaModels = await appState.fetchOllamaModels()
                            isFetchingOllamaModels = false
                        }
                    } label: {
                        if isFetchingOllamaModels {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Fetch installed models from Ollama")
                }
                Text("Any model available in Ollama works. Run `ollama pull <model>` to install.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let ollamaModelNote {
                    Label(ollamaModelNote, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                EmptyView()
                    .task(id: appState.ollamaEndpoint + "|" + appState.ollamaModel) {
                        ollamaModelNote = Self.ollamaNote(for: await appState.ollamaModelCapabilities())
                    }
            }

            if appState.ghostTextProvider == .openAICompatible {
                HStack {
                    Text("Endpoint")
                    Spacer()
                    TextField("http://127.0.0.1:1234/v1", text: Bindable(appState).localOAIEndpoint)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onChange(of: appState.localOAIEndpoint) { _, v in
                            appState.persistSetting(v, for: "localOAIEndpoint")
                        }
                }
                HStack {
                    Text("Model")
                    Spacer()
                    TextField("model id", text: Bindable(appState).localOAIModel)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onChange(of: appState.localOAIModel) { _, v in
                            appState.persistSetting(v, for: "localOAIModel")
                        }
                }
                HStack {
                    Text("API Key")
                    Spacer()
                    TextField("optional", text: Bindable(appState).localOAIAPIKey)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 220)
                        .onChange(of: appState.localOAIAPIKey) { _, v in
                            appState.persistSetting(v, for: "localOAIAPIKey")
                        }
                }
                Text("Any server speaking the OpenAI /v1/completions API works — LM Studio, llama.cpp's `server`, vLLM, etc. Include the /v1 prefix in Endpoint.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if appState.ghostTextProvider != .none {
                HStack {
                    Text("Debounce")
                    Spacer()
                    Stepper(
                        "\(appState.ghostTextDebounceMs) ms",
                        value: Bindable(appState).ghostTextDebounceMs,
                        in: 100...3000, step: 100
                    )
                    .frame(width: 160)
                    .onChange(of: appState.ghostTextDebounceMs) { _, v in
                        appState.persistSetting(v, for: "ghostTextDebounceMs")
                    }
                }
            }

            if appState.ghostTextProvider == .ollama || appState.ghostTextProvider == .openAICompatible {
                HStack {
                    Text("Temperature")
                    Spacer()
                    Stepper(
                        String(format: "%.1f", appState.ghostTextTemperature),
                        value: Bindable(appState).ghostTextTemperature,
                        in: 0...1, step: 0.1
                    )
                    .frame(width: 160)
                    .onChange(of: appState.ghostTextTemperature) { _, v in
                        appState.persistSetting(v, for: "ghostTextTemperature")
                    }
                }
            }

            if appState.ghostTextProvider != .none {
                HStack {
                    Text("Max Tokens")
                    Spacer()
                    Stepper(
                        "\(appState.ghostTextMaxTokens)",
                        value: Bindable(appState).ghostTextMaxTokens,
                        in: 16...512, step: 16
                    )
                    .frame(width: 160)
                    .onChange(of: appState.ghostTextMaxTokens) { _, v in
                        appState.persistSetting(v, for: "ghostTextMaxTokens")
                    }
                }
                Toggle("Include code context", isOn: Bindable(appState).includeGhostTextContext)
                    .onChange(of: appState.includeGhostTextContext) { _, v in
                        appState.persistSetting(v, for: "includeGhostTextContext")
                    }
                Text("The file's imports and enclosing symbol, outlines of imported files, language-server definitions of symbols you just used, and similar code from open tabs. Secrets (.env, keys, credentials) are never included.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if appState.ghostTextProvider == .claude {
                Toggle("Send code from other files to Claude", isOn: Bindable(appState).ghostTextShareContextWithCloud)
                    .disabled(!appState.includeGhostTextContext)
                    .onChange(of: appState.ghostTextShareContextWithCloud) { _, v in
                        appState.persistSetting(v, for: "ghostTextShareContextWithCloud")
                    }
                Text("Off: Claude sees only the file you are editing. On: also excerpts of open tabs, imported files and definitions, which improves suggestions.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Text("Daily request limit")
                    Spacer()
                    Stepper(
                        appState.ghostTextCloudDailyLimit == 0 ? "No limit" : "\(appState.ghostTextCloudDailyLimit)",
                        value: Bindable(appState).ghostTextCloudDailyLimit,
                        in: 0...20000, step: 250
                    )
                    .frame(width: 180)
                    .onChange(of: appState.ghostTextCloudDailyLimit) { _, v in
                        appState.persistSetting(v, for: "ghostTextCloudDailyLimit")
                    }
                }
                Text("Used today: \(appState.ghostTextCloudUsage.day == AppState.dayStamp(Date()) ? appState.ghostTextCloudUsage.count : 0) requests. Requests are at least 0.4 s apart and pause automatically when the API asks Athena to slow down.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Next edit suggestions (experimental)", isOn: Bindable(appState).nextEditPredictionEnabled)
                    .onChange(of: appState.nextEditPredictionEnabled) { _, v in
                        appState.persistSetting(v, for: "nextEditPredictionEnabled")
                    }
                Text("After you pause, Claude predicts the next change elsewhere in the file. Tab jumps to it, Tab again applies it, Esc dismisses. Each prediction is one more request.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if appState.ghostTextProvider != .none {
                DisclosureGroup("Turn off in languages (\(appState.ghostTextDisabledLanguages.count))") {
                    ForEach(Language.allCases.filter { $0 != .image }, id: \.self) { language in
                        Toggle(language.displayName, isOn: Binding(
                            get: { appState.ghostTextDisabledLanguages.contains(language.rawValue) },
                            set: { off in
                                if off { appState.ghostTextDisabledLanguages.insert(language.rawValue) }
                                else { appState.ghostTextDisabledLanguages.remove(language.rawValue) }
                                appState.persistSetting(appState.ghostTextDisabledLanguages.sorted(), for: "ghostTextDisabledLanguages")
                            }
                        ))
                    }
                }
                Text("Tab accepts · ⌘→ accepts one word · ⌥] / ⌥[ shows alternatives · ⌥\\ asks now · Esc dismisses. This session: \(appState.ghostTextShownCount) shown, \(appState.ghostTextAcceptedCount) accepted.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// What to tell the user about the selected Ollama model, if anything.
    static func ollamaNote(for caps: InlineCompletionService.OllamaCapabilities) -> String? {
        guard !caps.insert else { return nil }
        return "This model can't fill in the middle, so it only sees code before the caret. A code model such as qwen2.5-coder completes code better."
    }

    // MARK: - Updates Tab

    private var installedVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private var updatesTab: some View {
        Form {
            Section("Version") {
                HStack {
                    Text("Installed Version")
                    Spacer()
                    Text(installedVersion).foregroundStyle(.secondary)
                }
                if let checked = updateService.lastChecked {
                    HStack {
                        Text("Last Checked")
                        Spacer()
                        Text(checked, style: .relative).foregroundStyle(.secondary)
                    }
                }
            }

            Section("Check for Updates") {
                updatesContent
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var updatesContent: some View {
        switch updateService.state {
        case .idle:
            Button("Check for Updates") {
                Task { await updateService.checkForUpdates() }
            }

        case .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking for updates…").foregroundStyle(.secondary)
            }

        case .upToDate:
            Label("Athena is up to date", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Button("Check Again") {
                Task { await updateService.checkForUpdates() }
            }

        case .available(let release):
            Label("Athena \(release.version) is available", systemImage: "arrow.down.circle.fill")
                .foregroundStyle(Color.accentColor)
            Button("Install and Restart") {
                Task { await updateService.install { await appState.saveAllTabs() } }
            }

        case .downloading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                let label = updateService.pendingVersion.map { "Downloading v\($0)…" } ?? "Downloading update…"
                Text(label).foregroundStyle(.secondary)
            }

        case .readyToInstall:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Saving files and restarting…").foregroundStyle(.secondary)
            }

        case .error(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .font(.system(size: 11))
            Button("Try Again") {
                Task { await updateService.checkForUpdates() }
            }
        }
    }

    // MARK: - About Tab

    private var aboutTab: some View {
        Form {
            Section {
                HStack {
                    Text("Athena").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(installedVersion).foregroundStyle(.secondary)
                }
                Text("Native Swift 6 code editor")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } header: {
                Text("About")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Search filter

/// The Settings search query. Rows and sections read it from the
/// environment and hide themselves when they don't match.
struct SettingsFilter {
    var query: String = ""

    var isActive: Bool { !trimmed.isEmpty }

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    func matches(_ texts: [String]) -> Bool {
        !isActive || texts.contains { $0.localizedCaseInsensitiveContains(trimmed) }
    }
}

// A plain key rather than `@Entry`: the Command Line Tools toolchain ships
// without the SwiftUI macro plugin.
private struct SettingsFilterKey: EnvironmentKey {
    static let defaultValue = SettingsFilter()
}

extension EnvironmentValues {
    var settingsFilter: SettingsFilter {
        get { self[SettingsFilterKey.self] }
        set { self[SettingsFilterKey.self] = newValue }
    }
}

/// A section's title and the labels of the rows in it. A section shows when
/// its title or any row label matches; a title match shows all its rows.
/// Every `SettingRow` label must be listed in its section's entry here.
struct SettingsIndexEntry {
    let title: String
    let labels: [String]
}

enum SettingsIndex {
    static let font = SettingsIndexEntry(title: "Font", labels: ["Font Family", "Font Size", "Font Ligatures", "Line Height"])
    static let indentation = SettingsIndexEntry(title: "Indentation", labels: ["Tab Size", "Insert Spaces", "Detect Indentation", "Auto Indent"])
    static let display = SettingsIndexEntry(title: "Display", labels: ["Word Wrap", "Line Numbers", "Render Whitespace", "Indent Guides", "Bracket Pair Colorization", "Sticky Scroll", "Scroll Beyond Last Line"])
    static let cursor = SettingsIndexEntry(title: "Cursor", labels: ["Cursor Style", "Cursor Blinking"])
    static let files = SettingsIndexEntry(title: "Files", labels: ["Format on Save", "Fix All on Save", "Inlay Hints", "Semantic Highlighting", "Code Lens", "Linked Editing", "Trim Trailing Whitespace", "Insert Final Newline", "Use .editorconfig"])
    static let diagnostics = SettingsIndexEntry(title: "Diagnostics", labels: ["ESLint on Save", "Biome on Save", "tsc on Save", "Report Unused Imports (tsc)", "Fix on Save (ESLint --fix, Biome --write)"])
    static let theme = SettingsIndexEntry(title: "Theme", labels: ["Color Theme", "Import VS Code Theme"])
    static let minimap = SettingsIndexEntry(title: "Minimap", labels: ["Enable Minimap"])
    static let api = SettingsIndexEntry(title: "API", labels: ["Claude API Key", "Default Model"])
    static let ghostText = SettingsIndexEntry(title: "Predictive Completion (Ghost Text)", labels: ["Provider"])
    static let claudeCode = SettingsIndexEntry(
        title: "Claude Code",
        labels: ["Share Selection with Claude", "Share Open File with Claude", "Initial Permission Mode",
                 "Allow Bypass Permissions Mode", "Archive Inactive Sessions (days)",
                 "Autosave Before Claude Reads or Writes", "Use Ctrl/Cmd+Enter to Send",
                 "Show Message Timestamps", "Focus View", "Scroll to Bottom on Send", "Spinner Verbs",
                 "Use Only My Spinner Verbs", "Use ⌘N for a New Conversation", "Use ⇧⌘T to Reopen a Closed Claude Tab",
                 "Hide Onboarding", "Continue After Reload", "Respect .gitignore in @-Mentions", "Never Prompt for Sign-in", "Environment Variables",
                 "Claude Process Wrapper"])

    static func languageServerLabel(_ language: Language) -> String { "\(language.displayName) Server" }
    static let languageServers = SettingsIndexEntry(
        title: "Language Servers",
        labels: LanguageServerCatalog.configurableLanguages.map(languageServerLabel) + ["LSP", "Language Server Path"])

    static let all = [font, indentation, display, cursor, files, diagnostics, theme, minimap, api, claudeCode, ghostText, languageServers]
}

private struct SettingsSection<Content: View>: View {
    @Environment(\.settingsFilter) private var filter
    let entry: SettingsIndexEntry
    @ViewBuilder let content: Content

    init(_ entry: SettingsIndexEntry, @ViewBuilder content: () -> Content) {
        self.entry = entry
        self.content = content()
    }

    var body: some View {
        if filter.matches([entry.title]) {
            Section(entry.title) { content }
                .environment(\.settingsFilter, SettingsFilter())
        } else if filter.matches(entry.labels) {
            Section(entry.title) { content }
        }
    }
}

private struct SettingRow<Content: View>: View {
    @Environment(\.settingsFilter) private var filter
    let label: String
    @ViewBuilder let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        if filter.matches([label]) { content }
    }
}
