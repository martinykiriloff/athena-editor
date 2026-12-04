// ClaudePermissionsDialog.swift
// Athena — the extension's permission rules dialog.
// Swift 6, strict concurrency.

import SwiftUI

struct ClaudePermissionsDialog: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var behavior = "allow"
    @State private var search = ""
    @State private var newRule = ""
    @State private var destination = "localSettings"
    @State private var problem: String?
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Permissions").font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close dialog")
            }
            Picker("", selection: $behavior) {
                Text("Allow").tag("allow")
                Text("Ask").tag("ask")
                Text("Deny").tag("deny")
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            addRow

            if let error = appState.claudePermissionsError ?? problem {
                Text(error).font(.system(size: 11)).foregroundStyle(.red).textSelection(.enabled)
            }
            TextField("Filter rules", text: $search).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if let rules = appState.claudePermissionRules {
                        let shown = visible(rules)
                        if shown.isEmpty {
                            Text("No \(behavior) rules.").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        ForEach(shown) { ruleRow($0) }
                        if !rules.workspaceDirectories.isEmpty {
                            Text("Workspace directories are listed here for reference.")
                                .font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 8)
                            ForEach(rules.workspaceDirectories, id: \.self) {
                                Text($0).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                            }
                        }
                    } else if appState.claudePermissionsError == nil {
                        Text("Loading…").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .frame(width: 540, height: 540)
    }

    private var addRow: some View {
        HStack {
            TextField("Add rule, e.g. Bash(npm test)", text: $newRule)
                .textFieldStyle(.roundedBorder)
                .onSubmit(add)
            Picker("", selection: $destination) {
                Text("Local").tag("localSettings").help("Private to you in this project (.claude/settings.local.json)")
                Text("Project").tag("projectSettings").help("Shared via .claude/settings.json in this project")
                Text("User").tag("userSettings").help("Available in all your projects (~/.claude/settings.json)")
            }
            .labelsHidden()
            .frame(width: 96)
            .help("Save to")
            Button(saving ? "Saving…" : "Add rule", action: add)
                .disabled(saving || newRule.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func visible(_ rules: ClaudePermissionRules) -> [ClaudePermissionRules.Rule] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        return rules.rules.filter { $0.behavior == behavior && (needle.isEmpty || $0.rule.lowercased().contains(needle)) }
    }

    private func ruleRow(_ rule: ClaudePermissionRules.Rule) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                if let prefix = rule.prefix, let emphasis = rule.emphasis {
                    (Text(prefix) + Text(emphasis).bold()).font(.system(size: 12))
                } else {
                    Text(rule.rule).font(.system(size: 12, design: .monospaced))
                }
                HStack(spacing: 6) {
                    Text(rule.sourceLabel)
                    if let reason = rule.readOnlyReason { Text(reason) }
                }
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            Spacer()
            if rule.isEditable {
                Button("Remove rule") { appState.removeClaudePermissionRule(rule) }
                    .controlSize(.small)
            }
        }
        .padding(6)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
    }

    private func add() {
        let rule = newRule
        saving = true
        Task {
            problem = await appState.addClaudePermissionRule(rule, behavior: behavior, destination: destination)
            saving = false
            if problem == nil { newRule = "" }
        }
    }
}
