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
    /// The X: hides the card until the header's Learn button brings it back.
    let onClose: () -> Void

    @State private var shown: ClaudeMilestone?
    @State private var hoveredRow: String?
    @State private var listHovered = false

    private var style: ClaudeStyle { appState.claudeStyle }

    /// The extension's `containerStandalone`: 340 wide at most, a half-point
    /// input border, 8pt corners, the editor background and a faint shadow.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let milestone = shown { detail(milestone) } else { checklist }
        }
        .font(.system(size: appState.sf(ClaudeStyle.fontSize)))
        .foregroundStyle(style.foreground)
        .frame(maxWidth: appState.sf(340))
        .background(style.secondaryBackground, in: RoundedRectangle(cornerRadius: appState.sf(8)))
        .background(style.background, in: RoundedRectangle(cornerRadius: appState.sf(8)))
        .overlay(RoundedRectangle(cornerRadius: appState.sf(8)).strokeBorder(style.inputBorder, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.07), radius: 2, y: 2)
    }

    // MARK: - Checklist

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 0) {
            header {
                Text("Learn Claude Code").fontWeight(.bold)
                Spacer(minLength: 0)
                iconButton(.close, label: "Hide onboarding", action: onClose)
            }
            let next = ClaudeMilestone.all.first { !appState.claudeOnboardingCompleted.contains($0.id) }?.id
            VStack(alignment: .leading, spacing: 0) {
                ForEach(ClaudeMilestone.all) { milestone in
                    row(milestone, done: appState.claudeOnboardingCompleted.contains(milestone.id), isNext: milestone.id == next)
                }
            }
            .padding(.vertical, appState.sf(6.5))
            .onHover { listHovered = $0 }
            if appState.claudeOnboardingCompleted.isSuperset(of: ClaudeMilestone.all.map(\.id)) {
                Button { appState.finishClaudeOnboarding() } label: {
                    Text("Finish onboarding")
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, appState.sf(4))
                        .background(ClaudeStyle.clayOrange, in: RoundedRectangle(cornerRadius: appState.sf(4)))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, appState.sf(12))
                .padding(.bottom, appState.sf(8))
            }
        }
    }

    /// Checkbox, title (bold for the next one, struck through when done)
    /// and "Show me", shown on the next row or the hovered one.
    private func row(_ milestone: ClaudeMilestone, done: Bool, isNext: Bool) -> some View {
        let showsButton = listHovered ? hoveredRow == milestone.id : isNext
        return HStack(spacing: appState.sf(12)) {
            Button { appState.toggleClaudeMilestone(milestone.id) } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: appState.sf(4))
                        .fill(ClaudeStyle.claudeOrange.opacity(hoveredRow == milestone.id ? 0.2 : 0.1))
                    RoundedRectangle(cornerRadius: appState.sf(4))
                        .strokeBorder(ClaudeStyle.claudeOrange, lineWidth: 1)
                    if done {
                        Image(systemName: "checkmark")
                            .font(.system(size: appState.sf(10), weight: .bold))
                            .foregroundStyle(style.foreground)
                    }
                }
                .frame(width: appState.sf(16), height: appState.sf(16))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(milestone.title)
            .accessibilityValue(done ? "Done" : "Not done")
            Text(milestone.title)
                .fontWeight(isNext ? .bold : .regular)
                .strikethrough(done)
                .opacity(done ? 0.5 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { shown = milestone } label: {
                Text("Show me")
                    .font(.system(size: appState.sf(ClaudeStyle.smallFontSize), weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, appState.sf(4))
                    .padding(.top, appState.sf(1))
                    .background(ClaudeStyle.clayOrange, in: RoundedRectangle(cornerRadius: appState.sf(3)))
                    .saturation(done ? 0 : 1)
            }
            .buttonStyle(.plain)
            .padding(.leading, appState.sf(-4))
            .opacity(showsButton ? 1 : 0)
            .accessibilityLabel("Show me: \(milestone.title)")
        }
        .padding(.horizontal, appState.sf(12))
        .padding(.vertical, appState.sf(3))
        .frame(minHeight: appState.sf(26))
        .background(hoveredRow == milestone.id ? style.hoverBackground.opacity(0.5) : .clear)
        .contentShape(Rectangle())
        .onHover { hoveredRow = $0 ? milestone.id : (hoveredRow == milestone.id ? nil : hoveredRow) }
        .onTapGesture { shown = milestone }
    }

    // MARK: - Show me

    private func detail(_ milestone: ClaudeMilestone) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header {
                iconButton(.back, label: "Back") { shown = nil }
                Text(milestone.title).fontWeight(.bold)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 0) {
                if let description = milestone.description {
                    Text(description)
                        .lineSpacing(appState.sf(6.5))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, appState.sf(13))
                }
                if !milestone.suggestions.isEmpty {
                    Text("Try something like:")
                        .foregroundStyle(style.secondaryForeground)
                        .padding(.top, appState.sf(13))
                        .padding(.bottom, appState.sf(4))
                    ForEach(milestone.suggestions, id: \.self) { suggestion in
                        SuggestionItem(text: suggestion) { onSuggestion(suggestion) }
                    }
                }
                if let footer = milestone.footer {
                    Self.footerText(footer)
                        .foregroundStyle(style.secondaryForeground)
                        .lineSpacing(appState.sf(6.5))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, appState.sf(13))
                } else {
                    Spacer().frame(height: appState.sf(8))
                }
            }
            .padding(.horizontal, appState.sf(12))
            .padding(.top, appState.sf(-4))
        }
    }

    /// The footer with the mode's name in italics, as the extension sets it.
    static func footerText(_ footer: String) -> Text {
        let mode = "Manual"
        guard let range = footer.range(of: mode) else { return Text(footer) }
        return Text(footer[..<range.lowerBound]) + Text(mode).italic() + Text(footer[range.upperBound...])
    }

    // MARK: - Shared

    /// 40pt high, 6pt sides, 12pt between items, a half-point rule below.
    private func header<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: appState.sf(12)) { content() }
            .padding(.horizontal, appState.sf(6))
            .frame(minHeight: appState.sf(40))
            .overlay(alignment: .bottom) { Rectangle().fill(style.inputBorder).frame(height: 0.5) }
            .padding(.leading, appState.sf(0))
    }

    private func iconButton(_ icon: ClaudeIcon, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ClaudeIconView(icon: icon, size: appState.sf(20))
                .foregroundStyle(style.secondaryForeground)
                .frame(width: appState.sf(28), height: appState.sf(28))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - SuggestionItem

/// An orange arrow bullet and the suggestion in medium weight; a click puts
/// it in the composer.
private struct SuggestionItem: View {
    @Environment(AppState.self) private var appState
    let text: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: appState.sf(6)) {
                ZStack {
                    Circle().fill(ClaudeStyle.claudeOrange.opacity(0.8))
                    Circle().strokeBorder(ClaudeStyle.claudeOrange, lineWidth: 1)
                    ClaudeIconView(icon: .arrowRight, size: appState.sf(15)).foregroundStyle(.white)
                }
                .frame(width: appState.sf(21), height: appState.sf(21))
                Text(text)
                    .fontWeight(.medium)
                    .foregroundStyle(appState.claudeStyle.foreground)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(appState.sf(4))
            .background(isHovered ? appState.claudeStyle.hoverBackground : .clear, in: RoundedRectangle(cornerRadius: appState.sf(4)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .padding(.horizontal, appState.sf(-4))
        .padding(.vertical, appState.sf(4))
    }
}
