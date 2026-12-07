// BackgroundAgentDialog.swift
// Athena — "New Background Agent": the task and how freely the agent may
// work; it then runs in its own worktree while you keep working.
// Swift 6, strict concurrency.

import SwiftUI

struct BackgroundAgentDialog: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var task = ""
    @State private var mode: ClaudePermissionMode = .acceptEdits
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Background Agent").font(.headline)
            Text("Claude works on the task by itself in a new git worktree and branch, so your checkout isn't touched. You review its changes when it's done, then commit, merge, push with a pull request, or discard them.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextEditor(text: $task)
                .font(.system(size: 12))
                .frame(minHeight: 110)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                .overlay(alignment: .topLeading) {
                    if task.isEmpty {
                        Text("Describe the task, e.g. “Add pagination to the orders API and its tests”")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .allowsHitTesting(false)
                    }
                }
                .focused($focused)
                .disabled(appState.backgroundAgentStarting)
                .accessibilityLabel("Task")

            Picker("Permissions", selection: $mode) {
                ForEach(appState.backgroundAgentModes) { option in
                    Text(label(option)).tag(option)
                }
            }
            .pickerStyle(.menu)
            .disabled(appState.backgroundAgentStarting)
            Text(explanation(mode))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if appState.backgroundAgentStarting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Creating the worktree…").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            } else if let error = appState.backgroundAgentError {
                Text(error).font(.system(size: 11)).foregroundStyle(.red)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Show Agents") {
                    dismiss()
                    appState.showBackgroundAgents()
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Start", action: start)
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(task.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.backgroundAgentStarting)
                    .help("Start the agent (⌘Return)")
            }
        }
        .padding(16)
        .frame(width: 460)
        .onAppear { focused = true }
    }

    private func start() {
        appState.startBackgroundAgent(task: task, mode: mode)
    }

    private func label(_ mode: ClaudePermissionMode) -> String {
        switch mode {
        case .acceptEdits:       return "Edit files, ask before commands"
        case .auto:              return "Auto: Claude decides what's safe"
        case .normal:            return "Ask before edits and commands"
        case .bypassPermissions: return "Bypass all permission checks"
        default:                 return mode.rawValue
        }
    }

    private func explanation(_ mode: ClaudePermissionMode) -> String {
        switch mode {
        case .acceptEdits:
            return "It edits files in its worktree freely. Commands (tests, installs) wait for you in the Agents list."
        case .auto:
            return "Claude approves actions it judges safe and asks about the rest."
        case .normal:
            return "Every edit and command waits for your approval."
        case .bypassPermissions:
            return "Nothing is asked. Only for tasks you trust: commands run without review."
        default:
            return ""
        }
    }
}
