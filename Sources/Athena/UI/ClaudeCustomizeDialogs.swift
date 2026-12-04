// ClaudeCustomizeDialogs.swift
// Athena — the extension's Hooks, Memory and Slash commands dialogs.
// Swift 6, strict concurrency.

import SwiftUI

struct ClaudeCustomizeDialogHost: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let dialog: ClaudeCustomizeDialog

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close dialog")
            }
            if let error = appState.claudeCustomizeError {
                Text(error).font(.system(size: 11)).foregroundStyle(.red).textSelection(.enabled)
            }
            switch dialog {
            case .hooks:  ClaudeHooksContent()
            case .memory: ClaudeMemoryContent()
            case .skills: ClaudeSkillsContent()
            }
        }
        .padding(18)
        .frame(width: 540, height: 540)
    }

    private var title: String {
        switch dialog {
        case .hooks:  return "Hooks"
        case .memory: return "Memory"
        case .skills: return "Slash commands"
        }
    }
}

// MARK: - Hooks

private struct ClaudeHooksContent: View {
    @Environment(AppState.self) private var appState

    @State private var adding = false
    @State private var event = "PreToolUse"
    @State private var matcher = ""
    @State private var command = ""
    @State private var source = "localSettings"
    @State private var problem: String?
    @State private var saving = false

    var body: some View {
        if let listing = appState.claudeHooks {
            VStack(alignment: .leading, spacing: 8) {
                if listing.allDisabled {
                    Text("All hooks are currently disabled by a managed settings file.")
                        .font(.system(size: 11)).foregroundStyle(.orange)
                }
                HStack {
                    Text("Click Remove on a hook from your settings; managed, plugin, session and built-in hooks are read-only.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button(adding ? "Back to list" : "Add hook") { adding.toggle() }
                }
                if adding { addForm(listing) } else { list(listing) }
            }
        } else {
            Text("Waiting for settings from Claude Code…").font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func list(_ listing: ClaudeHooksListing) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if listing.hooks.isEmpty {
                    Text("No hooks yet.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                ForEach(listing.hooks) { hook in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(hook.event).font(.system(size: 12, weight: .semibold))
                                if !hook.matcher.isEmpty {
                                    Text(hook.matcher).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                                }
                                Text(hook.type).font(.system(size: 10)).foregroundStyle(.tertiary)
                            }
                            Text(hook.displayText).font(.system(size: 11, design: .monospaced)).lineLimit(2)
                                .textSelection(.enabled)
                            Text(hook.sourceLabel).font(.system(size: 10.5)).foregroundStyle(.secondary)
                            if hook.disabled {
                                Text("Disabled: this hook will not run this session.").font(.system(size: 10.5)).foregroundStyle(.orange)
                            }
                        }
                        Spacer()
                        if hook.editable != nil && ["userSettings", "projectSettings", "localSettings"].contains(hook.source) {
                            Button("Remove") { appState.removeClaudeHook(hook) }.controlSize(.small)
                        }
                    }
                    .padding(6)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func addForm(_ listing: ClaudeHooksListing) -> some View {
        let supportsMatcher = listing.events.first { $0.name == event }?.supportsMatcher ?? false
        return Form {
            Picker("Event", selection: $event) {
                ForEach(listing.events) { Text("\($0.name) — \($0.summary)").tag($0.name) }
            }
            if supportsMatcher {
                TextField("Matcher (tool names, e.g. Edit|Write; empty for all)", text: $matcher)
            }
            TextField("Command", text: $command)
            Picker("Save to", selection: $source) {
                Text("Local — private to you in this project (.claude/settings.local.json)").tag("localSettings")
                Text("Project — shared via .claude/settings.json in this project").tag("projectSettings")
                Text("User — available in all your projects (~/.claude/settings.json)").tag("userSettings")
            }
            if let problem { Text(problem).font(.system(size: 11)).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(saving ? "Saving…" : "Save") {
                    saving = true
                    let request = (event, supportsMatcher ? matcher : "", command, source)
                    Task {
                        problem = await appState.addClaudeHook(event: request.0, matcher: request.1,
                                                              command: request.2, source: request.3)
                        saving = false
                        if problem == nil { adding = false; command = ""; matcher = "" }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(saving)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Memory

private struct ClaudeMemoryContent: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let memory = appState.claudeMemory {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Instructions").font(.system(size: 12, weight: .semibold))
                    ForEach(memory.files) { file in
                        row(file.label, detail: file.description + (file.exists ? "" : " · not created yet"),
                            action: file.exists ? "Open in editor" : "Create") {
                            appState.openClaudeMemoryFile(file)
                        }
                    }
                    if !memory.folders.isEmpty {
                        Text("Memory").font(.system(size: 12, weight: .semibold)).padding(.top, 4)
                        ForEach(memory.folders) { folder in
                            row(folder.label, detail: folder.path, action: "Reveal in Finder") {
                                appState.revealClaudeMemoryFolder(folder)
                            }
                        }
                    }
                    toggle("Auto-memory", memory.autoMemory, setting: "autoMemoryEnabled")
                    if memory.autoDream.shown || memory.autoDream.detail != nil {
                        toggle("Auto-dream", memory.autoDream, setting: "autoDreamEnabled")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text("Loading…").font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, detail: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12))
                Text(detail).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button(action, action: perform).controlSize(.small)
        }
        .padding(6)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
    }

    private func toggle(_ title: String, _ state: ClaudeMemoryDialog.Toggle, setting: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(title, isOn: Binding(get: { state.enabled },
                                        set: { appState.setClaudeMemorySetting(setting, enabled: $0) }))
                .disabled(!state.toggleable)
            if let detail = state.detail {
                Text(detail).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Slash commands

private struct ClaudeSkillsContent: View {
    @Environment(AppState.self) private var appState
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Filter commands…", text: $search).textFieldStyle(.roundedBorder)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    let shown = filtered
                    if appState.claudeSkills.isEmpty {
                        Text("No slash commands available.").font(.system(size: 12)).foregroundStyle(.secondary)
                    } else if shown.isEmpty {
                        Text("No matching commands.").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    ForEach(shown) { skill in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("/" + skill.displayName).font(.system(size: 12, design: .monospaced))
                                Text(skill.description).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2)
                                Text("\(skill.source) · \(skill.tokens) tokens" + (skill.lock.map { " · " + ClaudeSkill.lockReason($0) } ?? ""))
                                    .font(.system(size: 10)).foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Button(ClaudeSkill.stateLabel(skill.state)) { appState.cycleClaudeSkill(skill) }
                                .controlSize(.small)
                                .disabled(skill.lock != nil)
                                .help(ClaudeSkill.stateDetail(skill.state) + " — click for the next state")
                        }
                        .padding(6)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var filtered: [ClaudeSkill] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return appState.claudeSkills }
        return appState.claudeSkills.filter {
            $0.name.lowercased().contains(needle) || $0.description.lowercased().contains(needle)
        }
    }
}
