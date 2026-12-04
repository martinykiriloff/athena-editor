// ClaudeLaunchSettingsView.swift
// Athena — Settings rows for how the CLI starts: environment variables and
// the process wrapper (VS Code's environmentVariables / claudeProcessWrapper).
// Swift 6, strict concurrency.

@preconcurrency import AppKit
import SwiftUI

// MARK: - Environment variables

struct ClaudeEnvironmentVariablesEditor: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            ForEach(appState.claudeEnvironmentVariables.indices, id: \.self) { index in
                HStack(spacing: 4) {
                    TextField("NAME", text: binding(index, \.name))
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 140)
                    Text("=").foregroundStyle(.secondary)
                    TextField("value", text: binding(index, \.value))
                        .font(.system(size: 11, design: .monospaced))
                        .frame(width: 160)
                    Button { remove(index) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Remove")
                        .accessibilityLabel("Remove variable")
                }
            }
            Button("Add Variable") {
                appState.claudeEnvironmentVariables.append(ClaudeEnvironmentVariable(name: "", value: ""))
            }
            .controlSize(.small)
        }
    }

    private func binding(_ index: Int, _ key: WritableKeyPath<ClaudeEnvironmentVariable, String>) -> Binding<String> {
        Binding(
            get: { appState.claudeEnvironmentVariables.indices.contains(index) ? appState.claudeEnvironmentVariables[index][keyPath: key] : "" },
            set: { text in
                guard appState.claudeEnvironmentVariables.indices.contains(index) else { return }
                appState.claudeEnvironmentVariables[index][keyPath: key] = text
                persist()
            }
        )
    }

    private func remove(_ index: Int) {
        guard appState.claudeEnvironmentVariables.indices.contains(index) else { return }
        appState.claudeEnvironmentVariables.remove(at: index)
        persist()
    }

    /// Nameless rows stay on screen while being typed but aren't saved.
    private func persist() {
        let named = appState.claudeEnvironmentVariables.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
        appState.persistSetting(named, for: "claudeEnvironmentVariables")
    }
}

// MARK: - Process wrapper

struct ClaudeProcessWrapperField: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        HStack(spacing: 4) {
            TextField("None", text: Binding(
                get: { appState.claudeProcessWrapper },
                set: { path in
                    appState.claudeProcessWrapper = path
                    appState.persistSetting(path, for: "claudeProcessWrapper")
                }
            ))
            .font(.system(size: 11, design: .monospaced))
            .frame(width: 220)
            Button("Choose…", action: choose).controlSize(.small)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the executable that launches Claude"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        appState.claudeProcessWrapper = url.path
        appState.persistSetting(url.path, for: "claudeProcessWrapper")
    }
}
