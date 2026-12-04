// ClaudeAgentTasks.swift
// Athena — subagents and background tasks as the CLI reports them
// (task_started / task_progress / task_notification /
// background_tasks_changed), and the side-question thread.
// Swift 6, strict concurrency.

import Foundation

/// One subagent or background task.
struct ClaudeAgentTask: Identifiable, Sendable, Equatable {
    let id: String
    var type: String
    var toolUseId: String?
    var description: String
    var subagentType: String?
    var isBackgrounded: Bool
    var startedAt: Date
    /// running, completed, failed, stopped.
    var status: String = "running"
    var summary: String?
    var tokens = 0
    var toolUses = 0
    var durationMs = 0
    /// The last few tools it used, newest last.
    var recentTools: [String] = []
    var endedAt: Date?

    var isAgent: Bool { type == "local_agent" }
    var isRunning: Bool { status == "running" }

    /// "12.3k tokens · 8 tool uses · 1m 2s"
    var usageLine: String {
        var parts: [String] = []
        if tokens > 0 { parts.append(tokens >= 1000 ? String(format: "%.1fk tokens", Double(tokens) / 1000) : "\(tokens) tokens") }
        if toolUses > 0 { parts.append("\(toolUses) tool \(toolUses == 1 ? "use" : "uses")") }
        if durationMs > 0 {
            let seconds = durationMs / 1000
            parts.append(seconds >= 60 ? "\(seconds / 60)m \(seconds % 60)s" : "\(seconds)s")
        }
        return parts.joined(separator: " · ")
    }
}

enum ClaudeAgentTasks {

    /// Folds one task frame into the list (oldest first).
    static func apply(_ subtype: String, _ frame: JSONValue, to tasks: inout [ClaudeAgentTask], now: Date = .now) {
        func index(_ id: String) -> Int? { tasks.firstIndex { $0.id == id } }
        func usage(_ task: inout ClaudeAgentTask) {
            guard let usage = frame["usage"] else { return }
            task.tokens = usage["total_tokens"]?.intValue ?? task.tokens
            task.toolUses = usage["tool_uses"]?.intValue ?? task.toolUses
            task.durationMs = usage["duration_ms"]?.intValue ?? task.durationMs
        }
        switch subtype {
        case "task_started":
            guard let id = frame["task_id"]?.stringValue else { return }
            let task = ClaudeAgentTask(
                id: id, type: frame["task_type"]?.stringValue ?? "local_agent",
                toolUseId: frame["tool_use_id"]?.stringValue,
                description: frame["description"]?.stringValue ?? frame["prompt"]?.stringValue ?? "Task",
                subagentType: frame["subagent_type"]?.stringValue,
                isBackgrounded: frame["is_backgrounded"]?.boolValue ?? false, startedAt: now)
            if let existing = index(id) { tasks[existing] = task } else { tasks.append(task) }

        case "task_progress":
            guard let id = frame["task_id"]?.stringValue, let i = index(id) else { return }
            usage(&tasks[i])
            if let summary = frame["summary"]?.stringValue, !summary.isEmpty { tasks[i].summary = summary }
            if let tool = frame["last_tool_name"]?.stringValue, tool != tasks[i].recentTools.last {
                tasks[i].recentTools = Array((tasks[i].recentTools + [tool]).suffix(3))
            }

        case "task_notification":
            guard let id = frame["task_id"]?.stringValue, let i = index(id) else { return }
            tasks[i].status = frame["status"]?.stringValue ?? "completed"
            if let summary = frame["summary"]?.stringValue, !summary.isEmpty { tasks[i].summary = summary }
            usage(&tasks[i])
            tasks[i].endedAt = now

        case "background_tasks_changed":
            let listed = (frame["tasks"]?.arrayValue ?? []).compactMap { $0["task_id"]?.stringValue }
            for entry in frame["tasks"]?.arrayValue ?? [] {
                guard let id = entry["task_id"]?.stringValue else { continue }
                if let i = index(id) {
                    tasks[i].isBackgrounded = true
                } else {
                    tasks.append(ClaudeAgentTask(
                        id: id, type: entry["task_type"]?.stringValue ?? "local_bash", toolUseId: nil,
                        description: entry["description"]?.stringValue ?? "Background task",
                        subagentType: nil, isBackgrounded: true, startedAt: now))
                }
            }
            // A backgrounded task no longer listed has ended.
            for i in tasks.indices where tasks[i].isBackgrounded && tasks[i].isRunning && !listed.contains(tasks[i].id) {
                tasks[i].status = "completed"
                tasks[i].endedAt = now
            }
        default:
            return
        }
    }

    /// The composer pill's dot: waiting on you, working, or failed.
    enum Dot: Sendable { case waiting, running, failed, idle }

    static func dot(_ tasks: [ClaudeAgentTask], permissionPending: Bool) -> Dot {
        if permissionPending && tasks.contains(where: \.isRunning) { return .waiting }
        if tasks.contains(where: \.isRunning) { return .running }
        if tasks.contains(where: { $0.status == "failed" }) { return .failed }
        return .idle
    }
}

/// One exchange in the side-question thread (/btw).
struct ClaudeSideExchange: Identifiable, Sendable, Equatable {
    let id = UUID()
    let question: String
    var answer: String?
    var error: String?
    var isPending: Bool { answer == nil && error == nil }
}
