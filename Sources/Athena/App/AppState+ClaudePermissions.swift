// AppState+ClaudePermissions.swift
// Athena — the permission rules dialog: list (list_permission_rules), add and
// remove (`claude edit-permission-rules --json`), as the extension does.
// Swift 6, strict concurrency.

import Foundation

extension AppState {

    func openClaudePermissionsDialog() {
        claudePermissionsDialogOpen = true
        refreshClaudePermissionRules()
    }

    func refreshClaudePermissionRules() {
        let service = claudeAgentService
        Task { [weak self] in
            do {
                self?.claudePermissionRules = try await service.permissionRules()
                self?.claudePermissionsError = nil
            } catch {
                self?.claudePermissionsError = "Couldn't list the permission rules: \(Self.claudeRequestFailureText(error))"
            }
        }
    }

    /// Adds `rule` as allow/ask/deny to user, project or local settings.
    /// Returns a problem to show, or nil when it was saved.
    func addClaudePermissionRule(_ rule: String, behavior: String, destination: String) async -> String? {
        let text = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "Enter a rule, e.g. Bash(npm test) or Read(./src/**)" }
        return await editClaudePermissionRules(["op": "add", "rules": [text], "behavior": behavior, "destination": destination])
    }

    func removeClaudePermissionRule(_ rule: ClaudePermissionRules.Rule) {
        Task {
            if let problem = await editClaudePermissionRules(
                ["op": "remove", "rule": rule.rule, "behavior": rule.behavior, "source": rule.source]
            ) {
                claudePermissionsError = problem
            }
        }
    }

    private func editClaudePermissionRules(_ request: [String: Any]) async -> String? {
        guard let input = try? JSONSerialization.data(withJSONObject: request) else { return "Invalid rule" }
        do {
            let reply = try await claudeCLICommandService.edit("edit-permission-rules", request: input,
                                                               in: workspace?.rootURL, account: activeClaudeAccount, launch: claudeLaunchSettings)
            refreshClaudePermissionRules()
            let warnings = (reply?["warnings"]?.arrayValue ?? []).compactMap(\.stringValue)
            return warnings.isEmpty ? nil : warnings.joined(separator: "\n")
        } catch {
            return Self.claudeMCPFailureText(error)
        }
    }
}
