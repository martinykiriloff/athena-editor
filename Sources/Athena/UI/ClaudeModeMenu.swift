// ClaudeModeMenu.swift
// Athena — the composer's permission-mode button and its Modes menu, with
// the effort slider, as the extension draws them.
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - Icons

extension ClaudePermissionMode {
    /// The footer button's small icon.
    var footerIcon: ClaudeIcon {
        switch self {
        case .normal, .dontAsk:  return .modeManual
        case .acceptEdits:       return .modeAcceptEdits
        case .plan:              return .modePlan
        case .auto:              return .modeAuto
        case .bypassPermissions: return .modeBypass
        }
    }

    /// The Modes menu's icon.
    var menuIcon: ClaudeIcon {
        switch self {
        case .normal, .dontAsk:  return .menuManual
        case .acceptEdits:       return .menuAcceptEdits
        case .plan:              return .menuPlan
        case .auto:              return .menuAuto
        case .bypassPermissions: return .menuBypass
        }
    }
}

// MARK: - ClaudeModeButton

/// The footer's mode button: the mode's icon and name; opens the menu.
struct ClaudeModeButton: View {
    @Environment(AppState.self) private var appState
    @State private var isOpen = false
    @State private var isHovered = false

    var body: some View {
        let mode = appState.claudePermissionMode
        let style = appState.claudeStyle
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 0) {
                ClaudeIconView(icon: mode.footerIcon, size: appState.sf(26))
                Text(mode.title)
                    .font(.system(size: appState.sf(ClaudeStyle.smallFontSize)))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(style.foreground)
            .padding(.trailing, appState.sf(8))
            .frame(height: appState.sf(26))
            .background(isHovered ? style.hoverBackground : .clear, in: RoundedRectangle(cornerRadius: appState.sf(5)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("\(mode.detail). Click to change, or press Shift+Tab to cycle.")
        .claudePopup(isPresented: $isOpen, width: appState.sf(300)) {
            ClaudeModeMenu { isOpen = false }
                .environment(appState)
        }
    }
}

// MARK: - ClaudeModeMenu

/// "Modes": each mode with its description, a check on the current one,
/// then Effort when the model takes it.
struct ClaudeModeMenu: View {
    @Environment(AppState.self) private var appState
    let close: () -> Void
    @State private var hovered: ClaudePermissionMode?
    @State private var effortHovered = false

    private var modes: [ClaudePermissionMode] {
        let current = appState.claudePermissionMode
        let available = appState.claudeAvailablePermissionModes
        return available.contains(current) ? available : [current] + available
    }

    var body: some View {
        let style = appState.claudeStyle
        let shape = RoundedRectangle(cornerRadius: appState.sf(8))
        VStack(alignment: .leading, spacing: appState.sf(2)) {
            header
            ForEach(modes) { mode in row(mode) }
            let levels = appState.claudeEffortLevels
            if !levels.isEmpty {
                Rectangle().fill(style.inputBorder).frame(height: 1)
                    .padding(.vertical, appState.sf(4))
                effortRow(levels)
            }
        }
        .padding(.top, appState.sf(6))
        .padding(.bottom, appState.sf(4))
        .background(style.menuBackground, in: shape)
        .overlay(shape.strokeBorder(style.inputBorder, lineWidth: 1))
        .clipShape(shape)
        .onKeyPress(.escape) { close(); return .handled }
    }

    private var header: some View {
        let style = appState.claudeStyle
        return HStack {
            Text("Modes")
                .font(.system(size: appState.sf(ClaudeStyle.smallFontSize)))
                .foregroundStyle(style.secondaryForeground)
            Spacer(minLength: appState.sf(8))
            HStack(spacing: 0) {
                key("⇧")
                Text(" + ")
                key("tab")
                Text(" to switch")
            }
            .font(.system(size: appState.sf(9.75)))
            .foregroundStyle(style.secondaryForeground)
            .opacity(0.7)
        }
        .padding(.horizontal, appState.sf(12))
        .padding(.vertical, appState.sf(4))
    }

    private func key(_ text: String) -> some View {
        let style = appState.claudeStyle
        return Text(text)
            .padding(.horizontal, appState.sf(4))
            .padding(.vertical, appState.sf(1))
            .background(style.codeBackground, in: RoundedRectangle(cornerRadius: appState.sf(3)))
            .overlay(RoundedRectangle(cornerRadius: appState.sf(3)).strokeBorder(style.inputBorder, lineWidth: 1))
    }

    private func row(_ mode: ClaudePermissionMode) -> some View {
        let style = appState.claudeStyle
        let selected = mode == appState.claudePermissionMode
        let active = style.listActiveForeground
        return Button {
            appState.setClaudePermissionMode(mode)
            close()
        } label: {
            HStack(spacing: appState.sf(10)) {
                ClaudeIconView(icon: mode.menuIcon, size: appState.sf(20))
                    .foregroundStyle(selected ? active : style.secondaryForeground)
                VStack(alignment: .leading, spacing: appState.sf(2)) {
                    Text(mode.title)
                        .font(.system(size: appState.sf(11.7)))
                        .foregroundStyle(selected ? active : style.foreground)
                    Text(mode.detail)
                        .font(.system(size: appState.sf(9.945)))
                        .foregroundStyle(selected ? active : style.secondaryForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // The column stays when empty, so every description wraps alike.
                Color.clear
                    .frame(width: appState.sf(16), height: appState.sf(16))
                    .overlay {
                        if selected {
                            ClaudeIconView(icon: .check, size: appState.sf(16)).foregroundStyle(active)
                        }
                    }
            }
            .padding(.horizontal, appState.sf(8))
            .padding(.vertical, appState.sf(4))
            .background(selected ? style.listActiveBackground : hovered == mode ? style.listHoverBackground : .clear,
                        in: RoundedRectangle(cornerRadius: appState.sf(4)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? mode : (hovered == mode ? nil : hovered) }
        .padding(.horizontal, appState.sf(4))
    }

    /// "Effort (High)" and the slider; a click on the row moves to the next
    /// level.
    private func effortRow(_ levels: [String]) -> some View {
        let style = appState.claudeStyle
        let level = appState.claudeEffortLevel
        return Button {
            let index = level.flatMap { levels.firstIndex(of: $0) } ?? -1
            appState.setClaudeEffort(levels[(index + 1) % levels.count])
        } label: {
            HStack(spacing: appState.sf(12)) {
                HStack(spacing: appState.sf(10)) {
                    ClaudeIconView(icon: .effort, size: appState.sf(20))
                        .foregroundStyle(style.secondaryForeground)
                    HStack(spacing: appState.sf(4)) {
                        Text("Effort").foregroundStyle(style.foreground)
                        Text("(\(ClaudeCommandMenu.effortName(level)))").foregroundStyle(style.secondaryForeground)
                    }
                }
                .font(.system(size: appState.sf(11.7)))
                Spacer(minLength: 0)
                ClaudeEffortSlider(level: level, levels: levels) { appState.setClaudeEffort($0) }
            }
            .padding(.horizontal, appState.sf(8))
            .padding(.vertical, appState.sf(4))
            .background(effortHovered ? style.listHoverBackground : .clear, in: RoundedRectangle(cornerRadius: appState.sf(4)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { effortHovered = $0 }
        .help("Click to cycle effort level")
        .padding(.horizontal, appState.sf(4))
    }
}

// MARK: - ClaudeEffortSlider

/// The extension's effort toggle: a 76×18 track with a notch per level, a
/// fill up to the thumb; click or drag to set the level.
struct ClaudeEffortSlider: View {
    @Environment(AppState.self) private var appState
    let level: String?
    let levels: [String]
    let onSelect: (String) -> Void

    var body: some View {
        let style = appState.claudeStyle
        let width = appState.sf(76), height = appState.sf(18)
        let thumb = appState.sf(14), inset = appState.sf(2)
        let count = levels.count
        let index = max(0, level.flatMap { levels.firstIndex(of: $0) } ?? 0)
        let share = count > 1 ? CGFloat(index) / CGFloat(count - 1) : 0
        let travel = width - thumb - 2 * inset
        ZStack(alignment: .leading) {
            Capsule().fill(style.inputBorder)
            Capsule().fill(style.effortFill)
                .frame(width: inset + share * travel + thumb + inset)
            ForEach(0..<count, id: \.self) { notch in
                let x = inset + (count > 1 ? CGFloat(notch) / CGFloat(count - 1) : 0) * travel + thumb / 2
                Circle().fill(style.secondaryForeground.opacity(0.4))
                    .frame(width: appState.sf(4), height: appState.sf(4))
                    .position(x: x, y: height / 2)
            }
            Circle().fill(style.foreground)
                .frame(width: thumb, height: thumb)
                .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                .offset(x: inset + share * travel)
        }
        .frame(width: width, height: height)
        .clipShape(Capsule())
        .animation(.easeOut(duration: 0.15), value: index)
        .contentShape(Capsule())
        .gesture(
            DragGesture(minimumDistance: 0).onChanged { drag in
                guard count > 1 else { return }
                let x = max(0, min(1, drag.location.x / width))
                let picked = levels[Int((x * CGFloat(count - 1)).rounded())]
                if picked != level { onSelect(picked) }
            }
        )
        .help("Click or drag to set effort level")
        .accessibilityElement()
        .accessibilityLabel("Effort")
        .accessibilityValue(ClaudeCommandMenu.effortName(level))
        .accessibilityAdjustableAction { direction in
            let next = direction == .increment ? min(index + 1, count - 1) : max(index - 1, 0)
            if levels.indices.contains(next) { onSelect(levels[next]) }
        }
    }
}
