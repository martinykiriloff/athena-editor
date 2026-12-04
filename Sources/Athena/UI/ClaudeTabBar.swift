// ClaudeTabBar.swift
// Athena — the Claude panel's conversation tabs.
// Swift 6, strict concurrency.

import SwiftUI

/// One tab per open conversation: its name, what it's doing, and a close
/// button; right-click to rename or mark unread, as in the extension.
struct ClaudeTabBar: View {
    @Environment(AppState.self) private var appState

    @State private var renaming: ClaudeConversation?
    @State private var newTitle = ""

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: appState.sf(2)) {
                ForEach(appState.claudeConversations) { conversation in
                    tab(conversation)
                }
            }
            .padding(.horizontal, appState.sf(6))
            .padding(.vertical, appState.sf(3))
        }
        .overlay(alignment: .bottom) { Divider() }
        .alert("Rename Session Tab", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newTitle)
            Button("Rename") {
                if let renaming { appState.renameClaudeConversation(renaming.id, to: newTitle) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func tab(_ conversation: ClaudeConversation) -> some View {
        let isActive = conversation.id == appState.claudeActiveConversation.id
        return HStack(spacing: appState.sf(4)) {
            Circle()
                .fill(dotColor(conversation))
                .frame(width: appState.sf(6), height: appState.sf(6))
                .opacity(dotColor(conversation) == .clear ? 0 : 1)
            Text(conversation.title)
                .font(.system(size: appState.sf(10.5), weight: isActive ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: appState.sf(140), alignment: .leading)
            Button { appState.closeClaudeConversation(conversation.id) } label: {
                Image(systemName: "xmark").font(.system(size: appState.sf(8), weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Close")
        }
        .padding(.horizontal, appState.sf(7))
        .padding(.vertical, appState.sf(3))
        .background(isActive ? Color.primary.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: appState.sf(5)))
        .contentShape(Rectangle())
        .onTapGesture { appState.selectClaudeConversation(conversation.id) }
        .help(status(conversation))
        .contextMenu {
            Button("Rename Session Tab…") { newTitle = conversation.title; renaming = conversation }
            Button("Mark Session as Unread") { appState.markClaudeConversationUnread(conversation.id) }
            Divider()
            Button("Close") { appState.closeClaudeConversation(conversation.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(conversation.title), \(status(conversation))")
        .accessibilityAddTraits(isActive ? [.isSelected, .isButton] : .isButton)
    }

    /// Blue: waiting for you. Orange: working, or finished while you were
    /// elsewhere (unread).
    private func dotColor(_ conversation: ClaudeConversation) -> Color {
        if conversation.needsInput { return .blue }
        if conversation.claudeIsStreaming || conversation.hasUnseenCompletion { return .orange }
        return .clear
    }

    private func status(_ conversation: ClaudeConversation) -> String {
        if conversation.needsInput { return "Needs input" }
        if conversation.claudeIsStreaming { return "Running" }
        if conversation.hasUnseenCompletion { return "Unread" }
        return "Idle"
    }
}
