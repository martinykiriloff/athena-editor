// AppState+ClaudeWordSuggestions.swift
// Athena — keeps the composer's word model current and asks it for the
// next word; the system dictionary fills in for words the model hasn't seen.
// Swift 6, strict concurrency.

@preconcurrency import AppKit

extension AppState {

    /// How much of the open conversation the model reads, newest first.
    static let claudeWordConversationLimit = 200_000
    /// Suggestions shown at once.
    static let claudeWordSuggestionLimit = 3

    /// Suggestions for a draft whose caret is at its end.
    func claudeWordSuggestions(for draft: String) -> [ClaudeWordSuggestion] {
        guard claudeWordSuggestionsEnabled else { return [] }
        let limit = Self.claudeWordSuggestionLimit
        var found = claudeWordModel.suggestions(for: draft, limit: limit)
        // Plain words the user and Claude haven't used yet: the system
        // dictionary's completions, after the learnt ones.
        if found.count < limit, case .typing(let prefix, _)? = ClaudeWordModel.state(of: draft),
           prefix.count >= 3, prefix.allSatisfy(\.isLetter) {
            for word in Self.dictionaryCompletions(of: prefix) where found.count < limit {
                guard let suggestion = ClaudeWordModel.completing(prefix, with: word),
                      !found.contains(where: { $0.word.lowercased() == suggestion.word.lowercased() })
                else { continue }
                found.append(suggestion)
            }
        }
        return found
    }

    private static func dictionaryCompletions(of prefix: String) -> [String] {
        let range = NSRange(location: 0, length: (prefix as NSString).length)
        return NSSpellChecker.shared.completions(forPartialWordRange: range, in: prefix,
                                                 language: nil, inSpellDocumentWithTag: 0) ?? []
    }

    /// Rebuilds the model off the main thread when what it learns from has
    /// changed: another conversation, a finished reply, a sent prompt, new
    /// files. Cheap to call on every keystroke.
    func refreshClaudeWordModel() {
        guard claudeWordSuggestionsEnabled else { return }
        guard let history = claudePromptHistory else {
            // First use: read the saved prompts, then build.
            guard claudeWordModelTask == nil else { return }
            let service = claudePromptHistoryService
            claudeWordModelTask = Task {
                let loaded = await service.all()
                claudePromptHistory = loaded
                claudeWordModelTask = nil
                refreshClaudeWordModel()
            }
            return
        }

        let conversation = claudeTarget
        let key = [
            "\(ObjectIdentifier(conversation).hashValue)",
            "\(conversation.claudeTimeline.count)",
            "\(conversation.claudeIsStreaming)",
            "\(history.count)|\(history.last?.hashValue ?? 0)",
            "\(quickOpenIndexVersion)",
        ].joined(separator: "|")
        guard key != claudeWordModelKey else { return }
        claudeWordModelKey = key

        var sources = history.map { ClaudeWordModel.Source(text: $0, weight: 3) }
        var budget = Self.claudeWordConversationLimit
        for item in conversation.claudeTimeline.reversed() where budget > 0 {
            switch item.kind {
            case .user(let text, _, _):
                sources.append(.init(text: text, weight: 3))
                budget -= text.utf8.count
            case .assistant(let text, let isStreaming) where !isStreaming:
                sources.append(.init(text: String(text.prefix(budget)), weight: 1))
                budget -= text.utf8.count
            default:
                break
            }
        }
        let names = quickOpenIndex.map(\.name)
        let corpus = sources

        claudeWordModelTask?.cancel()
        claudeWordModelTask = Task {
            let model = await Task.detached(priority: .utility) {
                ClaudeWordModel(sources: corpus, names: names)
            }.value
            guard !Task.isCancelled, claudeWordModelKey == key else { return }
            claudeWordModel = model
        }
    }

    /// Remembers a sent prompt so later suggestions follow the user's own
    /// phrasing. Slash commands aren't prose and are skipped.
    func recordClaudePromptForSuggestions(_ prompt: String) {
        guard claudeWordSuggestionsEnabled, !prompt.isEmpty, !prompt.hasPrefix("/") else { return }
        let service = claudePromptHistoryService
        Task {
            claudePromptHistory = await service.record(prompt)
        }
    }

    /// Settings → "Forget Learnt Words".
    func clearClaudePromptHistory() {
        let service = claudePromptHistoryService
        claudePromptHistory = []
        claudeWordModelKey = nil
        Task {
            await service.clear()
            refreshClaudeWordModel()
        }
    }

    /// The setting turned on or off.
    func setClaudeWordSuggestionsEnabled(_ enabled: Bool) {
        claudeWordSuggestionsEnabled = enabled
        persistSetting(enabled, for: "claudeWordSuggestions")
        if !enabled {
            claudeWordModelTask?.cancel()
            claudeWordModelTask = nil
            claudeWordModel = .empty
            claudeWordModelKey = nil
        }
    }
}
