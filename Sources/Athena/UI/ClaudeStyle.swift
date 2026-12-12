// ClaudeStyle.swift
// Athena — the Claude Code extension's design tokens, derived from the theme.
// Swift 6, strict concurrency.

import SwiftUI
import AppKit

// MARK: - ClaudeStyle

/// The extension's webview styles itself from VS Code theme variables
/// (`--app-*` → `--vscode-*`, see its index.css). Athena has no VS Code theme,
/// so each token is derived from the panel background the same way VS Code's
/// Dark Modern / Light Modern themes relate to their sidebar background; the
/// fixed colours (Claude orange, timeline dots) are the extension's own.
struct ClaudeStyle {
    let isDark: Bool
    /// `--app-primary-background` (sideBar.background).
    let background: Color
    /// `--app-monospace-font-family`: VS Code's editor font, so Athena's.
    var monoFamily: String = "Menlo"

    // MARK: - Colours

    /// `--app-primary-foreground` — #CCCCCC on Dark Modern.
    var foreground: Color { isDark ? Color(hex: 0xCCCCCC) : Color(hex: 0x3B3B3B) }
    /// `--app-secondary-foreground` (descriptionForeground) — #9D9D9D.
    var secondaryForeground: Color { isDark ? Color(hex: 0x9D9D9D) : Color(hex: 0x6F6F6F) }
    /// `--app-input-background` — #313131 on #181818.
    var inputBackground: Color { isDark ? Color.white.opacity(0.105) : Color.white }
    /// `--app-input-border` (inlineChatInput.border → editorWidget.border) — #454545.
    var inputBorder: Color { isDark ? Color.white.opacity(0.18) : Color.black.opacity(0.17) }
    /// `--app-input-placeholder-foreground` — #989898.
    var placeholder: Color { isDark ? Color(hex: 0x989898) : Color(hex: 0x767676) }
    /// `--app-secondary-background` (editor.background) — #1F1F1F, the composer's frame.
    var secondaryBackground: Color { isDark ? Color.white.opacity(0.03) : Color.white }
    /// `--app-tool-background` — the IN/OUT box of a tool row.
    var toolBackground: Color { secondaryBackground }
    /// `--app-primary-border-color` (sideBarActivityBarTop.border) — #2B2B2B:
    /// the header rule and the timeline's line.
    var border: Color { isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.1) }
    /// textCodeBlock.background — #2B2B2B.
    var codeBlockBackground: Color { isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.035) }
    /// textPreformat.background — #3C3C3C.
    var inlineCodeBackground: Color { isDark ? Color.white.opacity(0.145) : Color.black.opacity(0.12) }
    /// textPreformat.foreground — #D0D0D0.
    var inlineCodeForeground: Color { isDark ? Color(hex: 0xD0D0D0) : Color(hex: 0x3B3B3B) }
    /// textLink.foreground — #4DAAFC / #005FB8.
    var link: Color { isDark ? Color(hex: 0x4DAAFC) : Color(hex: 0x005FB8) }
    /// Model pill: the foreground at 10%.
    var pillBackground: Color { foreground.opacity(0.1) }
    /// toolbar.hoverBackground — #5A5D5E50.
    var hoverBackground: Color { isDark ? Color(hex: 0x5A5D5E).opacity(0.31) : Color(hex: 0xB8B8B8).opacity(0.31) }

    /// `--app-error-foreground` (errorForeground) — #F85149 / #E51400.
    var errorForeground: Color { isDark ? Color(hex: 0xF85149) : Color(hex: 0xE51400) }
    /// `--app-on-error-foreground`: white on both themes' error red.
    var onErrorForeground: Color { .white }
    /// `--app-button-background`, also `--app-plan-mode-color` and focusBorder.
    var buttonBackground: Color { isDark ? Color(hex: 0x0078D4) : Color(hex: 0x005FB8) }
    /// `--app-button-foreground`.
    var buttonForeground: Color { .white }
    /// `--app-menu-background`, also `--app-input-secondary-background`.
    var menuBackground: Color { isDark ? Color(hex: 0x1F1F1F) : Color.white }
    /// `--app-menu-border`.
    var menuBorder: Color { isDark ? Color(hex: 0x454545) : Color(hex: 0xCECECE) }
    /// `--app-list-active-background` (VS Code's default selection colour).
    var listActiveBackground: Color { isDark ? Color(hex: 0x04395E) : Color(hex: 0x0060C0) }
    /// `--app-list-active-foreground`.
    var listActiveForeground: Color { .white }
    /// `--app-list-hover-background`.
    var listHoverBackground: Color { isDark ? Color(hex: 0x2A2D2E) : Color(hex: 0xE8E8E8) }
    /// `--app-pill-hover-background`.
    var pillHoverBackground: Color { foreground.opacity(0.18) }
    /// `--app-effort-fill-color` (inputOption.activeBorder).
    var effortFill: Color { isDark ? Color(hex: 0x2488DB) : Color(hex: 0x005FB8) }
    /// `--app-code-background`.
    var codeBackground: Color { isDark ? Color(hex: 0x2B2B2B) : Color(hex: 0x7F7F7F, opacity: 0.15) }

    /// `--app-input-active-border` (inputOption.activeBorder).
    var inputActiveBorder: Color { isDark ? Color(hex: 0x2488DB) : Color(hex: 0x005FB8) }

    /// `--app-transparent-inner-border`: the permission buttons' hairline.
    var transparentInnerBorder: Color { isDark ? Color.white.opacity(0.102) : Color.black.opacity(0.07) }

    /// The composer's focus ring and send button colour for a mode.
    func modeColor(_ mode: ClaudePermissionMode) -> Color? {
        switch mode {
        case .acceptEdits:             return foreground
        case .plan:                    return buttonBackground
        case .bypassPermissions, .auto: return errorForeground
        case .normal, .dontAsk:        return nil
        }
    }

    // MARK: - Fonts

    /// The monospaced font at `size`, falling back to the system's.
    func monoNSFont(_ size: CGFloat, bold: Bool = false) -> NSFont {
        Self.monoNSFont(family: monoFamily, size: size, bold: bold)
    }

    func mono(_ size: CGFloat) -> Font { Font(monoNSFont(size)) }

    static func monoNSFont(family: String, size: CGFloat, bold: Bool = false) -> NSFont {
        NSFontManager.shared.font(withFamily: family, traits: bold ? .boldFontMask : [], weight: 5, size: size)
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
    }

    /// `--app-claude-orange`.
    static let claudeOrange = Color(hex: 0xD97757)
    /// `--app-claude-clay-button-orange`: the send button.
    static let clayOrange = Color(hex: 0xC6613F)
    /// `--app-claude-ivory`: the send arrow.
    static let ivory = Color(hex: 0xFAF9F5)
    /// Timeline dots.
    static let dotSuccess = Color(hex: 0x74C991)
    static let dotFailure = Color(hex: 0xC74E39)
    static let dotWarning = Color(hex: 0xE1C08D)

    // MARK: - Metrics (CSS px; scaled with `AppState.sf`)

    /// `--vscode-chat-font-size`.
    static let fontSize: CGFloat = 13
    /// 0.85em — tool details, footer buttons, timestamps.
    static let smallFontSize: CGFloat = 11.05
    /// 0.9em — inline and block code.
    static let codeFontSize: CGFloat = 11.7
    /// 1.5 line height of the chat container.
    static let lineSpacing: CGFloat = 6.5
    /// `.messagesContainer` side padding.
    static let sidePadding: CGFloat = 20
    /// `.timelineMessage` left padding: the dot column.
    static let railInset: CGFloat = 30
}

extension Color {
    /// 0xRRGGBB.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

extension AppState {
    /// The Claude panel's tokens for the current theme.
    var claudeStyle: ClaudeStyle {
        ClaudeStyle(isDark: currentTheme.isDark, background: panelBackground, monoFamily: editorFontFamily)
    }
}
