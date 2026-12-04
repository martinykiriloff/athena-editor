// ClaudeMCPTests.swift
// Athena — the MCP servers dialog's model: status, actions, `claude mcp add`.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude MCP servers")
struct ClaudeMCPTests {

    private func server(_ text: String) throws -> ClaudeMCPServer {
        ClaudeMCPServer(json: try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)))
    }

    /// Entries as claude 2.1.336's `mcp_status` reports them.
    @Test func readsServers() throws {
        let http = try server(#"{"name":"plugin:vercel:vercel","status":"needs-auth","config":{"type":"http","url":"https://mcp.vercel.com"},"transport":"http","scope":"dynamic","source":"plugin"}"#)
        #expect(http.statusLabel == "Needs Auth")
        #expect(http.statusGlyph == "⚠")
        #expect(http.canAuthenticate)
        #expect(!http.isRemovable, "plugin servers are managed by their plugin")
        #expect(http.target == "https://mcp.vercel.com")

        let local = try server(#"{"name":"db","status":"connected","config":{"type":"stdio","command":"npx","args":["-y","pg-mcp"]},"scope":"local","tools":[{},{}]}"#)
        #expect(local.isRemovable)
        #expect(!local.canAuthenticate)
        #expect(local.target == "npx -y pg-mcp")
        #expect(local.toolCount == 2)
    }

    /// The extension's `claude mcp add` command lines.
    @Test func addArguments() {
        var stdio = ClaudeMCPServerDraft(name: "db", transport: .stdio, target: "npx",
                                         arguments: ["-y", "pg-mcp"], pairs: ["PGURL=postgres://x"], scope: "local")
        #expect(stdio.addArguments == ["mcp", "add", "--scope", "local", "--transport", "stdio",
                                       "--env", "PGURL=postgres://x", "--", "db", "npx", "-y", "pg-mcp"])
        stdio.pairs = ["no equals sign"]
        #expect(stdio.problem == "Not KEY=value: no equals sign")

        let http = ClaudeMCPServerDraft(name: "docs", transport: .http, target: "https://x.dev/mcp",
                                        arguments: ["ignored"], pairs: ["Authorization: Bearer abc"], scope: "user")
        #expect(http.addArguments == ["mcp", "add", "--scope", "user", "--transport", "http",
                                      "--header", "Authorization: Bearer abc", "--", "docs", "https://x.dev/mcp"])
        #expect(ClaudeMCPServerDraft().problem == "Enter a name")
    }

    @Test func secretsAreRedacted() {
        #expect(ClaudeCLICommandService.redact("bad token sk-secret-1 here", secrets: ["sk-secret-1", "ab"])
                == "bad token <redacted> here")
    }

    @Test func menuListsServers() {
        let items = ClaudeCommandMenu.items(thinkingOn: true, focusViewOn: false, cliCommands: [], mcpServers: ["db"])
        #expect(items.contains { $0.label == "MCP servers" && $0.section == .customize })
        #expect(items.contains { $0.label == "db" && $0.section == .mcpServers && $0.detail == "Open MCP server details" })
    }
}
