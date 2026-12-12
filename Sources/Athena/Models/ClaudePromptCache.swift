// ClaudePromptCache.swift
// Athena — how warm the API's prompt cache is, as the extension tracks it: the
// footer's clock and the "Idle 19h 33m…" note on resuming a session.
// Swift 6, strict concurrency.

import Foundation

// MARK: - ClaudePromptCacheRecord

/// The last main-loop API response's cache facts (the extension's
/// `promptCacheRecord`). The cache lives five minutes or an hour from the
/// request that last wrote or read it.
struct ClaudePromptCacheRecord: Equatable, Sendable {
    enum TTL: String, Sendable {
        case fiveMinutes = "5m"
        case oneHour = "1h"

        var seconds: TimeInterval { self == .oneHour ? 3600 : 300 }
    }

    var messageId: String?
    /// When the request that warmed the cache was sent.
    var anchorAt: Date?
    var ttl: TTL?
    /// Everything the model read that request: what re-caching would cost.
    var recacheTokens: Int?
    /// The conversation was compacted since: the cache can't cover it.
    var compactedAt: Date?

    /// `oW`: folds one response frame into the record.
    /// - Parameters:
    ///   - messageId: the API message id (frames of one message share it).
    ///   - requestAt: when the prompt or tool results it answers were sent.
    ///   - receivedAt: when the frame arrived live; nil when read from a transcript.
    ///   - timestamp: the frame's transcript time.
    ///   - usage: the message's `usage`.
    static func recording(_ previous: ClaudePromptCacheRecord?, messageId: String?, requestAt: Date?,
                          receivedAt: Date?, timestamp: Date?, usage: JSONValue) -> ClaudePromptCacheRecord? {
        let sameMessage = previous != nil && messageId != nil && previous?.messageId == messageId
        let arrived = receivedAt ?? timestamp
        let anchor: Date?
        if sameMessage, let kept = previous?.anchorAt {
            anchor = kept
        } else if let requestAt, arrived.map({ requestAt <= $0 }) ?? true {
            anchor = requestAt
        } else {
            anchor = arrived
        }
        let read = usage["cache_read_input_tokens"]?.intValue ?? 0
        let created = usage["cache_creation_input_tokens"]?.intValue ?? 0
        let ttl: TTL? = read + created > 0 ? (Self.ttl(usage) ?? previous?.ttl) : nil
        let total = (usage["input_tokens"]?.intValue ?? 0) + read + created
        // A frame without token counts changes nothing: nil.
        guard total > 0 else { return nil }
        var record = ClaudePromptCacheRecord(messageId: messageId, anchorAt: anchor, ttl: ttl, recacheTokens: total)
        if let compacted = previous?.compactedAt {
            let after = receivedAt != nil || (timestamp.map { $0 > compacted } ?? false)
            if sameMessage || !after { record.compactedAt = compacted }
        }
        return record
    }

    private static func ttl(_ usage: JSONValue) -> TTL? {
        let creation = usage["cache_creation"]
        if (creation?["ephemeral_1h_input_tokens"]?.intValue ?? 0) > 0 { return .oneHour }
        if (creation?["ephemeral_5m_input_tokens"]?.intValue ?? 0) > 0 { return .fiveMinutes }
        return nil
    }

    /// `FL`: the conversation was compacted at `date`.
    func compacted(at date: Date) -> ClaudePromptCacheRecord {
        var record = self
        record.compactedAt = date
        return record
    }
}

// MARK: - ClaudePromptCacheWindow

/// `V0`: what the record means now.
enum ClaudePromptCacheWindow: Equatable, Sendable {
    case unknown
    case warm(minutesLeft: Int)
    case cold(compacted: Bool, idle: TimeInterval, recacheTokens: Int?)

    init(_ record: ClaudePromptCacheRecord?, now: Date) {
        if let record, let compacted = record.compactedAt {
            self = .cold(compacted: true, idle: max(0, now.timeIntervalSince(compacted)), recacheTokens: nil)
            return
        }
        guard let record, let anchor = record.anchorAt, let ttl = record.ttl else {
            self = .unknown
            return
        }
        let left = min(ttl.seconds, anchor.addingTimeInterval(ttl.seconds).timeIntervalSince(now))
        if left > 0 {
            self = .warm(minutesLeft: Int((left / 60).rounded(.up)))
        } else {
            self = .cold(compacted: false, idle: now.timeIntervalSince(anchor), recacheTokens: record.recacheTokens)
        }
    }

    /// `iW`: the minutes beside the clock while warm.
    var badge: String? {
        if case .warm(let minutes) = self { return "\(minutes)m" }
        return nil
    }

    /// `sW`: the clock's tooltip.
    var status: String {
        switch self {
        case .unknown: return ""
        case .warm(let minutes): return "Prompt cache warm, about \(minutes) min left."
        case .cold(let compacted, let idle, _):
            return compacted
                ? "Prompt cache does not cover the compacted conversation."
                : "Prompt cache likely expired (idle \(Self.duration(idle)))."
        }
    }

    /// `aW`: the note added on resuming a session whose cache went cold.
    var resumeNote: String? {
        guard case .cold(let compacted, let idle, let tokens) = self else { return nil }
        if compacted { return "The conversation was compacted, so your next message will re-cache it." }
        let what = tokens.map { "about \(Self.tokens($0)) tokens" } ?? "the conversation"
        return "Idle \(Self.duration(idle)). The prompt cache has likely expired, so your next message will re-cache \(what)."
    }

    var isCold: Bool { if case .cold = self { return true }; return false }

    /// `rW`: "38m", "19h 33m", "2d 4h".
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds / 60))
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h \(minutes % 60)m" }
        return "\(hours / 24)d \(hours % 24)h"
    }

    /// `mhe`: "57k", "1.2M".
    static func tokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1000 { return "\(Int((Double(count) / 1000).rounded()))k" }
        return "\(count)"
    }
}
