// ClaudeInfoDialogs.swift
// Athena — the extension's read-only dialogs: Status, Account & Usage,
// Context usage. Each asks the CLI when it opens.
// Swift 6, strict concurrency.

import SwiftUI

/// Hosts whichever dialog `claudeInfoDialog` names.
struct ClaudeInfoDialogHost: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let dialog: ClaudeInfoDialog

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
            }
            ScrollView {
                Group {
                    switch dialog {
                    case .status:       ClaudeStatusContent()
                    case .accountUsage: ClaudeAccountUsageContent()
                    case .context:      ClaudeContextContent(onCompact: { dismiss() })
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .frame(width: 420, height: 460)
    }

    private var title: String {
        switch dialog {
        case .status:       return "Status"
        case .accountUsage: return "Account & Usage"
        case .context:      return "Context usage"
        }
    }
}

// MARK: - Shared

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.system(size: 12))
    }
}

private struct InfoSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold))
            content
        }
        .padding(.bottom, 8)
    }
}

/// Loads once on appear; Retry reloads.
private enum Load<Value> {
    case loading
    case loaded(Value)
    case failed(String)
}

private struct RetryRow: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        HStack {
            Text(message).font(.system(size: 12)).foregroundStyle(.secondary)
            Button("Retry", action: retry)
        }
    }
}

// MARK: - Status

private struct ClaudeStatusContent: View {
    @Environment(AppState.self) private var appState
    @State private var state: Load<[ClaudeStatusSection]> = .loading
    @State private var attempt = 0

    var body: some View {
        Group {
            switch state {
            case .loading:
                Text("Loading…").font(.system(size: 12)).foregroundStyle(.secondary)
            case .failed(let reason):
                RetryRow(message: "Failed to get the status: \(reason)") { attempt += 1 }
            case .loaded(let sections):
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(sections) { section in
                        InfoSection(title: section.title) {
                            ForEach(section.rows) { InfoRow(label: $0.label, value: $0.value) }
                        }
                    }
                }
            }
        }
        .task(id: attempt) {
            state = .loading
            do { state = .loaded(try await appState.claudeAgentService.status()) }
            catch { state = .failed(AppState.claudeRequestFailureText(error)) }
        }
    }
}

// MARK: - Account & Usage

private struct ClaudeAccountUsageContent: View {
    @Environment(AppState.self) private var appState
    @State private var state: Load<ClaudeUsage> = .loading
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let account = appState.claudeAccountInfo
            let claudeAI = appState.claudeAuthMethodLabel == "Claude AI"
            InfoSection(title: "Account") {
                InfoRow(label: "Auth method", value: appState.claudeAuthMethodLabel)
                if claudeAI, let email = account.email { InfoRow(label: "Email", value: email) }
                if claudeAI, let organization = account.organization { InfoRow(label: "Organization", value: organization) }
                if claudeAI, let plan = account.subscriptionType { InfoRow(label: "Plan", value: plan) }
            }
            InfoSection(title: "Usage") {
                switch state {
                case .loading:
                    Text("Loading usage data…").font(.system(size: 12)).foregroundStyle(.secondary)
                case .failed:
                    RetryRow(message: "Failed to load usage data") { attempt += 1 }
                case .loaded(let usage):
                    if usage.rateLimitsAvailable && claudeAI && !usage.windows.isEmpty {
                        ForEach(usage.windows) { UsageBar(window: $0) }
                    } else if let session = usage.session, !claudeAI {
                        SessionUsageRows(session: session)
                    } else {
                        Text("Plan limits aren't available for this login method.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                if claudeAI {
                    Link("Manage usage on claude.ai",
                         destination: AppState.claudeUsageURL(subscription: account.subscriptionType))
                        .font(.system(size: 12))
                }
            }
            switch state {
            case .loading:
                ClaudeUsageAttributionView(behaviors: nil, loading: true)
            case .loaded(let usage) where claudeAI:
                ClaudeUsageAttributionView(behaviors: usage.behaviors, loading: false)
            default:
                EmptyView()
            }
        }
        .task(id: attempt) {
            state = .loading
            do { state = .loaded(try await appState.claudeAgentService.usage()) }
            catch { state = .failed(AppState.claudeRequestFailureText(error)) }
        }
    }
}

private struct UsageBar: View {
    let window: ClaudeUsage.Window

    var body: some View {
        let percent = min(100, max(0, window.utilization))
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(window.label)
                Spacer()
                Text("\(Int(percent))%").monospacedDigit()
            }
            .font(.system(size: 12))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.2))
                    Capsule().fill(percent >= 80 ? Color.orange : Color.accentColor)
                        .frame(width: proxy.size.width * percent / 100)
                }
            }
            .frame(height: 6)
            if let resets = window.resetsAt {
                Text("Resets \(ClaudeUsage.resetText(resets))").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct SessionUsageRows: View {
    let session: ClaudeUsage.Session

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Session").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            InfoRow(label: "Total cost", value: String(format: "$%.4f", session.costUSD))
            InfoRow(label: "Total duration (API)", value: Self.duration(session.apiDurationMs))
            InfoRow(label: "Total duration (wall)", value: Self.duration(session.durationMs))
            InfoRow(label: "Total code changes",
                    value: "\(session.linesAdded) line\(session.linesAdded == 1 ? "" : "s") added, "
                        + "\(session.linesRemoved) line\(session.linesRemoved == 1 ? "" : "s") removed")
            Text("Usage by model").font(.system(size: 12)).foregroundStyle(.secondary)
            ForEach(session.models) { model in
                InfoRow(label: model.model,
                        value: "\(model.inputTokens) in, \(model.outputTokens) out, "
                            + "\(model.cacheReadTokens) cache read, \(model.cacheWriteTokens) cache write")
            }
        }
    }

    static func duration(_ ms: Int) -> String {
        let seconds = ms / 1000
        return seconds >= 60 ? "\(seconds / 60)m \(seconds % 60)s" : "\(seconds)s"
    }
}

// MARK: - Context usage

private struct ClaudeContextContent: View {
    @Environment(AppState.self) private var appState
    let onCompact: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let usage = appState.claudeContextUsage {
                Text("\(usage.totalTokens.formatted()) of \(usage.maxTokens.formatted()) tokens "
                     + "(\(Int(usage.fraction * 100))%)")
                    .font(.system(size: 12))
                ForEach(usage.categories.filter { $0.tokens > 0 }) { category in
                    let share = usage.maxTokens > 0 ? Double(category.tokens) / Double(usage.maxTokens) : 0
                    HStack {
                        Text(category.name)
                            .foregroundStyle(category.kind == "free" ? .secondary : .primary)
                        Spacer()
                        Text(category.tokens.formatted()).monospacedDigit().foregroundStyle(.secondary)
                        Text(String(format: "%.1f%%", share * 100)).monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                    .font(.system(size: 12))
                }
                Button("Compact now") {
                    onCompact()
                    appState.compactClaudeConversation()
                }
                .disabled(appState.claudeIsStreaming)
                .help("Summarise the conversation so far to free up context")
            } else {
                Text("Context usage appears after the first reply.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .task { appState.refreshClaudeContextUsage() }
    }
}

// MARK: - Output styles

/// "Select an output style": the CLI's styles; the pick is saved for this
/// project, as in the extension.
struct ClaudeOutputStylePicker: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Select an output style").font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
            }
            if appState.claudeOutputStyles.isEmpty {
                Text("No output styles available").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                ForEach(appState.claudeOutputStyles, id: \.self) { style in
                    Button {
                        appState.setClaudeOutputStyle(style)
                        dismiss()
                    } label: {
                        HStack {
                            Text(style == "default" ? "Default" : style).font(.system(size: 12.5))
                            Spacer()
                            if style == (appState.claudeOutputStyle ?? "default") {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(8)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Button {
                appState.claudeOutputStyleBuilderOpen = true
            } label: {
                HStack {
                    Image(systemName: "plus")
                    Text("Build a custom style").font(.system(size: 12.5))
                    Spacer()
                }
                .padding(8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            Text("Saved for this project. Your own styles live in ~/.claude/output-styles.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 360)
    }
}
