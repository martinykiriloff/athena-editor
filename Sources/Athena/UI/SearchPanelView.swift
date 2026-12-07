// SearchPanelView.swift
// Athena — sidebar search panel backed by SearchService (grep / ripgrep).
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - SearchPanelView

struct SearchPanelView: View {
    @Environment(AppState.self) private var appState

    @State private var useRegex:       Bool   = false
    @State private var caseSensitive:  Bool   = false
    @State private var isSearching:    Bool   = false
    @State private var showFilters:    Bool   = false
    @State private var includePattern: String = ""
    @State private var excludePattern: String = ""
    @State private var debounceTask:   Task<Void, Never>?
    @State private var showReplace:    Bool   = false
    @State private var replacement:    String = ""
    @State private var isReplacing:    Bool   = false
    @FocusState private var fieldFocused: Bool

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            replaceRow
            Divider()
            if showFilters && !appState.searchByMeaning { filterSection }
            statusLine
            Divider()
            resultsArea
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { applyIncludePrefill() }
        .onChange(of: appState.searchIncludePrefill) { _, _ in applyIncludePrefill() }
        .onChange(of: appState.searchFocusRequest) { _, _ in fieldFocused = true }
        .onChange(of: appState.searchByMeaning) { _, meaning in
            if meaning {
                showReplace = false
                if !appState.searchQuery.isEmpty { triggerSearch() }
            } else {
                appState.clearCodebaseSearch()
                if !appState.searchQuery.isEmpty { triggerSearch() }
            }
        }
    }

    /// Consumes the explorer's "Find in Folder…" scope.
    private func applyIncludePrefill() {
        guard let prefill = appState.searchIncludePrefill else { return }
        appState.searchIncludePrefill = nil
        includePattern = prefill
        showFilters = true
        if !appState.searchQuery.isEmpty { triggerSearch() }
    }

    // MARK: - Search Bar

    private var searchBar: some View {
        HStack(spacing: appState.sf(4)) {
            Button {
                withAnimation(AccessibilityPrefs.animation(.easeInOut(duration: 0.15))) { showReplace.toggle() }
            } label: {
                Image(systemName: showReplace ? "chevron.down" : "chevron.right")
                    .font(.system(size: appState.sf(10), weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(showReplace ? "Hide Replace" : "Show Replace")
            .disabled(appState.searchByMeaning)
            .opacity(appState.searchByMeaning ? 0.4 : 1)

            Image(systemName: "magnifyingglass")
                .font(.system(size: appState.sf(12)))
                .foregroundStyle(.secondary)

            @Bindable var state = appState
            TextField(appState.searchByMeaning ? "Describe the code — Return to search" : "Search",
                      text: $state.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: appState.sf(13)))
                .focused($fieldFocused)
                .onSubmit { triggerSearch() }
                .onChange(of: appState.searchQuery) { _, _ in
                    // By meaning, each search asks Claude: only on Return.
                    if !appState.searchByMeaning { scheduleDebounce() }
                }

            meaningToggle
            if !appState.searchByMeaning {
                toggleButton(symbol: ".*", help: "Use Regular Expression", isOn: $useRegex)
                toggleButton(symbol: "Aa", help: "Match Case",             isOn: $caseSensitive)
            }

            // Filter toggle
            if !appState.searchByMeaning {
            Button {
                withAnimation(AccessibilityPrefs.animation(.easeInOut(duration: 0.15))) { showFilters.toggle() }
            } label: {
                Image(systemName: showFilters
                      ? "line.3.horizontal.decrease.circle.fill"
                      : "line.3.horizontal.decrease.circle")
                    .font(.system(size: appState.sf(13)))
                    .foregroundStyle(showFilters ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Toggle filters")
            }

            if !appState.searchQuery.isEmpty {
                Button {
                    appState.searchQuery  = ""
                    appState.searchResults = []
                    appState.clearCodebaseSearch()
                    debounceTask?.cancel()
                    Task { await appState.searchService.cancel() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: appState.sf(12)))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, appState.sf(8))
        .padding(.vertical, appState.sf(6))
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Replace Row

    @ViewBuilder
    private var replaceRow: some View {
        if showReplace {
            HStack(spacing: appState.sf(6)) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: appState.sf(11)))
                    .foregroundStyle(.secondary)

                TextField("Replace", text: $replacement)
                    .textFieldStyle(.plain)
                    .font(.system(size: appState.sf(13)))
                    .onSubmit { performReplaceAll() }

                Button {
                    performReplaceAll()
                } label: {
                    if isReplacing {
                        ProgressView()
                            .scaleEffect(0.5)
                            .frame(width: appState.sf(14), height: appState.sf(14))
                    } else {
                        Text("Replace All")
                            .font(.system(size: appState.sf(11)))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(canReplaceAll ? Color.accentColor : Color.secondary)
                .disabled(!canReplaceAll || isReplacing)
                .help(replaceAllHelpText)
            }
            .padding(.horizontal, appState.sf(8))
            .padding(.vertical, appState.sf(6))
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    private var canReplaceAll: Bool {
        !appState.searchQuery.isEmpty && !appState.searchResults.isEmpty
    }

    private var replaceAllHelpText: String {
        let files   = fileGroups.count
        let matches = appState.searchResults.count
        return "Replace \(matches) occurrence\(matches == 1 ? "" : "s") across \(files) file\(files == 1 ? "" : "s")"
    }

    /// Applies the current search query/options as a workspace-wide
    /// replacement (see `AppState.replaceAllInWorkspace`), then re-runs the
    /// search so the results list reflects the new file contents.
    private func performReplaceAll() {
        guard canReplaceAll, appState.workspace != nil else { return }
        let query       = appState.searchQuery
        let repl        = replacement
        let regex       = useRegex
        let cs          = caseSensitive
        let filter      = SearchFilter(include: includePattern, exclude: excludePattern)

        Task {
            isReplacing = true
            _ = await appState.replaceAllInWorkspace(
                query: query, replacement: repl, regex: regex,
                caseSensitive: cs, wholeWord: false, filter: filter
            )
            isReplacing = false
            triggerSearch()
        }
    }

    // MARK: - Filter Section

    private var filterSection: some View {
        VStack(spacing: 0) {
            filterRow(
                label: "Include",
                placeholder: "e.g. *.swift, src",
                text: $includePattern
            )
            Divider().padding(.leading, appState.sf(8))
            filterRow(
                label: "Exclude",
                placeholder: "e.g. node_modules, .build, *.lock",
                text: $excludePattern
            )
            Divider()
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private func filterRow(label: String, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: appState.sf(6)) {
            Text(label)
                .font(.system(size: appState.sf(10)))
                .foregroundStyle(.secondary)
                .frame(width: appState.sf(44), alignment: .trailing)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: appState.sf(12)))
                .onSubmit { triggerSearch() }
                .onChange(of: text.wrappedValue) { _, _ in scheduleDebounce() }
        }
        .padding(.horizontal, appState.sf(8))
        .padding(.vertical, appState.sf(5))
    }

    // MARK: - Search by Meaning

    private var meaningToggle: some View {
        @Bindable var state = appState
        return Button {
            state.searchByMeaning.toggle()
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: appState.sf(11), weight: .medium))
                .foregroundStyle(appState.searchByMeaning ? Color.accentColor : Color.secondary)
                .frame(width: appState.sf(24), height: appState.sf(20))
                .background(
                    RoundedRectangle(cornerRadius: appState.sf(4))
                        .fill(appState.searchByMeaning ? Color.accentColor.opacity(0.15) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .help("Search by Meaning: describe what the code does. Claude turns your words into code terms (only the question is sent) and Athena's local index ranks the workspace.")
        .accessibilityLabel("Search by Meaning")
        .accessibilityValue(appState.searchByMeaning ? "On" : "Off")
    }

    // MARK: - Toggle Button Helper

    private func toggleButton(
        symbol: String,
        help: String,
        isOn: Binding<Bool>
    ) -> some View {
        Button {
            isOn.wrappedValue.toggle()
            if !appState.searchQuery.isEmpty { triggerSearch() }
        } label: {
            Text(symbol)
                .font(.system(size: appState.sf(11), weight: .medium, design: .monospaced))
                .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary)
                .frame(width: appState.sf(24), height: appState.sf(20))
                .background(
                    RoundedRectangle(cornerRadius: appState.sf(4))
                        .fill(isOn.wrappedValue
                              ? Color.accentColor.opacity(0.15)
                              : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Status Line

    @ViewBuilder
    private var statusLine: some View {
        HStack {
            if appState.searchByMeaning {
                if appState.isSearchingCodebase {
                    ProgressView()
                        .scaleEffect(0.6)
                        .frame(width: appState.sf(14), height: appState.sf(14))
                    Text("Searching by meaning…")
                        .font(.system(size: appState.sf(11)))
                        .foregroundStyle(.secondary)
                } else if !appState.codebaseSearchQuery.isEmpty {
                    let count = appState.codebaseSearchHits.count
                    Text(count == 0 ? "No matches" : "\(count) best match\(count == 1 ? "" : "es") by meaning")
                        .font(.system(size: appState.sf(11)))
                        .foregroundStyle(.secondary)
                }
            } else if isSearching {
                ProgressView()
                    .scaleEffect(0.6)
                    .frame(width: appState.sf(14), height: appState.sf(14))
                Text("Searching…")
                    .font(.system(size: appState.sf(11)))
                    .foregroundStyle(.secondary)
            } else if !appState.searchQuery.isEmpty {
                let fileCount = fileGroups.count
                let matchCount = appState.searchResults.count
                Text(
                    matchCount == 0
                        ? "No results"
                        : "\(matchCount) result\(matchCount == 1 ? "" : "s") in \(fileCount) file\(fileCount == 1 ? "" : "s")"
                )
                .font(.system(size: appState.sf(11)))
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, appState.sf(10))
        .frame(height: appState.sf(22))
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Results Area

    @ViewBuilder
    private var resultsArea: some View {
        if appState.searchByMeaning {
            if appState.codebaseSearchQuery.isEmpty && !appState.isSearchingCodebase {
                emptyPrompt(
                    icon: "sparkles",
                    message: "Describe what you're looking for, like \"where the session token is refreshed\", and press Return"
                )
            } else if !appState.isSearchingCodebase && appState.codebaseSearchHits.isEmpty {
                emptyPrompt(
                    icon: "doc.text.magnifyingglass",
                    message: "Nothing matched \"\(appState.codebaseSearchQuery)\""
                )
            } else {
                CodebaseSearchResultsView()
            }
        } else if appState.searchQuery.isEmpty {
            emptyPrompt(
                icon: "magnifyingglass",
                message: "Type to search across workspace files"
            )
        } else if !isSearching && appState.searchResults.isEmpty {
            emptyPrompt(
                icon: "doc.text.magnifyingglass",
                message: "No results for \"\(appState.searchQuery)\""
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(fileGroups, id: \.filePath) { group in
                        SearchFileGroupView(
                            group: group,
                            workspaceRoot: appState.workspace?.rootURL
                        ) { result in
                            Task {
                                await appState.openFile(URL(fileURLWithPath: result.filePath))
                            }
                        }
                    }
                }
                .padding(.vertical, appState.sf(4))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Computed Groups

    /// Grouping logic itself lives on `SearchFileGroup` (`SearchResultComponents.swift`),
    /// shared with `ReferencesPanelView`.
    private var fileGroups: [SearchFileGroup] {
        SearchFileGroup.grouping(appState.searchResults)
    }

    // MARK: - Helpers

    private func emptyPrompt(icon: String, message: String) -> some View {
        VStack(spacing: appState.sf(10)) {
            Image(systemName: icon)
                .font(.system(size: appState.sf(28)))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.system(size: appState.sf(12)))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, appState.sf(16))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func scheduleDebounce() {
        debounceTask?.cancel()
        debounceTask = Task {
            let clock = ContinuousClock()
            try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(300)))
            guard !Task.isCancelled else { return }
            triggerSearch()
        }
    }

    private func triggerSearch() {
        if appState.searchByMeaning {
            debounceTask?.cancel()
            appState.runCodebaseSearch(appState.searchQuery)
            return
        }
        let query = appState.searchQuery
        guard !query.isEmpty, let ws = appState.workspace else {
            appState.searchResults = []
            isSearching = false
            return
        }
        let root    = ws.rootURL
        let regex   = useRegex
        let cs      = caseSensitive
        let filter  = SearchFilter(include: includePattern, exclude: excludePattern)

        Task {
            isSearching = true
            appState.searchResults = []
            await appState.searchService.cancel()
            let stream = await appState.searchService.search(
                query:         query,
                in:            root,
                regex:         regex,
                caseSensitive: cs,
                filter:        filter
            )
            for await result in stream {
                appState.searchResults.append(result)
            }
            isSearching = false
        }
    }
}
