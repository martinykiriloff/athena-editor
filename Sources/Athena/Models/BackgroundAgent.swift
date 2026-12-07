// BackgroundAgent.swift
// Athena — background agents: a task Claude works on by itself in its own
// git worktree and branch, while you keep working; you review the result
// and commit, merge, push with a pull request, or discard it.
// Swift 6, strict concurrency.

import Foundation

/// One background agent, as kept in `<git dir>/athena-agents/<name>.json`
/// (inside .git, so nothing lands in a working tree).
struct BackgroundAgentRecord: Sendable, Equatable, Codable, Identifiable {
    var id: String { name }
    /// The worktree's name; the branch is `worktree-<name>`.
    let name: String
    let task: String
    let branch: String
    let worktree: URL
    /// The main checkout the worktree belongs to.
    let repository: URL
    /// The commit the branch started from: changes are shown against it.
    let baseCommit: String
    let startedAt: Date
    let permissionMode: String
    /// The Claude session, so a stopped agent can be continued.
    var sessionId: String?
    /// What has been done with the result, newest last.
    var outcome: Outcome?

    enum Outcome: Sendable, Equatable, Codable {
        case committed(String)
        case merged(into: String)
        case pushed
        case pullRequest(URL)
    }
}

/// What an agent is doing, read from its Claude tab.
enum BackgroundAgentStatus: Sendable, Equatable {
    case starting
    case working
    /// Waiting on a permission prompt or a question.
    case needsInput
    /// The turn ended: ready to review.
    case ready
    /// No tab runs it (Athena was restarted, or the tab was closed).
    case stopped

    var label: String {
        switch self {
        case .starting:   return "Starting"
        case .working:    return "Working"
        case .needsInput: return "Needs you"
        case .ready:      return "Ready to review"
        case .stopped:    return "Stopped"
        }
    }

    var symbol: String {
        switch self {
        case .starting:   return "hourglass"
        case .working:    return "gearshape.2"
        case .needsInput: return "hand.raised.fill"
        case .ready:      return "checkmark.circle.fill"
        case .stopped:    return "pause.circle"
        }
    }
}

/// A file the agent changed, against the base commit.
struct BackgroundAgentChange: Sendable, Equatable, Identifiable {
    var id: String { path }
    let path: String
    /// git's letter: A, M, D, R…; "??" for a new untracked file.
    let status: String
}

enum BackgroundAgentText {

    /// A worktree name from the task: `agent-<first words>-<4 hex>`.
    static func name(for task: String, suffix: String = String(UUID().uuidString.prefix(4)).lowercased()) -> String {
        // Git and the worktree rules want ASCII: accents are folded away,
        // other scripts dropped.
        let ascii = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
        let words = task.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
            .components(separatedBy: ascii.inverted)
            .filter { !$0.isEmpty }
            .prefix(4)
        var slug = words.joined(separator: "-")
        if slug.count > 40 { slug = String(slug.prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "-")) }
        return slug.isEmpty ? "agent-\(suffix)" : "agent-\(slug)-\(suffix)"
    }

    /// The first message: the task, and how to work as a background agent.
    static func firstMessage(task: String, branch: String) -> String {
        """
        \(task)

        You are a background agent: you work in your own git worktree on branch \(branch), \
        apart from the user's checkout, and the user is not watching. Finish the task completely \
        on your own. Run the project's tests or build when there are any and fix what you broke. \
        Don't commit, push or open pull requests: the user reviews your changes in Athena and does that. \
        End with a short summary of what you changed and anything left to do.
        """
    }

    /// The pull request's body.
    static func pullRequestBody(task: String) -> String {
        "## Task\n\n\(task)\n\n---\nMade by a Claude background agent in Athena."
    }

    /// One line for the PR title or a fallback commit message.
    static func title(for task: String) -> String {
        let line = task.split(whereSeparator: \.isNewline).first.map(String.init) ?? task
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 72 ? String(trimmed.prefix(71)) + "…" : trimmed
    }
}
