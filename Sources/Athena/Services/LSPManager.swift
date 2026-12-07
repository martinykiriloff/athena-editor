// LSPManager.swift
// Athena — manages language-server process lifecycle and JSON-RPC 2.0 communication.
// Swift 6, strict concurrency.

import Foundation

// MARK: - LSP transport types

/// One running language-server process with its stdio handles and in-flight
/// pending requests keyed by their JSON-RPC id.
private struct LSPServerProcess {
    var process: Process
    var stdinHandle: FileHandle
    var stdoutHandle: FileHandle
    var nextId: Int = 1
    /// Continuations waiting for a specific response id.
    var pending: [Int: CheckedContinuation<Data, Error>] = [:]
}

// MARK: - LSPManager

actor LSPManager {

    /// How long any single request waits for its reply. Generous enough for
    /// a cold `initialize` on a large project, short enough that a wedged
    /// server frees the caller in the same session.
    static let requestTimeout: Duration = .seconds(10)

    // MARK: State

    private var servers: [Language: LSPServerProcess] = [:]
    /// User-configured launch commands (Settings -> Language Servers).
    private var serverOverrides: [Language: LanguageServerOverride] = [:]
    /// Continuation feeding `diagnosticsStream()`; nil until a consumer subscribes.
    private var diagnosticsContinuation: AsyncStream<(URL, [Diagnostic])>.Continuation?
    /// Cached result of resolving the user's real login-shell `$PATH`; see
    /// `resolvedUserPath()`. `nil` until first resolved.
    private var cachedUserPath: String?
    /// Languages currently mid-`startServer`, i.e. past the first `await` but
    /// before `servers[language]` is set. `openFile` fires `startServer` from
    /// an unstructured `Task` per opened file, so restoring several same-
    /// language tabs on launch calls it concurrently — see `startServer`.
    private var startingLanguages: Set<Language> = []
    /// False until the user trusts the workspace; a server binary located inside the workspace is refused meanwhile.
    private var workspaceTrusted = true

    func setWorkspaceTrusted(_ trusted: Bool) { workspaceTrusted = trusted }
    /// Per-document `textDocument/didChange` version counter, keyed by file
    /// URL. The LSP spec requires a monotonically increasing version per
    /// document; `didOpen` seeds it at 1 and `didChange` increments it.
    private var documentVersions: [URL: Int] = [:]
    /// Raw JSON (re-serialized per item, keyed by `CompletionItem.id`) for
    /// the most recently returned completion list, kept only long enough to
    /// back a `completionItem/resolve` call for whichever row the user
    /// highlights — cleared/replaced on every new `complete()` call. `Data`
    /// rather than `[String: Any]` because the latter isn't `Sendable` and
    /// this cache is written from `parseCompletions` and read from `resolve`,
    /// both actor-isolated methods, but the type itself must stay Sendable.
    private var lastCompletionRawItems: [UUID: Data] = [:]
    /// The last `publishDiagnostics` array per file, as the server sent it.
    /// `textDocument/codeAction` must echo diagnostics back verbatim — the
    /// server keys its fixes on fields (`code`, `data`, the end of the
    /// range) that `Diagnostic` doesn't keep.
    private var rawDiagnostics: [URL: Data] = [:]
    /// Applies a server-initiated `workspace/applyEdit` (sent while running a
    /// code action's command). Set once by `AppState`.
    private var applyEditHandler: (@Sendable ([URL: [LSPTextEdit]]) async -> Bool)?
    /// Server capabilities relevant to the symbol features, read from each
    /// `initialize` reply. A language with no entry is treated as "unknown,
    /// try it" so a server that omits capabilities isn't silently skipped.
    private var supportsDocumentHighlight: [Language: Bool] = [:]
    private var supportsWorkspaceSymbol: [Language: Bool] = [:]
    /// Wave 2 capabilities (inlay hints, semantic tokens, code lens,
    /// hierarchies, linked editing, file operations) per running server.
    /// Unlike the symbol features, an absent entry means "not supported".
    var extraCapabilities: [Language: LSPExtraCapabilities] = [:]
    /// Servers that report problems only when asked (`textDocument/diagnostic`,
    /// LSP 3.17), from `initialize` or a later `client/registerCapability`.
    /// Athena doesn't claim pull support itself, so servers able to push
    /// (the vscode-* ones switch on that claim) keep pushing.
    private var pullsDiagnostics: Set<Language> = []
    /// Servers seen sending `publishDiagnostics`; never pulled from after.
    private var pushesDiagnostics: Set<Language> = []
    /// Last `resultId` per file, sent back so the server can answer "unchanged".
    private var diagnosticResultIds: [URL: String] = [:]
    /// Bumped per file on every change; a pending pull runs only if it is
    /// still the latest, so typing coalesces into one request.
    private var diagnosticPullGeneration: [URL: Int] = [:]
    /// How long after the last change a pull waits.
    static let diagnosticPullDelay: Duration = .milliseconds(300)

    // MARK: - Public API

    /// Starts a language server for `language` in `workspaceURL` if one is not
    /// already running.  Silently returns when no server executable can be found.
    func startServer(for language: Language, workspaceURL: URL) async throws {
        // Claiming `language` here, synchronously, before the first `await`,
        // matters: `executablePath` used to be synchronous, so this whole
        // prefix ran atomically on the actor with no suspension point before
        // `servers[language]` was set, and a concurrent second call's
        // `servers[language] == nil` check would always see the first call's
        // write. Making `executablePath` async (to resolve the user's real
        // `$PATH`) introduced a real suspension point *before* that write —
        // without this guard, two concurrent calls for the same language (as
        // above) could both pass the nil check, each spawn its own server
        // process, and the second's `servers[language] = server` would
        // silently overwrite the first's, orphaning its `initialize` request
        // continuation forever (observed as a genuine "leaked continuation"
        // runtime warning once the PATH fix made servers actually start).
        guard servers[language] == nil, !startingLanguages.contains(language) else { return }
        startingLanguages.insert(language)
        defer { startingLanguages.remove(language) }

        guard let launch = await launchCommand(for: language) else { return }
        if !workspaceTrusted, TrustPolicy.isInsideWorkspace(executablePath: launch.executable, workspace: workspaceURL) { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch.executable)
        process.arguments = launch.arguments
        // Servers resolve the project from their working folder too (ruby-lsp
        // writes its bundle there, clangd and pylsp look for config files);
        // otherwise they'd run in the app's own folder, `/` from Finder.
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: workspaceURL.path, isDirectory: &isFolder), isFolder.boolValue {
            process.currentDirectoryURL = workspaceURL
        }
        // The user's login-shell PATH, not the minimal one a Finder-launched
        // app gets: npm-installed servers start with `#!/usr/bin/env node`.
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = await resolvedUserPath()
        process.environment = environment

        let stdinPipe  = Pipe()
        let stdoutPipe = Pipe()
        process.standardInput  = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError  = Pipe() // discard stderr

        // Without this, a crashed/killed server (or one that never replies to
        // `shutdown`) leaves `servers[language]` pointing at a dead process
        // forever: every in-flight request's continuation leaks (never
        // resumes — the caller hangs), and every future `sendRequest` call
        // writes to a closed pipe and then hangs the same way waiting for a
        // reply that will never come. `handleServerTermination` drains
        // `pending` with an error and clears the entry so callers fail fast
        // instead of hanging, and a later `startServer` can restart cleanly.
        process.terminationHandler = { [weak self] terminatedProcess in
            Task { await self?.handleServerTermination(for: language, process: terminatedProcess) }
        }

        try process.run()

        let server = LSPServerProcess(
            process: process,
            stdinHandle: stdinPipe.fileHandleForWriting,
            stdoutHandle: stdoutPipe.fileHandleForReading
        )
        servers[language] = server

        // Start reading *before* the first request. `initialize` is awaited
        // below, and its reply can only be delivered by this loop — starting
        // the reader afterwards (as this did) meant the await could never
        // complete, so no server ever finished starting and every LSP
        // feature silently did nothing.
        startReadingLoop(for: language, process: process, stdoutHandle: server.stdoutHandle)

        // Send initialize
        var initializationOptions: [String: Any] = [:]
        if LanguageServerCatalog.spec(for: language)?.needsTypeScriptSDK == true,
           let sdk = LanguageServerCatalog.typeScriptSDK(workspace: workspaceURL, serverExecutable: launch.executable) {
            initializationOptions["typescript"] = ["tsdk": sdk]
        }
        var initParams: [String: Any] = [
            "processId": ProcessInfo.processInfo.processIdentifier,
            "rootUri": workspaceURL.absoluteString,
            // The LSP 3.6+ form; some servers (ruby-lsp) read only this.
            "workspaceFolders": [["uri": workspaceURL.absoluteString, "name": workspaceURL.lastPathComponent]],
            "capabilities": [
                "textDocument": [
                    // `snippetSupport: true` tells the server it's safe to send
                    // `$1`/`${1:placeholder}`/`$0`-style `insertText` (LSP's
                    // `insertTextFormat: Snippet`) — `EditorView.Coordinator.insertCompletion`
                    // expands that via `SnippetEngine` the same way it does for
                    // Drizzle's own authored snippets (plan.md item 16, "B5").
                    "completion": ["dynamicRegistration": false, "completionItem": ["snippetSupport": true]],
                    "hover":      ["dynamicRegistration": false],
                    "foldingRange": ["dynamicRegistration": false, "lineFoldingOnly": true],
                    "documentHighlight": ["dynamicRegistration": false],
                    "inlayHint": ["dynamicRegistration": false],
                    "semanticTokens": [
                        "dynamicRegistration": false,
                        "requests": ["full": true],
                        "tokenTypes": Self.semanticTokenTypes,
                        "tokenModifiers": Self.semanticTokenModifiers,
                        "formats": ["relative"],
                        "overlappingTokenSupport": false,
                        "multilineTokenSupport": false,
                    ],
                    "codeLens": ["dynamicRegistration": false],
                    "callHierarchy": ["dynamicRegistration": false],
                    "typeHierarchy": ["dynamicRegistration": false],
                    "linkedEditingRange": ["dynamicRegistration": false],
                    // `labelOffsetSupport` lets a server return each
                    // parameter's position inside the signature label as
                    // offsets rather than repeating the text, which is the
                    // only unambiguous way to emphasise the active one when
                    // two parameters are spelled the same.
                    "signatureHelp": [
                        "dynamicRegistration": false,
                        "signatureInformation": [
                            "parameterInformation": ["labelOffsetSupport": true],
                        ],
                    ],
                    // Without `codeActionLiteralSupport` servers may only
                    // reply with bare commands, and most quick fixes are
                    // edits, not commands.
                    "codeAction": [
                        "dynamicRegistration": false,
                        "isPreferredSupport": true,
                        "disabledSupport": true,
                        "codeActionLiteralSupport": [
                            "codeActionKind": [
                                "valueSet": [
                                    "", "quickfix", "refactor", "refactor.extract",
                                    "refactor.inline", "refactor.rewrite",
                                    "source", "source.organizeImports", "source.fixAll",
                                ],
                            ],
                        ],
                    ],
                ],
                // Commands behind code actions answer with a
                // `workspace/applyEdit` request; see `handleServerRequest`.
                "workspace": [
                    "symbol": [
                        "dynamicRegistration": false,
                        "symbolKind": ["valueSet": Array(1...26)],
                    ],
                    "applyEdit": true,
                    "didChangeWatchedFiles": ["dynamicRegistration": false],
                    "fileOperations": ["willRename": true, "didRename": true],
                    "workspaceEdit": ["documentChanges": true],
                ],
            ],
        ]

        // Only servers that need options get them; the others keep the
        // initialize request they were tested with.
        if !initializationOptions.isEmpty {
            initParams["initializationOptions"] = initializationOptions
        }
        let initReply = try await sendRequest(method: "initialize", params: initParams, language: language)
        let caps = Self.symbolCapabilities(fromInitializeReply: initReply)
        supportsDocumentHighlight[language] = caps.documentHighlight
        supportsWorkspaceSymbol[language] = caps.workspaceSymbol
        extraCapabilities[language] = Self.extraCapabilities(fromInitializeReply: initReply)
        if Self.advertisesPullDiagnostics(initializeReply: initReply) {
            pullsDiagnostics.insert(language)
        } else {
            pullsDiagnostics.remove(language)
        }

        // Send initialized notification (no id, no response expected)
        sendNotification(method: "initialized", params: [:], language: language)
    }

    /// Shuts down and terminates the language server for `language`.
    func stopServer(for language: Language) async {
        guard servers[language] != nil else { return }

        // Best-effort graceful shutdown
        _ = try? await sendRequest(method: "shutdown", params: [:], language: language)
        sendNotification(method: "exit", params: [:], language: language)

        servers[language]?.process.terminate()
        servers[language] = nil
        extraCapabilities[language] = nil
        forgetPullDiagnostics(for: language)
    }

    /// Cleans up after `process` (the language server for `language`) exits —
    /// whether it crashed, was killed externally, or was terminated by
    /// `stopServer` itself — draining any still-pending request
    /// continuations with an error instead of leaking them, so a caller
    /// awaiting `hover`/`complete`/`rename`/etc. never hangs forever on a
    /// server that will never reply. Only touches `servers[language]` if it
    /// still refers to this exact process — guards against clobbering a
    /// newer server already restarted for the same language in the window
    /// between this process dying and this handler running on the actor.
    private func handleServerTermination(for language: Language, process: Process) {
        guard let server = servers[language], server.process === process else { return }
        for continuation in server.pending.values {
            continuation.resume(throwing: LSPError.serverTerminated(language))
        }
        servers[language] = nil
        extraCapabilities[language] = nil
        forgetPullDiagnostics(for: language)
    }

    /// Requests completions at the given position. `triggerCharacter`, when
    /// non-nil, is reported to the server as LSP's `context.triggerKind: 2`
    /// (TriggerCharacter) instead of `1` (Invoked) — lets a server distinguish
    /// "just typed `.`" from "typing a word", which some servers use to
    /// scope/prioritize results differently. Returns an empty array when no
    /// server is running or the response cannot be parsed.
    func complete(fileURL: URL, line: Int, character: Int, triggerCharacter: String? = nil) async throws -> [CompletionItem] {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return [] }

        let context: [String: Any] = triggerCharacter.map {
            ["triggerKind": 2, "triggerCharacter": $0]
        } ?? ["triggerKind": 1]

        let params: [String: Any] = [
            "textDocument": ["uri": fileURL.absoluteString],
            "position": ["line": line, "character": character],
            "context": context,
        ]

        guard let data = try? await sendRequest(method: "textDocument/completion", params: params, language: language) else {
            return []
        }

        return parseCompletions(from: data)
    }

    /// Resolves lazily-computed detail (chiefly `documentation`) for one
    /// completion item via `completionItem/resolve`, using the raw item JSON
    /// `parseCompletions` cached for it. Returns `nil` when the item wasn't
    /// in the last completion response, no server is running, or the server
    /// has nothing more to add.
    func resolve(itemID: UUID, language: Language) async throws -> String? {
        guard servers[language] != nil else { return nil }
        guard
            let rawData = lastCompletionRawItems[itemID],
            let rawItem = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any]
        else { return nil }

        guard let data = try? await sendRequest(method: "completionItem/resolve", params: rawItem, language: language) else {
            return nil
        }

        guard
            let json   = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let result = json["result"] as? [String: Any]
        else { return nil }

        return Self.extractDocumentation(from: result["documentation"])
    }

    /// Requests hover information at the given position.  Returns `nil` when no
    /// server is running or the response contains no useful content.
    func hover(fileURL: URL, line: Int, character: Int) async throws -> String? {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return nil }

        let params: [String: Any] = [
            "textDocument": ["uri": fileURL.absoluteString],
            "position": ["line": line, "character": character],
        ]

        guard let data = try? await sendRequest(method: "textDocument/hover", params: params, language: language) else {
            return nil
        }

        return parseHover(from: data)
    }

    /// Requests parameter hints for the call at the given position.
    /// `triggerCharacter` is "(" or "," when typing opened the request, nil
    /// when the editor asked on its own (e.g. the caret moved into a call).
    func signatureHelp(
        fileURL: URL,
        line: Int,
        character: Int,
        triggerCharacter: String? = nil
    ) async throws -> SignatureHelp? {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return nil }

        let context: [String: Any] = triggerCharacter.map {
            ["triggerKind": 2, "triggerCharacter": $0, "isRetrigger": false]
        } ?? ["triggerKind": 1, "isRetrigger": false]

        let params: [String: Any] = [
            "textDocument": ["uri": fileURL.absoluteString],
            "position": ["line": line, "character": character],
            "context": context,
        ]

        guard let data = try? await sendRequest(method: "textDocument/signatureHelp", params: params, language: language) else {
            return nil
        }
        return Self.parseSignatureHelp(from: data)
    }

    /// Parses a `signatureHelp` response. Static and internal so the wire
    /// shapes can be tested without a server, matching
    /// `GitService.parsePorcelainStatus`.
    ///
    /// Handles both parameter-label forms: plain text, and the `[start, end]`
    /// UTF-16 offset pair into the signature label. When a server sends text,
    /// each parameter is located after the previous one so a repeated name
    /// (`fn(a, a)`) still highlights the right occurrence.
    static func parseSignatureHelp(from data: Data) -> SignatureHelp? {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let result = json["result"] as? [String: Any],
            let signatures = result["signatures"] as? [[String: Any]],
            !signatures.isEmpty
        else { return nil }

        let activeSignature = result["activeSignature"] as? Int ?? 0
        let signature = signatures.indices.contains(activeSignature) ? signatures[activeSignature] : signatures[0]
        guard let label = signature["label"] as? String else { return nil }

        let labelString = label as NSString
        var searchFrom = 0
        var parameters: [SignatureParameter] = []
        for raw in signature["parameters"] as? [[String: Any]] ?? [] {
            var text = ""
            var range: NSRange?
            if let offsets = raw["label"] as? [Int], offsets.count == 2,
               offsets[0] >= 0, offsets[1] <= labelString.length, offsets[0] <= offsets[1] {
                range = NSRange(location: offsets[0], length: offsets[1] - offsets[0])
                text = labelString.substring(with: range!)
            } else if let plain = raw["label"] as? String {
                text = plain
                let remaining = NSRange(location: searchFrom, length: labelString.length - searchFrom)
                let found = labelString.range(of: plain, options: [], range: remaining)
                if found.location != NSNotFound {
                    range = found
                    searchFrom = NSMaxRange(found)
                }
            }
            guard !text.isEmpty else { continue }
            parameters.append(SignatureParameter(
                label: text,
                labelRange: range,
                documentation: extractDocumentation(from: raw["documentation"])
            ))
        }

        // `activeParameter` may sit on the signature or on the result; the
        // signature's own value wins per the spec.
        let active = signature["activeParameter"] as? Int ?? result["activeParameter"] as? Int

        return SignatureHelp(
            label: label,
            parameters: parameters,
            activeParameter: active,
            documentation: extractDocumentation(from: signature["documentation"])
        )
    }

    /// Requests the definition location for the symbol at the given position.
    /// Returns `nil` when no server is running, the server has no definition
    /// for this position, or the response cannot be parsed. Handles a
    /// response `result` that is a single `Location`, an array of `Location`,
    /// or an array of `LocationLink` (whose target is nested under
    /// `targetUri`/`targetRange`) — taking the first entry when several come
    /// back.
    func definition(fileURL: URL, line: Int, character: Int) async throws -> DefinitionLocation? {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return nil }

        let params: [String: Any] = [
            "textDocument": ["uri": fileURL.absoluteString],
            "position": ["line": line, "character": character],
        ]

        guard let data = try? await sendRequest(method: "textDocument/definition", params: params, language: language) else {
            return nil
        }

        return parseDefinition(from: data)
    }

    /// Requests every reference to the symbol at the given position via
    /// `textDocument/references`. `includeDeclaration` mirrors the LSP
    /// request field of the same name (VS Code's "Find All References"
    /// includes the declaration itself by default). Returns an empty array
    /// when no server is running or the response contains no locations.
    func references(
        fileURL: URL,
        line: Int,
        character: Int,
        includeDeclaration: Bool = true
    ) async throws -> [DefinitionLocation] {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return [] }

        let params: [String: Any] = [
            "textDocument": ["uri": fileURL.absoluteString],
            "position": ["line": line, "character": character],
            "context": ["includeDeclaration": includeDeclaration],
        ]

        guard let data = try? await sendRequest(method: "textDocument/references", params: params, language: language) else {
            return []
        }

        return parseReferences(from: data)
    }

    /// Requests a `textDocument/rename` workspace edit for the symbol at the
    /// given position, renaming it to `newName`. Parses the response's
    /// `WorkspaceEdit` (`{changes: {uri: TextEdit[]}}`, or the alternate
    /// `documentChanges` form) into a per-file list of `LSPTextEdit`s —
    /// callers apply each file's edits with `applyLSPTextEdits`, the same
    /// pure function `formatting(fileURL:content:tabSize:insertSpaces:)`
    /// already uses, so the offset-conversion logic isn't duplicated.
    /// Returns an empty dictionary when no server is running, the server has
    /// nothing to rename, or the response can't be parsed.
    func rename(
        fileURL: URL,
        line: Int,
        character: Int,
        newName: String
    ) async throws -> [URL: [LSPTextEdit]] {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return [:] }

        let params: [String: Any] = [
            "textDocument": ["uri": fileURL.absoluteString],
            "position": ["line": line, "character": character],
            "newName": newName,
        ]

        guard let data = try? await sendRequest(method: "textDocument/rename", params: params, language: language) else {
            return [:]
        }

        return parseWorkspaceEdit(from: data)
    }

    // MARK: - Document highlight / workspace symbol

    /// `textDocument/documentHighlight` at a 0-based position. Empty when no
    /// server runs, the server doesn't advertise the capability, or the
    /// request fails.
    func documentHighlights(fileURL: URL, line: Int, character: Int) async -> [DocumentHighlight] {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil, supportsDocumentHighlight[language] ?? true else { return [] }
        let params: [String: Any] = [
            "textDocument": ["uri": fileURL.absoluteString],
            "position": ["line": line, "character": character],
        ]
        guard let data = try? await sendRequest(method: "textDocument/documentHighlight", params: params, language: language) else {
            return []
        }
        return Self.parseDocumentHighlights(from: data)
    }

    /// `workspace/symbol` against every running server that supports it,
    /// merged. Servers answer concurrently so one slow server doesn't
    /// serialize the others.
    func workspaceSymbols(query: String) async -> [WorkspaceSymbol] {
        let languages = servers.keys.filter { supportsWorkspaceSymbol[$0] ?? true }
        return await withTaskGroup(of: [WorkspaceSymbol].self) { group in
            for language in languages {
                group.addTask { [self] in await self.workspaceSymbols(query: query, language: language) }
            }
            var all: [WorkspaceSymbol] = []
            for await part in group { all += part }
            return all
        }
    }

    private func workspaceSymbols(query: String, language: Language) async -> [WorkspaceSymbol] {
        guard servers[language] != nil else { return [] }
        guard let data = try? await sendRequest(method: "workspace/symbol", params: ["query": query], language: language) else {
            return []
        }
        return Self.parseWorkspaceSymbols(from: data)
    }

    /// Reads `documentHighlightProvider` / `workspaceSymbolProvider` from an
    /// `initialize` reply. Each is `true`, an options object, or absent/false.
    /// An unparseable reply yields `true` for both (unknown, so try).
    static func symbolCapabilities(fromInitializeReply data: Data) -> (documentHighlight: Bool, workspaceSymbol: Bool) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["result"] as? [String: Any],
              let caps = result["capabilities"] as? [String: Any] else { return (true, true) }
        func enabled(_ key: String) -> Bool {
            guard let v = caps[key] else { return false }
            if let b = v as? Bool { return b }
            return v is [String: Any]
        }
        return (enabled("documentHighlightProvider"), enabled("workspaceSymbolProvider"))
    }

    /// Parses a `textDocument/documentHighlight` reply (`DocumentHighlight[] | null`).
    static func parseDocumentHighlights(from data: Data) -> [DocumentHighlight] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["result"] as? [[String: Any]] else { return [] }
        return result.compactMap { entry in
            guard let range = entry["range"] as? [String: Any],
                  let s = range["start"] as? [String: Any], let e = range["end"] as? [String: Any],
                  let sl = s["line"] as? Int, let sc = s["character"] as? Int,
                  let el = e["line"] as? Int, let ec = e["character"] as? Int else { return nil }
            return DocumentHighlight(startLine: sl, startCharacter: sc, endLine: el, endCharacter: ec,
                                     kind: entry["kind"] as? Int)
        }
    }

    /// Parses a `workspace/symbol` reply: `SymbolInformation[]` (location has
    /// a range) or `WorkspaceSymbol[]` (location may be `{uri}` only, in
    /// which case the position falls back to the file's first line).
    static func parseWorkspaceSymbols(from data: Data) -> [WorkspaceSymbol] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["result"] as? [[String: Any]] else { return [] }
        return result.compactMap { entry in
            guard let name = entry["name"] as? String, let kind = entry["kind"] as? Int,
                  let loc = entry["location"] as? [String: Any],
                  let uriString = loc["uri"] as? String, let url = URL(string: uriString) else { return nil }
            var line = 1, character = 1
            if let range = loc["range"] as? [String: Any], let start = range["start"] as? [String: Any],
               let l = start["line"] as? Int, let c = start["character"] as? Int {
                line = l + 1; character = c + 1
            }
            let container = (entry["containerName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return WorkspaceSymbol(name: name, kind: kind, containerName: container,
                                   fileURL: url, line: line, character: character)
        }
    }

    /// Whether `language` has a server running or installed to launch.
    func hasServer(for language: Language) async -> Bool {
        if servers[language] != nil { return true }
        return await launchCommand(for: language) != nil
    }

    // MARK: - Code actions

    /// Hands server-initiated `workspace/applyEdit` requests to `handler`.
    func setApplyEditHandler(_ handler: @escaping @Sendable ([URL: [LSPTextEdit]]) async -> Bool) {
        applyEditHandler = handler
    }

    /// Requests `textDocument/codeAction` for the 0-based range, passing the
    /// server's own diagnostics that touch those lines as context. Returns
    /// the enabled actions, quick fixes first; empty when no server runs.
    func codeActions(
        fileURL: URL,
        startLine: Int, startCharacter: Int,
        endLine: Int, endCharacter: Int
    ) async throws -> [CodeAction] {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return [] }

        let context = rawDiagnostics[fileURL]
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] }
            .map { Self.diagnostics($0, touchingLines: startLine...max(startLine, endLine)) } ?? []

        let params: [String: Any] = [
            "textDocument": ["uri": fileURL.absoluteString],
            "range": [
                "start": ["line": startLine, "character": startCharacter],
                "end": ["line": endLine, "character": endCharacter],
            ],
            // triggerKind 1 = Invoked: the user asked (⌘.), as opposed to
            // automatic lightbulb polling.
            "context": ["diagnostics": context, "triggerKind": 1],
        ]

        guard let data = try? await sendRequest(method: "textDocument/codeAction", params: params, language: language) else {
            return []
        }
        return Self.parseCodeActions(from: data, language: language)
    }

    /// Runs a code action's command. Any edit it makes comes back as a
    /// `workspace/applyEdit` request.
    func executeCommand(_ command: LSPCommand, language: Language) async {
        guard servers[language] != nil else { return }
        var params: [String: Any] = ["command": command.command]
        if let arguments = command.arguments,
           let decoded = try? JSONSerialization.jsonObject(with: arguments) as? [Any] {
            params["arguments"] = decoded
        }
        _ = try? await sendRequest(method: "workspace/executeCommand", params: params, language: language)
    }

    /// Diagnostics whose range overlaps `lines` (0-based, inclusive).
    static func diagnostics(_ all: [[String: Any]], touchingLines lines: ClosedRange<Int>) -> [[String: Any]] {
        all.filter { entry in
            guard let range = entry["range"] as? [String: Any],
                  let start = (range["start"] as? [String: Any])?["line"] as? Int,
                  let end = (range["end"] as? [String: Any])?["line"] as? Int
            else { return false }
            return start <= lines.upperBound && end >= lines.lowerBound
        }
    }

    /// Parses a `textDocument/codeAction` reply: an array mixing `Command`
    /// (`{title, command: String, arguments?}`) and `CodeAction`
    /// (`{title, kind?, edit?, command?: Command, isPreferred?, disabled?}`).
    /// Disabled actions are dropped. Quick fixes sort first, preferred ones
    /// at the top, otherwise the server's order is kept.
    static func parseCodeActions(from data: Data, language: Language) -> [CodeAction] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["result"] as? [[String: Any]]
        else { return [] }

        let actions: [CodeAction] = result.compactMap { entry in
            guard let title = entry["title"] as? String else { return nil }
            if entry["disabled"] != nil { return nil }

            // A bare Command has a string `command`; a CodeAction nests one.
            if let name = entry["command"] as? String {
                return CodeAction(
                    title: title,
                    command: LSPCommand(command: name, arguments: argumentsData(entry["arguments"])),
                    language: language
                )
            }

            var action = CodeAction(title: title, language: language)
            action.kind = entry["kind"] as? String
            action.isPreferred = entry["isPreferred"] as? Bool ?? false
            if let edit = entry["edit"] as? [String: Any] {
                action.edits = workspaceEdits(from: edit)
            }
            if let command = entry["command"] as? [String: Any], let name = command["command"] as? String {
                action.command = LSPCommand(command: name, arguments: argumentsData(command["arguments"]))
            }
            guard !action.edits.isEmpty || action.command != nil else { return nil }
            return action
        }

        func rank(_ a: CodeAction) -> Int {
            a.isQuickFix ? (a.isPreferred ? 0 : 1) : 2
        }
        return actions.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    private static func argumentsData(_ value: Any?) -> Data? {
        guard let array = value as? [Any] else { return nil }
        return try? JSONSerialization.data(withJSONObject: array)
    }

    /// Requests document formatting from the running language server for
    /// `fileURL`'s language and applies the returned `TextEdit[]` to
    /// `content`, returning the fully-formatted text. Returns `nil` when no
    /// server is running, the server returns no edits (nothing to change),
    /// or the response can't be parsed — callers should fall back to another
    /// formatter (e.g. Prettier) in any of those cases.
    func formatting(
        fileURL: URL,
        content: String,
        tabSize: Int,
        insertSpaces: Bool
    ) async throws -> String? {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return nil }

        let params: [String: Any] = [
            "textDocument": ["uri": fileURL.absoluteString],
            "options": [
                "tabSize": tabSize,
                "insertSpaces": insertSpaces,
            ],
        ]

        guard let data = try? await sendRequest(method: "textDocument/formatting", params: params, language: language) else {
            return nil
        }

        return parseFormatting(from: data, originalContent: content)
    }

    /// Requests `textDocument/documentSymbol` for `fileURL` and normalizes the
    /// response into a `[DocumentSymbol]` tree — feeds Go to Symbol (⇧⌘O),
    /// the Outline sidebar panel, and the breadcrumbs bar (all reading from
    /// `AppState.documentSymbols`, so this is the only request site). Per the
    /// LSP spec `result` may be an array of hierarchical `DocumentSymbol`
    /// (`{name, kind, range, selectionRange, children?}`) or the older, flat
    /// `SymbolInformation` (`{name, kind, location: {uri, range}}`, never
    /// nested) — servers don't distinguish which shape they'll send in the
    /// response itself, so both are parsed directly off the JSON in
    /// `parseDocumentSymbol`. Returns an empty array when no server is
    /// running or the response can't be parsed.
    func documentSymbols(fileURL: URL) async throws -> [DocumentSymbol] {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return [] }

        let params: [String: Any] = [
            "textDocument": ["uri": fileURL.absoluteString],
        ]

        guard let data = try? await sendRequest(method: "textDocument/documentSymbol", params: params, language: language) else {
            return []
        }

        return parseDocumentSymbols(from: data)
    }

    /// Notifies the language server that a file's content has changed, with a
    /// monotonically increasing `version` per the LSP spec (seeded by
    /// `didOpen`) — some servers reject or silently mis-order updates sent
    /// with a non-monotonic version, staling completions/diagnostics.
    func didChange(fileURL: URL, content: String) async {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return }

        let version = (documentVersions[fileURL] ?? 1) + 1
        documentVersions[fileURL] = version

        let params: [String: Any] = [
            "textDocument": [
                "uri": fileURL.absoluteString,
                "version": version,
            ],
            "contentChanges": [
                ["text": content],
            ],
        ]
        sendNotification(method: "textDocument/didChange", params: params, language: language)
        schedulePullDiagnostics(for: fileURL, language: language)
    }

    /// Notifies the language server that a file has been opened in the editor.
    func didOpen(fileURL: URL, content: String) async {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return }

        documentVersions[fileURL] = 1

        let params: [String: Any] = [
            "textDocument": [
                "uri":        fileURL.absoluteString,
                "languageId": language.lspLanguageId(for: fileURL),
                "version":    1,
                "text":       content,
            ],
        ]
        sendNotification(method: "textDocument/didOpen", params: params, language: language)
        schedulePullDiagnostics(for: fileURL, language: language)
    }

    /// Notifies the language server that a file has been closed in the editor.
    func didClose(fileURL: URL) async {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return }

        documentVersions.removeValue(forKey: fileURL)
        diagnosticResultIds.removeValue(forKey: fileURL)
        diagnosticPullGeneration.removeValue(forKey: fileURL)

        let params: [String: Any] = [
            "textDocument": ["uri": fileURL.absoluteString],
        ]
        sendNotification(method: "textDocument/didClose", params: params, language: language)
    }

    /// Shuts down every currently running language server. Used when tearing
    /// down a workspace (opening another folder, or closing the current one).
    func stopAllServers() async {
        for language in Array(servers.keys) {
            await stopServer(for: language)
        }
    }

    /// Returns a stream of `(fileURL, diagnostics)` pairs, yielded every time a
    /// running server pushes a `textDocument/publishDiagnostics` notification.
    /// Only one subscriber is supported at a time (the latest one wins), which
    /// matches how `AppState` consumes it — a single long-lived Task at launch.
    ///
    /// Builds the stream via `AsyncStream.makeStream()` rather than the
    /// `AsyncStream { continuation in ... }` initializer so the continuation
    /// is stored as a plain, synchronous actor-isolated assignment. The
    /// closure-based initializer requires hopping through a nested `Task` to
    /// touch actor state, which races the server's own notification handler:
    /// a `publishDiagnostics` notification arriving before that nested Task
    /// is scheduled would find `diagnosticsContinuation` still `nil` and be
    /// silently dropped.
    func diagnosticsStream() -> AsyncStream<(URL, [Diagnostic])> {
        let (stream, continuation) = AsyncStream<(URL, [Diagnostic])>.makeStream()
        diagnosticsContinuation = continuation
        return stream
    }

    // MARK: - Executable discovery

    /// Resolves the executable *and* its arguments for `language`'s server via
    /// `LanguageServerCatalog` (per-server arguments, user overrides, `$PATH`
    /// then fixed install locations). Arguments are per-server, not a shared
    /// `--stdio`: `sourcekit-lsp`, `pylsp`, `rust-analyzer` and `gopls` all
    /// speak stdio by default and reject an unknown option — `sourcekit-lsp`
    /// exits 64 on `--stdio`, which surfaced as `serverTerminated` while
    /// awaiting `initialize`.
    ///
    /// `$PATH` is the user's real login-shell one (see `resolvedUserPath()`):
    /// that is what makes a version-manager-installed server (e.g. via nvm,
    /// under `~/.nvm/versions/node/<version>/bin`) discoverable, since a
    /// GUI-launched app only inherits a minimal `PATH`.
    private func launchCommand(for language: Language) async -> (executable: String, arguments: [String])? {
        let path = await resolvedUserPath()
        let lookups = LanguageServerLookups(
            executableNamed: { name in LSPManager.firstExecutable(named: name, inPath: path) },
            isExecutable: { FileManager.default.isExecutableFile(atPath: $0) }
        )
        let launch = await LanguageServerCatalog.resolve(
            language: language, override: serverOverrides[language], lookups: lookups)
        return launch.map { ($0.executable, $0.arguments) }
    }

    /// Replaces the user's per-language launch overrides. A running server
    /// keeps its old command until restarted (`stopServer(for:)`).
    func setServerOverrides(_ overrides: [Language: LanguageServerOverride]) {
        serverOverrides = overrides
    }

    nonisolated static func firstExecutable(named name: String, inPath path: String) -> String? {
        for directory in path.split(separator: ":") {
            let candidate = (String(directory) as NSString).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    /// Resolves (and caches for the rest of the app's run) `$PATH` by asking
    /// the user's login shell for it directly, rather than trusting whatever
    /// minimal environment this GUI process inherited. `-i -l` sources both
    /// login startup files (`~/.zprofile`, where Homebrew's `shellenv` line
    /// typically lives) and interactive ones (`~/.zshrc`, where nvm/pyenv/
    /// rbenv-style shims are installed) — omitting either misses a whole
    /// class of real-world installs. The echoed value is wrapped in unique
    /// markers on their own line because noisy shell startup files (MOTD
    /// banners, prompt-framework output) can print to stdout before it.
    private func resolvedUserPath() async -> String {
        if let cachedUserPath { return cachedUserPath }

        let fallback = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"

        let resolved: String? = await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: shell)
            process.arguments = ["-i", "-l", "-c", #"echo "__ATHENA_PATH_START__"; echo "$PATH"; echo "__ATHENA_PATH_END__""#]
            process.standardInput = FileHandle.nullDevice

            let stdoutPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = Pipe() // discard rc-file noise

            process.terminationHandler = { _ in
                let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let lines = String(data: data, encoding: .utf8)?.split(separator: "\n", omittingEmptySubsequences: false) ?? []
                if let startIndex = lines.firstIndex(of: "__ATHENA_PATH_START__"),
                   startIndex + 1 < lines.count {
                    continuation.resume(returning: String(lines[startIndex + 1]))
                } else {
                    continuation.resume(returning: nil)
                }
            }

            do {
                try process.run()
            } catch {
                continuation.resume(returning: nil)
            }
        }

        let path = (resolved?.isEmpty == false) ? resolved! : fallback
        cachedUserPath = path
        return path
    }

    // MARK: - Folding

    /// `textDocument/foldingRange` for `fileURL`. Nil when no server runs or
    /// the request fails or is unsupported, so the caller can fall back to
    /// its own computation; an empty array means the server found no folds.
    func foldingRanges(fileURL: URL) async -> [FoldRange]? {
        let language = Language.detect(from: fileURL)
        guard servers[language] != nil else { return nil }
        let params: [String: Any] = ["textDocument": ["uri": fileURL.absoluteString]]
        guard let data = try? await sendRequest(method: "textDocument/foldingRange", params: params, language: language) else {
            return nil
        }
        return Self.parseFoldingRanges(from: data)
    }

    /// Parses a `FoldingRange[] | null` reply (0-based lines).
    static func parseFoldingRanges(from data: Data) -> [FoldRange]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = json["result"] as? [[String: Any]] else { return nil }
        return result.compactMap { entry in
            guard let s = entry["startLine"] as? Int, let e = entry["endLine"] as? Int else { return nil }
            return FoldRange(startLine: s, endLine: e)
        }
    }

    // MARK: - JSON-RPC message construction

    /// Builds a JSON-RPC 2.0 request object and returns it as `Data` including
    /// the `Content-Length` LSP header framing.
    private func makeRequest(id: Int, method: String, params: [String: Any]) -> Data {
        var obj: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "method": method,
        ]
        if !params.isEmpty { obj["params"] = params }
        return frame(obj)
    }

    /// Builds a JSON-RPC 2.0 notification (no `id`) and returns framed `Data`.
    private func makeNotification(method: String, params: [String: Any]) -> Data {
        var obj: [String: Any] = [
            "jsonrpc": "2.0",
            "method": method,
        ]
        if !params.isEmpty { obj["params"] = params }
        return frame(obj)
    }

    /// Prepends `Content-Length: N\r\n\r\n` and returns the framed payload.
    private func frame(_ object: [String: Any]) -> Data {
        guard let body = try? JSONSerialization.data(withJSONObject: object) else { return Data() }
        let header = "Content-Length: \(body.count)\r\n\r\n"
        var data = header.data(using: .utf8)!
        data.append(body)
        return data
    }

    /// Writes framed data to the server's stdin handle.
    private func sendMessage(_ data: Data, to server: inout LSPServerProcess) {
        try? server.stdinHandle.write(contentsOf: data)
    }

    // MARK: - Request / notification dispatch

    @discardableResult
    private func sendRequest(
        method: String,
        params: [String: Any],
        language: Language
    ) async throws -> Data {
        guard var server = servers[language] else {
            throw LSPError.serverNotRunning(language)
        }

        let id = server.nextId
        server.nextId += 1
        servers[language] = server

        return try await withCheckedThrowingContinuation { continuation in
            guard var s = servers[language] else {
                continuation.resume(throwing: LSPError.serverNotRunning(language))
                return
            }
            s.pending[id] = continuation
            servers[language] = s

            let data = makeRequest(id: id, method: method, params: params)
            sendMessage(data, to: &servers[language]!)

            // A server that accepts a request and never answers it would
            // otherwise strand this continuation — and whatever awaits it —
            // for the lifetime of the app. Editor features must degrade to
            // "no result", never to "no response ever".
            Task { [self] in
                let clock = ContinuousClock()
                try? await clock.sleep(until: clock.now.advanced(by: Self.requestTimeout))
                failPendingRequest(id: id, language: language, method: method)
            }
        }
    }

    /// Fails request `id` if it is still outstanding. A no-op once the
    /// reading loop has resumed the continuation, which is the normal case.
    private func failPendingRequest(id: Int, language: Language, method: String) {
        guard var server = servers[language],
              let continuation = server.pending.removeValue(forKey: id) else { return }
        servers[language] = server
        continuation.resume(throwing: LSPError.requestTimedOut(method))
    }

    // MARK: Internal helpers for `LSPManager+Extras.swift`

    /// Languages with a running (initialized or initializing) server.
    var runningLanguages: [Language] { Array(servers.keys) }

    /// The server's last `publishDiagnostics` array for `url`, verbatim.
    func allRawDiagnostics(for url: URL) -> [[String: Any]] {
        rawDiagnostics[url].flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
    }

    /// Sends a request and returns the raw reply, or nil on any failure.
    func rpc(_ method: String, _ params: [String: Any], language: Language) async -> Data? {
        guard servers[language] != nil else { return nil }
        return try? await sendRequest(method: method, params: params, language: language)
    }

    /// Fire-and-forget notification to one server.
    func notify(_ method: String, _ params: [String: Any], language: Language) {
        sendNotification(method: method, params: params, language: language)
    }

    private func sendNotification(method: String, params: [String: Any], language: Language) {
        guard servers[language] != nil else { return }
        let data = makeNotification(method: method, params: params)
        sendMessage(data, to: &servers[language]!)
    }

    // MARK: - Background response reading

    /// Starts a dedicated background `Thread` that continuously reads LSP
    /// framed messages from the server's stdout and hands each one back to
    /// the actor to fulfil pending continuations.
    ///
    /// This runs on a plain `Thread`, not a `Task` on Swift's shared
    /// cooperative thread pool, because `readFramedMessages` blocks on
    /// `FileHandle.readData(ofLength:)` — every other Process-based service
    /// in this codebase (`DAPClient`, `CDPClient`, `DebugService`'s CDP
    /// path) instead uses a non-blocking `readabilityHandler` precisely to
    /// avoid tying up a cooperative-pool worker for the process's entire
    /// lifetime. With several language servers running at once, blocking
    /// reads directly inside a `Task` could starve that shared, size-limited
    /// pool for every other actor/Task in the process; a dedicated thread
    /// blocks only itself. The thread exits naturally once `readData`
    /// returns empty — when the process dies (crash, external kill, or
    /// `stopServer`'s own `.terminate()`) its stdout write end closes and
    /// unblocks the read with EOF, exactly as it did when this loop ran
    /// inside a `Task`.
    private func startReadingLoop(for language: Language, process: Process, stdoutHandle: FileHandle) {
        // Captures `self` strongly, not weakly: LSPManager is a permanent
        // singleton owned by AppState for the app's entire lifetime (never
        // deallocated before process exit), so there's no dangling-self
        // risk to guard against. A `weak self`
        // capture here is also what a stricter toolchain flags as "passing
        // closure as a 'sending' parameter risks causing data races" — the
        // weak reference's synthesized mutable backing storage, threaded
        // through the nested `onMessage` closure into a `Task`, reads as a
        // shared mutable capture crossing an isolation boundary. A plain
        // strong capture of an actor (inherently Sendable) sidesteps that.
        let thread = Thread { [self] in
            Self.readFramedMessages(from: stdoutHandle) { bodyData in
                Task { await self.handleIncomingMessage(bodyData, language: language, process: process) }
            }
        }
        thread.name = "LSPManager.readLoop.\(language.rawValue)"
        thread.stackSize = 256 * 1024
        thread.start()
    }

    /// Parses one complete JSON-RPC message and dispatches it — resolves the
    /// matching pending continuation for a response, or hands a
    /// server-initiated notification to `handleNotification`. Only touches
    /// `servers[language]` if it still refers to `process` — guards against
    /// a stray trailing message from an old, already-replaced server
    /// generation being misdelivered to a newer one restarted for the same
    /// language (both would otherwise share the same `id` numbering, since
    /// each `LSPServerProcess.nextId` restarts at 1).
    private func handleIncomingMessage(_ bodyData: Data, language: Language, process: Process) {
        guard let server = servers[language], server.process === process else { return }
        guard let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] else { return }

        if let method = json["method"] as? String {
            // A server-initiated request carries an id too — it must not be
            // mistaken for the reply to one of ours with the same number.
            if let id = LSPRequestID(json["id"]) {
                handleServerRequest(id: id, method: method, params: json["params"] as? [String: Any], language: language)
            } else {
                handleNotification(method: method, params: json["params"] as? [String: Any], language: language)
            }
        } else if let id = json["id"] as? Int {
            // Resolve the pending continuation for a request response.
            server.pending[id]?.resume(returning: bodyData)
            servers[language]?.pending.removeValue(forKey: id)
        }
    }

    /// Reads LSP-framed (`"Content-Length: N\r\n\r\n"` + body) messages from
    /// `handle` until EOF — the process died or its stdout closed — invoking
    /// `onMessage` with each message's raw JSON body. Blocks the calling
    /// thread for as long as the server runs; callers must invoke this from
    /// a dedicated background `Thread`, never from Swift's cooperative pool.
    static func readFramedMessages(from handle: FileHandle, onMessage: (Data) -> Void) {
        while true {
            guard let length = readContentLength(from: handle) else { break }
            guard let bodyData = readExactly(length, from: handle), !bodyData.isEmpty else { break }
            onMessage(bodyData)
        }
    }

    /// Reads exactly `length` bytes, looping until they have all arrived.
    ///
    /// `FileHandle.readData(ofLength:)` returns *up to* that many bytes from
    /// a pipe — whatever the writer has flushed so far. Reading a body with
    /// one call therefore truncated every message that arrived in more than
    /// one chunk: its JSON failed to parse and was dropped, and the bytes
    /// left in the pipe were then read as the next message's header, so the
    /// stream never resynchronised. Small notifications came through and
    /// every larger reply (`initialize`, completion, hover) was lost, which
    /// left the awaiting request hanging forever.
    static func readExactly(_ length: Int, from handle: FileHandle) -> Data? {
        guard length > 0 else { return Data() }
        var body = Data()
        body.reserveCapacity(length)
        while body.count < length {
            let chunk = handle.readData(ofLength: length - body.count)
            if chunk.isEmpty { return nil }   // EOF before the body completed
            body.append(chunk)
        }
        return body
    }

    /// Reads bytes from `handle` until the blank line terminating LSP headers is
    /// found, then parses and returns the `Content-Length` value.
    private static func readContentLength(from handle: FileHandle) -> Int? {
        var headerData = Data()
        // Read byte-by-byte until we see \r\n\r\n
        while true {
            let byte = handle.readData(ofLength: 1)
            guard !byte.isEmpty else { return nil }
            headerData.append(byte)
            if headerData.hasSuffix(Data([0x0d, 0x0a, 0x0d, 0x0a])) { break }
            if headerData.count > 4096 { return nil } // sanity limit
        }
        guard let header = String(data: headerData, encoding: .utf8) else { return nil }
        for line in header.components(separatedBy: "\r\n") {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                let value = line.dropFirst("Content-Length:".count).trimmingCharacters(in: .whitespaces)
                return Int(value)
            }
        }
        return nil
    }

    // MARK: - Server-initiated notifications

    /// Answers a request the server sent us. Every request gets a reply —
    /// servers block on some of them (progress tokens, configuration).
    private func handleServerRequest(id: LSPRequestID, method: String, params: [String: Any]?, language: Language) {
        switch method {
        case "workspace/applyEdit":
            let edits = (params?["edit"] as? [String: Any]).map(Self.workspaceEdits(from:)) ?? [:]
            guard let handler = applyEditHandler, !edits.isEmpty else {
                sendResponse(id: id, result: ["applied": false], language: language)
                return
            }
            Task {
                let applied = await handler(edits)
                self.sendResponse(id: id, result: ["applied": applied], language: language)
            }
        case "workspace/configuration":
            // One `null` per requested section: "use your defaults".
            let count = (params?["items"] as? [Any])?.count ?? 0
            sendResponse(id: id, result: Array(repeating: NSNull(), count: count), language: language)
        case "client/registerCapability":
            if Self.registrations(params, include: "textDocument/diagnostic") {
                pullsDiagnostics.insert(language)
                pullAllOpenDocuments(language: language)
            }
            sendResponse(id: id, result: NSNull(), language: language)
        case "client/unregisterCapability":
            if Self.registrations(params, include: "textDocument/diagnostic", key: "unregisterations") {
                pullsDiagnostics.remove(language)
            }
            sendResponse(id: id, result: NSNull(), language: language)
        case "workspace/diagnostic/refresh":
            sendResponse(id: id, result: NSNull(), language: language)
            pullAllOpenDocuments(language: language)
        case "window/workDoneProgress/create", "window/showMessageRequest":
            sendResponse(id: id, result: NSNull(), language: language)
        default:
            sendResponse(id: id, error: ["code": -32601, "message": "Method not found: \(method)"], language: language)
        }
    }

    private func sendResponse(id: LSPRequestID, result: Any? = nil, error: [String: Any]? = nil, language: Language) {
        guard servers[language] != nil else { return }
        var obj: [String: Any] = ["jsonrpc": "2.0", "id": id.jsonValue]
        if let error { obj["error"] = error } else { obj["result"] = result ?? NSNull() }
        sendMessage(frame(obj), to: &servers[language]!)
    }

    /// Dispatches a JSON-RPC notification pushed by the server (no matching
    /// pending request). Currently only `textDocument/publishDiagnostics` is
    /// handled; anything else is silently ignored.
    private func handleNotification(method: String, params: [String: Any]?, language: Language) {
        guard method == "textDocument/publishDiagnostics", let params else { return }
        // A server that pushes has chosen push: the vscode-* servers offer
        // pull too, and pulling them as well would double every request.
        pushesDiagnostics.insert(language)
        parseDiagnostics(from: params)
    }

    /// Parses a `publishDiagnostics` notification's `params` object and yields
    /// the resulting `[Diagnostic]` (keyed by file URL) to `diagnosticsStream()`.
    private func parseDiagnostics(from params: [String: Any]) {
        guard
            let uriString = params["uri"] as? String,
            let url = URL(string: uriString)
        else { return }
        publishDiagnostics(params["diagnostics"] as? [[String: Any]] ?? [], for: url)
    }

    /// Records the server's raw diagnostics for `url` (code actions echo them
    /// back) and yields the parsed list — pushed and pulled alike.
    private func publishDiagnostics(_ rawDiagnostics: [[String: Any]], for url: URL) {
        if let data = try? JSONSerialization.data(withJSONObject: rawDiagnostics) {
            self.rawDiagnostics[url] = data
        }

        let diagnostics: [Diagnostic] = rawDiagnostics.compactMap { entry in
            guard
                let range      = entry["range"] as? [String: Any],
                let start      = range["start"] as? [String: Any],
                let line       = start["line"] as? Int,
                let character  = start["character"] as? Int,
                let message    = entry["message"] as? String
            else { return nil }

            // LSP positions are 0-based; the rest of the app (gutter, cursor,
            // breakpoints) uses 1-based line/column.
            return Diagnostic(
                fileURL:  url,
                line:     line + 1,
                column:   character + 1,
                message:  message,
                severity: diagnosticSeverity(from: entry["severity"] as? Int)
            )
        }

        diagnosticsContinuation?.yield((url, diagnostics))
    }

    /// Maps the LSP `DiagnosticSeverity` integer (1=Error … 4=Hint) to our
    /// domain type. Servers that omit `severity` default to `.error`, per spec.
    private func diagnosticSeverity(from value: Int?) -> DiagnosticSeverity {
        switch value {
        case 2:  return .warning
        case 3:  return .information
        case 4:  return .hint
        default: return .error
        }
    }

    // MARK: - Pull diagnostics

    /// Whether the `initialize` reply offers `textDocument/diagnostic`.
    static func advertisesPullDiagnostics(initializeReply data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = object["result"] as? [String: Any],
              let caps = result["capabilities"] as? [String: Any],
              let provider = caps["diagnosticProvider"]
        else { return false }
        return !(provider is NSNull) && (provider as? Bool) != false
    }

    /// Whether a (un)registerCapability request's list names `method`.
    /// The spec misspells the unregister key "unregisterations".
    static func registrations(_ params: [String: Any]?, include method: String,
                              key: String = "registrations") -> Bool {
        let list = params?[key] as? [[String: Any]] ?? []
        return list.contains { ($0["method"] as? String) == method }
    }

    /// The diagnostics in a `textDocument/diagnostic` reply: `.full(items,
    /// resultId)`, `.unchanged` (keep what's shown), or nil for an error.
    enum PulledDiagnostics {
        case full([[String: Any]], resultId: String?)
        case unchanged(resultId: String?)
    }

    static func parsePulledDiagnostics(from data: Data) -> PulledDiagnostics? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["error"] == nil,
              let result = object["result"] as? [String: Any]
        else { return nil }
        let resultId = result["resultId"] as? String
        if (result["kind"] as? String) == "unchanged" { return .unchanged(resultId: resultId) }
        return .full(result["items"] as? [[String: Any]] ?? [], resultId: resultId)
    }

    private func schedulePullDiagnostics(for url: URL, language: Language) {
        guard pullsDiagnostics.contains(language), !pushesDiagnostics.contains(language) else { return }
        let generation = (diagnosticPullGeneration[url] ?? 0) + 1
        diagnosticPullGeneration[url] = generation
        Task {
            let clock = ContinuousClock()
            try? await clock.sleep(until: clock.now + Self.diagnosticPullDelay)
            await self.pullDiagnostics(for: url, language: language, generation: generation)
        }
    }

    /// Whether Athena asks `language`'s server for diagnostics (true) or
    /// waits for it to push them (false).
    func isPullingDiagnostics(for language: Language) -> Bool {
        pullsDiagnostics.contains(language) && !pushesDiagnostics.contains(language)
    }

    private func forgetPullDiagnostics(for language: Language) {
        pullsDiagnostics.remove(language)
        pushesDiagnostics.remove(language)
        diagnosticResultIds = diagnosticResultIds.filter { Language.detect(from: $0.key) != language }
    }

    private func pullAllOpenDocuments(language: Language) {
        for url in documentVersions.keys where Language.detect(from: url) == language {
            schedulePullDiagnostics(for: url, language: language)
        }
    }

    private func pullDiagnostics(for url: URL, language: Language, generation: Int) async {
        guard diagnosticPullGeneration[url] == generation,
              pullsDiagnostics.contains(language), !pushesDiagnostics.contains(language), servers[language] != nil,
              let version = documentVersions[url]
        else { return }
        var params: [String: Any] = ["textDocument": ["uri": url.absoluteString]]
        if let previous = diagnosticResultIds[url] { params["previousResultId"] = previous }
        guard let reply = try? await sendRequest(method: "textDocument/diagnostic", params: params, language: language),
              let pulled = Self.parsePulledDiagnostics(from: reply)
        else { return }
        // The file changed or closed while the server worked: a newer pull
        // is already scheduled, and these results describe old text.
        guard diagnosticPullGeneration[url] == generation, documentVersions[url] == version else { return }
        switch pulled {
        case .full(let items, let resultId):
            diagnosticResultIds[url] = resultId
            publishDiagnostics(items, for: url)
        case .unchanged(let resultId):
            if let resultId { diagnosticResultIds[url] = resultId }
        }
    }

    // MARK: - Response parsing

    private func parseCompletions(from data: Data) -> [CompletionItem] {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let result = json["result"]
        else { return [] }

        // result may be a CompletionList ({ items: [...] }) or a raw array
        let items: [[String: Any]]
        if let list = result as? [String: Any], let its = list["items"] as? [[String: Any]] {
            items = its
        } else if let raw = result as? [[String: Any]] {
            items = raw
        } else {
            return []
        }

        // Repopulate the resolve-backing cache for exactly this response —
        // any item from a previous `complete()` call is no longer resolvable
        // (its row isn't showing anymore) and dropping it keeps the cache
        // bounded to "at most the last shown list" rather than growing forever.
        lastCompletionRawItems.removeAll(keepingCapacity: true)

        return items.compactMap { item in
            guard let label = item["label"] as? String else { return nil }
            let kind       = completionKindName(item["kind"] as? Int)
            let detail     = item["detail"] as? String
            let insertText = (item["insertText"] as? String) ?? label
            let documentation = Self.extractDocumentation(from: item["documentation"])
            let sortText   = item["sortText"] as? String
            let filterText = item["filterText"] as? String

            let completionItem = CompletionItem(
                label: label, kind: kind, detail: detail, insertText: insertText,
                documentation: documentation, sortText: sortText, filterText: filterText
            )
            if let rawData = try? JSONSerialization.data(withJSONObject: item) {
                lastCompletionRawItems[completionItem.id] = rawData
            }
            return completionItem
        }
    }

    /// Normalizes an LSP hover/completion "documentation-shaped" value —
    /// a plain `string`, a `MarkupContent`/`MarkedString` object (`{value}`),
    /// or an array of either — into a single display string. Shared by
    /// `parseHover` and completion parsing/`resolve`, which all receive the
    /// same handful of shapes for free-form doc text.
    private static func extractDocumentation(from value: Any?) -> String? {
        if let str = value as? String { return str.isEmpty ? nil : str }
        if let obj = value as? [String: Any] { return obj["value"] as? String }
        if let arr = value as? [[String: Any]] {
            let joined = arr.compactMap { $0["value"] as? String }.joined(separator: "\n\n")
            return joined.isEmpty ? nil : joined
        }
        return nil
    }

    private func completionKindName(_ kind: Int?) -> String {
        switch kind {
        case 1:  return "text"
        case 2:  return "method"
        case 3:  return "function"
        case 4:  return "constructor"
        case 5:  return "field"
        case 6:  return "variable"
        case 7:  return "class"
        case 8:  return "interface"
        case 9:  return "module"
        case 10: return "property"
        case 14: return "keyword"
        case 17: return "file"
        case 18: return "reference"
        default: return "unknown"
        }
    }

    private func parseHover(from data: Data) -> String? {
        guard
            let json    = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let result  = json["result"] as? [String: Any]
        else { return nil }

        return Self.extractDocumentation(from: result["contents"])
    }

    /// Parses a `textDocument/definition` response's `result`, which per the
    /// LSP spec may be a single `Location`, an array of `Location`, or (for
    /// servers that support it) an array of `LocationLink`.
    private func parseDefinition(from data: Data) -> DefinitionLocation? {
        guard
            let json   = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let result = json["result"]
        else { return nil }

        if let single = result as? [String: Any] {
            return location(from: single)
        }
        if let array = result as? [[String: Any]] {
            return array.compactMap { location(from: $0) }.first
        }
        return nil
    }

    /// Parses one `Location` (`{ uri, range }`) or `LocationLink`
    /// (`{ targetUri, targetRange, ... }`) object into a `DefinitionLocation`,
    /// converting 0-based LSP positions to this app's 1-based convention.
    private func location(from entry: [String: Any]) -> DefinitionLocation? {
        guard
            let uriString = (entry["uri"] as? String) ?? (entry["targetUri"] as? String),
            let url       = URL(string: uriString),
            let range     = (entry["range"] as? [String: Any]) ?? (entry["targetRange"] as? [String: Any]),
            let start     = range["start"] as? [String: Any],
            let line      = start["line"] as? Int,
            let character = start["character"] as? Int
        else { return nil }

        return DefinitionLocation(fileURL: url, line: line + 1, character: character + 1)
    }

    /// Parses a `textDocument/references` response's `result`, which per the
    /// LSP spec is always an array of plain `Location` (never `LocationLink`,
    /// unlike `textDocument/definition`) — reuses the same `location(from:)`
    /// helper `parseDefinition` uses.
    private func parseReferences(from data: Data) -> [DefinitionLocation] {
        guard
            let json   = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let result = json["result"] as? [[String: Any]]
        else { return [] }

        return result.compactMap { location(from: $0) }
    }

    /// Parses a `textDocument/rename` response's `result` — a `WorkspaceEdit`
    /// — into a per-file URL → edits map. Handles both the common `changes`
    /// form (`{uri: TextEdit[]}`) and the alternate, versioned
    /// `documentChanges` form some servers send instead, whose entries nest
    /// the URI under `textDocument.uri` and the edits under `edits`. Each
    /// file entry is cast individually (rather than casting the whole
    /// `changes`/`documentChanges` collection in one shot) so one
    /// unexpectedly-shaped entry only drops that file, not the entire
    /// workspace edit.
    private func parseWorkspaceEdit(from data: Data) -> [URL: [LSPTextEdit]] {
        guard
            let json   = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let result = json["result"] as? [String: Any]
        else { return [:] }
        return Self.workspaceEdits(from: result)
    }

    /// Flattens a `WorkspaceEdit` object into per-file text edits. File
    /// create/rename/delete operations in `documentChanges` are skipped.
    static func workspaceEdits(from result: [String: Any]) -> [URL: [LSPTextEdit]] {
        var edits: [URL: [LSPTextEdit]] = [:]

        if let changes = result["changes"] as? [String: Any] {
            for (uriString, rawValue) in changes {
                guard let url = URL(string: uriString), let rawEdits = rawValue as? [[String: Any]] else { continue }
                edits[url] = rawEdits.compactMap(Self.parseTextEdit)
            }
        } else if let documentChanges = result["documentChanges"] as? [Any] {
            for case let entry as [String: Any] in documentChanges {
                guard
                    let doc       = entry["textDocument"] as? [String: Any],
                    let uriString = doc["uri"] as? String,
                    let url       = URL(string: uriString),
                    let rawEdits  = entry["edits"] as? [[String: Any]]
                else { continue }
                edits[url] = rawEdits.compactMap(Self.parseTextEdit)
            }
        }

        return edits
    }

    /// Parses a `textDocument/formatting` response's `result` — an array of
    /// `TextEdit` (`{range: {start, end}, newText}`) — and applies it to
    /// `originalContent`. Returns `nil` when `result` is missing, `null`, or
    /// an empty array (server ran but reports nothing to change).
    private func parseFormatting(from data: Data, originalContent: String) -> String? {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let result = json["result"] as? [[String: Any]],
            !result.isEmpty
        else { return nil }

        let edits = result.compactMap(Self.parseTextEdit)

        guard !edits.isEmpty else { return nil }
        return applyLSPTextEdits(edits, to: originalContent)
    }

    /// Parses a `textDocument/documentSymbol` response's `result` array,
    /// delegating each entry to `parseDocumentSymbol`. Returns an empty array
    /// when `result` is missing or not an array.
    private func parseDocumentSymbols(from data: Data) -> [DocumentSymbol] {
        guard
            let json   = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let result = json["result"] as? [[String: Any]]
        else { return [] }

        return result.compactMap(Self.parseDocumentSymbol)
    }

    /// Parses one entry of a `textDocument/documentSymbol` response into a
    /// `DocumentSymbol`, handling both shapes the LSP spec allows: the
    /// hierarchical `DocumentSymbol` (`range` + `selectionRange`, optional
    /// `children`) and the older, flat `SymbolInformation` (`location: {uri,
    /// range}`, no `selectionRange`, never nested) — servers that return the
    /// latter get the symbol's full `range` reused as its `selectionRange`,
    /// so "jump to symbol" still lands somewhere inside the symbol rather
    /// than failing outright. Recurses into `children` for the hierarchical
    /// form; converts 0-based LSP positions to this app's 1-based convention,
    /// matching `LSPManager.location(from:)`.
    private static func parseDocumentSymbol(_ entry: [String: Any]) -> DocumentSymbol? {
        guard let name = entry["name"] as? String, let kind = entry["kind"] as? Int else { return nil }

        let range: [String: Any]?
        let selectionRange: [String: Any]?
        if let r = entry["range"] as? [String: Any] {
            range = r
            selectionRange = (entry["selectionRange"] as? [String: Any]) ?? r
        } else if let location = entry["location"] as? [String: Any], let r = location["range"] as? [String: Any] {
            range = r
            selectionRange = r
        } else {
            range = nil
            selectionRange = nil
        }

        guard
            let range, let selectionRange,
            let rangeStart = range["start"] as? [String: Any],
            let rangeStartLine = rangeStart["line"] as? Int,
            let rangeEnd = range["end"] as? [String: Any],
            let rangeEndLine = rangeEnd["line"] as? Int,
            let selStart = selectionRange["start"] as? [String: Any],
            let selLine = selStart["line"] as? Int,
            let selChar = selStart["character"] as? Int
        else { return nil }

        let rawChildren = entry["children"] as? [[String: Any]]
        let children = rawChildren.map { $0.compactMap(parseDocumentSymbol) }

        return DocumentSymbol(
            name: name,
            kind: kind,
            line: selLine + 1,
            character: selChar + 1,
            rangeStartLine: rangeStartLine + 1,
            rangeEndLine: rangeEndLine + 1,
            children: (children?.isEmpty ?? true) ? nil : children
        )
    }

    /// Parses one LSP `TextEdit` (`{range: {start, end}, newText}`) object
    /// into an `LSPTextEdit`. Shared by `parseFormatting`
    /// (`textDocument/formatting`) and `parseWorkspaceEdit`
    /// (`textDocument/rename`) so the JSON shape is only decoded once.
    private static func parseTextEdit(_ entry: [String: Any]) -> LSPTextEdit? {
        guard
            let range     = entry["range"] as? [String: Any],
            let start     = range["start"] as? [String: Any],
            let end       = range["end"] as? [String: Any],
            let startLine = start["line"] as? Int,
            let startChar = start["character"] as? Int,
            let endLine   = end["line"] as? Int,
            let endChar   = end["character"] as? Int,
            let newText   = entry["newText"] as? String
        else { return nil }

        return LSPTextEdit(
            startLine: startLine, startCharacter: startChar,
            endLine: endLine, endCharacter: endChar,
            newText: newText
        )
    }
}

// MARK: - Errors

/// A JSON-RPC id, which the spec allows to be a number or a string.
private enum LSPRequestID: Sendable {
    case int(Int)
    case string(String)

    init?(_ value: Any?) {
        if let int = value as? Int { self = .int(int) }
        else if let string = value as? String { self = .string(string) }
        else { return nil }
    }

    var jsonValue: Any {
        switch self {
        case .int(let int): return int
        case .string(let string): return string
        }
    }
}

private enum LSPError: Error {
    case serverNotRunning(Language)
    case serverTerminated(Language)
    case requestTimedOut(String)
}

// MARK: - Data convenience

private extension Data {
    func hasSuffix(_ suffix: Data) -> Bool {
        guard count >= suffix.count else { return false }
        return self.suffix(suffix.count) == suffix
    }
}

// MARK: - TextEdit application (pure, unit-testable)

/// One `TextEdit` from an LSP response: replace the half-open range
/// `[start, end)` — expressed as 0-based `(line, character)` positions per
/// the LSP spec, `character` counted in UTF-16 code units — with `newText`.
struct LSPTextEdit: Sendable, Equatable {
    var startLine: Int
    var startCharacter: Int
    var endLine: Int
    var endCharacter: Int
    var newText: String
}

/// Applies `edits` to `content` the way a real LSP client applies a
/// `textDocument/formatting` response's `TextEdit[]`: every edit's
/// `(line, character)` position is resolved to a UTF-16 offset against the
/// *original*, unmodified `content` (LSP edits are always expressed relative
/// to the document version the server was asked to format, never relative to
/// each other), and the edits are then applied back-to-front — sorted by
/// start offset descending — so replacing one range never shifts the offsets
/// of an edit still waiting to be applied.
func applyLSPTextEdits(_ edits: [LSPTextEdit], to content: String) -> String {
    guard !edits.isEmpty else { return content }

    let ns = content as NSString
    let lineStarts = lspLineStartOffsets(in: content)

    func offset(line: Int, character: Int) -> Int {
        guard line >= 0, line < lineStarts.count else { return ns.length }
        return min(lineStarts[line] + character, ns.length)
    }

    let ranged: [(range: NSRange, newText: String, order: Int)] = edits.enumerated().compactMap { index, edit in
        let start = offset(line: edit.startLine, character: edit.startCharacter)
        let end   = offset(line: edit.endLine, character: edit.endCharacter)
        guard end >= start else { return nil }
        return (NSRange(location: start, length: end - start), edit.newText, index)
    }

    // Back to front. Inserts at the same offset go in reverse array order so
    // they end up in array order, as the spec requires (e.g. two imports
    // added at the top of a file).
    let result = NSMutableString(string: content)
    let backToFront = ranged.sorted { ($0.range.location, $0.order) > ($1.range.location, $1.order) }
    for (range, newText, _) in backToFront {
        guard range.location + range.length <= result.length else { continue }
        result.replaceCharacters(in: range, with: newText)
    }
    return result as String
}

/// Returns the UTF-16 offset at which each line starts in `content`
/// (index 0 is always 0; index 1 is the offset right after the first
/// `"\n"`, etc.) — used to convert LSP's 0-based `(line, character)`
/// positions into absolute UTF-16 offsets into `content`.
private func lspLineStartOffsets(in content: String) -> [Int] {
    var offsets = [0]
    var offset = 0
    for unit in content.utf16 {
        offset += 1
        if unit == 0x0A { offsets.append(offset) }
    }
    return offsets
}
