// ClaudeHeaderViews.swift
// Athena — the Claude panel's header: session title and icon buttons.
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - ClaudeSessionTitle

/// The session's title ("Untitled" until it has one). As in the extension,
/// a click turns it into a field: Return renames the session, Escape or
/// leaving the field keeps the old name. A pencil shows on hover.
struct ClaudeSessionTitle: View {
    @Environment(AppState.self) private var appState
    @State private var isEditing = false
    @State private var draft = ""
    @State private var isHovered = false
    @FocusState private var fieldFocused: Bool

    private var conversation: ClaudeConversation { appState.claudeActiveConversation }
    private var style: ClaudeStyle { appState.claudeStyle }

    var body: some View {
        Group {
            if isEditing {
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: appState.sf(ClaudeStyle.fontSize), weight: .medium))
                    .foregroundStyle(style.foreground)
                    .focused($fieldFocused)
                    .onSubmit { commit() }
                    .onExitCommand { isEditing = false }
                    .onChange(of: fieldFocused) { _, focused in if !focused { isEditing = false } }
                    .padding(appState.sf(6))
                    .frame(height: appState.sf(28))
                    .background(style.inputBackground, in: RoundedRectangle(cornerRadius: appState.sf(6)))
            } else {
                Button {
                    draft = conversation.title
                    isEditing = true
                    fieldFocused = true
                } label: {
                    HStack(spacing: appState.sf(6)) {
                        Text(conversation.title)
                            .font(.system(size: appState.sf(ClaudeStyle.fontSize), weight: .medium))
                            .foregroundStyle(style.foreground)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        ClaudeIconView(icon: .editHint, size: appState.sf(16))
                            .foregroundStyle(style.secondaryForeground)
                            .opacity(isHovered ? 1 : 0)
                    }
                    .padding(appState.sf(6))
                    .frame(height: appState.sf(28))
                    .background(isHovered ? style.hoverBackground : .clear, in: RoundedRectangle(cornerRadius: appState.sf(6)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Not renamable before the session exists — but drawn at
                // full strength, as the extension does.
                .allowsHitTesting(conversation.claudeLastSessionId != nil)
                .onHover { isHovered = $0 && conversation.claudeLastSessionId != nil }
                .help(conversation.title)
            }
        }
        .layoutPriority(1)
    }

    private func commit() {
        appState.renameClaudeConversation(conversation.id, to: draft)
        isEditing = false
    }
}

// MARK: - ClaudeHeaderButton

/// The extension's 28×28 icon button: a 20pt icon in the secondary colour,
/// a rounded hover fill.
struct ClaudeHeaderButton: View {
    @Environment(AppState.self) private var appState
    let icon: ClaudeIcon
    let help: String
    var isOn = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ClaudeIconView(icon: icon, size: appState.sf(20))
                .foregroundStyle(isOn ? appState.claudeStyle.foreground : appState.claudeStyle.secondaryForeground)
                .frame(width: appState.sf(28), height: appState.sf(28))
                .background(isHovered || isOn ? appState.claudeStyle.hoverBackground : .clear,
                            in: RoundedRectangle(cornerRadius: appState.sf(4)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - ClaudeLearnButton

/// The extension's 16pt "Learn Claude Code" button while onboarding is on:
/// in an empty conversation it brings the closed checklist back; otherwise
/// the checklist opens beside it.
struct ClaudeLearnButton: View {
    @Environment(AppState.self) private var appState
    let onSuggestion: (String) -> Void
    @State private var isOpen = false
    @State private var isHovered = false

    var body: some View {
        Button {
            if appState.claudeTimeline.isEmpty && appState.claudeOnboardingCardClosed {
                appState.claudeOnboardingCardClosed = false
            } else if !appState.claudeTimeline.isEmpty {
                isOpen.toggle()
            }
        } label: {
            ClaudeIconView(icon: .learn, size: appState.sf(16))
                .foregroundStyle(appState.claudeStyle.secondaryForeground)
                .frame(width: appState.sf(28), height: appState.sf(28))
                .background(isHovered || isOpen ? appState.claudeStyle.hoverBackground : .clear,
                            in: RoundedRectangle(cornerRadius: appState.sf(4)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Learn Claude Code")
        .accessibilityLabel("Learn Claude Code")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            ClaudeOnboardingView(onSuggestion: { onSuggestion($0); isOpen = false }) { isOpen = false }
                .environment(appState)
                .frame(width: appState.sf(340))
        }
    }
}

// MARK: - Agents button

/// Opens the background agents list; the badge counts agents waiting on
/// you or ready to review.
struct BackgroundAgentsButton: View {
    @Environment(AppState.self) private var appState

    private var attention: Int {
        appState.backgroundAgents.filter {
            let status = appState.backgroundAgentStatus($0)
            return status == .needsInput || status == .ready
        }.count
    }

    var body: some View {
        Button {
            appState.showBackgroundAgents()
        } label: {
            Image(systemName: "person.2.wave.2")
                .font(.system(size: appState.sf(10), weight: .semibold))
                .frame(width: appState.sf(22), height: appState.sf(20))
                .overlay(alignment: .topTrailing) {
                    if attention > 0 {
                        Text("\(attention)")
                            .font(.system(size: appState.sf(8), weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, appState.sf(3))
                            .background(Capsule().fill(Color.orange))
                            .offset(x: appState.sf(2), y: appState.sf(-1))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Background agents: tasks Claude works on in their own worktrees")
        .accessibilityLabel("Background agents")
        .accessibilityValue(attention > 0 ? "\(attention) need attention" : "")
        .contextMenu {
            Button("New Background Agent…") { appState.showBackgroundAgentDialog() }
            Button("Show Background Agents") { appState.showBackgroundAgents() }
        }
    }
}
