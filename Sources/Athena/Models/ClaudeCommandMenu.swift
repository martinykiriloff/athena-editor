// ClaudeCommandMenu.swift
// Athena — the Claude panel's command menu ("/"), section by section as in
// the extension.
// Swift 6, strict concurrency.

import Foundation

/// The menu's sections, in the extension's order.
enum ClaudeMenuSection: Int, CaseIterable, Sendable, Comparable {
    case context, model, customize, settings, slashCommands, support, mcpServers

    var title: String {
        switch self {
        case .context:       return "Context"
        case .model:         return "Model"
        case .customize:     return "Customize"
        case .settings:      return "Settings"
        case .slashCommands: return "Slash Commands"
        case .support:       return "Support"
        case .mcpServers:    return "MCP servers"
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// What a menu entry does. Entries appear only once what they lead to works.
enum ClaudeMenuAction: Hashable, Sendable {
    case attachFile, mentionFile, rewind, exportConversation, bookmarks
    case clearConversation, newConversation, resumeConversation
    case switchModel, accountUsage, thinking, effort, fastMode
    case status, outputStyles, instructions, openInTerminal, mcpServers, permissions
    case hooks, memory, slashCommands, sandbox, plugins, chrome
    case mcpServer(String)
    case generalConfig, focusView, switchAccount, signOut
    case helpDocs
    case feedback, sideQuestion
}

struct ClaudeMenuItem: Identifiable, Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        case action(ClaudeMenuAction)
        /// A CLI slash command: picking it puts `/name` in the input.
        case command(ClaudeSlashCommand)
    }

    let id: String
    let section: ClaudeMenuSection
    let label: String
    let detail: String
    let kind: Kind
    /// For switches (Thinking, Focus view): whether it's on.
    var isOn: Bool?
    /// Grey text after the label: Effort's "(High)".
    var labelSuffix: String? = nil
    /// Offered only once the user types a filter (New and Resume
    /// conversation), as in the extension.
    var filterOnly = false

    /// Switches and Effort stay in the open menu when picked.
    var keepsMenuOpen: Bool { isOn != nil || kind == .action(.effort) }
}

enum ClaudeCommandMenu {

    /// Everything the menu offers right now.
    /// The extension's effort names.
    static func effortName(_ level: String?) -> String {
        switch level {
        case "low": return "Low"
        case "medium": return "Medium"
        case "high": return "High"
        case "xhigh": return "Extra high"
        case "max": return "Max"
        default: return "Auto"
        }
    }

    static func items(thinkingOn: Bool, focusViewOn: Bool, cliCommands: [ClaudeSlashCommand],
                      effortLevel: String? = nil, effortAvailable: Bool = false,
                      fastModeAvailable: Bool = false, mcpServers: [String] = [],
                      signedIn: Bool = false, chromeAvailable: Bool = false,
                      thinkingAvailable: Bool = true) -> [ClaudeMenuItem] {
        func action(_ section: ClaudeMenuSection, _ label: String, _ detail: String, _ action: ClaudeMenuAction,
                    isOn: Bool? = nil, filterOnly: Bool = false) -> ClaudeMenuItem {
            ClaudeMenuItem(id: "action:\(label)", section: section, label: label, detail: detail,
                           kind: .action(action), isOn: isOn, filterOnly: filterOnly)
        }
        // The extension's order, section by section.
        var items: [ClaudeMenuItem] = [
            action(.context, "Attach file…", "Upload a file to include in conversation", .attachFile),
            action(.context, "Mention file from this project…", "Reference a project file with @mention", .mentionFile),
            action(.context, "Clear conversation", "Start a new conversation", .clearConversation),
            action(.context, "Rewind", "Restore code and conversation to an earlier point", .rewind),
            action(.context, "Bookmarks", "Show your bookmarked responses beside the conversation", .bookmarks),
            action(.context, "Export conversation", "Copy the conversation as plain text or save it to a file", .exportConversation),
            action(.context, "New conversation", "Open a new conversation in a new tab or the sidebar", .newConversation,
                   filterOnly: true),
            action(.context, "Resume conversation", "Continue a previous conversation", .resumeConversation,
                   filterOnly: true),

            action(.model, "Switch model…", "Change the AI model", .switchModel),
        ]
        if effortAvailable {
            // Picking it moves to the next level; the menu stays open.
            items.append(ClaudeMenuItem(id: "action:Effort", section: .model, label: "Effort",
                                        detail: "Set how hard the model tries", kind: .action(.effort), isOn: nil,
                                        labelSuffix: "(\(effortName(effortLevel)))"))
        }
        items.append(action(.model, "Account & usage…", "View account info and usage", .accountUsage))
        // Only for models that can think less, as in the extension.
        if thinkingAvailable {
            items.append(action(.model, "Thinking", "Toggle extended thinking mode", .thinking, isOn: thinkingOn))
        }
        if fastModeAvailable {
            items.append(action(.model, "Toggle fast mode", "Toggle fast mode for faster responses", .fastMode))
        }
        items += [
            action(.customize, "Output styles", "Change response formatting style", .outputStyles),
            action(.customize, "MCP servers", "Configure Model Context Protocol servers", .mcpServers),
            action(.customize, "Hooks", "View and edit hooks", .hooks),
            action(.customize, "Permissions", "View and edit permission rules", .permissions),
            action(.customize, "Status", "Version, session, account, model and server details", .status),
            action(.customize, "Sandbox", "View and change how commands are sandboxed", .sandbox),
            action(.customize, "Slash commands", "Browse slash commands", .slashCommands),
            action(.customize, "Memory", "View and manage what Claude remembers about this project", .memory),
            action(.customize, "Instructions", "Edit CLAUDE.md files", .instructions),
            action(.customize, "Manage plugins", "Install, enable, or disable plugins", .plugins),
            action(.customize, "Open Claude in Terminal", "Open a new Claude instance in the Terminal", .openInTerminal),
        ]
        // Behind a claude.ai sign-in, as in the extension.
        if chromeAvailable {
            items.append(action(.customize, "Claude in Chrome", "Open Claude in Chrome settings", .chrome))
        }
        items.append(action(.settings, "Switch account", "Log in with a different account", .switchAccount))
        if signedIn {
            items.append(action(.settings, "Sign out", "Sign out of Claude on this computer", .signOut))
        }
        items += [
            action(.settings, "General config…", "Open Claude Code Extension configuration", .generalConfig),
            action(.settings, "Focus view", "Show only your prompts and Claude's responses", .focusView, isOn: focusViewOn),

            action(.slashCommands, "/btw", "Ask a quick side question without interrupting the main conversation", .sideQuestion),
            action(.slashCommands, "/feedback", "Send feedback to Anthropic or report a bug", .feedback),

            action(.support, "View help docs", "Open help documentation", .helpDocs),
        ]
        // One row per server, as the extension's "MCP servers" section.
        items += mcpServers.map { name in
            ClaudeMenuItem(id: "mcp:\(name)", section: .mcpServers, label: name,
                           detail: "Open MCP server details", kind: .action(.mcpServer(name)))
        }
        // The CLI's own commands, except those the panel answers itself.
        let local: Set<String> = ["feedback", "bug", "clear", "new", "plan", "copy", "export", "rewind", "btw",
                                  "login", "logout"]
        items += cliCommands.filter { !local.contains($0.name) }.map { command in
            ClaudeMenuItem(id: "command:\(command.name)", section: .slashCommands, label: command.trigger,
                           detail: command.description, kind: .command(command))
        }
        return items
    }

    /// Entries whose label or description contains the query, sections in
    /// order, each section's entries in theirs.
    static func filter(_ items: [ClaudeMenuItem], query: String) -> [ClaudeMenuItem] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        let matching = needle.isEmpty ? items.filter { !$0.filterOnly } : items.filter {
            $0.label.lowercased().contains(needle) || $0.detail.lowercased().contains(needle)
                || $0.label.lowercased().replacingOccurrences(of: "/", with: "").hasPrefix(needle)
        }
        return matching.enumerated().sorted { a, b in
            a.element.section == b.element.section ? a.offset < b.offset : a.element.section < b.element.section
        }.map(\.element)
    }
}
