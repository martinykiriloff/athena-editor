// BackgroundAgentsView.swift
// Athena — the Agents list: each background agent's task, branch and
// status, the files it changed, and what to do with the result.
// Swift 6, strict concurrency.

import SwiftUI

struct BackgroundAgentsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var expanded: Set<String> = []
    @State private var confirmDiscard: BackgroundAgentRecord?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Background Agents").font(.headline)
                Spacer()
                Button {
                    appState.backgroundAgentsOpen = false
                    appState.showBackgroundAgentDialog()
                } label: {
                    Label("New Agent…", systemImage: "plus")
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(14)
            Divider()
            if appState.backgroundAgents.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "person.2.wave.2").font(.system(size: 26)).foregroundStyle(.secondary)
                    Text("No background agents in this repository.").foregroundStyle(.secondary)
                    Text("Start one with New Agent…: Claude works on a task in its own worktree while you keep working.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
                .padding()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(appState.backgroundAgents.reversed()) { record in
                            row(record)
                        }
                    }
                    .padding(14)
                }
            }
        }
        .frame(width: 560, height: 520)
        .task { await appState.loadBackgroundAgents() }
        .alert("Discard this agent?", isPresented: Binding(get: { confirmDiscard != nil }, set: { if !$0 { confirmDiscard = nil } }),
               presenting: confirmDiscard) { record in
            Button("Discard", role: .destructive) {
                Task { await appState.discardBackgroundAgent(record) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { record in
            Text("Its Claude tab is closed, and the worktree and the branch \(record.branch) are deleted with any changes not merged or pushed.")
        }
    }

    // MARK: - Row

    private func row(_ record: BackgroundAgentRecord) -> some View {
        let status = appState.backgroundAgentStatus(record)
        let busy = appState.backgroundAgentBusy[record.name]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: status.symbol)
                    .foregroundStyle(color(status))
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(BackgroundAgentText.title(for: record.task))
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        Text(status.label).foregroundStyle(color(status))
                        Text("·")
                        Label(record.branch, systemImage: "arrow.triangle.branch").labelStyle(.titleAndIcon)
                        Text("·")
                        Text(record.startedAt, style: .relative) + Text(" ago")
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    if let outcome = record.outcome {
                        outcomeView(outcome).font(.system(size: 10.5))
                    }
                }
                Spacer()
                Button(status == .stopped ? "Continue" : "Open") { appState.openBackgroundAgent(record) }
                    .controlSize(.small)
                    .help(status == .stopped ? "Continue the agent's session in a new tab" : "Show the agent's Claude tab")
            }

            HStack(spacing: 6) {
                Button {
                    toggle(record)
                } label: {
                    Label(changesLabel(record), systemImage: expanded.contains(record.name) ? "chevron.down" : "chevron.right")
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                Spacer()
                if let busy {
                    ProgressView().controlSize(.mini)
                    Text(busy).font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Button("Commit") { Task { await appState.commitBackgroundAgent(record) } }
                        .help("Commit everything the agent changed, with a message Claude writes")
                    Button("Merge") { Task { await appState.mergeBackgroundAgent(record) } }
                        .help("Merge \(record.branch) into the branch checked out in your workspace")
                    Button("Push & PR") { Task { await appState.pushBackgroundAgent(record) } }
                        .help("Push \(record.branch) to origin and open a pull request with the GitHub CLI")
                    Button(role: .destructive) { confirmDiscard = record } label: { Image(systemName: "trash") }
                        .help("Discard: delete the worktree and branch")
                }
            }
            .controlSize(.small)

            if let message = appState.backgroundAgentMessages[record.name] {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if expanded.contains(record.name) {
                changesList(record)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))
    }

    @ViewBuilder
    private func changesList(_ record: BackgroundAgentRecord) -> some View {
        let changes = appState.backgroundAgentChanges[record.name] ?? []
        if changes.isEmpty {
            Text("No changes yet.").font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 24)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(changes) { change in
                    Button {
                        Task { await appState.showBackgroundAgentDiff(record, change) }
                    } label: {
                        HStack(spacing: 6) {
                            Text(change.status == "??" ? "A" : change.status)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(statusColor(change.status))
                                .frame(width: 14)
                            Text(change.path).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Show the diff against where the agent started")
                }
            }
            .padding(.leading, 24)
        }
    }

    // MARK: - Helpers

    private func toggle(_ record: BackgroundAgentRecord) {
        if expanded.contains(record.name) {
            expanded.remove(record.name)
        } else {
            expanded.insert(record.name)
            Task { await appState.refreshBackgroundAgentChanges(record) }
        }
    }

    private func changesLabel(_ record: BackgroundAgentRecord) -> String {
        guard let changes = appState.backgroundAgentChanges[record.name] else { return "Changes" }
        return changes.isEmpty ? "No changes" : "\(changes.count) file\(changes.count == 1 ? "" : "s") changed"
    }

    @ViewBuilder
    private func outcomeView(_ outcome: BackgroundAgentRecord.Outcome) -> some View {
        switch outcome {
        case .committed(let hash):
            Label("Committed \(hash)", systemImage: "checkmark.seal").foregroundStyle(.secondary)
        case .merged(let target):
            Label("Merged into \(target)", systemImage: "arrow.triangle.merge").foregroundStyle(.green)
        case .pushed:
            Label("Pushed", systemImage: "arrow.up.circle").foregroundStyle(.secondary)
        case .pullRequest(let link):
            Link(destination: link) {
                Label("Pull request: \(link.lastPathComponent)", systemImage: "arrow.triangle.pull")
            }
        }
    }

    private func color(_ status: BackgroundAgentStatus) -> Color {
        switch status {
        case .starting, .working: return .accentColor
        case .needsInput:         return .orange
        case .ready:              return .green
        case .stopped:            return .secondary
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "A", "??": return .green
        case "D":       return .red
        default:        return .orange
        }
    }
}
