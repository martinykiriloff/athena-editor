// ClaudePromptHistoryService.swift
// Athena — the prompts the user sent Claude, kept on this Mac so the
// composer can suggest words the way they write. Never sent anywhere.
// Swift 6, strict concurrency.

import Foundation

actor ClaudePromptHistoryService {

    /// Enough to learn someone's phrasing; small enough to read at launch.
    static let maximumPrompts = 400
    static let maximumPromptLength = 4_000

    private let file: URL
    private var prompts: [String]?

    init(file: URL = AthenaPaths.applicationSupport
        .appendingPathComponent("Athena/claude-prompt-history.json")) {
        self.file = file
    }

    /// Oldest first.
    func all() -> [String] {
        if let prompts { return prompts }
        let loaded = (try? Data(contentsOf: file))
            .flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        prompts = loaded
        return loaded
    }

    /// Adds one sent prompt and saves; returns the list as it now is.
    @discardableResult
    func record(_ prompt: String) -> [String] {
        var list = all()
        list.append(String(prompt.prefix(Self.maximumPromptLength)))
        if list.count > Self.maximumPrompts { list.removeFirst(list.count - Self.maximumPrompts) }
        prompts = list
        save(list)
        return list
    }

    /// Forgets every prompt ("Clear" in Settings).
    func clear() {
        prompts = []
        try? FileManager.default.removeItem(at: file)
    }

    private func save(_ list: [String]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
