// ClaudeMicButton.swift
// Athena — the composer's dictation button: tap to start dictating, or
// hold to record and let go to stop, as the extension's mic works.
// Swift 6, strict concurrency.

import SwiftUI

struct ClaudeMicButton: View {
    @Environment(AppState.self) private var appState

    /// Held at least this long, letting go ends dictation.
    static let holdThreshold: Duration = .milliseconds(400)

    /// When a press that started dictation began; nil otherwise.
    @State private var pressedAt: ContinuousClock.Instant?
    @State private var pressing = false

    @State private var isHovered = false
    /// The tooltip shows after hovering 0.4 s, as the extension's does.
    @State private var showsTip = false

    var body: some View {
        let recording = appState.claudeDictationActive
        let style = appState.claudeStyle
        // `--app-recording-foreground` (charts.blue).
        let blue = Color(hex: 0x3B82F6)
        ClaudeIconView(icon: .mic, size: appState.sf(16))
            .foregroundStyle(recording ? Color.white : isHovered ? style.foreground : style.secondaryForeground)
            .frame(width: appState.sf(26), height: appState.sf(26))
            .background(recording ? blue : isHovered ? style.hoverBackground : .clear,
                        in: RoundedRectangle(cornerRadius: appState.sf(5)))
            .contentShape(Rectangle())
            .onHover { hovering in
                isHovered = hovering
                if !hovering { showsTip = false; return }
                let clock = ContinuousClock()
                let deadline = clock.now.advanced(by: .milliseconds(400))
                Task { @MainActor in
                    try? await clock.sleep(until: deadline)
                    if isHovered { showsTip = true }
                }
            }
            .overlay(alignment: .topTrailing) {
                if showsTip && !pressing { tip }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !pressing else { return }
                        pressing = true
                        if appState.claudeDictationActive {
                            // A tap while recording stops it.
                            appState.stopClaudeDictation()
                        } else {
                            pressedAt = .now
                            appState.startClaudeDictation()
                        }
                    }
                    .onEnded { _ in
                        // Held: letting go stops. Tapped: it keeps listening.
                        if let pressedAt, ContinuousClock.now - pressedAt >= Self.holdThreshold {
                            appState.stopClaudeDictation()
                        }
                        pressedAt = nil
                        pressing = false
                    }
            )
            .accessibilityLabel(recording ? "Stop recording" : "Voice dictation")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { appState.toggleClaudeDictation() }
    }

    /// "Tap or hold to record ⌘D" above the button.
    private var tip: some View {
        let style = appState.claudeStyle
        let shape = RoundedRectangle(cornerRadius: appState.sf(6))
        let gap = appState.sf(6), inset = appState.sf(4)
        return HStack(spacing: appState.sf(6)) {
            if appState.claudeDictationActive {
                Text("Stop recording")
            } else {
                Text("Tap or hold to record")
                Text("⌘D")
                    .font(.system(size: appState.sf(9.945), design: .monospaced))
                    .padding(.horizontal, appState.sf(4))
                    .padding(.vertical, appState.sf(1))
                    .background(style.hoverBackground, in: RoundedRectangle(cornerRadius: appState.sf(4)))
            }
        }
        .font(.system(size: appState.sf(ClaudeStyle.smallFontSize)))
        .foregroundStyle(style.foreground)
        .fixedSize()
        .padding(.horizontal, appState.sf(8))
        .padding(.vertical, appState.sf(4))
        .background(style.menuBackground, in: shape)
        .overlay(shape.strokeBorder(style.menuBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.15), radius: appState.sf(3), y: appState.sf(2))
        .alignmentGuide(.top) { $0[.bottom] + gap }
        .alignmentGuide(.trailing) { $0[.trailing] - inset }
        .allowsHitTesting(false)
    }
}
