// AppState+ClaudeCustomize.swift
// Athena — the Hooks, Memory and Slash commands dialogs: listed by the
// session, edited with the CLI's `edit-hook`, `edit-memory-settings` and
// `edit-skill-overrides` subcommands, as the extension does.
// Swift 6, strict concurrency.

@preconcurrency import AppKit

/// The Customize dialog on screen.
enum ClaudeCustomizeDialog: String, Sendable, Identifiable {
    case hooks, memory, skills
    var id: String { rawValue }
}

extension AppState {

    func openClaudeCustomize(_ dialog: ClaudeCustomizeDialog) {
        claudeCustomizeError = nil
        claudeCustomizeDialog = dialog
        refreshClaudeCustomize(dialog)
    }

    func refreshClaudeCustomize(_ dialog: ClaudeCustomizeDialog) {
        let service = claudeAgentService
        Task { [weak self] in
            do {
                switch dialog {
                case .hooks:  self?.claudeHooks = try await service.hooksListing()
                case .memory: self?.claudeMemory = try await service.memoryDialog()
                case .skills: self?.claudeSkills = try await service.skills()
                }
            } catch {
                self?.claudeCustomizeError = "Couldn't load: \(Self.claudeRequestFailureText(error))"
            }
        }
    }

    /// Runs `claude <subcommand> --json` with `request`, then re-reads the
    /// dialog. Returns a problem to show, or nil.
    @discardableResult
    func editClaudeCustomize(_ subcommand: String, _ request: JSONValue,
                             refreshing dialog: ClaudeCustomizeDialog) async -> String? {
        do {
            let input = try JSONEncoder().encode(request)
            let reply = try await claudeCLICommandService.edit(subcommand, request: input,
                                                               in: workspace?.rootURL, account: activeClaudeAccount, launch: claudeLaunchSettings)
            // The session re-reads its settings shortly after the file changes.
            let clock = ContinuousClock()
            try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(400)))
            refreshClaudeCustomize(dialog)
            let warnings = (reply?["warnings"]?.arrayValue ?? []).compactMap(\.stringValue)
            return warnings.isEmpty ? nil : warnings.joined(separator: "\n")
        } catch {
            let problem = Self.claudeMCPFailureText(error)
            claudeCustomizeError = problem
            return problem
        }
    }

    // MARK: Hooks

    /// Adds a command hook to `source` (local, project or user settings).
    func addClaudeHook(event: String, matcher: String, command: String, source: String) async -> String? {
        guard !command.trimmingCharacters(in: .whitespaces).isEmpty else { return "Enter a command" }
        return await editClaudeCustomize("edit-hook", .object([
            "op": .string("add"), "source": .string(source), "event": .string(event),
            "matcher": .string(matcher),
            "hook": .object(["type": .string("command"), "command": .string(command)]),
        ]), refreshing: .hooks)
    }

    func removeClaudeHook(_ hook: ClaudeHooksListing.Hook) {
        guard let editable = hook.editable else { return }
        Task {
            await editClaudeCustomize("edit-hook", .object([
                "op": .string("remove"), "source": .string(hook.source), "event": .string(hook.event),
                "target": .object([
                    "event": .string(hook.event),
                    "matcher": editable["matcher"] ?? .string(hook.matcher),
                    "hook": editable["config"] ?? .null,
                ]),
            ]), refreshing: .hooks)
        }
    }

    // MARK: Memory

    /// Opens an instructions file in the editor, creating it when missing.
    func openClaudeMemoryFile(_ file: ClaudeMemoryDialog.File) {
        let url = URL(fileURLWithPath: file.path)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: url.path, contents: Data()) else {
                claudeCustomizeError = "Couldn't create \(file.path)."
                return
            }
        }
        claudeCustomizeDialog = nil
        Task { await openFile(url) }
    }

    func revealClaudeMemoryFolder(_ folder: ClaudeMemoryDialog.File) {
        let url = URL(fileURLWithPath: folder.path)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// `autoMemoryEnabled` / `autoDreamEnabled`.
    func setClaudeMemorySetting(_ setting: String, enabled: Bool) {
        Task {
            await editClaudeCustomize("edit-memory-settings", .object([setting: .bool(enabled)]), refreshing: .memory)
        }
    }

    // MARK: Skills

    /// Moves a skill to its next state (on → name only → user only → off).
    func cycleClaudeSkill(_ skill: ClaudeSkill) {
        var request: [String: JSONValue] = [
            "name": .string(skill.name), "state": .string(ClaudeSkill.nextState(after: skill.state)),
        ]
        if let handles = skill.handles { request["handles"] = handles }
        Task { await editClaudeCustomize("edit-skill-overrides", .object(request), refreshing: .skills) }
    }
}
