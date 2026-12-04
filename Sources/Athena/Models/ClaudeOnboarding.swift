// ClaudeOnboarding.swift
// Athena — "Learn Claude Code": the extension's five milestones and what
// completes each.
// Swift 6, strict concurrency.

import Foundation

struct ClaudeMilestone: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let successTitle: String
    let description: String?
    let suggestions: [String]
    let footer: String?

    /// The extension's list, in its order and words ("VS Code" → Athena).
    static let all: [ClaudeMilestone] = [
        ClaudeMilestone(
            id: "write-code", title: "Prompt Claude to write code", successTitle: "edited a file with Claude",
            description: nil,
            suggestions: ["Update or create a helpful README", "Write a test for a recent change",
                          "Explore the codebase and suggest a change", "Just create a sample file"],
            footer: "In Ask before editing mode, Claude will never change files without approval."),
        ClaudeMilestone(
            id: "highlight-code", title: "Highlight code and ask for edits",
            successTitle: "highlighted code and prompted Claude",
            description: "Claude knows which file you're viewing in Athena, and can see what's selected. Highlight code in the editor, then prompt Claude to edit it.",
            suggestions: ["What does this code do?", "Does this look right?", "Can you refactor this into smaller pieces?"],
            footer: nil),
        ClaudeMilestone(
            id: "claude-rules", title: "Give Claude rules to remember", successTitle: "created a CLAUDE.md file",
            description: "Create a CLAUDE.md file and add permanent instructions for Claude. Every time you prompt Claude, it'll receive these instructions. Include rules for how to interact, coding norms, and details about your project.",
            suggestions: ["Explore this codebase and document it in CLAUDE.md",
                          "In CLAUDE.md, remember that I always prefer..."],
            footer: nil),
        ClaudeMilestone(
            id: "auto-accept", title: "Let Claude edit without stopping", successTitle: "used Auto-Accept mode",
            description: "By default, Claude asks you before editing a file. Press Shift-Tab or click the mode picker to switch to Auto-Accept mode. Then, send a prompt and watch Claude edit without stopping!",
            suggestions: [], footer: nil),
        ClaudeMilestone(
            id: "plan-mode", title: "Use Plan mode for complex changes", successTitle: "used Plan mode",
            description: "Press Shift-Tab twice, or click the mode picker twice, to cycle into Plan Mode. This forces Claude to write a detailed plan before it can edit any code.",
            suggestions: [], footer: nil),
    ]

    /// What a successful tool call completes: any edit writes code; one to a
    /// CLAUDE.md also sets rules; an accepted plan is Plan mode.
    static func completed(byTool name: String, filePath: String?) -> [String] {
        var ids: [String] = []
        if ["Edit", "Write", "MultiEdit"].contains(name) {
            ids.append("write-code")
            if let filePath, filePath.lowercased().hasSuffix("claude.md") { ids.append("claude-rules") }
        }
        if name == "ExitPlanMode" { ids.append("plan-mode") }
        return ids
    }

    /// What sending a prompt completes: with a selection attached, asking
    /// about highlighted code; in Auto-Accept mode, editing without stopping.
    static func completed(bySendingWithSelection hasSelection: Bool, mode: ClaudePermissionMode) -> [String] {
        var ids: [String] = []
        if hasSelection { ids.append("highlight-code") }
        if mode == .acceptEdits { ids.append("auto-accept") }
        return ids
    }
}
