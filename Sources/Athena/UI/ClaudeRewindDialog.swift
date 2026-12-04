// ClaudeRewindDialog.swift
// Athena — the extension's rewind dialog and "Rewind to…" picker.
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - ClaudeRewindDialog

/// Checks what a rewind would change (a dry run), says it, and asks:
/// "Rewind code", "Fork and rewind", or — from "Rewind to…" — what to restore.
struct ClaudeRewindDialog: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let request: ClaudeRewindRequest

    @State private var check: Result<ClaudeRewindResult, any Error>?
    @State private var choice: ClaudeRestoreChoice = .both

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)

            if request.mode == .forkAndRewind {
                Text("A new forked conversation will be created after rewinding.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            if request.mode == .choose {
                VStack(spacing: 6) {
                    ForEach(availableChoices) { option in
                        Button { choice = option } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.label).font(.system(size: 12.5, weight: .medium))
                                Text(option.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(effectiveChoice == option ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(effectiveChoice == option ? .isSelected : [])
                    }
                }
                .accessibilityLabel("What to restore")
            }

            codeSummary

            HStack {
                Spacer()
                Button("Never mind") { close() }
                    .keyboardShortcut(.cancelAction)
                Button(confirmLabel) { confirm() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canConfirm)
            }
        }
        .padding(18)
        .frame(width: 440)
        .task(id: request.id) {
            check = nil
            check = await appState.previewClaudeRewind(request.itemId)
        }
    }

    // MARK: Text

    private var title: String {
        switch request.mode {
        case .rewindCode:    return "Rewind code"
        case .forkAndRewind: return "Fork and rewind"
        case .choose:        return "Rewind"
        }
    }

    private var confirmLabel: String {
        switch request.mode {
        case .rewindCode:    return "Rewind"
        case .forkAndRewind: return "Continue"
        case .choose:        return "Restore"
        }
    }

    @ViewBuilder
    private var codeSummary: some View {
        switch check {
        case nil:
            Text("Checking code changes…").font(.system(size: 12)).foregroundStyle(.secondary)
        case .failure(let error):
            let reason = AppState.claudeRequestFailureText(error)
            Text(reason.prefix(1).uppercased() + reason.dropFirst()).font(.system(size: 12)).foregroundStyle(.red)
        case .success(let result):
            if !result.canRewind {
                Text(result.error ?? "No file checkpoint found").font(.system(size: 12)).foregroundStyle(.red)
            } else if request.mode != .choose || effectiveChoice != .conversation {
                if result.filesChanged.isEmpty {
                    (Text("The code ") + Text("has not changed").bold() + Text(", so no code will be restored."))
                        .font(.system(size: 12))
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        (Text("\(result.deletions) line\(result.deletions == 1 ? "" : "s")").foregroundColor(.red)
                         + Text(" will be removed and ")
                         + Text("\(result.insertions) line\(result.insertions == 1 ? "" : "s")").foregroundColor(.green)
                         + Text(" will be added across \(result.filesChanged.count) file\(result.filesChanged.count == 1 ? "" : "s"):"))
                            .font(.system(size: 12))
                        ScrollView {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(result.filesChanged, id: \.self) { path in
                                    Text(relative(path)).font(.system(size: 11, design: .monospaced))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        .frame(maxHeight: 140)
                    }
                }
                Label("Restored files go back whole, losing later changes by anyone. Bash changes to other files are not undone.",
                      systemImage: "exclamationmark.triangle")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
        }
    }

    private func relative(_ path: String) -> String {
        ClaudeContextRef(url: URL(fileURLWithPath: path)).path(relativeTo: appState.workspace?.rootURL)
    }

    // MARK: Choice

    private var changes: ClaudeRewindResult? {
        if case .success(let result) = check { return result }
        return nil
    }

    /// Restoring code is offered only when there is code to restore.
    private var availableChoices: [ClaudeRestoreChoice] {
        let codeChanged = (changes?.canRewind ?? false) && !(changes?.filesChanged.isEmpty ?? true)
        return codeChanged ? ClaudeRestoreChoice.allCases : [.conversation]
    }

    private var effectiveChoice: ClaudeRestoreChoice {
        availableChoices.contains(choice) ? choice : .conversation
    }

    private var canConfirm: Bool {
        if request.mode == .choose { return check != nil }
        guard let changes, changes.canRewind else { return false }
        // Forking still makes sense with nothing to restore; rewinding doesn't.
        return !changes.filesChanged.isEmpty || request.mode == .forkAndRewind
    }

    private func confirm() {
        let itemId = request.itemId
        let mode = request.mode
        let chosen = effectiveChoice
        close()
        Task {
            switch mode {
            case .rewindCode:    await appState.rewindClaudeCode(toBefore: itemId)
            case .forkAndRewind: await appState.forkClaudeConversation(from: itemId, rewindingCode: true)
            case .choose:        await appState.restoreClaude(to: itemId, chosen)
            }
        }
    }

    private func close() {
        appState.claudeRewindRequest = nil
        dismiss()
    }
}

// MARK: - ClaudeRewindPicker

/// "Rewind to…": your earlier prompts; choosing one asks what to restore.
struct ClaudeRewindPicker: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Rewind to…").font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
            }
            let targets = appState.claudeRewindTargets
            if targets.isEmpty {
                Text("No messages to rewind to yet.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Text("Select a message to restore the code and/or conversation from that point.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(targets) { item in
                            Button {
                                let itemId = item.id
                                appState.claudeRewindPickerOpen = false
                                dismiss()
                                // After this sheet closes, so the dialog can open.
                                Task { @MainActor in
                                    appState.claudeRewindRequest = ClaudeRewindRequest(itemId: itemId, mode: .choose)
                                }
                            } label: {
                                HStack(alignment: .top) {
                                    Text(promptText(item))
                                        .font(.system(size: 12))
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    if let date = item.timestamp {
                                        Text(ClaudeMessageTime.stamp(date, format: appState.claudeTimeFormat,
                                                                     timeZone: appState.claudeTimeZone))
                                            .font(.system(size: 10.5).monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .padding(8)
                                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 360)
            }
        }
        .padding(18)
        .frame(width: 520)
    }

    private func promptText(_ item: ClaudeTimelineItem) -> String {
        if case .user(let text, _, _) = item.kind { return text.isEmpty ? "(attachments)" : text }
        return ""
    }
}
