// ClaudeWordSuggestionBar.swift
// Athena — the words the composer suggests next, floating just above it.
// Tab takes the first; a click takes any.
// Swift 6, strict concurrency.

import SwiftUI

struct ClaudeWordSuggestionBar: View {
    @Environment(AppState.self) private var appState

    let suggestions: [ClaudeWordSuggestion]
    let onAccept: (ClaudeWordSuggestion) -> Void

    var body: some View {
        HStack(spacing: appState.sf(2)) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                if index > 0 {
                    Divider().frame(height: appState.sf(12))
                }
                Button { onAccept(suggestion) } label: {
                    HStack(spacing: appState.sf(4)) {
                        Text(suggestion.word)
                            .font(.system(size: appState.sf(11), weight: index == 0 ? .medium : .regular))
                            .foregroundStyle(index == 0 ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if index == 0 {
                            Text("⇥")
                                .font(.system(size: appState.sf(9), weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, appState.sf(6))
                    .padding(.vertical, appState.sf(3))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(index == 0 ? "Insert “\(suggestion.word)” (Tab)" : "Insert “\(suggestion.word)”")
                .accessibilityLabel("Insert \(suggestion.word)")
            }
        }
        .padding(.horizontal, appState.sf(3))
        .padding(.vertical, appState.sf(1))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: appState.sf(6), style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: appState.sf(6), style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Word suggestions")
    }
}
