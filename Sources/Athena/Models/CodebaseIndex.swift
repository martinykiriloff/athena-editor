// CodebaseIndex.swift
// Athena — the local codebase index behind "search by meaning" and
// @codebase: code split into overlapping line chunks, identifiers split
// into words, ranked with BM25. Pure value types; the service owns one.
// Swift 6, strict concurrency.

import Foundation

// MARK: - Words

enum CodeWords {

    /// Words too common to tell chunks apart.
    static let stopWords: Set<String> = [
        "the", "and", "for", "from", "with", "that", "this", "into", "onto", "are", "was", "were",
        "is", "it", "its", "of", "to", "in", "on", "at", "by", "or", "an", "be", "as", "if",
        "do", "does", "did", "we", "you", "our", "where", "what", "which", "how", "when", "who",
        "there", "here", "can", "should", "would", "will", "all", "any", "some", "about", "code",
    ]

    /// The words in source text: identifiers split at camelCase, acronym
    /// and snake/kebab boundaries, lowercased and lightly stemmed, plus each
    /// multi-part identifier whole ("installAndRelaunch" →
    /// install, and… relaunch, installandrelaunch). Stop words and
    /// single letters are dropped.
    static func words(_ text: String) -> [String] {
        var out: [String] = []
        var identifier: [Character] = []
        func flushIdentifier() {
            guard !identifier.isEmpty else { return }
            let parts = splitIdentifier(identifier)
            for part in parts { add(part, to: &out) }
            if parts.count > 1 {
                let whole = String(identifier).lowercased().filter { $0.isLetter || $0.isNumber }
                if whole.count > 2 { out.append(whole) }
            }
            identifier.removeAll(keepingCapacity: true)
        }
        for ch in text {
            if ch.isLetter || ch.isNumber || ch == "_" {
                identifier.append(ch)
            } else {
                flushIdentifier()
            }
        }
        flushIdentifier()
        return out
    }

    private static func add(_ raw: String, to out: inout [String]) {
        let lower = raw.lowercased()
        guard lower.count > 1, !stopWords.contains(lower), !lower.allSatisfy(\.isNumber) else { return }
        out.append(stem(lower))
    }

    /// camelCase, PascalCase, ACRONYMWord, snake_case and digits.
    private static func splitIdentifier(_ chars: [Character]) -> [String] {
        var parts: [String] = []
        var current = ""
        for (i, ch) in chars.enumerated() {
            if ch == "_" {
                if !current.isEmpty { parts.append(current); current = "" }
                continue
            }
            if !current.isEmpty, let last = current.last {
                let next = i + 1 < chars.count ? chars[i + 1] : nil
                let boundary =
                    (ch.isUppercase && last.isLowercase)
                    || (ch.isUppercase && last.isUppercase && (next?.isLowercase ?? false))
                    || (ch.isNumber != last.isNumber)
                if boundary { parts.append(current); current = "" }
            }
            current.append(ch)
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    /// Light stemming so "shortcuts", "conflicting" and "installed" meet
    /// "shortcut", "conflict" and "install".
    static func stem(_ word: String) -> String {
        var w = word
        if w.count > 5, w.hasSuffix("ing") { w.removeLast(3) }
        else if w.count > 4, w.hasSuffix("ed"), !w.hasSuffix("eed") { w.removeLast(2) }
        else if w.count > 4, w.hasSuffix("ies") { w.removeLast(3); w += "y" }
        else if w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us"), !w.hasSuffix("is") { w.removeLast() }
        return w
    }
}

// MARK: - Chunks

enum CodeChunker {
    /// Lines in a chunk, and how far apart chunks start (so neighbours
    /// overlap by `size - step` lines).
    static let size = 40
    static let step = 30

    /// 1-based inclusive line ranges covering `lineCount` lines.
    static func ranges(lineCount: Int) -> [ClosedRange<Int>] {
        guard lineCount > 0 else { return [] }
        var out: [ClosedRange<Int>] = []
        var start = 1
        while true {
            let end = min(lineCount, start + size - 1)
            out.append(start...end)
            if end == lineCount { break }
            start += step
        }
        return out
    }
}

// MARK: - Index

/// A BM25 index over the chunks of a set of files. Terms are interned;
/// each chunk keeps its term counts as a sorted array.
struct CodebaseIndex: Sendable {

    struct Chunk: Sendable {
        let lines: ClosedRange<Int>
        let length: Int
        /// (term id, count), sorted by id.
        let terms: [(UInt32, UInt16)]
    }

    struct FileEntry: Sendable {
        let modified: Date
        let size: Int
        let chunks: [Chunk]
    }

    struct Hit: Sendable, Equatable {
        let path: String
        let lines: ClosedRange<Int>
        let score: Double
    }

    private(set) var files: [String: FileEntry] = [:]
    private var vocabulary: [String: UInt32] = [:]
    private var documentFrequency: [UInt32: Int] = [:]
    private var totalLength = 0
    private(set) var chunkCount = 0

    /// How much the expanded ranking counts against the plain one. Measured
    /// on Athena's own sources with real Claude expansions: 1.5–3 beat 1.
    static let expansionWeight = 2.0

    // BM25 constants.
    static let k1 = 1.2
    static let b = 0.75

    var fileCount: Int { files.count }

    /// Adds (or replaces) a file. The file name's words count in every chunk,
    /// so "the minimap" finds MinimapView.swift.
    mutating func add(path: String, text: String, modified: Date, size: Int) {
        remove(path: path)
        let lines = text.components(separatedBy: "\n")
        let nameWords = CodeWords.words(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
        var chunks: [Chunk] = []
        for range in CodeChunker.ranges(lineCount: lines.count) {
            let body = lines[(range.lowerBound - 1)...(range.upperBound - 1)].joined(separator: "\n")
            let words = nameWords + CodeWords.words(body)
            guard words.count > nameWords.count else { continue }
            var counts: [UInt32: UInt16] = [:]
            for word in words {
                let id = intern(word)
                counts[id, default: 0] &+= 1
            }
            for id in counts.keys { documentFrequency[id, default: 0] += 1 }
            totalLength += words.count
            chunks.append(Chunk(lines: range, length: words.count,
                                terms: counts.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }))
        }
        chunkCount += chunks.count
        files[path] = FileEntry(modified: modified, size: size, chunks: chunks)
    }

    mutating func remove(path: String) {
        guard let entry = files.removeValue(forKey: path) else { return }
        for chunk in entry.chunks {
            for (id, _) in chunk.terms {
                let left = (documentFrequency[id] ?? 1) - 1
                documentFrequency[id] = left > 0 ? left : nil
            }
            totalLength -= chunk.length
        }
        chunkCount -= entry.chunks.count
    }

    private mutating func intern(_ word: String) -> UInt32 {
        if let id = vocabulary[word] { return id }
        let id = UInt32(vocabulary.count)
        vocabulary[word] = id
        return id
    }

    /// Every chunk's BM25 score for the words of `query`, keyed by
    /// (path, chunk index); chunks with no query word are left out.
    func scores(for query: String) -> [ChunkKey: Double] {
        let ids = Set(CodeWords.words(query).compactMap { vocabulary[$0] })
        guard !ids.isEmpty, chunkCount > 0 else { return [:] }
        let n = Double(chunkCount)
        let average = Double(totalLength) / n
        let idf: [UInt32: Double] = Dictionary(uniqueKeysWithValues: ids.map { id in
            let df = Double(documentFrequency[id] ?? 0)
            return (id, log(1 + (n - df + 0.5) / (df + 0.5)))
        })
        let sortedIds = ids.sorted()
        var out: [ChunkKey: Double] = [:]
        for (path, entry) in files {
            for (index, chunk) in entry.chunks.enumerated() {
                var score = 0.0
                for id in sortedIds {
                    guard let count = Self.count(of: id, in: chunk.terms) else { continue }
                    let tf = Double(count)
                    let norm = Self.k1 * (1 - Self.b + Self.b * Double(chunk.length) / average)
                    score += idf[id]! * tf * (Self.k1 + 1) / (tf + norm)
                }
                if score > 0 { out[ChunkKey(path: path, index: index)] = score }
            }
        }
        return out
    }

    private static func count(of id: UInt32, in terms: [(UInt32, UInt16)]) -> UInt16? {
        var low = 0, high = terms.count - 1
        while low <= high {
            let mid = (low + high) / 2
            if terms[mid].0 == id { return terms[mid].1 }
            if terms[mid].0 < id { low = mid + 1 } else { high = mid - 1 }
        }
        return nil
    }

    struct ChunkKey: Hashable, Sendable {
        let path: String
        let index: Int
    }

    /// The best chunks for `query`. With an `expansion` (search terms
    /// Claude suggested for the query), the plain and expanded rankings are
    /// combined as z-scores (the expanded one weighted `expansionWeight`), so the expansion finds what the words alone
    /// miss without its noise burying what they find. At most
    /// `perFile` chunks of one file are kept.
    func search(_ query: String, expansion: String? = nil, limit: Int = 20, perFile: Int = 3) -> [Hit] {
        let plain = scores(for: query)
        var combined = Self.zScores(plain, over: chunkCount)
        if let expansion, !expansion.isEmpty {
            let expandedRaw = scores(for: query + " " + expansion)
            let expanded = Self.zScores(expandedRaw, over: chunkCount)
            let floor = Self.zFloor(plain, over: chunkCount)
            let expandedFloor = Self.zFloor(expandedRaw, over: chunkCount)
            for key in Set(combined.keys).union(expanded.keys) {
                combined[key] = (combined[key] ?? floor) + Self.expansionWeight * (expanded[key] ?? expandedFloor)
            }
        }
        var perFileCount: [String: Int] = [:]
        var hits: [Hit] = []
        for (key, score) in combined.sorted(by: { $0.value != $1.value ? $0.value > $1.value : ($0.key.path, $0.key.index) < ($1.key.path, $1.key.index) }) {
            guard hits.count < limit else { break }
            guard perFileCount[key.path, default: 0] < perFile,
                  let chunk = files[key.path]?.chunks[key.index] else { continue }
            perFileCount[key.path, default: 0] += 1
            hits.append(Hit(path: key.path, lines: chunk.lines, score: score))
        }
        return hits
    }

    /// Scores as z-scores over all `count` chunks (absent chunks score 0).
    private static func zScores(_ scores: [ChunkKey: Double], over count: Int) -> [ChunkKey: Double] {
        guard count > 0, !scores.isEmpty else { return [:] }
        let (mean, deviation) = stats(scores, over: count)
        // Every chunk scored alike (one chunk, say): all matches rank equal.
        guard deviation > 0 else { return scores.mapValues { _ in 1 } }
        return scores.mapValues { ($0 - mean) / deviation }
    }

    /// The z-score of a chunk that scored 0.
    private static func zFloor(_ scores: [ChunkKey: Double], over count: Int) -> Double {
        guard count > 0, !scores.isEmpty else { return 0 }
        let (mean, deviation) = stats(scores, over: count)
        return deviation > 0 ? -mean / deviation : 0
    }

    private static func stats(_ scores: [ChunkKey: Double], over count: Int) -> (Double, Double) {
        let n = Double(count)
        let sum = scores.values.reduce(0, +)
        let mean = sum / n
        let squares = scores.values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
            + Double(count - scores.count) * mean * mean
        return (mean, (squares / n).squareRoot())
    }
}
