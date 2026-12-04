// ClaudeSandboxPluginsDialogs.swift
// Athena — the extension's Sandbox and Plugins dialogs.
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - Sandbox

struct ClaudeSandboxDialogView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var pattern = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Sandbox").font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction).help("Close dialog")
            }
            if let error = appState.claudeSandboxError {
                Text(error).font(.system(size: 11)).foregroundStyle(.red).textSelection(.enabled)
            }
            if let sandbox = appState.claudeSandbox {
                ScrollView { content(sandbox).frame(maxWidth: .infinity, alignment: .leading) }
            } else {
                Text("Loading…").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(width: 520, height: 520)
    }

    @ViewBuilder
    private func content(_ sandbox: ClaudeSandboxDialog) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !sandbox.supported {
                Text("Sandboxing is not available on this platform.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                if sandbox.locked {
                    Text("These settings are set by a higher-priority configuration and cannot be changed here.")
                        .font(.system(size: 11)).foregroundStyle(.orange)
                }
                Text("Mode").font(.system(size: 12, weight: .semibold))
                ForEach(sandbox.modes) { mode in
                    Button { appState.editClaudeSandbox(.object(["mode": .string(mode.value)])) } label: {
                        HStack(alignment: .top) {
                            Image(systemName: sandbox.mode == mode.value ? "largecircle.fill.circle" : "circle")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(mode.label).font(.system(size: 12))
                                Text(mode.detail).font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(sandbox.locked)
                }
                if sandbox.mode != "disabled" {
                    Toggle("Let commands that can't run sandboxed run outside it", isOn: Binding(
                        get: { sandbox.unsandboxedFallback },
                        set: { appState.editClaudeSandbox(.object(["allowUnsandboxedCommands": .bool($0)])) }
                    ))
                    .disabled(sandbox.locked)
                    Text("Excluded commands").font(.system(size: 12, weight: .semibold))
                    Text("Every command Claude runs must run in the sandbox, unless its pattern is excluded below.")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    ForEach(sandbox.excludedCommands, id: \.self) {
                        Text($0).font(.system(size: 11, design: .monospaced))
                    }
                    HStack {
                        TextField("Command pattern to exclude", text: $pattern).textFieldStyle(.roundedBorder)
                        Button("Add") {
                            appState.editClaudeSandbox(.object(["excludeCommand": .string(pattern)]))
                            pattern = ""
                        }
                        .disabled(pattern.trimmingCharacters(in: .whitespaces).isEmpty || sandbox.locked)
                    }
                }
                ForEach(sandbox.restrictions) { restriction in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(restriction.label).font(.system(size: 11, weight: .semibold))
                        Text(restriction.values.joined(separator: ", ")).font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                ForEach(sandbox.problems, id: \.self) {
                    Text($0).font(.system(size: 11)).foregroundStyle(.orange)
                }
            }
        }
    }
}

// MARK: - Plugins

struct ClaudePluginsDialogView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var tab = "installed"
    @State private var search = ""
    @State private var scope = "user"
    @State private var marketplaceSource = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Plugins").font(.headline)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction).help("Close dialog")
            }
            Picker("", selection: $tab) {
                Text("Installed").tag("installed")
                Text("Available").tag("available")
                Text("Marketplaces").tag("marketplaces")
            }
            .pickerStyle(.segmented).labelsHidden()
            if tab != "marketplaces" {
                TextField("Search plugins…", text: $search).textFieldStyle(.roundedBorder)
            }
            if let error = appState.claudePluginsError {
                Text(error).font(.system(size: 11)).foregroundStyle(.red).textSelection(.enabled)
            }
            if let pending = appState.claudePluginPendingCommand {
                VStack(alignment: .leading, spacing: 4) {
                    Text("This plugin's download runs a command from its marketplace. Only accept it if you trust that marketplace.")
                        .font(.system(size: 11))
                    Text(pending.command).font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled)
                    HStack {
                        Button("Run command and install") { appState.acceptClaudePluginCommand() }
                        Button("Cancel") { appState.claudePluginPendingCommand = nil }
                    }
                    .controlSize(.small)
                }
                .padding(8)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            }
            if appState.claudePluginsNeedRestart {
                HStack {
                    Text("Restart Claude to apply plugin changes").font(.system(size: 11))
                    Button("Restart") {
                        appState.claudePluginsNeedRestart = false
                        appState.startClaudeSession(resuming: appState.claudeLastSessionId)
                    }
                    .controlSize(.small)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    switch tab {
                    case "installed":    installed
                    case "marketplaces": marketplaces
                    default:             available
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .frame(width: 560, height: 560)
    }

    @ViewBuilder
    private var marketplaces: some View {
        HStack {
            TextField("GitHub owner/repo, git URL, URL or path", text: $marketplaceSource)
                .textFieldStyle(.roundedBorder)
                .onSubmit(addMarketplace)
            if let busy = appState.claudeMarketplaceBusy[""] {
                Text(busy).font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                Button("Add marketplace", action: addMarketplace)
                    .disabled(marketplaceSource.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .controlSize(.small)
        if let error = appState.claudeMarketplaceError {
            Text(error).font(.system(size: 11)).foregroundStyle(.red).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        if appState.claudeMarketplaces.isEmpty {
            Text("No marketplaces added.").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        ForEach(appState.claudeMarketplaces) { marketplace in
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(marketplace.name).font(.system(size: 12, weight: .medium))
                    Text(marketplace.location).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if let busy = appState.claudeMarketplaceBusy[marketplace.name] {
                    Text(busy).font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Button("Refresh") { appState.refreshClaudeMarketplace(marketplace.name) }
                        .help("Download the marketplace's latest list")
                    Button("Remove", role: .destructive) { appState.removeClaudeMarketplace(marketplace.name) }
                }
            }
            .controlSize(.small)
            .padding(6)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
        }
    }

    private func addMarketplace() {
        let source = marketplaceSource
        marketplaceSource = ""
        appState.addClaudeMarketplace(source)
    }

    private func matches(_ text: String) -> Bool {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        return needle.isEmpty || text.lowercased().contains(needle)
    }

    @ViewBuilder
    private var installed: some View {
        let plugins = appState.claudePluginCatalog.installed.filter { matches($0.id) }
        if plugins.isEmpty {
            Text(appState.claudePluginCatalog.installed.isEmpty ? "Loading available plugins…" : "No matching plugins.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
        ForEach(plugins) { plugin in
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(plugin.id).font(.system(size: 12, weight: .medium))
                    Text("Scope: \(plugin.scope)\(plugin.version.isEmpty ? "" : " · \(plugin.version)")\(plugin.enabled ? "" : " · turned off")")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer()
                if let busy = appState.claudePluginBusy[plugin.id] {
                    Text(busy).font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Button(plugin.enabled ? "Disable" : "Enable") {
                        appState.runClaudePluginCommand([plugin.enabled ? "disable" : "enable", plugin.id, "--scope", plugin.scope],
                                                        busy: plugin.enabled ? "Turning off…" : "Turning on…", pluginId: plugin.id)
                    }
                    Button("Update") {
                        appState.runClaudePluginCommand(["update", plugin.id, "--scope", plugin.scope], busy: "Updating…", pluginId: plugin.id)
                    }
                    .help("Update plugin to the latest version")
                    Button("Uninstall", role: .destructive) {
                        appState.runClaudePluginCommand(["uninstall", plugin.id, "--scope", plugin.scope], busy: "Uninstalling…", pluginId: plugin.id)
                    }
                    .help("Uninstall and remove plugin")
                }
            }
            .controlSize(.small)
            .padding(6)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
        }
    }

    @ViewBuilder
    private var available: some View {
        HStack {
            Text("Install for").font(.system(size: 11))
            Picker("", selection: $scope) {
                Text("Me (all projects)").tag("user")
                Text("This project").tag("project")
                Text("Me, this project only").tag("local")
            }
            .labelsHidden().frame(width: 200)
        }
        let installedIds = Set(appState.claudePluginCatalog.installed.map(\.id))
        let plugins = appState.claudePluginCatalog.available.filter { matches($0.name + " " + $0.description) }.prefix(200)
        if plugins.isEmpty {
            Text("No plugins available. Add a marketplace to discover plugins.").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        ForEach(Array(plugins)) { plugin in
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(plugin.name).font(.system(size: 12, weight: .medium))
                    Text(plugin.description).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2)
                    Text(plugin.marketplace).font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                Spacer()
                if installedIds.contains(plugin.id) {
                    Text("Installed").font(.system(size: 11)).foregroundStyle(.secondary)
                } else if let busy = appState.claudePluginBusy[plugin.id] {
                    Text(busy).font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Button("Install") {
                        appState.runClaudePluginCommand(["install", plugin.id, "--scope", scope], busy: "Installing…", pluginId: plugin.id)
                    }
                    .controlSize(.small)
                }
            }
            .padding(6)
            .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
        }
    }
}
