// ClaudeEmptyState.swift
// Athena — an empty conversation, as the extension draws it: the Claude Code
// wordmark, then the mascot and a line of help (or "Learn Claude Code").
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - ClaudeEmptyState

struct ClaudeEmptyState: View {
    @Environment(AppState.self) private var appState
    /// Puts an onboarding suggestion in the composer.
    let onSuggestion: (String) -> Void

    /// Picked once per empty conversation, as the extension does on mount.
    @State private var tipIndex = Int.random(in: 0..<ClaudeEmptyState.tips.count)

    private var style: ClaudeStyle { appState.claudeStyle }

    var body: some View {
        VStack(spacing: appState.sf(8)) {
            logo
                .padding(.top, appState.sf(16))
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                if appState.claudeOnboardingVisible && !appState.claudeOnboardingCardClosed {
                    ClaudeOnboardingView(onSuggestion: onSuggestion) {
                        appState.claudeOnboardingCardClosed = true
                    }
                } else {
                    VStack(spacing: appState.sf(24)) {
                        ClaudeIconView(icon: .clawd, size: appState.sf(45), width: appState.sf(46))
                        tip
                            .font(.system(size: appState.sf(ClaudeStyle.fontSize)))
                            .foregroundStyle(style.secondaryForeground)
                            .multilineTextAlignment(.center)
                            .lineSpacing(appState.sf(13 * 0.6))
                            .frame(maxWidth: appState.sf(280))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, appState.sf(-6.5))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, appState.sf(13))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The wordmark: the clay-orange mark and "Claude Code" in the text colour.
    private var logo: some View {
        ZStack {
            ClaudeIconView(icon: .logoMark, size: appState.sf(17), width: appState.sf(120))
            ClaudeIconView(icon: .logoText, size: appState.sf(17), width: appState.sf(120))
                .foregroundStyle(style.foreground)
        }
        .frame(height: appState.sf(22))
        .accessibilityLabel("Claude Code")
    }

    @ViewBuilder
    private var tip: some View {
        let tip = appState.claudeFirstRunBypassed
            ? Self.tips[tipIndex]
            : Tip(template: "What to do first? Ask about this codebase or we can start writing code.")
        if tip.hasKeys {
            // Words and key caps flow as one centred paragraph.
            ClaudeCenteredFlow(spacing: appState.sf(4), lineSpacing: appState.sf(4)) {
                ForEach(Array(tip.tokens.enumerated()), id: \.offset) { _, token in
                    switch token {
                    case .word(let word): Text(word)
                    case .keys(let keys):
                        HStack(spacing: appState.sf(6)) { ForEach(keys, id: \.self) { KeyCap(key: $0) } }
                    }
                }
            }
        } else {
            Text(tip.template)
        }
    }

    // MARK: - Tips

    /// The extension's tips after the first prompt, in its words.
    struct Tip {
        /// Text with `{Key}` for a key cap; adjacent caps form one shortcut.
        let template: String

        enum Token { case word(String), keys([String]) }

        var hasKeys: Bool { template.contains("{") }

        /// Words, and runs of key caps.
        var tokens: [Token] {
            var tokens: [Token] = []
            for part in template.split(separator: " ") {
                if part.hasPrefix("{") {
                    let keys = part.split(separator: "}").map { String($0.drop(while: { $0 == "{" })) }
                    tokens.append(.keys(keys))
                } else {
                    tokens.append(.word(String(part)))
                }
            }
            return tokens
        }
    }

    static let tips: [Tip] = [
        Tip(template: "// TODO: Everything. Let’s start."),
        Tip(template: "Ready to code?\nLet's write something worth deploying."),
        Tip(template: "Type /model to pick the right tool for the job."),
        Tip(template: "Make a CLAUDE.md file for instructions Claude will read every single time."),
        Tip(template: "Tired of repeating yourself? Tell Claude to remember what you’ve told it using CLAUDE.md."),
        Tip(template: "Press {Shift}{Tab} to switch modes"),
        Tip(template: "Highlight any text and press {Option}{K} to chat about it"),
        Tip(template: "Use Claude Code in the terminal to configure MCP servers. They’ll work here, too!"),
        Tip(template: "Use planning mode to talk through big changes before a commit. Press {Shift}{Tab} to cycle between modes."),
        Tip(template: "Type /model to pick the right tool for the job."),
        Tip(template: "You’ve come to the absolutely right place!"),
    ]
}

// MARK: - KeyCap

/// The extension's `key`: 11pt medium text, a 1pt border with a 2pt bottom.
private struct KeyCap: View {
    @Environment(AppState.self) private var appState
    let key: String

    var body: some View {
        Text(key)
            .font(.system(size: appState.sf(ClaudeStyle.fontSize - 2), weight: .medium))
            .foregroundStyle(appState.claudeStyle.secondaryForeground)
            .padding(.horizontal, appState.sf(4))
            .frame(minWidth: appState.sf(16), minHeight: appState.sf(16))
            .overlay(alignment: .bottom) {
                RoundedRectangle(cornerRadius: appState.sf(2))
                    .strokeBorder(appState.claudeStyle.secondaryForeground, lineWidth: 1)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(appState.claudeStyle.secondaryForeground).frame(height: 1)
                    }
                    .padding(.top, 1)
            }
    }
}

// MARK: - ClaudeCenteredFlow

/// Lays its children out left to right, wrapping, each line centred.
struct ClaudeCenteredFlow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(for: subviews, width: proposal.width ?? .infinity)
        let width = lines.map(\.width).max() ?? 0
        let height = lines.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, lines.count - 1))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(for: subviews, width: bounds.width) {
            var x = bounds.minX + (bounds.width - line.width) / 2
            for index in line.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func lines(for subviews: Subviews, width: CGFloat) -> [Line] {
        var lines: [Line] = [Line()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let added = (lines[lines.count - 1].indices.isEmpty ? 0 : spacing) + size.width
            if !lines[lines.count - 1].indices.isEmpty && lines[lines.count - 1].width + added > width {
                lines.append(Line())
            }
            let isFirst = lines[lines.count - 1].indices.isEmpty
            lines[lines.count - 1].indices.append(index)
            lines[lines.count - 1].width += (isFirst ? 0 : spacing) + size.width
            lines[lines.count - 1].height = max(lines[lines.count - 1].height, size.height)
        }
        return lines
    }
}
