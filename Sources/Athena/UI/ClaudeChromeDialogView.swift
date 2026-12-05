// ClaudeChromeDialogView.swift
// Athena — the "Claude in Chrome" dialog, with the extension's sections:
// status, the Chrome extension, which browser, and "Enabled by default".
// Swift 6, strict concurrency.

import SwiftUI

struct ClaudeChromeDialogView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Claude in Chrome").font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
                    .accessibilityLabel("Close")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Claude in Chrome works with the Chrome extension to let you control your browser directly from Claude Code. Navigate websites, fill forms, capture screenshots, record GIFs, and debug with console logs and network requests.")
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                    if let error = appState.claudeChromeError { message(error, isError: true) }
                    if let notice = appState.claudeChromeNotice { message(notice, isError: false) }
                    if let dialog = appState.claudeChrome {
                        sections(dialog)
                    } else if appState.claudeChromeError == nil {
                        help("Loading…")
                    }
                    Link("Learn more about Claude in Chrome", destination: ClaudeChromeDialog.learnMoreURL)
                        .font(.system(size: 12))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .frame(width: 520, height: 520)
    }

    @ViewBuilder
    private func sections(_ dialog: ClaudeChromeDialog) -> some View {
        let unavailable = dialog.unavailableReason
        let locked = appState.claudeChromeSaving || unavailable != nil
        let needsExtension = dialog.installed ? "" : " (requires extension)"

        if let unavailable {
            Text(unavailable).font(.system(size: 12)).foregroundStyle(.secondary)
        } else {
            section("Status") {
                status("Claude in Chrome in this session:", dialog.connected ? "Enabled" : "Disabled",
                       color: dialog.connected ? .green : .secondary)
                status("Extension:", dialog.installed ? "Installed" : "Not detected",
                       color: dialog.installed ? .green : .orange)
                if dialog.connected, let browser = dialog.pairedBrowser {
                    status("Browser:", browser, color: .green)
                }
            }
        }

        section("Extension") {
            HStack(spacing: 8) {
                if !dialog.installed {
                    Button("Install Chrome extension") {
                        appState.openClaudeChromeLink(dialog.installURL, installing: true)
                    }
                    .disabled(locked)
                }
                Button("Manage permissions" + needsExtension) {
                    appState.openClaudeChromeLink(dialog.permissionsURL)
                }
                .disabled(locked)
                Button("Reconnect extension" + needsExtension) {
                    appState.openClaudeChromeLink(dialog.reconnectURL, reconnecting: true)
                }
                .disabled(locked)
            }
            if appState.claudeChromeInstallHint {
                help("Once installed, choose \"Reconnect extension\" to connect.")
            }
        }

        if dialog.connected {
            section("Browser") {
                if let error = appState.claudeChromeBrowserError { message(error, isError: true) }
                if let notice = appState.claudeChromeBrowserNotice { message(notice, isError: false) }
                if let browsers = appState.claudeChromeBrowsers {
                    help(ClaudeChromeBrowser.heading(for: browsers))
                    ForEach(browsers) { browser in browserRow(browser, locked: locked) }
                } else if appState.claudeChromeBrowserError == nil {
                    help("Looking for connected browsers…")
                }
            }
        }

        section("Setting") {
            Toggle("Enabled by default", isOn: Binding(
                get: { dialog.enabledByDefault },
                set: { appState.setClaudeChromeEnabledByDefault($0) }))
                .toggleStyle(.switch)
                .disabled(locked)
                .font(.system(size: 12))
            help("When on, Claude in Chrome connects in the sessions open in this window and in every new session, here and outside this editor. When off, it connects here only when you use @browser.")
        }

        if unavailable == nil {
            help("Site-level permissions are inherited from the Chrome extension. Manage permissions in the Chrome extension settings to control which sites Claude can browse, click, and type on.")
        }
    }

    private func browserRow(_ browser: ClaudeChromeBrowser, locked: Bool) -> some View {
        Button {
            appState.selectClaudeChromeBrowser(browser)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(browser.name).font(.system(size: 12.5))
                    Text((browser.osPlatform ?? "unknown OS")
                         + (browser.current ? " · current" : "")
                         + (appState.claudeChromeSwitchingTo == browser.deviceId ? " · switching…" : ""))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if browser.current { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .padding(8)
            .background(Color.secondary.opacity(browser.current ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(locked || appState.claudeChromeSwitchingTo != nil)
        .accessibilityAddTraits(browser.current ? [.isSelected] : [])
    }

    // MARK: - Pieces

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold))
            content()
        }
    }

    private func status(_ label: String, _ value: String, color: Color) -> some View {
        (Text(label + " ") + Text(value).foregroundStyle(color))
            .font(.system(size: 12))
    }

    private func help(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func message(_ text: String, isError: Bool) -> some View {
        Text(text).font(.system(size: 11.5))
            .foregroundStyle(isError ? Color.red : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
