// ClaudeComposerFooter.swift
// Athena — the composer's footer, as the extension draws it: Add, the
// command menu, context and prompt-cache gauges, the model pill, then the
// mode button and Send.
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - ClaudeComposerFooter

struct ClaudeComposerFooter: View {
    @Environment(AppState.self) private var appState

    /// There is something to send.
    let canSend: Bool
    /// Bump to open the model picker (the command menu's Switch model).
    let modelMenuRequest: Int
    let onCommandMenu: () -> Void
    let onAttachFile: () -> Void
    let onInsert: (String) -> Void
    let onSend: () -> Void

    var body: some View {
        HStack(spacing: appState.sf(2)) {
            ClaudeAddMenu(onAttachFile: onAttachFile, onInsert: onInsert)
            ClaudeFooterIconButton(icon: .slashCommand, help: "Show command menu (/)", action: onCommandMenu)
            ClaudeContextPie()
            ClaudeCacheIndicator()
            if !appState.claudeAgentTasks.isEmpty {
                ClaudeAgentPill()
            }
            ClaudeModelPill(openRequest: modelMenuRequest)
            Spacer(minLength: 0)
            ClaudeModeButton()
            ClaudeSendButton(canSend: canSend, onSend: onSend)
        }
        .padding(appState.sf(5))
        .overlay(alignment: .top) {
            Rectangle().fill(appState.claudeStyle.inputBorder).frame(height: 0.5)
        }
    }
}

// MARK: - ClaudeFooterIconButton

/// A 26pt square footer button holding a 26pt icon.
struct ClaudeFooterIconButton: View {
    @Environment(AppState.self) private var appState
    let icon: ClaudeIcon
    let help: String
    var isOn = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ClaudeIconView(icon: icon, size: appState.sf(26))
                .foregroundStyle(appState.claudeStyle.foreground)
                .background(isHovered || isOn ? appState.claudeStyle.hoverBackground : .clear,
                            in: RoundedRectangle(cornerRadius: appState.sf(5)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - ClaudeAddMenu

/// "+": upload files, add context with @, or browse the web.
private struct ClaudeAddMenu: View {
    @Environment(AppState.self) private var appState
    let onAttachFile: () -> Void
    let onInsert: (String) -> Void
    @State private var isOpen = false

    private struct Item: Identifiable {
        let id: String
        let label: String
        let help: String
        let icon: ClaudeIcon
        let action: () -> Void
    }

    private var items: [Item] {
        var items = [
            Item(id: "upload", label: "Upload from computer", help: "Attach files from your computer",
                 icon: .upload, action: onAttachFile),
            Item(id: "files", label: "Add context", help: "Add files or folders to the conversation",
                 icon: .addContext, action: { onInsert("@") }),
        ]
        if appState.claudeAuthStatus?.loggedIn == true && appState.claudeAuthMethodLabel == "Claude AI" {
            items.append(Item(id: "browser", label: "Browse the web", help: "Add browser tabs to the conversation",
                              icon: .browser, action: { onInsert("@browser ") }))
        }
        return items
    }

    var body: some View {
        ClaudeFooterIconButton(icon: .plus, help: "Add", isOn: isOpen) { isOpen.toggle() }
            .claudePopup(isPresented: $isOpen, width: appState.sf(180), alignsLeading: true) {
                menu.environment(appState)
            }
    }

    private var menu: some View {
        let style = appState.claudeStyle
        let shape = RoundedRectangle(cornerRadius: appState.sf(8))
        return VStack(spacing: 0) {
            ForEach(items) { item in
                ClaudeAddMenuRow(label: item.label, icon: item.icon) {
                    isOpen = false
                    item.action()
                }
                .help(item.help)
            }
        }
        .padding(appState.sf(4))
        .background(style.menuBackground, in: shape)
        .overlay(shape.strokeBorder(style.inputBorder, lineWidth: 1))
        .clipShape(shape)
    }
}

/// One row of the Add menu: icon and label, list-selection colours on hover.
private struct ClaudeAddMenuRow: View {
    @Environment(AppState.self) private var appState
    let label: String
    let icon: ClaudeIcon
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        let style = appState.claudeStyle
        Button(action: action) {
            HStack(spacing: appState.sf(8)) {
                ClaudeIconView(icon: icon, size: appState.sf(20))
                    .foregroundStyle(isHovered ? style.listActiveForeground : style.secondaryForeground)
                Text(label)
                    .font(.system(size: appState.sf(11.7)))
                    .foregroundStyle(isHovered ? style.listActiveForeground : style.foreground)
                Spacer(minLength: 0)
            }
            .padding(appState.sf(6))
            .background(isHovered ? style.listActiveBackground : .clear, in: RoundedRectangle(cornerRadius: appState.sf(4)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - ClaudeModelPill

/// The model's name, and its effort in grey, in a round pill; opens the
/// model picker.
private struct ClaudeModelPill: View {
    @Environment(AppState.self) private var appState
    let openRequest: Int
    @State private var isHovered = false

    var body: some View {
        ClaudePickerButton(
            header: "Model",
            options: appState.claudeModels.map {
                ClaudePickerOption(id: $0.id, title: $0.name, detail: $0.detail, icon: $0.icon)
            },
            selection: appState.claudeModel.id,
            opensUpward: true,
            help: "Switch model",
            openRequest: openRequest,
            customTrigger: { _ in AnyView(pill) }
        ) { id in
            appState.setClaudeModel(appState.claudeModels.first { $0.id == id } ?? .option(id: id))
        }
        .onHover { isHovered = $0 }
        .padding(.leading, appState.sf(6))
    }

    private var pill: some View {
        let style = appState.claudeStyle
        return HStack(spacing: appState.sf(4)) {
            Text(appState.claudeModelPillName)
                .foregroundStyle(style.foreground)
                .lineLimit(1)
                .truncationMode(.tail)
            if !appState.claudeEffortLevels.isEmpty, let level = appState.claudeEffortLevel {
                Text(ClaudeCommandMenu.effortName(level))
                    .foregroundStyle(style.secondaryForeground)
                    .lineLimit(1)
            }
        }
        .font(.system(size: appState.sf(ClaudeStyle.smallFontSize)))
        .padding(.horizontal, appState.sf(8))
        .frame(height: appState.sf(18))
        .background(isHovered ? style.pillHoverBackground : style.pillBackground, in: Capsule())
        .contentShape(Capsule())
    }
}

// MARK: - ClaudeSendButton

/// Send, in clay orange (or the mode's colour); Stop while Claude works and
/// there is nothing new to queue.
private struct ClaudeSendButton: View {
    @Environment(AppState.self) private var appState
    let canSend: Bool
    let onSend: () -> Void
    @State private var isHovered = false

    var body: some View {
        let style = appState.claudeStyle
        let mode = appState.claudePermissionMode
        let isStop = appState.claudeIsStreaming && !canSend
        let disabled = !appState.claudeIsStreaming && !canSend
        let background: Color = style.modeColor(mode) ?? ClaudeStyle.clayOrange
        let glyph: Color = switch mode {
        // `--app-tool-background`: the editor background, #1F1F1F / white.
        case .acceptEdits: style.menuBackground
        case .plan: style.buttonForeground
        case .bypassPermissions, .auto: style.onErrorForeground
        default: ClaudeStyle.ivory
        }
        Button {
            if isStop { appState.interruptClaude() } else { onSend() }
        } label: {
            ClaudeIconView(icon: isStop ? .stop : .send, size: appState.sf(isStop ? 16 : 20))
                .foregroundStyle(glyph)
                .frame(width: appState.sf(26), height: appState.sf(26))
                .background(background, in: RoundedRectangle(cornerRadius: appState.sf(5)))
                .brightness(isHovered && !disabled ? 0.05 : 0)
                .opacity(disabled ? 0.4 : 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .padding(.leading, appState.sf(2))
        .help(isStop ? "Stop" : "Send message")
        .accessibilityLabel(isStop ? "Stop" : "Send message")
    }
}
