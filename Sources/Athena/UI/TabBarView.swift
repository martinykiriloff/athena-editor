// TabBarView.swift
// Athena — horizontal scrollable tab bar above the editor.
// Swift 6, strict concurrency.

import AppKit
import SwiftUI

// MARK: - TabBarView

struct TabBarView: View {
    /// Which editor group this bar controls (plan.md item 22) — defaults to
    /// `.primary` so every pre-existing call site (single-pane) is
    /// unaffected; the secondary pane's own `EditorPaneView` instantiates a
    /// second `TabBarView(side: .secondary)`.
    var side: EditorGroupSide = .primary
    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(spacing: 0) {
            // Scrollable tab list
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(appState.tabs(in: side)) { tab in
                        TabItemView(tab: tab, side: side)
                        Divider()
                            .frame(height: appState.sf(16))
                    }
                }
            }

            Divider()
                .frame(height: appState.sf(16))

            // Add-tab button
            Button {
                appState.openNewTab(in: side)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: appState.sf(12), weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: appState.sf(32), height: tabBarHeight)
            }
            .buttonStyle(.plain)
            .help("New Tab")
            .accessibilityLabel("New Tab")
        }
        .frame(height: tabBarHeight)
        .background(appState.panelBackground)
    }

    private var tabBarHeight: CGFloat { appState.sf(36) }
}

// MARK: - TabItemView

private struct TabItemView: View {
    let tab: TabModel
    let side: EditorGroupSide

    @Environment(AppState.self) private var appState
    @State private var isHovering: Bool = false

    private var isActive: Bool {
        appState.activeTabId(in: side) == tab.id
    }

    var body: some View {
        HStack(spacing: appState.sf(6)) {
            // Language icon
            languageIcon
                .font(.system(size: appState.sf(12)))
                .frame(width: appState.sf(14))

            // Title — an unsaved file is coloured, the way JetBrains marks a
            // modified tab, so the state reads from the title itself rather
            // than from a small grey dot at the far edge.
            Text(tab.title)
                .font(.system(size: appState.sf(12)))
                .italic(tab.isPreview)
                .foregroundColor(TabAppearance.titleColor(isDirty: tab.isDirty, isActive: isActive))
                .lineLimit(1)

            // Dirty indicator / close button
            ZStack {
                if TabAppearance.showsDirtyDot(isDirty: tab.isDirty, isHovering: isHovering) {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: appState.sf(7), height: appState.sf(7))
                }

                if TabAppearance.showsCloseButton(isDirty: tab.isDirty, isHovering: isHovering, isActive: isActive) {
                    Button {
                        appState.closeTab(tab.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: appState.sf(10), weight: .medium))
                            .foregroundColor(.secondary)
                            .frame(width: appState.sf(14), height: appState.sf(14))
                            .background(
                                Circle()
                                    .fill(Color.primary.opacity(isHovering ? 0.1 : 0))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close \(tab.title)")
                }
            }
            .frame(width: appState.sf(14), height: appState.sf(14))
        }
        .padding(.horizontal, appState.sf(10))
        .frame(minWidth: appState.sf(100), maxWidth: appState.sf(200), alignment: .leading)
        .frame(height: appState.sf(36))
        .background(tabBackground)
        .overlay(alignment: .bottom) {
            if isActive {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(height: 2)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture { appState.activateTab(tab.id) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tab.title + (tab.isDirty ? ", unsaved changes" : ""))
        .accessibilityValue(isActive ? "Selected" : "")
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Activate to switch to this tab")
        .accessibilityAction { appState.activateTab(tab.id) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { appState.pinTab(tab.id) })
        .overlay { MiddleClickDetector { appState.closeTab(tab.id) } }
        .contextMenu {
            Button("Close") { appState.closeTab(tab.id) }
            if tab.isPreview {
                Button("Keep Open") { appState.pinTab(tab.id) }
            }
            Button("Close Others") {
                for t in appState.tabs(in: side) where t.id != tab.id {
                    appState.closeTab(t.id)
                }
            }
            Button("Close All") {
                let ids = appState.tabs(in: side).map { $0.id }
                for id in ids { appState.closeTab(id) }
            }
        }
    }

    @ViewBuilder
    private var tabBackground: some View {
        if isActive {
            Color(nsColor: .selectedControlColor)
        } else if isHovering {
            Color.primary.opacity(0.05)
        } else {
            Color.clear
        }
    }

    private var languageIcon: some View {
        let lang = tab.fileURL.map { Language.detect(from: $0) } ?? .plaintext
        return MaterialFileIcon(
            url: tab.fileURL, size: appState.sf(14),
            fallbackSystemName: languageIconName(for: lang),
            fallbackColor: languageIconColor(for: lang)
        )
    }

    private func languageIconName(for language: Language) -> String {
        switch language {
        case .markdown:  return "doc.richtext.fill"
        case .isml:      return "curlybraces.square.fill"
        case .ds:        return "doc.text.fill"
        case .image:     return "photo.fill"
        case .plaintext: return "doc.text"
        default:         return "doc.text.fill"
        }
    }

    private func languageIconColor(for language: Language) -> Color {
        switch language {
        case .swift:      return .orange
        case .typescript: return .blue
        case .javascript: return .yellow
        case .python:     return .green
        case .rust:       return Color(red: 0.9, green: 0.4, blue: 0.2)
        case .go:         return .cyan
        case .json:       return .gray
        case .css:        return .purple
        case .html:       return .orange
        case .isml:       return Color(red: 0.0, green: 0.68, blue: 0.94)   // SFCC teal
        case .ds:         return Color(red: 0.0, green: 0.68, blue: 0.94)
        case .markdown:   return .white
        case .image:      return .pink
        case .plaintext:  return .secondary
        case .yaml, .toml, .env:   return .gray
        case .sql:                 return .teal
        case .shell, .dockerfile:  return .mint
        case .php, .graphql:       return .indigo
        case .java, .kotlin, .ruby: return .red
        case .c, .cpp:             return .blue
        case .vue:                 return .green
        case .svelte:              return .orange
        case .astro:               return .orange
        case .prisma:              return .indigo
        }
    }
}

// MARK: - Middle-click support

// Transparent overlay that intercepts button-2 (scroll-wheel click) events and
// closes the tab. hitTest returns nil for every other event so left-click,
// hover, and context-menu handling fall through to the SwiftUI content below.
private struct MiddleClickDetector: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> MiddleClickNSView {
        MiddleClickNSView(action: action)
    }

    func updateNSView(_ nsView: MiddleClickNSView, context: Context) {
        nsView.action = action
    }
}

final class MiddleClickNSView: NSView {
    var action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError() }

    // Accept hit only for middle-click; everything else falls through to SwiftUI.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let event = NSApp.currentEvent,
           event.type == .otherMouseDown,
           event.buttonNumber == 2,
           bounds.contains(point) {
            return self
        }
        return nil
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2 else { super.otherMouseDown(with: event); return }
        action()
    }
}


// MARK: - TabAppearance

/// How one tab presents saved/unsaved state. Extracted so the rules are
/// checkable without driving SwiftUI.
enum TabAppearance {
    /// A modified file is coloured; otherwise the active tab is emphasised
    /// and the rest recede.
    static func titleColor(isDirty: Bool, isActive: Bool) -> Color {
        if isDirty { return .accentColor }
        return isActive ? .primary : .secondary
    }

    /// The dot marks unsaved work whenever the close button isn't taking
    /// its place.
    static func showsDirtyDot(isDirty: Bool, isHovering: Bool) -> Bool {
        isDirty && !isHovering
    }

    /// The close button appears on hover, and on the active tab — but not
    /// over a dirty tab's dot, which used to draw both on top of each other
    /// and hide the unsaved marker exactly where it mattered most.
    static func showsCloseButton(isDirty: Bool, isHovering: Bool, isActive: Bool) -> Bool {
        if isHovering { return true }
        return isActive && !isDirty
    }
}
