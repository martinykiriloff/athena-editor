// ClaudeOnboardingView.swift
// Athena — "Learn Claude Code": the extension's checklist in an empty
// conversation, with "Show me" pages whose suggestions fill the composer.
// Swift 6, strict concurrency.

@preconcurrency import AppKit
import SwiftUI

struct ClaudeOnboardingView: View {
    @Environment(AppState.self) private var appState
    /// Puts a suggestion in the composer.
    let onSuggestion: (String) -> Void

    @State private var shown: ClaudeMilestone?
    /// The X hides it for now; "Finish onboarding" for good.
    @State private var closed = false

    var body: some View {
        if !closed {
            VStack(alignment: .leading, spacing: appState.sf(8)) {
                if let milestone = shown { detail(milestone) } else { checklist }
            }
            .padding(appState.sf(10))
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: appState.sf(8)))
        }
    }

    // MARK: - Checklist

    private var checklist: some View {
        VStack(alignment: .leading, spacing: appState.sf(6)) {
            header("Learn Claude Code", back: nil)
            let next = ClaudeMilestone.all.first { !appState.claudeOnboardingCompleted.contains($0.id) }?.id
            ForEach(ClaudeMilestone.all) { milestone in
                let done = appState.claudeOnboardingCompleted.contains(milestone.id)
                HStack(spacing: appState.sf(6)) {
                    Button { appState.toggleClaudeMilestone(milestone.id) } label: {
                        Image(systemName: done ? "checkmark.square.fill" : "square")
                            .foregroundStyle(done ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(milestone.title)
                    .accessibilityValue(done ? "Done" : "Not done")
                    Text(milestone.title)
                        .fontWeight(milestone.id == next ? .semibold : .regular)
                        .strikethrough(done)
                        .foregroundStyle(done ? .secondary : .primary)
                    Spacer()
                    Button("Show me") { shown = milestone }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Show me: \(milestone.title)")
                }
                .contentShape(Rectangle())
                .onTapGesture { shown = milestone }
            }
            if appState.claudeOnboardingCompleted.isSuperset(of: ClaudeMilestone.all.map(\.id)) {
                Button("Finish onboarding") { appState.finishClaudeOnboarding() }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
            }
            HStack(spacing: appState.sf(6)) {
                link("Docs", "https://code.claude.com/docs/en/vs-code")
                Text("·").foregroundStyle(.tertiary)
                link("Feedback", "https://github.com/anthropics/claude-code/issues")
            }
            .font(.system(size: appState.sf(10.5)))
        }
        .font(.system(size: appState.sf(11.5)))
    }

    // MARK: - Show me

    private func detail(_ milestone: ClaudeMilestone) -> some View {
        VStack(alignment: .leading, spacing: appState.sf(6)) {
            header(milestone.title, back: { shown = nil })
            if let description = milestone.description {
                Text(description).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !milestone.suggestions.isEmpty {
                Text("Try something like:").font(.system(size: appState.sf(10.5), weight: .semibold)).foregroundStyle(.secondary)
                ForEach(milestone.suggestions, id: \.self) { suggestion in
                    Button {
                        onSuggestion(suggestion)
                    } label: {
                        HStack(spacing: appState.sf(5)) {
                            Text("•")
                            Text(suggestion)
                            Spacer()
                            Image(systemName: "arrow.right").font(.system(size: appState.sf(9)))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if let footer = milestone.footer {
                Self.footerText(footer).font(.system(size: appState.sf(10.5))).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: appState.sf(11.5)))
    }

    /// The footer with the mode's name in italics, as the extension sets it.
    static func footerText(_ footer: String) -> Text {
        let mode = "Ask before editing"
        guard let range = footer.range(of: mode) else { return Text(footer) }
        return Text(footer[..<range.lowerBound]) + Text(mode).italic() + Text(footer[range.upperBound...])
    }

    // MARK: - Shared

    private func header(_ title: String, back: (() -> Void)?) -> some View {
        HStack(spacing: appState.sf(6)) {
            if let back {
                Button(action: back) { Image(systemName: "chevron.left") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back")
            }
            Text(title).font(.system(size: appState.sf(12.5), weight: .semibold))
            Spacer()
            Button { closed = true } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Hide onboarding")
                .accessibilityLabel("Hide onboarding")
        }
    }

    private func link(_ title: String, _ address: String) -> some View {
        Button(title) {
            if let url = URL(string: address) { NSWorkspace.shared.open(url) }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }
}
