// ClaudeLoginView.swift
// Athena — the panel's sign-in screen: how to log in, then "Continue in
// browser" with the address to copy and a field for a pasted code.
// Swift 6, strict concurrency.

@preconcurrency import AppKit
import SwiftUI

struct ClaudeLoginView: View {
    @Environment(AppState.self) private var appState
    @State private var code = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: appState.sf(12)) {
                switch appState.claudeLoginStep ?? .choosing {
                case .choosing:                  choosing
                case .startingBrowser, .signingIn: signingIn
                case .continueInBrowser(let url):  continueInBrowser(url)
                }
            }
            .frame(maxWidth: appState.sf(360), alignment: .leading)
            .padding(appState.sf(18))
            .frame(maxWidth: .infinity)
        }
        .font(.system(size: appState.sf(12)))
    }

    // MARK: - Choosing

    private var choosing: some View {
        VStack(alignment: .leading, spacing: appState.sf(10)) {
            Text("Welcome to Claude Code").font(.system(size: appState.sf(15), weight: .semibold))
            Text("Claude Code can be used with your Claude subscription or billed based on API usage through your Console account.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("How do you want to log in?")
            error
            method("Claude.ai Subscription", note: "Use your Claude Pro, Team, or Enterprise subscription", primary: true) {
                appState.startClaudeLogin(.claudeAi)
            }
            method("Anthropic Console", note: "Pay for API usage through your Console account", primary: false) {
                appState.startClaudeLogin(.console)
            }
            method("Bedrock, Foundry, or Vertex ↗", note: "Instructions on how to use API keys or third-party providers.",
                   primary: false) {
                if let url = URL(string: "https://code.claude.com/docs/en/vs-code#use-third-party-providers") {
                    NSWorkspace.shared.open(url)
                }
            }
            cancel
        }
    }

    private func method(_ title: String, note: String, primary: Bool, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: appState.sf(3)) {
            Button(action: action) {
                Text(title).frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(primary ? .accentColor : Color.secondary.opacity(0.35))
            Text(note).font(.system(size: appState.sf(10.5))).foregroundStyle(.secondary)
        }
    }

    // MARK: - Waiting

    private var signingIn: some View {
        VStack(alignment: .leading, spacing: appState.sf(10)) {
            HStack(spacing: appState.sf(6)) {
                ProgressView().controlSize(.small)
                Text("Signing in…")
            }
            error
            Button("Back") { appState.cancelClaudeLogin() }.frame(maxWidth: .infinity)
            cancel
        }
    }

    private func continueInBrowser(_ url: String) -> some View {
        VStack(alignment: .leading, spacing: appState.sf(10)) {
            Text("Continue in browser").font(.system(size: appState.sf(14), weight: .semibold))
            Text("If the browser didn't open, visit this URL:").foregroundStyle(.secondary)
            HStack(spacing: appState.sf(4)) {
                TextField("", text: .constant(url))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: appState.sf(10.5), design: .monospaced))
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                .help("Copy to clipboard")
                .accessibilityLabel("Copy to clipboard")
            }
            Text("Or, paste your authorization code manually:").foregroundStyle(.secondary)
            HStack(spacing: appState.sf(4)) {
                TextField("012345", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submit)
                Button("Continue", action: submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            error
            Button("Back") { appState.cancelClaudeLogin() }.frame(maxWidth: .infinity)
            cancel
        }
    }

    private func submit() {
        let pasted = code
        code = ""
        appState.submitClaudeLoginCode(pasted)
    }

    // MARK: - Shared

    @ViewBuilder private var error: some View {
        if let message = appState.claudeLoginError {
            Text(message)
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Only while signed in (Switch account): there's a conversation to go back to.
    @ViewBuilder private var cancel: some View {
        if appState.claudeAuthStatus?.loggedIn == true {
            Button("Cancel") { appState.dismissClaudeLogin() }.frame(maxWidth: .infinity)
        }
    }
}
