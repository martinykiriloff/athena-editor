// ClaudeTimelineChrome.swift
// Athena — the conversation's furniture: the working indicator, message
// times, day lines and Focus view's fold rows.
// Swift 6, strict concurrency.

@preconcurrency import AppKit
import SwiftUI

// MARK: - ClaudeWorkingIndicator

/// "✶ Clauding..." while Claude works: a cycling glyph and a word that
/// changes after 2 s, 3 s, then every 5 s; "Compacting..." while the CLI
/// compacts the conversation.
struct ClaudeWorkingIndicator: View {
    @Environment(AppState.self) private var appState

    @State private var word = ""
    private let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    var body: some View {
        HStack(spacing: appState.sf(6)) {
            if reduceMotion {
                glyph(ClaudeSpinner.restingGlyph)
            } else {
                TimelineView(.periodic(from: .now, by: 0.12)) { context in
                    let tick = Int(context.date.timeIntervalSinceReferenceDate / 0.12)
                    glyph(ClaudeSpinner.glyphs[tick % ClaudeSpinner.glyphs.count])
                }
            }
            Text(label)
                .font(.system(size: appState.sf(11)))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, appState.sf(14))
        .padding(.vertical, appState.sf(4))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(appState.claudeCLIStatus == "compacting" ? "Compacting conversation" : "Claude is working")
        .task(id: verbs) {
            var changes = 0
            word = verbs.randomElement() ?? "Working"
            let clock = ContinuousClock()
            while !Task.isCancelled {
                try? await clock.sleep(until: clock.now.advanced(by: ClaudeSpinner.dwell(afterChanges: changes)))
                guard !Task.isCancelled else { return }
                word = verbs.randomElement() ?? word
                changes += 1
            }
        }
    }

    private var verbs: [String] {
        ClaudeSpinner.verbs(replacing: appState.claudeSpinnerVerbsReplace, custom: appState.claudeSpinnerVerbs)
    }

    private var label: String {
        appState.claudeCLIStatus == "compacting" ? "Compacting..." : "\(word)..."
    }

    private func glyph(_ text: String) -> some View {
        Text(text)
            .font(.system(size: appState.sf(12), weight: .semibold))
            .foregroundStyle(Color.orange)
            .frame(width: appState.sf(12))
    }
}

// MARK: - ClaudeMessageStamp

/// When a message was sent (`.stamp`: 0.85em, grey); the full date and
/// time on hover.
struct ClaudeMessageStamp: View {
    @Environment(AppState.self) private var appState

    let date: Date

    var body: some View {
        Text(ClaudeMessageTime.stamp(date, format: appState.claudeTimeFormat, timeZone: appState.claudeTimeZone))
            .font(.system(size: appState.sf(ClaudeStyle.smallFontSize)))
            .foregroundStyle(appState.claudeStyle.secondaryForeground)
            .lineLimit(1)
            .frame(height: appState.sf(16))
            .help(ClaudeMessageTime.tooltip(date, format: appState.claudeTimeFormat, timeZone: appState.claudeTimeZone))
    }
}

// MARK: - ClaudeDayLine

/// "Fri, Dec 4" between two days' messages: a wavy line either side, all at
/// half the text colour.
struct ClaudeDayLine: View {
    @Environment(AppState.self) private var appState

    let text: String

    var body: some View {
        let color = appState.claudeStyle.foreground.opacity(0.5)
        HStack(spacing: appState.sf(10)) {
            ClaudeWave().stroke(color, lineWidth: 1).frame(height: appState.sf(7))
            Text(text)
                .font(.system(size: appState.sf(ClaudeStyle.codeFontSize)))
                .foregroundStyle(color)
                .fixedSize()
            ClaudeWave().stroke(color, lineWidth: 1).frame(height: appState.sf(7))
        }
        .padding(.vertical, appState.sf(8))
        .frame(minHeight: appState.sf(34))
    }
}

/// A gentle sine wave across its rect.
struct ClaudeWave: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let amplitude = rect.height / 2 - 0.5
        let wavelength: CGFloat = 8
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        var x = rect.minX
        while x <= rect.maxX {
            let y = rect.midY + amplitude * sin((x - rect.minX) / wavelength * 2 * .pi)
            path.addLine(to: CGPoint(x: x, y: y))
            x += 0.5
        }
        return path
    }
}

// MARK: - ClaudeRail

/// `.timelineMessage`: 30px in from the left, a 7px dot level with the
/// first line, and a 1px line joining the dots of a run.
struct ClaudeRail: ViewModifier {
    @Environment(AppState.self) private var appState

    let dot: ClaudeToolPresentation.Dot
    let position: ClaudeTimelineTurns.RailPosition
    /// `--message-padding-top`: 8, 24 under a timestamp, 0 first in a turn.
    var top: CGFloat = 8
    /// 8, or 0 when the reply's actions sit underneath.
    var bottom: CGFloat = 8

    func body(content: Content) -> some View {
        let style = appState.claudeStyle
        let top = appState.sf(top)
        content
            .padding(.leading, appState.sf(ClaudeStyle.railInset))
            .padding(.top, top)
            .padding(.bottom, appState.sf(bottom))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .topLeading) {
                GeometryReader { geometry in
                    let lineTop = position.isFirst ? top + appState.sf(10) : 0
                    let lineBottom = position.isLast ? appState.sf(18) : geometry.size.height
                    ZStack(alignment: .topLeading) {
                        if !(position.isFirst && position.isLast), lineBottom > lineTop {
                            Rectangle()
                                .fill(style.border)
                                .frame(width: 1, height: lineBottom - lineTop)
                                .offset(x: appState.sf(12), y: lineTop)
                        }
                        ClaudeRailDot(dot: dot)
                            .offset(x: appState.sf(9), y: top + appState.sf(7))
                    }
                }
            }
    }
}

/// The rail's dot: grey, green, red or amber; blinking while in progress.
struct ClaudeRailDot: View {
    @Environment(AppState.self) private var appState

    let dot: ClaudeToolPresentation.Dot

    var body: some View {
        let size = appState.sf(7)
        if dot == .progress && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            TimelineView(.animation) { context in
                // `blink`: on, off, on over a second.
                let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
                Circle().fill(color).frame(width: size, height: size)
                    .opacity(abs(cos(phase * .pi)))
            }
            .frame(width: size, height: size)
        } else {
            Circle().fill(color).frame(width: size, height: size)
        }
    }

    private var color: Color {
        switch dot {
        case .neutral, .progress: return appState.claudeStyle.secondaryForeground
        case .success: return ClaudeStyle.dotSuccess
        case .failure: return ClaudeStyle.dotFailure
        case .warning: return ClaudeStyle.dotWarning
        }
    }
}

extension View {
    func claudeRail(_ dot: ClaudeToolPresentation.Dot, _ position: ClaudeTimelineTurns.RailPosition,
                    top: CGFloat = 8, bottom: CGFloat = 8) -> some View {
        modifier(ClaudeRail(dot: dot, position: position, top: top, bottom: bottom))
    }
}

// MARK: - ClaudeFoldRow

/// Focus view's stand-in for a run of activity: what it holds, and what's
/// running now. Click to open or close.
struct ClaudeFoldRow: View {
    @Environment(AppState.self) private var appState

    let fold: ClaudeFold
    let isExpanded: Bool

    var body: some View {
        Button { appState.toggleClaudeFold(fold.key) } label: {
            HStack(spacing: appState.sf(6)) {
                Circle()
                    .fill(dotColor)
                    .frame(width: appState.sf(6), height: appState.sf(6))
                if let live = fold.liveLabel {
                    Text(live).foregroundStyle(.primary)
                    if fold.toolCallCount > 0 {
                        Text(fold.summary).foregroundStyle(.tertiary)
                    }
                } else {
                    Text(fold.summary).foregroundStyle(.secondary)
                }
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: appState.sf(8)))
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .font(.system(size: appState.sf(11)))
            .padding(.horizontal, appState.sf(14))
            .padding(.vertical, appState.sf(4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fold.liveLabel ?? fold.summary)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }

    private var dotColor: Color {
        switch fold.state {
        case .progress: return .orange
        case .failure:  return .red
        case .success:  return .green
        }
    }
}

/// Closes an opened fold, after its rows.
struct ClaudeFoldEndRow: View {
    @Environment(AppState.self) private var appState

    let fold: ClaudeFold

    var body: some View {
        Button { appState.toggleClaudeFold(fold.key) } label: {
            HStack(spacing: appState.sf(4)) {
                Text("Collapse")
                Image(systemName: "chevron.up").font(.system(size: appState.sf(8)))
                Spacer()
            }
            .font(.system(size: appState.sf(10.5)))
            .foregroundStyle(.secondary)
            .padding(.horizontal, appState.sf(14))
            .padding(.vertical, appState.sf(3))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Collapse \(fold.summary)")
    }
}

// MARK: - ClaudeCompactionRow

/// "Compacted chat · auto · 42k tokens freed"; opens to the summary that
/// replaced the earlier turns.
struct ClaudeCompactionRow: View {
    @Environment(AppState.self) private var appState

    let trigger: String
    let freedTokens: Int
    let summary: String?

    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: appState.sf(4)) {
            Button { open.toggle() } label: {
                HStack(spacing: appState.sf(5)) {
                    Text("Compacted chat · \(trigger == "manual" ? "manual" : "auto") · \(Int((Double(freedTokens) / 1000).rounded()))k tokens freed")
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: appState.sf(8)))
                    Spacer()
                }
                .font(.system(size: appState.sf(10.5)))
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                if let summary {
                    AssistantTextRow(text: summary, isStreaming: false)
                } else {
                    Text("Conversation was compacted to free up context.")
                        .font(.system(size: appState.sf(11))).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, appState.sf(14))
        .padding(.vertical, appState.sf(4))
    }
}
