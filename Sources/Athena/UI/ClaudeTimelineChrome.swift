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

/// When a message was sent; the full date and time on hover.
struct ClaudeMessageStamp: View {
    @Environment(AppState.self) private var appState

    let date: Date

    var body: some View {
        Text(ClaudeMessageTime.stamp(date, format: appState.claudeTimeFormat, timeZone: appState.claudeTimeZone))
            .font(.system(size: appState.sf(9.5)).monospacedDigit())
            .foregroundStyle(.tertiary)
            .help(ClaudeMessageTime.tooltip(date, format: appState.claudeTimeFormat, timeZone: appState.claudeTimeZone))
    }
}

// MARK: - ClaudeDayLine

/// "Fri, Dec 4" between the last message of one day and the first of the next.
struct ClaudeDayLine: View {
    @Environment(AppState.self) private var appState

    let text: String

    var body: some View {
        HStack(spacing: appState.sf(8)) {
            line
            Text(text)
                .font(.system(size: appState.sf(9.5), weight: .medium))
                .foregroundStyle(.tertiary)
                .fixedSize()
            line
        }
        .padding(.horizontal, appState.sf(14))
        .padding(.vertical, appState.sf(6))
    }

    private var line: some View {
        Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 1)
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
                    AssistantTextRow(text: summary, isStreaming: false).padding(.horizontal, -appState.sf(12))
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
