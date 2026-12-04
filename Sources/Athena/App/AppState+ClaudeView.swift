// AppState+ClaudeView.swift
// Athena — how the Claude conversation is shown: Focus view, message times.
// Swift 6, strict concurrency.

import Foundation

extension AppState {

    // MARK: - Focus view

    /// Turns Focus view on or off and remembers it.
    func setClaudeFocusView(_ on: Bool) {
        claudeFocusView = on
        persistSetting(on, for: "claudeFocusView")
    }

    /// The conversation as Focus view shows it.
    var claudeFocusEntries: [ClaudeFocusEntry] {
        ClaudeFocusLayout.entries(
            for: claudeTimeline,
            isStreaming: claudeIsStreaming,
            pendingToolUseIds: Set(claudePendingPermissions.compactMap(\.toolUseId))
        )
    }

    func toggleClaudeFold(_ key: String) {
        if claudeExpandedFolds.contains(key) {
            claudeExpandedFolds.remove(key)
        } else {
            claudeExpandedFolds.insert(key)
        }
    }

    // MARK: - Message times

    /// Reads the CLI's `timeFormat` and `timeZone` settings, which message
    /// times follow, as in the extension.
    func refreshClaudeTimeSettings() {
        let service = claudeAgentService
        let generation = claudeSessionGeneration
        let conversation = claudeTarget
        Task { [weak self] in
            guard let settings = try? await service.settings() else { return }
            guard let self, generation == conversation.claudeSessionGeneration else { return }
            let effective = settings["effective"]
            if let effort = settings["applied"]?["effort"]?.stringValue { conversation.claudeEffortLevel = effort }
            self.claudeTimeFormat = ClaudeTimeFormat(setting: effective?["timeFormat"]?.stringValue)
            self.claudeTimeZone = effective?["timeZone"]?.stringValue.flatMap(TimeZone.init(identifier:)) ?? .current
        }
    }

    /// Day lines above the first message of each day, when times are shown.
    var claudeDayLines: [String: String] {
        guard claudeShowMessageTimestamps else { return [:] }
        return ClaudeMessageTime.dayLines(for: claudeTimeline, timeZone: claudeTimeZone)
    }
}
