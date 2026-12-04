// ClaudeAgentViews.swift
// Athena — the side-question thread (/btw), the agent map and its pill.
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - Side question

/// "Ask a side question": answers without interrupting the conversation.
struct ClaudeSideQuestionPane: View {
    @Environment(AppState.self) private var appState
    @State private var question = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: appState.sf(6)) {
            HStack {
                Text("SIDE QUESTION")
                    .font(.system(size: appState.sf(9.5), weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Spacer()
                Button { appState.claudeSideQuestionOpen = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Close")
            }
            if !appState.claudeSideThread.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: appState.sf(8)) {
                        ForEach(appState.claudeSideThread) { exchange in
                            VStack(alignment: .leading, spacing: appState.sf(3)) {
                                Text(exchange.question)
                                    .font(.system(size: appState.sf(11.5), weight: .semibold))
                                    .textSelection(.enabled)
                                if let answer = exchange.answer {
                                    AssistantTextRow(text: answer, isStreaming: false)
                                        .padding(.horizontal, -appState.sf(12))
                                } else if let error = exchange.error {
                                    Text(error).font(.system(size: appState.sf(11))).foregroundStyle(.red)
                                } else {
                                    ProgressView().controlSize(.small)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: appState.sf(220))
            }
            HStack {
                TextField("Ask a side question", text: $question)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Send side question")
                    .accessibilityLabel("Send side question")
            }
        }
        .padding(.horizontal, appState.sf(10))
        .padding(.vertical, appState.sf(6))
        .background(Color.secondary.opacity(0.05))
        .overlay(alignment: .top) { Divider() }
        .onAppear { focused = true }
    }

    private func send() {
        let text = question
        question = ""
        appState.askClaudeSideQuestion(text)
    }
}

// MARK: - Agent pill

/// "2 agents" beside the model, with a dot: waiting for you, working, failed.
struct ClaudeAgentPill: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let tasks = appState.claudeAgentTasks
        let dot = ClaudeAgentTasks.dot(tasks, permissionPending: !appState.claudePendingPermissions.isEmpty)
        let agents = tasks.filter(\.isAgent).count
        let label = agents > 0 ? "\(agents) \(agents == 1 ? "agent" : "agents")" : "\(tasks.count) \(tasks.count == 1 ? "task" : "tasks")"
        Button { appState.claudeAgentMapOpen = true } label: {
            HStack(spacing: appState.sf(4)) {
                Circle().fill(color(dot)).frame(width: appState.sf(6), height: appState.sf(6))
                Text(label).font(.system(size: appState.sf(10), weight: .medium))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, appState.sf(6))
            .frame(height: appState.sf(22))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help(dot))
        .accessibilityLabel("\(label) · \(help(dot))")
    }

    private func color(_ dot: ClaudeAgentTasks.Dot) -> Color {
        switch dot {
        case .waiting: return .blue
        case .running: return .orange
        case .failed:  return .red
        case .idle:    return .green
        }
    }

    private func help(_ dot: ClaudeAgentTasks.Dot) -> String {
        switch dot {
        case .waiting: return "An agent is waiting for your permission · Click to open the agent map"
        case .running: return "Agents are working · Click to open the agent map"
        case .failed:  return "An agent failed · Click to open the agent map"
        case .idle:    return "Click to open the agent map"
        }
    }
}

// MARK: - Agent map

struct ClaudeAgentMap: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var outputs: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Agent map").font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if appState.claudeAgentTasks.isEmpty {
                        Text("Nothing running in this session.").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    ForEach(appState.claudeAgentTasks.reversed()) { task in row(task) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .frame(width: 520, height: 480)
    }

    private func row(_ task: ClaudeAgentTask) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Circle().fill(task.isRunning ? Color.orange : task.status == "failed" ? .red : .green)
                    .frame(width: 7, height: 7)
                Text(task.description).font(.system(size: 12.5, weight: .medium)).lineLimit(2)
                Spacer()
                Text(statusText(task)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text(task.subagentType ?? (task.isAgent ? "Agent" : "Background task"))
                if task.isBackgrounded { Text("· background") }
                if !task.usageLine.isEmpty { Text("· " + task.usageLine) }
            }
            .font(.system(size: 10.5)).foregroundStyle(.secondary)
            if !task.recentTools.isEmpty {
                Text(task.recentTools.joined(separator: " → ")).font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            if let summary = task.summary {
                Text(summary).font(.system(size: 11.5)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if task.isRunning {
                    Button(task.isAgent ? "Stop agent" : "Stop") { appState.stopClaudeTask(task.id) }
                }
                Button(outputs[task.id] == nil ? "Output" : "Hide output") {
                    if outputs[task.id] != nil { outputs[task.id] = nil; return }
                    Task { outputs[task.id] = await appState.claudeTaskOutput(task.id) }
                }
                Spacer()
            }
            .controlSize(.small)
            if let output = outputs[task.id] {
                ScrollView {
                    Text(output).font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
                .padding(6)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .padding(8)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
    }

    private func statusText(_ task: ClaudeAgentTask) -> String {
        switch task.status {
        case "running":   return task.isBackgrounded ? "Working in the background" : "Running"
        case "completed": return "Ended"
        case "failed":    return "Failed"
        case "stopped":   return "Stopped"
        default:          return task.status.capitalized
        }
    }
}
