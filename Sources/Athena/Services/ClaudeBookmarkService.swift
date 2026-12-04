// ClaudeBookmarkService.swift
// Athena — bookmarked Claude replies, one small JSON file per session.
// Swift 6, strict concurrency.

import Foundation

/// Keeps the replies a user bookmarked, per session, the way the Claude Code
/// extension does: `{ updatedAt, bookmarks: [{ uuid, addedAt }] }`, newest
/// last, at most `limit` per session, the file removed when it empties.
actor ClaudeBookmarkService {

    static let limit = 1000

    private let directory: URL

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Athena/claude-bookmarks")) {
        self.directory = directory
    }

    private struct File: Codable {
        var updatedAt: Date
        var bookmarks: [ClaudeBookmark]
    }

    // MARK: - Reading

    func bookmarks(sessionId: String) -> [ClaudeBookmark] {
        guard let url = fileURL(sessionId),
              let data = try? Data(contentsOf: url),
              let file = try? Self.decoder.decode(File.self, from: data) else { return [] }
        // Duplicates (a hand-edited file) keep their first entry.
        var seen = Set<String>()
        return file.bookmarks.filter { seen.insert($0.uuid).inserted }
    }

    // MARK: - Writing

    /// Adds or removes `uuid`; returns the session's bookmarks afterwards.
    func setBookmarked(_ bookmarked: Bool, uuid: String, sessionId: String, at date: Date = .now) throws -> [ClaudeBookmark] {
        guard let url = fileURL(sessionId) else { throw CocoaError(.fileWriteInvalidFileName) }
        var list = bookmarks(sessionId: sessionId).filter { $0.uuid != uuid }
        if bookmarked {
            list.append(ClaudeBookmark(uuid: uuid, addedAt: date))
            if list.count > Self.limit { list.removeFirst(list.count - Self.limit) }
        }
        if list.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Self.encoder.encode(File(updatedAt: date, bookmarks: list)).write(to: url, options: .atomic)
        }
        return list
    }

    // MARK: - Private

    /// Session ids are UUIDs; anything else could name a path, so refuse it.
    private func fileURL(_ sessionId: String) -> URL? {
        guard UUID(uuidString: sessionId) != nil else { return nil }
        return directory.appending(path: "\(sessionId.lowercased()).json")
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }
}
