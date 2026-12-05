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

    var body: some View {
        let recording = appState.claudeDictationActive
        Image(systemName: recording ? "mic.fill" : "mic")
            .font(.system(size: appState.sf(11)))
            .foregroundStyle(recording ? Color.red : Color.secondary)
            .frame(width: appState.sf(22), height: appState.sf(22))
            .contentShape(Rectangle())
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
            .help(recording ? "Stop recording (⌘D)" : "Voice dictation: tap or hold to record (⌘D)")
            .accessibilityLabel(recording ? "Stop recording" : "Voice dictation")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { appState.toggleClaudeDictation() }
    }
}
