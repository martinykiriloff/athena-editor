// ClaudeWorktreeViews.swift
// Athena — "Create Worktree"'s name dialog and the banner on a tab that
// works in a worktree, worded as the extension's.
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - Dialog

struct ClaudeWorktreeDialog: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focused: Bool

    private var problem: String? { name.isEmpty ? nil : ClaudeWorktreeService.validate(name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("New worktree name").font(.headline)
            TextField("e.g. my-feature", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .disabled(appState.claudeWorktreeCreating)
                .onChange(of: name) { _, _ in appState.claudeWorktreeError = nil }
                .onSubmit(create)
            if appState.claudeWorktreeCreating {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Creating worktree…").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            } else if let message = problem ?? appState.claudeWorktreeError {
                Text(message).font(.system(size: 11)).foregroundStyle(.red)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.isEmpty || problem != nil || appState.claudeWorktreeCreating)
            }
        }
        .padding(16)
        .frame(width: 380)
        .onAppear { focused = true }
    }

    private func create() {
        guard !name.isEmpty, problem == nil, !appState.claudeWorktreeCreating else { return }
        appState.createClaudeWorktree(named: name)
    }
}

// MARK: - Banner

struct ClaudeWorktreeBanner: View {
    @Environment(AppState.self) private var appState
    let directory: URL

    var body: some View {
        HStack(spacing: appState.sf(6)) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: appState.sf(10)))
            Text("This session is in worktree").foregroundStyle(.secondary)
            Text(directory.lastPathComponent).fontWeight(.medium)
            Spacer()
            Button("Open worktree") { appState.openClaudeWorktree() }
                .controlSize(.small)
                .help("Open \(directory.path) as the workspace")
        }
        .font(.system(size: appState.sf(11)))
        .padding(.horizontal, appState.sf(12))
        .padding(.vertical, appState.sf(5))
        .background(Color.accentColor.opacity(0.08))
    }
}
