// ClaudeDictationTests.swift
// Athena — dictation in the Claude composer: ⌘D there dictates, elsewhere
// it stays Select Next Occurrence; a second press stops. Nothing here may
// start real dictation — the suite runs with an NSApplication, so a start
// would reach macOS.
// Swift 6, strict concurrency.

import Foundation
import Testing
@testable import Athena

@MainActor
@Suite("Claude dictation")
struct ClaudeDictationTests {

    @Test func commandDInTheComposerTogglesDictation() async {
        let state = AppState()
        state.claudeEventTask = Task {}
        state.showClaudePanel = true
        state.claudeInputFocused = true
        #expect(state.claudeComposerHasKeyFocus)

        // Already dictating: ⌘D stops it and doesn't touch the editor.
        state.claudeDictationActive = true
        await state.perform(.selectNextOccurrence)
        #expect(!state.claudeDictationActive)

        // Outside the composer ⌘D is the editor's again.
        state.claudeInputFocused = false
        state.claudeDictationActive = true
        await state.perform(.selectNextOccurrence)
        #expect(state.claudeDictationActive)
        state.claudeEventTask?.cancel()
    }
}
