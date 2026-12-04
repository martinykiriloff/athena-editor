// ClaudeSessionManager.swift
// Athena — the extension's session manager, in the Claude panel.
// Swift 6, strict concurrency.

import SwiftUI

struct ClaudeSessionManager: View {
    @Environment(AppState.self) private var appState

    @State private var search = ""
    @State private var filter: ClaudeSessionStatus?
    @State private var collapsed: Set<UUID> = []
    /// The name prompt: for a new group (optionally from a session) or a rename.
    @State private var naming: Naming?
    @State private var name = ""

    private enum Naming: Identifiable {
        case newGroup(sessionId: String?)
        case rename(UUID)
        var id: String {
            switch self {
            case .newGroup(let session): return "new:\(session ?? "")"
            case .rename(let id): return "rename:\(id)"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: appState.sf(6)) {
                Text("SESSIONS")
                    .font(.system(size: appState.sf(10), weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button { filter = nil } label: { checkLabel("All", on: filter == nil) }
                    ForEach(ClaudeSessionStatus.allCases) { status in
                        Button { filter = status } label: { checkLabel(status.label, on: filter == status) }
                    }
                } label: {
                    Image(systemName: filter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Filter by status")
                Button { name = "New group"; naming = .newGroup(sessionId: nil) } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .buttonStyle(.plain)
                .help("New group")
                Button { appState.showClaudeWorktreeDialog() } label: {
                    Image(systemName: "arrow.triangle.branch")
                }
                .buttonStyle(.plain)
                .help("Create worktree")
                .accessibilityLabel("Create worktree")
                Button { appState.claudeSessionManagerOpen = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .help("Close session manager")
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, appState.sf(12))
            .padding(.vertical, appState.sf(6))

            HStack {
                TextField("Search sessions", text: $search).textFieldStyle(.roundedBorder)
                if !search.isEmpty {
                    Button("Clear search") { search = "" }.controlSize(.small)
                }
            }
            .padding(.horizontal, appState.sf(10))
            .padding(.bottom, appState.sf(6))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    let sessions = appState.claudeVisibleSessions(search: search, status: filter)
                    let library = appState.claudeSessionLibrary
                    ForEach(library.groups) { group in
                        let members = sessions.filter { group.sessionIds.contains($0.id) }
                        groupHeader(group, count: members.count)
                        if !collapsed.contains(group.id) {
                            ForEach(members) { row($0, in: group) }
                        }
                    }
                    let ungrouped = sessions.filter { library.group(of: $0.id) == nil }
                    if !library.groups.isEmpty && !ungrouped.isEmpty {
                        sectionLabel("Past conversations")
                    }
                    ForEach(ungrouped) { row($0, in: nil) }
                    if sessions.isEmpty {
                        Text(search.isEmpty && filter == nil ? "No past conversations" : "No matching sessions")
                            .font(.system(size: appState.sf(11.5)))
                            .foregroundStyle(.secondary)
                            .padding(appState.sf(12))
                    }
                }
            }
        }
        .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $name)
            Button("Save") { commitName() }
            Button("Cancel", role: .cancel) { naming = nil }
        }
    }

    // MARK: Rows

    private func row(_ session: ClaudeStoredSession, in group: ClaudeSessionLibrary.Group?) -> some View {
        let status = appState.claudeStatus(of: session)
        let isOpen = appState.claudeConversation(forSession: session.id) != nil
        return Button { appState.openClaudeStoredSession(session) } label: {
            HStack(spacing: appState.sf(7)) {
                Circle()
                    .fill(dot(status))
                    .frame(width: appState.sf(6), height: appState.sf(6))
                Text(session.displayTitle)
                    .font(.system(size: appState.sf(11.5), weight: status == .unread ? .semibold : .regular))
                    .foregroundStyle(status == .archived ? .secondary : .primary)
                    .lineLimit(1)
                Spacer(minLength: appState.sf(4))
                Text(session.modifiedAt.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
                    .font(.system(size: appState.sf(9.5)))
                    .foregroundStyle(.tertiary)
            }
            .padding(.leading, appState.sf(group == nil ? 12 : 22))
            .padding(.trailing, appState.sf(12))
            .padding(.vertical, appState.sf(4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(status.label) — \(isOpen ? "Switch to session" : "Resume session")")
        .contextMenu {
            Button(isOpen ? "Switch to session" : "Resume session") { appState.openClaudeStoredSession(session) }
            Divider()
            if status == .unread {
                Button("Mark as read") { appState.setClaudeSession(session.id, unread: false) }
            } else {
                Button("Mark as unread") { appState.setClaudeSession(session.id, unread: true) }
            }
            if status == .archived {
                Button("Unarchive session") { appState.setClaudeSession(session.id, archived: false) }
            } else {
                Button("Archive session") { appState.setClaudeSession(session.id, archived: true) }
            }
            Divider()
            Button("New group from session") { name = session.displayTitle; naming = .newGroup(sessionId: session.id) }
            let others = appState.claudeSessionLibrary.groups.filter { $0.id != group?.id }
            if !others.isEmpty {
                Menu("Add to group") {
                    ForEach(others) { target in
                        Button(target.name) { appState.editClaudeSessionLibrary { $0.add(session.id, to: target.id) } }
                    }
                }
            }
            if group != nil {
                Button("Remove from group") { appState.editClaudeSessionLibrary { $0.removeFromGroups(session.id) } }
            }
        }
        .accessibilityLabel("\(session.displayTitle), \(status.label)")
    }

    private func groupHeader(_ group: ClaudeSessionLibrary.Group, count: Int) -> some View {
        Button {
            if collapsed.contains(group.id) { collapsed.remove(group.id) } else { collapsed.insert(group.id) }
        } label: {
            HStack(spacing: appState.sf(5)) {
                Image(systemName: collapsed.contains(group.id) ? "chevron.right" : "chevron.down")
                    .font(.system(size: appState.sf(8), weight: .semibold))
                Text(group.name).font(.system(size: appState.sf(11), weight: .semibold))
                Text("\(count)").font(.system(size: appState.sf(10))).foregroundStyle(.tertiary)
                Spacer()
            }
            .padding(.horizontal, appState.sf(12))
            .padding(.vertical, appState.sf(5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Start new session in this group") {
                let conversation = appState.openClaudeConversationTab()
                appState.claudeSessionManagerOpen = false
                appState.claudePendingGroupForNewSession = (conversation.id, group.id)
            }
            Button("Rename group") { name = group.name; naming = .rename(group.id) }
            Button("Delete group", role: .destructive) { appState.editClaudeSessionLibrary { $0.deleteGroup(group.id) } }
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: appState.sf(9), weight: .semibold))
            .tracking(0.5)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, appState.sf(12))
            .padding(.top, appState.sf(8))
            .padding(.bottom, appState.sf(2))
    }

    private func checkLabel(_ text: String, on: Bool) -> some View {
        on ? Label(text, systemImage: "checkmark") : Label(text, systemImage: "")
    }

    private func dot(_ status: ClaudeSessionStatus) -> Color {
        switch status {
        case .running:    return .orange
        case .needsInput: return .blue
        case .unread:     return .orange.opacity(0.7)
        case .idle:       return .secondary.opacity(0.35)
        case .archived:   return .clear
        }
    }

    // MARK: Naming

    private var namingTitle: String {
        if case .rename = naming { return "Rename group" }
        return "New group"
    }

    private func commitName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { naming = nil }
        guard !trimmed.isEmpty, let naming else { return }
        switch naming {
        case .newGroup(let sessionId):
            appState.editClaudeSessionLibrary { $0.newGroup(named: trimmed, with: sessionId) }
        case .rename(let id):
            appState.editClaudeSessionLibrary { $0.renameGroup(id, to: trimmed) }
        }
    }
}
