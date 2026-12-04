// ClaudeMCPDialog.swift
// Athena — the MCP servers dialog: each server's status and the extension's
// actions for it, and an Add server form.
// Swift 6, strict concurrency.

import SwiftUI

struct ClaudeMCPDialog: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var adding = false
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("MCP servers").font(.headline)
                Spacer()
                Button(adding ? "Back to list" : "Add server") { adding.toggle() }
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close dialog")
            }
            if let error = appState.claudeMCPError {
                HStack(alignment: .top) {
                    Text(error).font(.system(size: 11.5)).foregroundStyle(.red).textSelection(.enabled)
                    Spacer()
                    Button { appState.claudeMCPError = nil } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain)
                        .help("Dismiss error")
                }
            }
            if adding {
                ClaudeMCPAddForm { adding = false }
            } else {
                TextField("Search servers", text: $search).textFieldStyle(.roundedBorder)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            if appState.claudeMCPServers.isEmpty {
                                Text(appState.claudeMCPError == nil ? "Loading MCP servers…" : "No servers to show.")
                                    .font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            ForEach(filtered) { server in
                                ClaudeMCPServerRow(server: server, highlighted: server.name == appState.claudeMCPFocus)
                                    .id(server.name)
                            }
                        }
                    }
                    .onChange(of: appState.claudeMCPServers.count) { _, _ in
                        if let focus = appState.claudeMCPFocus { proxy.scrollTo(focus, anchor: .top) }
                    }
                }
                Text("Servers from your settings can be removed here; plugin and organization servers are managed where they come from.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(width: 520, height: 520)
    }

    private var filtered: [ClaudeMCPServer] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return appState.claudeMCPServers }
        return appState.claudeMCPServers.filter { $0.name.lowercased().contains(needle) }
    }
}

// MARK: - Row

private struct ClaudeMCPServerRow: View {
    @Environment(AppState.self) private var appState

    let server: ClaudeMCPServer
    let highlighted: Bool

    @State private var confirmingRemove = false
    @State private var callbackURL = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(server.statusGlyph).foregroundStyle(tint)
                Text(server.name).font(.system(size: 12.5, weight: .medium)).textSelection(.enabled)
                Spacer()
                Text(server.statusLabel).font(.system(size: 11)).foregroundStyle(tint)
            }
            HStack(spacing: 8) {
                if let scope = server.scope { Text("Scope: \(scope)") }
                if let transport = server.transport { Text(transport) }
                if server.toolCount > 0 { Text("\(server.toolCount) tools") }
            }
            .font(.system(size: 10.5)).foregroundStyle(.secondary)
            if let target = server.target {
                Text(target).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            if let error = server.error, server.status == "failed" {
                Text(error).font(.system(size: 10.5)).foregroundStyle(.red).textSelection(.enabled)
            }
            actions
            if appState.claudeMCPAwaitingAuth == server.name && server.status != "connected" {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Completing authentication in browser…").font(.system(size: 11))
                        Button("Check connection") { appState.reconnectClaudeMCPServer(server.name) }
                    }
                    Text("If the redirect page shows a connection error, paste the URL from your browser's address bar:")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    HStack {
                        TextField("http://localhost:…", text: $callbackURL).textFieldStyle(.roundedBorder)
                        Button("Submit") { appState.submitClaudeMCPCallback(server.name, url: callbackURL) }
                            .disabled(callbackURL.isEmpty)
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(8)
        .background(highlighted ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 6))
        .confirmationDialog("Remove \(server.name)?", isPresented: $confirmingRemove) {
            Button("Remove", role: .destructive) { appState.removeClaudeMCPServer(server) }
        } message: {
            Text("It's removed from your \(server.scope ?? "") settings.")
        }
    }

    @ViewBuilder
    private var actions: some View {
        if let busy = appState.claudeMCPBusy[server.name] {
            Text(busy).font(.system(size: 11)).foregroundStyle(.secondary)
        } else {
            HStack(spacing: 6) {
                switch server.status {
                case "connected":
                    if server.configType == "claudeai-proxy" {
                        Button("Check connection") { appState.reconnectClaudeMCPServer(server.name) }
                    }
                    Button("Disable") { appState.setClaudeMCPServer(server.name, enabled: false) }
                case "needs-auth":
                    if server.canAuthenticate {
                        Button("Authenticate") { appState.authenticateClaudeMCPServer(server) }.buttonStyle(.borderedProminent)
                    }
                    Button("Disable") { appState.setClaudeMCPServer(server.name, enabled: false) }
                case "failed":
                    if server.canAuthenticate {
                        Button("Authenticate") { appState.authenticateClaudeMCPServer(server) }.buttonStyle(.borderedProminent)
                    }
                    Button("Reconnect") { appState.reconnectClaudeMCPServer(server.name) }
                    Button("Disable") { appState.setClaudeMCPServer(server.name, enabled: false) }
                case "disabled":
                    Button("Enable") { appState.setClaudeMCPServer(server.name, enabled: true) }.buttonStyle(.borderedProminent)
                default:
                    EmptyView()
                }
                if server.canAuthenticate && server.configType != "claudeai-proxy" && server.status == "connected" {
                    Button("Clear authentication") { appState.clearClaudeMCPAuth(server.name) }
                }
                Spacer()
                if server.isRemovable {
                    Button("Remove", role: .destructive) { confirmingRemove = true }
                }
            }
            .controlSize(.small)
        }
    }

    private var tint: Color {
        switch server.status {
        case "connected":  return .green
        case "failed":     return .red
        case "needs-auth": return .orange
        default:           return .secondary
        }
    }
}

// MARK: - Add form

private struct ClaudeMCPAddForm: View {
    @Environment(AppState.self) private var appState

    let onDone: () -> Void

    @State private var draft = ClaudeMCPServerDraft()
    @State private var argumentsText = ""
    @State private var pairsText = ""
    @State private var adding = false
    @State private var problem: String?

    var body: some View {
        Form {
            TextField("Name", text: $draft.name)
            Picker("Transport", selection: $draft.transport) {
                Text("Local command (stdio) — runs a command on your machine").tag(ClaudeMCPServerDraft.Transport.stdio)
                Text("HTTP (remote) — connects to a server by URL").tag(ClaudeMCPServerDraft.Transport.http)
                Text("SSE (remote, legacy)").tag(ClaudeMCPServerDraft.Transport.sse)
            }
            TextField(draft.transport == .stdio ? "Command" : "URL", text: $draft.target)
            if draft.transport == .stdio {
                LabeledContent("Arguments (one per line)") { TextEditor(text: $argumentsText).frame(height: 44) }
                LabeledContent("Environment variables (KEY=value, one per line)") { TextEditor(text: $pairsText).frame(height: 44) }
            } else {
                LabeledContent("Headers (Header-Name: value, one per line)") { TextEditor(text: $pairsText).frame(height: 44) }
            }
            Picker("Scope", selection: $draft.scope) {
                Text("Local — private to you in this project").tag("local")
                Text("User — available in all your projects").tag("user")
                Text("Project — shared via .mcp.json").tag("project")
            }
            if let problem {
                Text(problem).font(.system(size: 11)).foregroundStyle(.red).textSelection(.enabled)
            }
            HStack {
                Spacer()
                Button(adding ? "Adding…" : "Add server") { add() }
                    .buttonStyle(.borderedProminent)
                    .disabled(adding)
            }
        }
        .formStyle(.grouped)
    }

    private func add() {
        draft.arguments = argumentsText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        draft.pairs = pairsText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        adding = true
        let draft = draft
        Task {
            problem = await appState.addClaudeMCPServer(draft)
            adding = false
            if problem == nil { onDone() }
        }
    }
}
