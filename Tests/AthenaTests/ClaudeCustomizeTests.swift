// ClaudeCustomizeTests.swift
// Athena — Hooks, Memory and Slash commands, as the CLI lists them.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude customize dialogs")
struct ClaudeCustomizeTests {

    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    /// `get_hooks_listing` as claude 2.1.336 answers it.
    @Test func readsHooks() throws {
        let listing = ClaudeHooksListing(json: try json(#"""
        {"events":[{"name":"PreToolUse","summary":"Before tool execution","supportsMatcher":true,"hookCount":1}],
         "hooks":[{"event":"PreToolUse","matcher":"Edit|Write","source":"userSettings","sourceLabel":"User settings (~/.claude/settings.json)","type":"command","displayText":"/x/hook.sh","commandText":"/x/hook.sh","contentLabel":"Command","editable":{"matcher":"Edit|Write","config":{"type":"command","command":"/x/hook.sh"}}}],
         "eventCatalog":[{"name":"PreToolUse","summary":"Before tool execution","supportsMatcher":true},{"name":"Stop","summary":"When Claude stops","supportsMatcher":false}],
         "policy":{"disabledByPolicy":false,"managedOnly":false,"pluginOnly":false,"allDisabled":false,"policyHookCount":0}}
        """#))
        #expect(listing.hooks.count == 1)
        #expect(listing.hooks[0].editable?["config"]?["command"]?.stringValue == "/x/hook.sh")
        #expect(listing.events.map(\.name) == ["PreToolUse", "Stop"])
        #expect(listing.events[1].supportsMatcher == false)
    }

    @Test func readsMemory() throws {
        let memory = ClaudeMemoryDialog(json: try json(#"""
        {"files":[{"kind":"user","path":"/u/CLAUDE.md","label":"User instructions","description":"Saved in ~/.claude/CLAUDE.md","exists":true},
                  {"kind":"project","path":"/p/CLAUDE.md","label":"Project instructions","description":"Saved in ./CLAUDE.md","exists":false}],
         "folders":[{"kind":"auto","path":"/u/memory/","label":"Open auto-memory folder","description":""}],
         "memories":[],"auto_memory":{"enabled":true,"toggleable":true,"status":"on"},
         "auto_dream":{"shown":false,"enabled":false,"toggleable":false,"status":"off","detail":"can't be turned on here"}}
        """#))
        #expect(memory.files.map(\.exists) == [true, false])
        #expect(memory.folders.first?.label == "Open auto-memory folder")
        #expect(memory.autoMemory.enabled && memory.autoMemory.toggleable)
        #expect(memory.autoDream.detail == "can't be turned on here")
    }

    @Test func skillStatesCycleWithTheExtensionsWords() throws {
        let skill = ClaudeSkill(json: try json(#"{"name":"anthropic-skills:aistro","display_name":"aistro","description":"Astrology","source":"claude.ai sync","tokens":280,"state":"on","advertised":true,"handles":{"unqualified_name":"aistro","aliases":["aistro"]}}"#))
        #expect(skill.displayName == "aistro")
        #expect(skill.handles?["unqualified_name"]?.stringValue == "aistro")
        #expect(ClaudeSkill.nextState(after: "on") == "name-only")
        #expect(ClaudeSkill.nextState(after: "off") == "on")
        #expect(ClaudeSkill.stateLabel("user-invocable-only") == "User only")
        #expect(ClaudeSkill.stateDetail("user-invocable-only") == "Yours to invoke; Claude does not see it")
    }

    @Test func menuOffersTheDialogs() {
        let labels = ClaudeCommandMenu.items(thinkingOn: true, focusViewOn: false, cliCommands: []).map(\.label)
        for label in ["Hooks", "Slash commands", "Memory", "Instructions"] { #expect(labels.contains(label), "\(label)") }
    }
}

@Suite("Claude sandbox and plugins")
struct ClaudeSandboxPluginsTests {

    /// `get_sandbox_dialog` as claude 2.1.336 answers it.
    @Test func readsSandbox() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"supported":true,"locked":false,"enabled":false,"mode":"disabled","auto_allow_available":true,"no_sandbox_allowed":true,"unsandboxed_fallback":true,"dependencies":{"errors":[],"warnings":[]},"excluded_commands":["docker *"],"restrictions":{"fs_deny_read":["~/.ssh"],"fs_allow_read":[],"fs_allow_write":[],"fs_deny_write":[],"network_allowed_domains":[],"network_denied_domains":[]}}"#.utf8))
        let sandbox = ClaudeSandboxDialog(json: json)
        #expect(sandbox.modes.map(\.value) == ["auto-allow", "regular", "disabled"])
        #expect(sandbox.modes[1].label == "Sandbox commands, with regular permissions")
        #expect(sandbox.excludedCommands == ["docker *"])
        #expect(sandbox.restrictions.map(\.label) == ["Denied reads"])
    }

    @Test func readsPluginCatalog() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"installed":[{"id":"context7@claude-plugins-official","version":"5f07a0a","scope":"user","enabled":true}],"available":[{"pluginId":"x@m","name":"x","description":"Does x","marketplaceName":"m"}]}"#.utf8))
        let catalog = ClaudePluginCatalog(json: json)
        #expect(catalog.installed.first?.id == "context7@claude-plugins-official")
        #expect(catalog.available.first?.marketplace == "m")
        #expect(AppState.lastJSONLine("progress…\n{\"ok\":true}\n")?["ok"]?.boolValue == true)
    }

    @Test func menuOffersSandboxAndPlugins() {
        let labels = ClaudeCommandMenu.items(thinkingOn: true, focusViewOn: false, cliCommands: []).map(\.label)
        #expect(labels.contains("Sandbox"))
        #expect(labels.contains("Manage plugins"))
    }
}

@Suite("Claude launch settings")
struct ClaudeLaunchSettingsTests {

    @Test func variablesOverrideAndConfigDirMustBeAbsolute() {
        let launch = ClaudeLaunchSettings(environmentVariables: [
            .init(name: "ANTHROPIC_LOG", value: "debug"),
            .init(name: " ", value: "skipped"),
            .init(name: "CLAUDE_CONFIG_DIR", value: "relative/dir"),
        ])
        var env = ["ANTHROPIC_LOG": "info", "CLAUDE_CONFIG_DIR": "/kept"]
        launch.apply(to: &env)
        #expect(env == ["ANTHROPIC_LOG": "debug", "CLAUDE_CONFIG_DIR": "/kept"])

        ClaudeLaunchSettings(environmentVariables: [.init(name: "CLAUDE_CONFIG_DIR", value: "/tmp/cc")]).apply(to: &env)
        #expect(env["CLAUDE_CONFIG_DIR"] == "/tmp/cc")
        #expect(ClaudeLaunchSettings().command(binary: nil, arguments: ["-v"]) == nil)
    }

    @Test func wrapperRunsTheCLIAsItsFirstArgument() {
        let launch = ClaudeLaunchSettings(processWrapper: "/usr/local/bin/wrap")
        let command = launch.command(binary: "/bin/claude", arguments: ["--print"])
        #expect(command?.executable == "/usr/local/bin/wrap")
        #expect(command?.arguments == ["/bin/claude", "--print"])
        #expect(ClaudeLaunchSettings().command(binary: "/bin/claude", arguments: ["--print"])?.executable == "/bin/claude")
    }

    @Test func sessionEnvironmentTakesTheUsersVariablesButTheWorkAccountRoot() throws {
        var config = ClaudeAgentConfig()
        config.launch = ClaudeLaunchSettings(environmentVariables: [
            .init(name: "CLAUDE_CODE_ENTRYPOINT", value: "mine"),
            .init(name: "CLAUDE_CONFIG_DIR", value: "/tmp/theirs"),
        ])
        let env = ClaudeAgentService.environment(for: config, extraPaths: [])
        #expect(env["CLAUDE_CODE_ENTRYPOINT"] == "mine")
        #expect(ClaudeAccount.personal.configDirectory == nil)
        #expect(env["CLAUDE_CONFIG_DIR"] == "/tmp/theirs")
        config.account = .work
        let root = try #require(ClaudeAccount.work.configDirectory)
        #expect(ClaudeAgentService.environment(for: config, extraPaths: [])["CLAUDE_CONFIG_DIR"] == root)
    }

    /// A real `claude --version` through a wrapper script that records how
    /// it was called — no model request.
    @Test func wrapperAndVariablesReachTheProcess() async throws {
        try #require(ClaudeAgentService.resolveBinary("claude", extraPaths: ClaudeAgentService.searchPaths) != nil,
                     "claude CLI not installed")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("athena-wrap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = dir.appendingPathComponent("log").path
        let script = dir.appendingPathComponent("wrap.sh")
        try "#!/bin/sh\necho \"$ATHENA_WRAP_PROBE $1 $2\" > '\(log)'\nexec \"$@\"\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let launch = ClaudeLaunchSettings(environmentVariables: [.init(name: "ATHENA_WRAP_PROBE", value: "seen")],
                                          processWrapper: script.path)
        let output = try await ClaudeCLICommandService().run(["--version"], in: dir, account: .personal, launch: launch)
        #expect(output.contains("Claude Code"))
        let recorded = try String(contentsOfFile: log, encoding: .utf8)
        #expect(recorded.hasPrefix("seen /"))
        #expect(recorded.contains("claude"))
        #expect(recorded.hasSuffix("--version\n"))
        #expect(ClaudeLog.shared.text.contains("Running \(script.path)"), "Show Logs lists the run")
    }
}

@Suite("Claude shortcut settings")
@MainActor
struct ClaudeShortcutSettingsTests {

    @Test func commandNStartsAConversationOnlyWhenTurnedOnAndClaudeHasFocus() async {
        let state = AppState()
        state.showClaudePanel = true
        state.claudeInputFocused = true
        let before = state.claudeConversations.count

        await state.perform(.newFile)
        #expect(state.claudeConversations.count == before, "off by default, as in the extension")

        state.claudeNewConversationShortcut = true
        await state.perform(.newFile)
        #expect(state.claudeConversations.count == before + 1)

        state.claudeInputFocused = false
        await state.perform(.newFile)
        #expect(state.claudeConversations.count == before + 1, "a new file when Claude isn't focused")
        // The new tab started a CLI; it is the active one, which
        // resetClaudeConversations keeps — stop it too.
        state.resetClaudeConversations()
        state.resetClaudeSession()
    }

    @Test func reopenShortcutCanBeTurnedOff() async {
        let state = AppState()
        state.claudeClosedSessionIds = ["s1"]
        state.claudeLastClosedWasConversation = true
        state.claudeReopenClosedSessionShortcut = false
        await state.perform(.reopenClosedTab)
        #expect(state.claudeClosedSessionIds == ["s1"], "falls through to reopening a closed editor")
        #expect(state.statusMessage == "No closed editors to reopen")
    }
}

@Suite("Claude sign-in")
@MainActor
struct ClaudeSignInTests {

    /// `claude auth status --json` as 2.1.337 prints it (values changed).
    @Test func readsAuthStatus() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","email":"dev@example.com","orgName":"Example","subscriptionType":"max"}"#.utf8))
        let status = try #require(ClaudeAuthStatus(json: json))
        #expect(status == ClaudeAuthStatus(loggedIn: true, authMethod: "claude.ai", email: "dev@example.com",
                                           orgName: "Example", subscriptionType: "max"))
        #expect(ClaudeAuthStatus(json: .object([:])) == nil)
        let out = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"loggedIn":false,"authMethod":"none"}"#.utf8))
        #expect(ClaudeAuthStatus(json: out)?.loggedIn == false)
        // Pretty-printed, as the CLI prints it.
        #expect(AppState.jsonOutput("{\n  \"loggedIn\": true\n}\n")?["loggedIn"]?.boolValue == true)
    }

    @Test func pastedCodeSplitsAtTheFirstHash() {
        #expect(AppState.splitSignInCode(" abc#xyz ")! == ("abc", "xyz"))
        #expect(AppState.splitSignInCode("abc")! == ("abc", ""))
        #expect(AppState.splitSignInCode("a#b#c")! == ("a", "b#c"))
        #expect(AppState.splitSignInCode("  ") == nil)
    }

    @Test func menuOffersSwitchAccountAndSignOutWhenSignedIn() {
        let signedOut = ClaudeCommandMenu.items(thinkingOn: false, focusViewOn: false, cliCommands: []).map(\.label)
        #expect(signedOut.contains("Switch account"))
        #expect(!signedOut.contains("Sign out"))
        let signedIn = ClaudeCommandMenu.items(thinkingOn: false, focusViewOn: false, cliCommands: [], signedIn: true)
        #expect(signedIn.first { $0.label == "Sign out" }?.section == .settings)
    }

    @Test func slashLoginShowsTheSignInScreen() {
        let state = AppState()
        state.claudeEventTask = Task {}
        state.sendClaudeMessage("/login")
        #expect(state.claudeLoginStep == .choosing)
        #expect(state.claudeTimeline.isEmpty, "handled by the panel, not sent")
        state.claudeAuthStatus = ClaudeAuthStatus(loggedIn: true)
        state.dismissClaudeLogin()
        #expect(state.claudeLoginStep == nil)
    }
}

@Suite("Claude log")
struct ClaudeLogTests {

    @Test func keepsTheNewestLinesStampedAndLevelled() {
        let log = ClaudeLog(limit: 3)
        log.info("one")
        log.error("two\nthree")
        log.warning("four")
        log.info("   ")
        let lines = log.text.split(separator: "\n")
        #expect(lines.count == 3)
        #expect(lines[0].hasSuffix("[error] two"))
        #expect(lines[1].hasSuffix("[error] three"), "each line of a message is its own entry")
        #expect(lines[2].hasSuffix("[warning] four"))
        #expect(lines[0].range(of: #"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3} "#, options: .regularExpression) != nil)
        log.clear()
        #expect(log.count == 0)
    }

    @Test func commandLinesQuoteWhatAShellWouldSplit() {
        #expect(ClaudeLog.commandLine("/bin/claude", ["--print", "a b", "it's", ""]) == #"/bin/claude --print 'a b' 'it'\''s' ''"#)
    }

    @Test func showLogsIsInTheCommandPalette() {
        #expect(KeyBinding.vscodeDefaults.contains { $0.action == .claudeShowLogs && $0.combo == nil })
        #expect(KeyAction.claudeShowLogs.displayName == "Claude: Show Logs")
    }
}

@Suite("Claude @-mention files")
struct ClaudeMentionFilesTests {

    @Test func ripgrepFlagsFollowTheSetting() {
        let on = ClaudeMentionFileService.ripgrepArguments(respectGitIgnore: true)
        #expect(Array(on.prefix(3)) == ["--files", "--follow", "--hidden"])
        #expect(!on.contains("--no-ignore-vcs"))
        #expect(on.contains("!**/node_modules"))
        #expect(ClaudeMentionFileService.ripgrepArguments(respectGitIgnore: false).contains("--no-ignore-vcs"))
    }

    @Test func foldersComeFromTheFilePaths() {
        #expect(ClaudeMentionFileService.withFolders(["a.txt", "src/ui/b.swift", "src/c.swift"])
                == ["src/", "src/ui/", "a.txt", "src/ui/b.swift", "src/c.swift"])
    }

    @Test func emptyQueryListsTheTopLevelAndATypedFolderNarrows() {
        let root = URL(fileURLWithPath: "/w")
        let entries = ClaudeMentionFileService.entries(
            ClaudeMentionFileService.withFolders(["README.md", "src/app.swift", "tests/app.swift"]), root: root)
        let top = ClaudeMentionFileService.matches(entries, query: "")
        #expect(top.map(\.relativePath) == ["README.md", "src", "tests"])
        #expect(top[1].file.isDirectory && top[1].name == "src")
        let narrowed = ClaudeMentionFileService.matches(entries, query: "src/app")
        #expect(narrowed.map(\.relativePath) == ["src/app.swift"])
        #expect(ClaudeContextRef(url: root.appendingPathComponent("src"), kind: .folder).promptFragment(relativeTo: root) == "@src/")
    }

    /// Real ripgrep over a real repository: ignored files stay out unless
    /// the setting is off.
    @Test func gitIgnoredFilesOnlyWhenTheSettingIsOff() async throws {
        try #require(ClaudeMentionFileService.ripgrep() != nil, "neither ripgrep nor the Claude CLI is installed")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("athena-mention-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("dist"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "dist/\n".write(to: dir.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "x".write(to: dir.appendingPathComponent("dist/bundle.js"), atomically: true, encoding: .utf8)
        try "x".write(to: dir.appendingPathComponent("app.js"), atomically: true, encoding: .utf8)
        try "x".write(to: dir.appendingPathComponent(".env.example"), atomically: true, encoding: .utf8)

        let service = ClaudeMentionFileService()
        let respected = try #require(await service.list(root: dir, respectGitIgnore: true))
        #expect(Set(respected) == ["app.js", ".gitignore", ".env.example"])
        let all = try #require(await service.list(root: dir, respectGitIgnore: false))
        #expect(all.contains("dist/bundle.js") && all.contains("dist/"))
    }
}

@Suite("Claude sandbox network prompt")
struct ClaudeSandboxNetworkPromptTests {

    /// The shape the extension renders: tool SandboxNetworkAccess, input.host.
    @Test func asksAboutTheHost() throws {
        var decoder = ClaudeStreamDecoder()
        let events = decoder.decode(line: #"{"type":"control_request","request_id":"n1","request":{"subtype":"can_use_tool","tool_name":"SandboxNetworkAccess","display_name":"SandboxNetworkAccess","input":{"host":"registry.npmjs.org"},"tool_use_id":"toolu_n1"}}"#)
        guard case .permissionRequest(let request) = try #require(events.first) else {
            Issue.record("not a permission request"); return
        }
        #expect(ClaudePermissionPrompt(request: request).title == "Allow network connection to this host?")
        #expect(request.previewCall.displayName == "Network Access")
        #expect(request.previewCall.summary == "registry.npmjs.org")
    }
}

@Suite("Claude plugin marketplaces")
@MainActor
struct ClaudeMarketplaceTests {

    /// `claude plugin marketplace list --json` as 2.1.337 prints it (paths shortened).
    @Test func readsTheList() throws {
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(#"[{"name":"claude-plugins-official","source":"github","repo":"anthropics/claude-plugins-official","installLocation":"/u/.claude/plugins/marketplaces/claude-plugins-official"},{"name":"local","source":"directory","path":"/u/mk","installLocation":"/u/mk"}]"#.utf8))
        #expect(ClaudeMarketplace.list(json) == [
            ClaudeMarketplace(name: "claude-plugins-official", location: "anthropics/claude-plugins-official"),
            ClaudeMarketplace(name: "local", location: "/u/mk"),
        ])
    }

    /// A source that doesn't exist: the CLI refuses and nothing is written.
    @Test func aBadSourceSaysWhy() async throws {
        try #require(ClaudeAgentService.resolveBinary("claude", extraPaths: ClaudeAgentService.searchPaths) != nil,
                     "claude CLI not installed")
        let state = AppState()
        state.addClaudeMarketplace("/nonexistent/athena-marketplace-\(UUID().uuidString)")
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(60)
        while state.claudeMarketplaceError == nil, clock.now < deadline {
            try await clock.sleep(until: clock.now + .milliseconds(100))
        }
        let error = try #require(state.claudeMarketplaceError)
        #expect(error.hasPrefix("This marketplace wasn't added."))
        #expect(state.claudeMarketplaceBusy.isEmpty)
    }
}

@Suite("Claude worktrees")
@MainActor
struct ClaudeWorktreeTests {

    @Test func namesFollowTheExtensionsRules() {
        #expect(ClaudeWorktreeService.validate("my-feature") == nil)
        #expect(ClaudeWorktreeService.validate("") == "Name is required")
        #expect(ClaudeWorktreeService.validate("a b") == "Only letters, numbers, dots, hyphens, and underscores")
        #expect(ClaudeWorktreeService.validate("a..b") == #"Name cannot be "." or ".." or contain "..""#)
        #expect(ClaudeWorktreeService.validate("x.lock") == #"Name cannot end with "." or ".lock""#)
        #expect(ClaudeWorktreeService.validate(".GIT") == #"Name cannot be ".git""#)
        #expect(ClaudeWorktreeService.validate(String(repeating: "a", count: 65)) == "Name must be 64 characters or fewer")
    }

    private func git(_ args: [String], in dir: URL) async throws {
        let result = try await ProcessCapture.run(executable: URL(fileURLWithPath: "/usr/bin/git"),
                                                  arguments: ["-c", "user.name=Athena Tests", "-c", "user.email=tests@example.invalid"] + args,
                                                  cwd: dir)
        #expect(result.status == 0, "git \(args.joined(separator: " ")): \(result.stderr)")
    }

    /// Real git: the worktree is made, found again, and a branch left from
    /// an earlier worktree is reused with its commits.
    @Test func createsReusesAndKeepsAnExistingBranch() async throws {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("athena-wt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: repo) }
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try await git(["init", "-q", "-b", "main"], in: repo)
        try "x".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try await git(["add", "."], in: repo)
        try await git(["commit", "-q", "-m", "first"], in: repo)

        let service = ClaudeWorktreeService()
        let path = try await service.create(name: "feat", from: repo)
        #expect(path.path.hasSuffix(".claude/worktrees/feat"))
        #expect(FileManager.default.fileExists(atPath: path.appendingPathComponent("a.txt").path))
        #expect(try await service.create(name: "feat", from: repo) == path, "made once, found after")

        // Work on the branch, drop the worktree, make it again: the commit stays.
        try "y".write(to: path.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        try await git(["add", "."], in: path)
        try await git(["commit", "-q", "-m", "work"], in: path)
        try await git(["worktree", "remove", path.path], in: repo)
        let again = try await service.create(name: "feat", from: repo)
        #expect(FileManager.default.fileExists(atPath: again.appendingPathComponent("b.txt").path))

        await #expect(throws: ClaudeWorktreeError.notARepository) {
            try await service.create(name: "x", from: FileManager.default.temporaryDirectory)
        }
    }

    @Test func openingTheWorktreeKeepsItsTab() {
        let state = AppState()
        let dir = URL(fileURLWithPath: "/tmp/athena-wt-open")
        state.claudeActiveConversation.workingDirectory = dir
        state.claudeActiveConversation.claudeLastSessionId = "s"
        state.claudeWorkspaceWillChange(to: dir)
        #expect(state.claudeActiveConversation.workingDirectory == nil)
        #expect(state.claudeActiveConversation.claudeLastSessionId == "s")
    }
}
