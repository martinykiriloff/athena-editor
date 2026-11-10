// ActivityBarView.swift
// Athena — leftmost vertical icon strip (activity bar).
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - ActivityBarView

struct ActivityBarView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openSettings) private var openSettings

    // Ordered list of (panel, SF symbol name, tooltip) triples.
    private let panels: [(SidebarPanel, String, String)] = [
        (.files,    "folder.fill",             "Explorer (⇧⌘E)"),
        (.git,      "arrow.triangle.branch",   "Source Control (⇧⌘G)"),
        (.search,   "magnifyingglass",         "Search (⇧⌘F)"),
        (.database, "cylinder.split.1x2.fill", "Databases"),
        (.outline,  "list.bullet.indent",      "Outline"),
        (.sfcc,     "cloud.fill",              "SFCC Sandboxes"),
        (.npm,      "shippingbox.fill",        "NPM Scripts"),
        (.debug,    "ladybug.fill",            "Run and Debug"),
        (.testing,  "checkmark.diamond.fill",  "Testing"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            // ── Top: left-sidebar panel icons ─────────────────────────────
            ForEach(panels, id: \.0) { panel, symbol, help in
                ActivityBarButton(
                    systemImage: symbol,
                    help: help,
                    isActive: appState.activeSidebarPanel == panel && appState.showSidebar
                ) {
                    if appState.activeSidebarPanel == panel {
                        appState.showSidebar.toggle()
                    } else {
                        appState.activeSidebarPanel = panel
                        appState.showSidebar = true
                    }
                }
            }

            Spacer()

            // ── Bottom: Claude (right panel) ──────────────────────────────
            ActivityBarButton(
                systemImage: "sparkles",
                help: claudeHelp,
                isActive: appState.showClaudePanel,
                badge: claudeBadge
            ) {
                appState.showClaudePanel.toggle()
            }

            // ── Bottom: settings gear ─────────────────────────────────────
            ActivityBarButton(
                systemImage: "gearshape.fill",
                help: "Settings (⌘,)",
                isActive: false
            ) {
                openSettings()
            }
        }
        .padding(.vertical, appState.sf(4))
        .frame(width: appState.sf(48))
        .background(appState.frameBackground)
        .overlay(alignment: .trailing) {
            Divider()
        }
    }
}

// MARK: - Claude attention

extension ActivityBarView {
    /// VS Code's status dot on the Claude icon: blue while a permission
    /// prompt waits, orange when Claude finished out of sight.
    var claudeBadge: Color? {
        if !appState.claudePendingPermissions.isEmpty && !appState.showClaudePanel { return .blue }
        if appState.claudeFinishedWhileHidden { return .orange }
        return nil
    }

    var claudeHelp: String {
        switch claudeBadge {
        case .blue?:   return "Claude — waiting for your approval (⇧⌘A)"
        case .orange?: return "Claude — finished (⇧⌘A)"
        default:       return "Claude (⇧⌘A)"
        }
    }
}

// MARK: - ActivityBarButton

private struct ActivityBarButton: View {
    let systemImage: String
    let help: String
    let isActive: Bool
    var badge: Color? = nil
    let action: () -> Void
    @Environment(AppState.self) private var appState
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: appState.sf(18)))
                .foregroundStyle(isActive ? Color.primary : Color.secondary.opacity(isHovered ? 1 : 0.75))
                .frame(width: appState.sf(48), height: appState.sf(44))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if let badge {
                Circle()
                    .fill(badge)
                    .frame(width: appState.sf(8), height: appState.sf(8))
                    .padding(.top, appState.sf(9))
                    .padding(.trailing, appState.sf(11))
                    .accessibilityHidden(true)
            }
        }
        // VS Code-style edge marker: the active view is findable at a glance
        // without relying on icon tint alone.
        .overlay(alignment: .leading) {
            if isActive {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: appState.sf(2), height: appState.sf(24))
            }
        }
        .onHover { isHovered = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(isActive ? "Selected. Activate to collapse" : "Activate to show")
    }
}
