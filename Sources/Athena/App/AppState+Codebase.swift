// AppState+Codebase.swift
// Athena — search by meaning and @codebase: Claude turns the question into
// code search terms (only the question is sent), the local index ranks
// the workspace's code.
// Swift 6, strict concurrency.

import Foundation

@MainActor
extension AppState {

    /// The best chunks of the workspace for a question. With `expand`,
    /// Claude first suggests the identifiers to look for; if it can't
    /// (not signed in, offline) the words of the question are used alone.
    func searchCodebase(_ query: String, expand: Bool = true, limit: Int = 20) async -> [CodebaseHit] {
        guard let root = workspace?.rootURL else { return [] }
        let question = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return [] }
        let expansion = expand ? await codebaseExpansion(for: question, root: root) : nil
        return await codebaseIndexService.search(question, expansion: expansion, root: root, limit: limit)
    }

    /// Claude's search terms for a question, cached for the session.
    func codebaseExpansion(for question: String, root: URL) async -> String? {
        if let cached = codebaseExpansions[question] { return cached }
        let languages = await codebaseIndexService.mainExtensions()
        let cli = claudeCLICommandService
        guard let answer = try? await cli.ask(CodebaseQuery.expansionPrompt(for: question), system: CodebaseQuery.expansionSystem(languages: languages),
                                              input: nil, in: root, account: activeClaudeAccount,
                                              launch: claudeLaunchSettings) else { return nil }
        let terms = CodebaseQuery.terms(from: answer)
        guard !terms.isEmpty else { return nil }
        codebaseExpansions[question] = terms
        return terms
    }

    // MARK: - Search panel

    /// Search by meaning from the Search panel. A new search replaces one
    /// in flight.
    func runCodebaseSearch(_ query: String) {
        codebaseSearchTask?.cancel()
        let question = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, workspace != nil else {
            codebaseSearchHits = []
            codebaseSearchQuery = ""
            isSearchingCodebase = false
            return
        }
        isSearchingCodebase = true
        codebaseSearchTask = Task { [weak self] in
            guard let self else { return }
            let hits = await self.searchCodebase(question)
            guard !Task.isCancelled else { return }
            self.codebaseSearchHits = hits
            self.codebaseSearchQuery = question
            self.isSearchingCodebase = false
            self.codebaseSearchTask = nil
        }
    }

    func clearCodebaseSearch() {
        codebaseSearchTask?.cancel()
        codebaseSearchTask = nil
        codebaseSearchHits = []
        codebaseSearchQuery = ""
        isSearchingCodebase = false
    }

    // MARK: - @codebase

    /// The code @codebase adds to a Claude message, or nil when nothing
    /// matched or there's no workspace.
    func codebaseContextNote(forMessage text: String) async -> String? {
        let query = CodebaseQuery.query(fromMessage: text)
        guard !query.isEmpty else { return nil }
        let hits = await searchCodebase(query, limit: CodebaseQuery.contextChunks)
        return CodebaseQuery.contextNote(for: hits)
    }
}
