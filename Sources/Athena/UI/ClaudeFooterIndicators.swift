// ClaudeFooterIndicators.swift
// Athena — the composer footer's status items, as the extension draws them:
// the prompt-cache clock, the context pie and their hover cards.
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - Hover card

extension View {
    /// The extension's footer hover card (`.popup_v41KHw`): text, and an
    /// optional hint under it, in a menu-coloured card above the item,
    /// right-aligned with it.
    func claudeHoverCard(_ text: String, hint: String? = nil, isShown: Bool) -> some View {
        modifier(ClaudeHoverCard(text: text, hint: hint, isShown: isShown))
    }
}

private struct ClaudeHoverCard: ViewModifier {
    @Environment(AppState.self) private var appState
    let text: String
    let hint: String?
    let isShown: Bool

    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            if isShown && !text.isEmpty {
                let style = appState.claudeStyle
                let shape = RoundedRectangle(cornerRadius: appState.sf(8))
                let gap = appState.sf(8)
                VStack(alignment: .leading, spacing: 0) {
                    Text(text)
                        .font(.system(size: appState.sf(11.7)))
                        .foregroundStyle(style.foreground)
                    if let hint {
                        Text(hint)
                            .font(.system(size: appState.sf(ClaudeStyle.smallFontSize)))
                            .foregroundStyle(style.secondaryForeground)
                            .padding(.top, appState.sf(4))
                    }
                }
                .fixedSize()
                .frame(minWidth: appState.sf(200) - appState.sf(24), alignment: .leading)
                .padding(appState.sf(8))
                .padding(appState.sf(4))
                .background(style.menuBackground, in: shape)
                .overlay(shape.strokeBorder(style.inputBorder, lineWidth: 1))
                .alignmentGuide(.top) { $0[.bottom] + gap }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .offset(y: appState.sf(10))))
            }
        }
    }
}

// MARK: - ClaudeCacheIndicator

/// The prompt-cache clock: "4m" while the cache is warm, red once it has
/// likely expired, nothing until a reply has told how the cache stands.
struct ClaudeCacheIndicator: View {
    @Environment(AppState.self) private var appState
    @State private var isHovered = false

    var body: some View {
        // The minutes left change on their own; check every few seconds.
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let window = ClaudePromptCacheWindow(appState.claudePromptCache, now: context.date)
            if case .unknown = window {
                EmptyView()
            } else {
                indicator(window)
            }
        }
    }

    private func indicator(_ window: ClaudePromptCacheWindow) -> some View {
        let style = appState.claudeStyle
        return HStack(spacing: 0) {
            // The clock's path is drawn at 58% inside its 26pt box.
            ClaudeIconView(icon: .history, size: appState.sf(26 * 0.58))
                .frame(width: appState.sf(26), height: appState.sf(26))
            if let badge = window.badge {
                Text(badge)
                    .font(.system(size: appState.sf(ClaudeStyle.smallFontSize)).monospacedDigit())
                    .padding(.trailing, appState.sf(8))
            }
        }
        .foregroundStyle(window.isCold ? style.errorForeground : style.foreground)
        .frame(height: appState.sf(26))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .claudeHoverCard(window.status, isShown: isHovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.status)
    }
}

// MARK: - ClaudeContextPie

/// The context gauge: shown once the context is fuller than the threshold
/// (50% by default, as the extension's `contextUsageThreshold`); click to
/// compact.
struct ClaudeContextPie: View {
    @Environment(AppState.self) private var appState
    /// The extension's default `contextUsageThreshold`.
    static let threshold = 50.0
    @State private var isHovered = false

    var body: some View {
        if let usage = appState.claudeContextUsage, usage.maxTokens > 0 {
            let percent = min(usage.fraction * 100, 100)
            if percent > Self.threshold {
                Button {
                    isHovered = false
                    appState.compactClaudeConversation()
                } label: {
                    ClaudePieShape(percent: percent)
                        .frame(width: appState.sf(26), height: appState.sf(26))
                        .background(isHovered ? appState.claudeStyle.hoverBackground : .clear,
                                    in: RoundedRectangle(cornerRadius: appState.sf(5)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
                .claudeHoverCard("\(Int((100 - percent).rounded()))% of context remaining until auto-compact.",
                                 hint: "Click to compact now.", isShown: isHovered)
                .accessibilityLabel("\(Int(percent.rounded()))% context used, click to compact")
            }
        }
    }
}

/// The pie's two arcs, in the extension's 20-unit box: the used share in
/// clay orange from 12 o'clock, the rest faint after a small gap. Above
/// half full it snaps to 50, 75 or 99%, as the extension's fixed shapes do.
private struct ClaudePieShape: View {
    @Environment(AppState.self) private var appState
    let percent: Double
    /// The extension's gap between the two arcs, as a share of the turn.
    private static let gap = 0.09

    var body: some View {
        let shown = percent < 50 ? percent / 100 : (percent < 62.5 ? 0.5 : percent < 87 ? 0.75 : 0.99)
        Canvas { context, size in
            let unit = size.width / 20
            func arc(_ from: Double, _ to: Double) -> Path {
                var path = Path()
                path.addArc(center: CGPoint(x: 10 * unit, y: 10 * unit), radius: 5 * unit,
                            startAngle: .degrees(from * 360 - 90), endAngle: .degrees(to * 360 - 90),
                            clockwise: false)
                return path
            }
            let stroke = StrokeStyle(lineWidth: 1.5 * unit, lineCap: .round)
            if shown + Self.gap < 1 - Self.gap {
                context.stroke(arc(shown + Self.gap, 1 - Self.gap),
                               with: .color(appState.claudeStyle.foreground.opacity(0.15)), style: stroke)
            }
            context.stroke(arc(0, shown), with: .color(ClaudeStyle.clayOrange), style: stroke)
        }
    }
}
