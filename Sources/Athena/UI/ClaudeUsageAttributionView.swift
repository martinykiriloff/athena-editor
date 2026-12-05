// ClaudeUsageAttributionView.swift
// Athena — Account & Usage's "What's contributing to your limits usage?":
// the habits that cost most over the last day or week, a fix Claude can
// make, and each skill, subagent, plugin and MCP server's share.
// Swift 6, strict concurrency.

import SwiftUI

struct ClaudeUsageAttributionView: View {
    @Environment(AppState.self) private var appState

    /// Nil while loading, or when the CLI sent no breakdown.
    let behaviors: ClaudeUsage.Behaviors?
    let loading: Bool

    enum Window: String, CaseIterable, Identifiable {
        case day = "Day", week = "Week"
        var id: String { rawValue }
    }
    @State private var window: Window = .day

    static let title = "What’s contributing to your limits usage?"

    var body: some View {
        if loading {
            section {
                caption("Loading usage data…")
            }
        } else if let behaviors, behaviors.day.hasContent || behaviors.week.hasContent {
            let shown = window == .day ? behaviors.day : behaviors.week
            section {
                Picker("Usage window", selection: $window) {
                    ForEach(Window.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                caption("Approximate · sessions on this machine only")
                caption("Last \(window == .day ? "24h" : "7d") · shares overlap")

                if !shown.hasContent {
                    caption("Nothing over \(Int(ClaudeUsage.Attribution.flagThreshold))% in this period — try the other window.")
                } else {
                    ForEach(shown.recommendations) { recommendation in
                        HStack(alignment: .firstTextBaseline) {
                            (Text(recommendation.title)
                             + Text(recommendation.detail.map { " · \($0)" } ?? "").foregroundStyle(.secondary))
                                .font(.system(size: 12))
                            Spacer(minLength: 8)
                            percent(Double(recommendation.pct))
                        }
                    }
                    if let fix = shown.fix {
                        Button(ClaudeUsage.Attribution.fixLabel(fixing: fix.keys.count,
                                                                flagged: shown.recommendations.count)) {
                            Task { await appState.applyClaudeUsageFix(fix) }
                        }
                        .help(fix.messages.joined(separator: "\n\n"))
                    }
                    if !shown.hasShares {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Skills, subagents, plugins, and MCP servers").font(.system(size: 12))
                            caption("No attribution data yet · accumulates as you use Claude")
                        }
                    } else {
                        group("Skills", shown.skills) { "/\($0)" }
                        group("Subagents", shown.agents)
                        group("Plugins", shown.plugins)
                        group("MCP servers", shown.mcpServers)
                    }
                }
            }
        }
    }

    private func section<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Self.title).font(.system(size: 12, weight: .semibold))
            content()
        }
        .padding(.bottom, 8)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
    }

    private func percent(_ value: Double) -> some View {
        Text("\(Int(value.rounded()))%")
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func group(_ title: String, _ shares: [ClaudeUsage.Attribution.Share],
                       label: @escaping (String) -> String = { $0 }) -> some View {
        if !shares.isEmpty {
            let top = ClaudeUsage.Attribution.top(shares)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(title).font(.system(size: 12, weight: .medium))
                    Spacer()
                    caption("% of usage")
                }
                ForEach(top.shown) { share in
                    HStack {
                        Text(label(share.name))
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(label(share.name))
                        Spacer(minLength: 8)
                        percent(share.pct)
                    }
                }
                if top.more > 0 {
                    caption("… \(top.more) more")
                }
            }
            .padding(.top, 2)
        }
    }
}
