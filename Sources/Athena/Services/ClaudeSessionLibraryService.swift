// ClaudeSessionLibraryService.swift
// Athena — keeps the session manager's groups, archive and unread marks.
// Swift 6, strict concurrency.

import Foundation

actor ClaudeSessionLibraryService {

    private let file: URL

    init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Athena/claude-sessions.json")) {
        self.file = file
    }

    func load() -> ClaudeSessionLibrary {
        guard let data = try? Data(contentsOf: file),
              let library = try? JSONDecoder().decode(ClaudeSessionLibrary.self, from: data) else { return ClaudeSessionLibrary() }
        return library
    }

    func save(_ library: ClaudeSessionLibrary) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(library).write(to: file, options: .atomic)
    }
}
