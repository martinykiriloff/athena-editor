// AppState+ClaudeDictation.swift
// Athena — voice dictation into the Claude composer. The extension streams
// audio to claude.ai's own speech service; a Mac app has the system's
// dictation, which this starts in the composer (mic button, or ⌘D there).
// Swift 6, strict concurrency.

@preconcurrency import AppKit

extension AppState {

    /// Focuses the composer if it isn't, then starts the system's dictation
    /// into it. Dictation goes to whatever has focus, so it waits (briefly)
    /// for the composer to have it rather than dictating somewhere else.
    func startClaudeDictation() {
        if !claudeComposerHasKeyFocus {
            showClaudePanel = true
            claudeFocusRequest += 1
        }
        Task { @MainActor in
            let clock = ContinuousClock()
            let deadline = clock.now + .milliseconds(800)
            while !claudeComposerHasKeyFocus, clock.now < deadline {
                try? await clock.sleep(until: clock.now + .milliseconds(20))
            }
            guard claudeComposerHasKeyFocus else {
                ClaudeLog.shared.warning("Dictation not started: the composer didn't take focus")
                return
            }
            if NSApp?.sendAction(NSSelectorFromString("startDictation:"), to: nil, from: nil) == true {
                claudeDictationActive = true
            } else {
                ClaudeLog.shared.warning("Dictation not started: nothing handled startDictation:")
            }
        }
    }

    /// Ends dictation (a second tap, ⌘D again, or letting go of a held mic).
    func stopClaudeDictation() {
        claudeDictationActive = false
        _ = NSApp?.sendAction(NSSelectorFromString("stopDictation:"), to: nil, from: nil)
    }

    func toggleClaudeDictation() {
        if claudeDictationActive { stopClaudeDictation() } else { startClaudeDictation() }
    }
}
