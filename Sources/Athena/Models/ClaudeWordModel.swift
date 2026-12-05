// ClaudeWordModel.swift
// Athena — word suggestions for the Claude composer: finish the word being
// typed, or predict the next one, from the user's own prompts, the open
// conversation and the workspace's file names. Local only.
// Swift 6, strict concurrency.

import Foundation

/// One suggestion: the whole word, and how much of it was already typed.
struct ClaudeWordSuggestion: Sendable, Equatable, Identifiable {
    /// The word as it will read in the draft.
    let word: String
    /// Characters at the end of the draft the word replaces (the typed
    /// part of it); 0 for a next word.
    let typedLength: Int
    var id: String { word }

    /// The draft with this word taken, and a space to go on typing.
    func applied(to draft: String) -> String {
        String(draft.dropLast(typedLength)) + word + " "
    }
}

/// Counts of words, word pairs and word triples. Built off the main thread;
/// a lookup is a dictionary hit plus a scan of one prefix range.
struct ClaudeWordModel: Sendable, Equatable {

    static let empty = ClaudeWordModel()

    /// What one piece of text weighs: the user's own words predict their
    /// next prompt far better than Claude's replies do.
    struct Source: Sendable {
        let text: String
        let weight: Int
    }

    /// A pair seen once in Claude's replies (weight 1) isn't enough to
    /// predict from; once in the user's own writing (weight 3) is.
    static let minimumNextWordScore = 2
    /// Completing after one letter is noise.
    static let minimumPrefixLength = 2

    /// lowercased word → how it is usually written, and its weight.
    private(set) var words: [String: Word] = [:]
    /// lowercased word → lowercased next word → weight.
    private(set) var pairs: [String: [String: Int]] = [:]
    /// "w1 w2" lowercased → lowercased next word → weight.
    private(set) var triples: [String: [String: Int]] = [:]
    /// Every lowercased word, sorted, for prefix ranges.
    private(set) var vocabulary: [String] = []

    struct Word: Sendable, Equatable {
        var display: String
        var weight: Int
    }

    init() {}

    /// `names` are file names: completable words, but never part of a pair.
    init(sources: [Source], names: [String] = []) {
        var forms: [String: [String: Int]] = [:]
        var weights: [String: Int] = [:]

        func count(_ token: String, weight: Int) {
            let key = token.lowercased()
            weights[key, default: 0] += weight
            forms[key, default: [:]][token, default: 0] += weight
        }

        for source in sources {
            for phrase in Self.phrases(in: source.text) {
                for (index, token) in phrase.enumerated() {
                    count(token, weight: source.weight)
                    let lower = token.lowercased()
                    if index >= 1 {
                        pairs[phrase[index - 1].lowercased(), default: [:]][lower, default: 0] += source.weight
                    }
                    if index >= 2 {
                        let key = phrase[index - 2].lowercased() + " " + phrase[index - 1].lowercased()
                        triples[key, default: [:]][lower, default: 0] += source.weight
                    }
                }
            }
        }
        for name in names where !name.isEmpty {
            count(name, weight: 2)
        }

        for (key, weight) in weights {
            // The most-used spelling wins; ties go to the alphabetically
            // first, so the model is the same however the input was ordered.
            let display = forms[key]?.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }?.key ?? key
            words[key] = Word(display: display, weight: weight)
        }
        vocabulary = words.keys.sorted()
    }

    var isEmpty: Bool { words.isEmpty }

    // MARK: - Suggestions

    /// Up to `limit` suggestions for a draft whose caret is at its end:
    /// completions while a word is being typed, next words after a space.
    func suggestions(for draft: String, limit: Int = 3) -> [ClaudeWordSuggestion] {
        guard limit > 0, let state = Self.state(of: draft) else { return [] }
        switch state {
        case .typing(let prefix, let context):
            return completions(of: prefix, context: context, limit: limit)
        case .between(let context):
            return nextWords(context: context, limit: limit)
        }
    }

    private func nextWords(context: [String], limit: Int) -> [ClaudeWordSuggestion] {
        guard let last = context.last?.lowercased() else { return [] }
        // Enough evidence is judged on the pair alone (every triple is also
        // a pair); the words before it only reorder what qualified.
        var scores: [String: Int] = [:]
        for (word, weight) in pairs[last] ?? [:] where weight >= Self.minimumNextWordScore {
            scores[word] = weight
        }
        if context.count >= 2, let following = triples[context[context.count - 2].lowercased() + " " + last] {
            for (word, weight) in following where scores[word] != nil { scores[word, default: 0] += weight * 4 }
        }
        return scores
            .sorted { a, b in
                if a.value != b.value { return a.value > b.value }
                let wa = words[a.key]?.weight ?? 0, wb = words[b.key]?.weight ?? 0
                return wa != wb ? wa > wb : a.key < b.key
            }
            .prefix(limit)
            .compactMap { entry in
                guard let display = words[entry.key]?.display else { return nil }
                return ClaudeWordSuggestion(word: display, typedLength: 0)
            }
    }

    private func completions(of prefix: String, context: [String], limit: Int) -> [ClaudeWordSuggestion] {
        guard prefix.count >= Self.minimumPrefixLength else { return [] }
        let lowerPrefix = prefix.lowercased()
        var following: [String: Int] = [:]
        if let previous = context.last?.lowercased() {
            for (word, weight) in pairs[previous] ?? [:] { following[word, default: 0] += weight }
            if context.count >= 2 {
                let key = context[context.count - 2].lowercased() + " " + previous
                for (word, weight) in triples[key] ?? [:] { following[word, default: 0] += weight * 4 }
            }
        }

        var ranked: [(display: String, score: Int, weight: Int)] = []
        var index = lowerBound(of: lowerPrefix)
        while index < vocabulary.count, vocabulary[index].hasPrefix(lowerPrefix) {
            let key = vocabulary[index]
            index += 1
            guard key != lowerPrefix, let word = words[key] else { continue }
            ranked.append((word.display, (following[key] ?? 0) * 10 + word.weight, word.weight))
        }
        ranked.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.display < b.display
        }

        var result: [ClaudeWordSuggestion] = []
        for candidate in ranked {
            guard let suggestion = Self.completing(prefix, with: candidate.display) else { continue }
            result.append(suggestion)
            if result.count == limit { break }
        }
        return result
    }

    /// `prefix` finished as `word`. A name with capitals inside it
    /// (`ClaudePanel`, `useState`) is written as it is spelt; a plain word
    /// keeps what was typed, so a capital at the start of a sentence stays.
    /// Nil when `word` doesn't extend `prefix`.
    static func completing(_ prefix: String, with word: String) -> ClaudeWordSuggestion? {
        guard word.count > prefix.count,
              String(word.prefix(prefix.count)).lowercased() == prefix.lowercased()
        else { return nil }
        let isName = word.dropFirst().contains { $0.isUppercase }
        let completed = isName ? word : prefix + String(word.dropFirst(prefix.count))
        return ClaudeWordSuggestion(word: completed, typedLength: prefix.count)
    }

    private func lowerBound(of key: String) -> Int {
        var low = 0, high = vocabulary.count
        while low < high {
            let mid = (low + high) / 2
            if vocabulary[mid] < key { low = mid + 1 } else { high = mid }
        }
        return low
    }

    // MARK: - Reading text

    /// Where the caret is, word-wise.
    enum DraftState: Equatable {
        /// Inside a word: what's typed of it, and the words before it.
        case typing(prefix: String, context: [String])
        /// After a space that follows these words.
        case between(context: [String])
    }

    /// Nil when nothing should be suggested: an empty draft, a fresh line,
    /// or just after punctuation that ends a phrase.
    static func state(of draft: String) -> DraftState? {
        guard let last = draft.last else { return nil }
        let phrases = phrases(in: draft)
        if isWordCharacter(last) {
            guard var phrase = phrases.last, let prefix = phrase.popLast() else { return nil }
            return .typing(prefix: prefix, context: phrase)
        }
        guard last == " " || last == "\t" else { return nil }
        // The phrase must still be open: "fix the " yes, "done. " no.
        guard let before = draft.reversed().first(where: { $0 != " " && $0 != "\t" }),
              isWordCharacter(before), let phrase = phrases.last
        else { return nil }
        return .between(context: phrase)
    }

    /// Words, grouped into runs that nothing but spaces separates: a comma,
    /// full stop or line break starts a new run, so no pair spans it.
    static func phrases(in text: String) -> [[String]] {
        var phrases: [[String]] = []
        var phrase: [String] = []
        var word = ""
        var pendingJoiner: Character?

        func endWord() {
            if !word.isEmpty { phrase.append(word) }
            word = ""
        }
        func endPhrase() {
            endWord()
            if !phrase.isEmpty { phrases.append(phrase) }
            phrase = []
        }

        for character in text {
            if isWordCharacter(character) {
                if let joiner = pendingJoiner {
                    word.append(joiner)
                    pendingJoiner = nil
                }
                word.append(character)
            } else if isJoiner(character), !word.isEmpty, pendingJoiner == nil {
                // `ClaudePanel.swift`, `don't`, `src/app`: joined only when a
                // word character follows.
                pendingJoiner = character
            } else {
                let hadJoiner = pendingJoiner != nil
                pendingJoiner = nil
                if character == " " || character == "\t", !hadJoiner {
                    endWord()
                } else {
                    endPhrase()
                }
            }
        }
        endPhrase()
        return phrases
    }

    static func isWordCharacter(_ character: Character) -> Bool {
        character == "_" || character.isLetter || character.isNumber
    }

    private static func isJoiner(_ character: Character) -> Bool {
        character == "." || character == "-" || character == "/" || character == "'" || character == "’"
    }
}
