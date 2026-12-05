// ClaudeChrome.swift
// Athena — Claude in Chrome as the CLI reports it (`get_chrome_dialog`,
// `get_chrome_browsers`), and the extension's words for each state.
// Swift 6, strict concurrency.

import Foundation

/// The state the terminal's /chrome dialog shows.
struct ClaudeChromeDialog: Sendable, Equatable {
    var allowed: Bool
    var subscriber: Bool
    var wsl: Bool
    /// The Chrome extension is installed.
    var installed: Bool
    /// Claude in Chrome is connected in this session.
    var connected: Bool
    var pairedBrowser: String?
    /// "Enabled by default" (`claudeInChromeDefaultEnabled`).
    var enabledByDefault: Bool
    /// Whether a session connects it as it starts.
    var atStartup: Bool
    var installURL: URL?
    var reconnectURL: URL?
    var permissionsURL: URL?

    /// The MCP server a session adds to use Chrome.
    static let serverName = "claude-in-chrome"
    static let learnMoreURL = URL(string: "https://code.claude.com/docs/en/chrome")!

    init(json: JSONValue) {
        allowed = json["allowed"]?.boolValue ?? false
        subscriber = json["subscriber"]?.boolValue ?? false
        wsl = json["wsl"]?.boolValue ?? false
        installed = json["installed"]?.boolValue ?? false
        connected = json["connected"]?.boolValue ?? false
        pairedBrowser = json["paired_browser"]?.stringValue
        enabledByDefault = json["enabled_by_default"]?.boolValue ?? false
        atStartup = json["at_startup"]?.boolValue ?? false
        let urls = json["urls"]
        installURL = urls?["install"]?.stringValue.flatMap(Self.webURL)
        reconnectURL = urls?["reconnect"]?.stringValue.flatMap(Self.webURL)
        permissionsURL = urls?["permissions"]?.stringValue.flatMap(Self.webURL)
    }

    /// Why it can't be used here, in the extension's words; nil when it can.
    var unavailableReason: String? {
        if !allowed { return "Claude in Chrome is turned off by your organization." }
        if wsl { return "Claude in Chrome is not supported in WSL at this time." }
        if !subscriber { return "Claude in Chrome requires a claude.ai subscription." }
        return nil
    }

    /// Only web links are opened.
    private static func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https" || url.scheme == "http" else { return nil }
        return url
    }

    /// A prompt asks for the browser: `@browser` on its own (the
    /// extension's tab forms, `@browser:…`, point at VS Code's tabs).
    static func mentionsBrowser(_ text: String) -> Bool {
        text.range(of: #"@browser(?=\s|$)"#, options: .regularExpression) != nil
    }

    /// Sent with a prompt that asks for the browser. The Chrome server
    /// gives Claude its own guide to the tools.
    static let browserInstruction = "The user asked to use the browser for this request. Use the Claude in Chrome tools (mcp__claude-in-chrome__*) to work in their Chrome browser."

    /// An error as the dialog shows it.
    static func errorText(_ message: String) -> String {
        message.contains("not available in a cloud-hosted session")
            ? "Claude in Chrome can't be set up from here while this session runs in the cloud."
            : message
    }
}

/// One browser the session's Claude in Chrome server can drive.
struct ClaudeChromeBrowser: Sendable, Equatable, Identifiable {
    let deviceId: String
    let name: String
    let osPlatform: String?
    var current: Bool
    var id: String { deviceId }

    static func list(_ json: JSONValue) -> [ClaudeChromeBrowser] {
        (json["browsers"]?.arrayValue ?? []).compactMap { item in
            guard let id = item["device_id"]?.stringValue else { return nil }
            return ClaudeChromeBrowser(deviceId: id, name: item["name"]?.stringValue ?? id,
                                       osPlatform: item["os_platform"]?.stringValue,
                                       current: item["current"]?.boolValue ?? false)
        }
    }

    /// The line above the list.
    static func heading(for browsers: [ClaudeChromeBrowser]) -> String {
        switch browsers.count {
        case 0: return "No browsers are connected. Open Chrome with the Claude extension and make sure you're signed in to the same claude.ai account."
        case 1: return "One browser is connected:"
        default: return "Choose which browser to use (\(browsers.count) connected):"
        }
    }
}
