// SharedTypes.swift
// Athena — shared domain types used across the entire application.
// Swift 6, strict concurrency.

import Foundation
import SwiftUI

// MARK: - Panels

/// The answer when closing tabs with unsaved changes (switching projects,
/// Close Folder).
enum UnsavedTabsChoice: Sendable, Equatable {
    case saveAll
    case discard
    case cancel
}

enum SidebarPanel: String, Sendable, CaseIterable {
    case files, git, search, database, sfcc, npm, debug, outline, testing
}

// MARK: - Debugger

enum DebugState: Sendable, Equatable {
    case idle
    case launching
    case running
    case paused(reason: String)
    case stopped
}

struct DebugBreakpoint: Identifiable, Sendable {
    let id: UUID = UUID()
    let filePath: String
    let line: Int
    var isVerified: Bool = false
}

struct DebugStackFrame: Identifiable, Sendable {
    let id: Int
    let name: String
    let sourceURL: URL?
    let line: Int
    let column: Int
}

struct DebugVariable: Identifiable, Sendable {
    let id: UUID = UUID()
    let name: String
    let value: String
    let type: String?
    let variablesReference: Int
}

/// Result of a DAP/CDP `evaluate` request (plan.md item 24) — shared by
/// watch expressions and the debug console REPL, both of which just want
/// "expression in, display string + type out" against a specific frame.
struct DAPEvaluateResult: Sendable {
    let result: String
    let type: String?
    let variablesReference: Int
}

/// A user-defined watch expression (plan.md item 24) that persists across
/// debug steps and re-evaluates every time the debugger pauses. `lastError`
/// is set (and `lastValue`/`lastType` cleared) when evaluation fails — e.g.
/// the expression references a variable out of scope for the current frame
/// — so the row can show an inline error instead of crashing or spamming
/// `AppState.statusMessage`.
struct WatchExpression: Identifiable, Sendable {
    let id: UUID = UUID()
    var expression: String
    var lastValue: String? = nil
    var lastType: String? = nil
    var lastError: String? = nil

    /// Pure "add" helper — trims whitespace, ignores a blank expression.
    /// Extracted the same way `TabModel.nextActiveId`/`TerminalSession.nextActiveId`
    /// pull their close-tab decision out into a testable free function, so the
    /// list-mutation logic doesn't need a live `AppState`/`DebugService` to test.
    static func appending(_ raw: String, to list: [WatchExpression]) -> [WatchExpression] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return list }
        var result = list
        result.append(WatchExpression(expression: trimmed))
        return result
    }

    /// Pure "remove" helper.
    static func removing(_ id: UUID, from list: [WatchExpression]) -> [WatchExpression] {
        list.filter { $0.id != id }
    }

    /// Applies a batch of freshly evaluated results (keyed by expression id)
    /// back onto `list` in place — expressions with no entry in `results`
    /// (shouldn't happen in practice, but keeps this total) pass through
    /// untouched rather than losing their last-known value.
    static func applying(
        _ results: [UUID: WatchEvaluationOutcome],
        to list: [WatchExpression]
    ) -> [WatchExpression] {
        list.map { expr in
            guard let outcome = results[expr.id] else { return expr }
            var updated = expr
            switch outcome {
            case .success(let r):
                updated.lastValue = r.result
                updated.lastType  = r.type
                updated.lastError = nil
            case .failure(let message):
                updated.lastValue = nil
                updated.lastType  = nil
                updated.lastError = message
            }
            return updated
        }
    }
}

/// Outcome of evaluating one watch expression. A plain enum rather than
/// Swift's `Result` — the failure case is just a display message, not an
/// `Error`, so there's no reason to require `Error` conformance of it.
enum WatchEvaluationOutcome: Sendable {
    case success(DAPEvaluateResult)
    case failure(String)
}

/// One transcript entry in the debug console REPL (plan.md item 24) —
/// the expression the user typed and its evaluated result (or error text).
struct DebugConsoleEntry: Identifiable, Sendable {
    let id: UUID = UUID()
    let expression: String
    let result: String
    let isError: Bool
}

struct LaunchConfig: Identifiable, Codable, Sendable {
    var id: UUID = UUID()
    var type: String       // "lldb", "python", "node-cdp", "chrome", "nextjs"
    var request: String    // "launch" or "attach"
    var name: String
    var program: String    // path, ${file}, or "" for browser configs
    var args: [String] = []
    var env: [String: String] = [:]
    var cwd: String = "${workspaceFolder}"
    var stopOnEntry: Bool = false
    var debugPort: Int? = nil    // CDP port: 9229 for Node, 9222 for Chrome
    var url: String? = nil       // Browser page URL to open / attach to
    // SFCC ("prophet") sessions — Prophet's launch.json keys. Any that are
    // nil fall back to dw.json, then to the active SFCC connection.
    var hostname: String? = nil
    var username: String? = nil
    var password: String? = nil
    var codeVersion: String? = nil
    /// Non-nil for a launch.json `compounds` entry: the names of the
    /// configurations it starts, in order (`type` is "compound").
    var compoundMembers: [String]? = nil

    /// Launch config types Athena debugs through the SFCC Script Debugger
    /// API. "prophet" is what existing VS Code launch.json files contain.
    static let sfccTypes: Set<String> = ["prophet", "sfcc"]
    var isSFCC: Bool { Self.sfccTypes.contains(type) }

    /// launch.json `compounds`: `{ "name": …, "configurations": ["a", "b" or {name}] }`,
    /// as pseudo-configs of type "compound" so they show up in the config picker.
    static func compounds(from json: [String: Any]) -> [LaunchConfig] {
        (json["compounds"] as? [[String: Any]] ?? []).compactMap { c in
            guard let name = c["name"] as? String else { return nil }
            let members = (c["configurations"] as? [Any] ?? []).compactMap {
                ($0 as? String) ?? (($0 as? [String: Any])?["name"] as? String)
            }
            guard !members.isEmpty else { return nil }
            var config = LaunchConfig(type: "compound", request: "launch", name: name, program: "")
            config.compoundMembers = members
            return config
        }
    }

    /// Parses one entry of launch.json's `configurations` array. `nil` when
    /// the three required keys (type, name, request) are missing.
    static func from(json c: [String: Any]) -> LaunchConfig? {
        guard let type = c["type"] as? String,
              let name = c["name"] as? String,
              let req  = c["request"] as? String else { return nil }
        return LaunchConfig(
            type:         type,
            request:      req,
            name:         name,
            program:      c["program"] as? String ?? "",
            args:         c["args"]    as? [String]         ?? [],
            env:          c["env"]     as? [String: String] ?? [:],
            cwd:          c["cwd"]     as? String ?? "${workspaceFolder}",
            stopOnEntry:  c["stopOnEntry"] as? Bool ?? false,
            debugPort:    c["port"] as? Int ?? c["debugPort"] as? Int,
            url:          c["url"] as? String,
            hostname:     c["hostname"] as? String,
            username:     c["username"] as? String,
            password:     c["password"] as? String,
            codeVersion:  c["codeversion"] as? String ?? c["codeVersion"] as? String ?? c["code-version"] as? String
        )
    }
}

// MARK: - Database connections

enum DBType: String, Codable, Sendable, CaseIterable {
    case postgresql = "PostgreSQL"
    case sqlite     = "SQLite"
    case mongodb    = "MongoDB"
    case mysql      = "MySQL"
    case oracle     = "Oracle"
    case mariadb    = "MariaDB"

    /// Engines Athena has a driver for. The others stay in the enum only so
    /// connections saved by older builds still decode; they're kept out of
    /// the picker and can't connect (see `AppState.connectAndBrowse`),
    /// rather than offering a choice that silently never works.
    var isSupported: Bool {
        switch self {
        case .postgresql, .sqlite: return true
        case .mongodb, .mysql, .oracle, .mariadb: return false
        }
    }

    static var supportedCases: [DBType] { allCases.filter(\.isSupported) }

    /// File-backed engines have no host/port/credentials — the `database`
    /// field is the file path.
    var isFileBased: Bool { self == .sqlite }

    var defaultPort: Int {
        switch self {
        case .postgresql: return 5432
        case .sqlite:     return 0
        case .mongodb:    return 27017
        case .mysql:      return 3306
        case .oracle:     return 1521
        case .mariadb:    return 3306
        }
    }

    var sfSymbol: String {
        switch self {
        case .postgresql: return "elephant"          // closest available
        case .sqlite:     return "doc.badge.gearshape"
        case .mongodb:    return "leaf.fill"
        case .mysql:      return "cylinder.fill"
        case .oracle:     return "building.columns.fill"
        case .mariadb:    return "cylinder.split.1x2.fill"
        }
    }

    var accentHex: UInt32 {
        switch self {
        case .postgresql: return 0x336791
        case .sqlite:     return 0x0F80CC
        case .mongodb:    return 0x4DB33D
        case .mysql:      return 0x00758F
        case .oracle:     return 0xF80000
        case .mariadb:    return 0xC0765A
        }
    }
}

struct DBConnection: Identifiable, Codable, Sendable {
    var id: UUID = UUID()
    var name: String
    var type: DBType
    var host: String        = "localhost"
    var port: Int
    var database: String    = ""
    var username: String    = ""
    var password: String    = ""   // never persisted to disk; lives in Keychain (see KeychainService.dbPassword)
    var isConnected: Bool   = false

    init(name: String, type: DBType) {
        self.name = name
        self.type = type
        self.port = type.defaultPort
    }
}

// `password` is deliberately excluded from the on-disk JSON; it round-trips
// through the Keychain instead. Decoding still reads a legacy plaintext
// password if present so existing settings files migrate transparently.
extension DBConnection {
    private enum CodingKeys: String, CodingKey {
        case id, name, type, host, port, database, username, password, isConnected
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id          = try c.decode(UUID.self, forKey: .id)
        name        = try c.decode(String.self, forKey: .name)
        type        = try c.decode(DBType.self, forKey: .type)
        host        = try c.decodeIfPresent(String.self, forKey: .host) ?? "localhost"
        port        = try c.decode(Int.self, forKey: .port)
        database    = try c.decodeIfPresent(String.self, forKey: .database) ?? ""
        username    = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        password    = try c.decodeIfPresent(String.self, forKey: .password) ?? ""  // legacy only
        // Always false on load, regardless of what's in the file: a live
        // `PostgresService` connection is in-memory only and can never
        // survive a relaunch, so a persisted `true` here is always stale.
        // Trusting it let "Browse Data" open an empty browser without ever
        // attempting a real connection — no error, no indication anything
        // was wrong, just a silently empty table list.
        isConnected = false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id,          forKey: .id)
        try c.encode(name,        forKey: .name)
        try c.encode(type,        forKey: .type)
        try c.encode(host,        forKey: .host)
        try c.encode(port,        forKey: .port)
        try c.encode(database,    forKey: .database)
        try c.encode(username,    forKey: .username)
        // password and isConnected intentionally omitted — the former lives
        // in the Keychain, the latter is live session state that's never
        // valid to reload from disk (see init(from:) above).
    }
}

// MARK: - Database browsing

/// A schema-qualified table reference (e.g. `public.users`).
struct DBTableRef: Identifiable, Sendable, Hashable {
    var id: String { "\(schema).\(name)" }
    let schema: String
    let name: String

    /// Double-quoted, injection-safe form for interpolating into SQL —
    /// identifiers can't be bound as query parameters, so this is the
    /// standard SQL escape (embedded `"` doubled) instead.
    var qualifiedSQL: String {
        "\(DBTableRef.quoted(schema)).\(DBTableRef.quoted(name))"
    }

    static func quoted(_ identifier: String) -> String {
        "\"\(identifier.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}

/// One column's shape, as reported by `information_schema`.
struct DBColumn: Sendable, Hashable, Identifiable {
    var id: String { name }
    let name: String
    let dataTypeName: String
    let isPrimaryKey: Bool
}

/// A single cell's value, decoded from whatever Postgres wire type it came
/// in as. Kept to a small set of display-friendly cases rather than mirroring
/// every Postgres type — anything not specifically handled decodes as `.text`
/// via its string representation, which covers dates/UUIDs/JSON/etc. well
/// enough for a browsing/editing grid without a type for each of them.
enum DBValue: Sendable, Hashable {
    case text(String)
    case int(Int64)
    case double(Double)
    case bool(Bool)
    case null

    var displayString: String {
        switch self {
        case .text(let s):   return s
        case .int(let i):    return String(i)
        case .double(let d): return String(d)
        case .bool(let b):   return b ? "true" : "false"
        case .null:          return ""
        }
    }

    /// Parses freeform edited text back into a `DBValue`, matching
    /// `original`'s case so e.g. editing an int cell keeps producing `.int`
    /// rather than silently turning the column into text server-side. Falls
    /// back to `.text` when the typed value doesn't parse as the original
    /// type — better to let the database reject an invalid edit than to
    /// silently store something the user didn't type.
    static func parsing(_ text: String, matching original: DBValue) -> DBValue {
        if text.isEmpty { return .null }
        switch original {
        case .int:
            return Int64(text).map(DBValue.int) ?? .text(text)
        case .double:
            return Double(text).map(DBValue.double) ?? .text(text)
        case .bool:
            switch text.lowercased() {
            case "true", "t", "1", "yes": return .bool(true)
            case "false", "f", "0", "no": return .bool(false)
            default: return .text(text)
            }
        case .text, .null:
            return .text(text)
        }
    }
}

/// One fetched row. `id` is its position in the fetched result set (stable
/// for the lifetime of one fetch, which is all a `List`/`Table` selection
/// needs) — not a database identity, since not every table has one.
struct DBRow: Identifiable, Sendable {
    let id: Int
    var values: [String: DBValue]
}

/// The result of browsing one table: its columns (with primary-key flags,
/// which gate whether a cell is editable) and the rows fetched for it.
struct DBTableData: Sendable {
    let table: DBTableRef
    let columns: [DBColumn]
    var rows: [DBRow]
    /// True once every row of the table was fetched (fewer rows came back
    /// than the fetch limit) — lets the UI show "showing first N of ..." only
    /// when it's actually true.
    let isComplete: Bool
}

/// The result of one ad-hoc SQL statement from the query console. Row-
/// returning statements fill `columns`/`rows` (never editable — a result set
/// has no addressable identity); everything else reports `affectedRows`
/// when the engine can tell.
struct DBQueryResult: Sendable {
    let columns: [DBColumn]
    var rows: [DBRow]
    let affectedRows: Int?
    let elapsed: Duration
    /// True when more rows existed than the console's fetch limit.
    let isTruncated: Bool

    /// `SELECT a.id, b.id …` yields two columns named `id`. Rows are keyed
    /// by column name and the grid identifies columns by name, so the
    /// second becomes `id (2)`, third `id (3)`, and so on.
    static func uniqueColumnNames(_ names: [String]) -> [String] {
        var seen: [String: Int] = [:]
        return names.map { name in
            let count = (seen[name] ?? 0) + 1
            seen[name] = count
            return count == 1 ? name : "\(name) (\(count))"
        }
    }

    /// Whether `sql`'s leading keyword is one whose "changes" count means
    /// anything. SQLite's change counter reports the *last* DML statement,
    /// so reading it after `CREATE TABLE` would show a stale number.
    static func isDataModifying(_ sql: String) -> Bool {
        let keyword = sql.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix { $0.isLetter }
            .uppercased()
        return ["INSERT", "UPDATE", "DELETE", "REPLACE"].contains(keyword)
    }
}

enum BottomPanel: String, Sendable, CaseIterable {
    case terminal, scripts, output, problems, sfcclogs, references, debugConsole, hierarchy, httpResponse, queryResults
}

// MARK: - Language

enum Language: String, Sendable, CaseIterable {
    case swift
    case typescript
    case javascript
    case python
    case rust
    case go
    case json
    case css
    case html
    case isml
    case ds
    case markdown
    case image
    case plaintext
    case yaml
    case sql
    case shell
    case php
    case java
    case kotlin
    case c
    case cpp
    case ruby
    case vue
    case svelte
    case toml
    case graphql
    case env
    case dockerfile
    case prisma
    case astro

    /// Returns the file extensions associated with this language.
    var fileExtensions: [String] {
        switch self {
        case .swift:      return ["swift"]
        case .typescript: return ["ts", "tsx", "mts", "cts"]
        case .javascript: return ["js", "jsx", "mjs", "cjs"]
        case .python:     return ["py"]
        case .rust:       return ["rs"]
        case .go:         return ["go"]
        case .json:       return ["json", "jsonc"]
        case .css:        return ["css", "scss", "less"]
        case .html:       return ["html", "htm"]
        case .isml:       return ["isml"]
        case .ds:         return ["ds"]
        case .markdown:   return ["md", "markdown"]
        // Formats NSImage loads natively (plan.md item 26, "G1") — opening one
        // of these shows `ImagePreviewView` instead of the plain-text editor.
        // `svg` deliberately included per the task spec even though it's also
        // XML source; there is no "open as text" escape hatch yet.
        case .image:      return ["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "tiff", "tif"]
        case .plaintext:  return []
        case .yaml:       return ["yaml", "yml"]
        case .sql:        return ["sql"]
        case .shell:      return ["sh", "bash", "zsh", "mk"]
        case .php:        return ["php"]
        case .java:       return ["java"]
        case .kotlin:     return ["kt", "kts"]
        case .c:          return ["c", "h"]
        case .cpp:        return ["cpp", "cc", "cxx", "hpp", "hh", "hxx"]
        case .ruby:       return ["rb", "rake", "gemspec"]
        case .vue:        return ["vue"]
        case .svelte:     return ["svelte"]
        case .toml:       return ["toml"]
        case .graphql:    return ["graphql", "gql"]
        case .env:        return ["env"]
        case .dockerfile: return ["dockerfile"]
        case .prisma:     return ["prisma"]
        case .astro:      return ["astro"]
        }
    }

    /// Whole file names that identify a language regardless of extension:
    /// `Dockerfile`, `.env`, `Makefile` and friends. Case-insensitive.
    static func detect(fileName: String) -> Language? {
        let name = fileName.lowercased()
        switch name {
        case "dockerfile", "containerfile": return .dockerfile
        case "makefile", "gnumakefile", ".bashrc", ".bash_profile", ".zshrc", ".zprofile",
             ".zshenv", ".profile": return .shell
        case "gemfile", "rakefile", "podfile", "fastfile": return .ruby
        case ".env": return .env
        default: break
        }
        if name.hasPrefix("dockerfile.") { return .dockerfile }
        if name.hasPrefix(".env.") { return .env }
        return nil
    }

    /// Detects the language for a given file URL: well-known file names
    /// first, then the path extension.
    static func detect(from url: URL) -> Language {
        if let named = detect(fileName: url.lastPathComponent) { return named }
        let ext = url.pathExtension.lowercased()
        for language in Language.allCases {
            if language.fileExtensions.contains(ext) {
                return language
            }
        }
        return .plaintext
    }

    /// Human-readable name for the status bar and Settings.
    var displayName: String {
        switch self {
        case .swift: return "Swift"
        case .typescript: return "TypeScript"
        case .javascript: return "JavaScript"
        case .python: return "Python"
        case .rust: return "Rust"
        case .go: return "Go"
        case .json: return "JSON"
        case .css: return "CSS"
        case .html: return "HTML"
        case .isml: return "ISML"
        case .ds: return "DS"
        case .markdown: return "Markdown"
        case .image: return "Image"
        case .plaintext: return "Plaintext"
        case .yaml: return "YAML"
        case .sql: return "SQL"
        case .shell: return "Shell"
        case .php: return "PHP"
        case .java: return "Java"
        case .kotlin: return "Kotlin"
        case .c: return "C"
        case .cpp: return "C++"
        case .ruby: return "Ruby"
        case .vue: return "Vue"
        case .svelte: return "Svelte"
        case .toml: return "TOML"
        case .graphql: return "GraphQL"
        case .env: return ".env"
        case .dockerfile: return "Dockerfile"
        case .prisma: return "Prisma"
        case .astro: return "Astro"
        }
    }

    /// Line-comment token used by Toggle Line Comment; "" when line comments
    /// aren't well-defined for the language.
    var lineCommentToken: String {
        switch self {
        case .python, .yaml, .shell, .ruby, .toml, .graphql, .env, .dockerfile:
            return "#"
        case .swift, .typescript, .javascript, .rust, .go, .css, .ds,
             .php, .java, .kotlin, .c, .cpp, .prisma:
            return "//"
        case .sql:
            return "--"
        case .json, .html, .isml, .markdown, .plaintext, .image, .vue, .svelte, .astro:
            return ""
        }
    }

    /// The LSP `languageId` for `didOpen`. JSX/TSX and SCSS/Less get their own
    /// ids so servers parse them correctly.
    func lspLanguageId(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        switch self {
        case .typescript: return ext == "tsx" ? "typescriptreact" : "typescript"
        case .javascript: return ext == "jsx" ? "javascriptreact" : "javascript"
        case .css:        return ext == "scss" ? "scss" : (ext == "less" ? "less" : "css")
        case .json:       return ext == "jsonc" ? "jsonc" : "json"
        case .shell:      return "shellscript"
        case .env:        return "dotenv"
        default:          return rawValue
        }
    }
}

// MARK: - SFCC / Demandware

struct SFCCConnection: Identifiable, Codable, Sendable {
    var id: UUID          = UUID()
    var name: String
    var hostname: String       // e.g. "dev01-abc.demandware.net"
    var username: String       = ""
    var password: String       = ""   // never persisted to disk; lives in Keychain (see KeychainService.sfccPassword)
    var codeVersion: String    = "version1"
    var cartridgesPath: String = "cartridges"  // relative or absolute
    var isActive: Bool         = false
}

// `password` is excluded from the on-disk JSON and stored in the Keychain.
// Decoding still reads a legacy plaintext password so existing settings
// files migrate transparently on first load.
extension SFCCConnection {
    private enum CodingKeys: String, CodingKey {
        case id, name, hostname, username, password, codeVersion, cartridgesPath, isActive
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id             = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name           = try c.decode(String.self, forKey: .name)
        hostname       = try c.decode(String.self, forKey: .hostname)
        username       = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        password       = try c.decodeIfPresent(String.self, forKey: .password) ?? ""  // legacy only
        codeVersion    = try c.decodeIfPresent(String.self, forKey: .codeVersion) ?? "version1"
        cartridgesPath = try c.decodeIfPresent(String.self, forKey: .cartridgesPath) ?? "cartridges"
        isActive       = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id,             forKey: .id)
        try c.encode(name,           forKey: .name)
        try c.encode(hostname,       forKey: .hostname)
        try c.encode(username,       forKey: .username)
        // password intentionally omitted — stored in the Keychain
        try c.encode(codeVersion,    forKey: .codeVersion)
        try c.encode(cartridgesPath, forKey: .cartridgesPath)
        try c.encode(isActive,       forKey: .isActive)
    }
}

/// What an upload-log entry did to the sandbox: pushed a file or removed one.
enum SFCCUploadKind: String, Codable, Sendable {
    case upload, delete
    /// A whole cartridge replaced in one archive (`uploadAllCartridges`),
    /// rather than a single file saved.
    case cartridge
}

enum SFCCUploadStatus: Codable, Sendable, Equatable {
    case success
    case failure(String)
}

/// One WebDAV upload/delete attempt against the active sandbox — the rows of
/// the "Uploads" pane in the SFCC bottom panel and of the on-disk audit log
/// (`SFCCService.uploadLogFileURL`).
struct SFCCUploadRecord: Identifiable, Codable, Sendable, Equatable {
    var id: UUID = UUID()
    var date: Date
    var relativePath: String     // cartridge-relative, e.g. "app_custom/cartridge/templates/…"
    var connectionName: String
    var codeVersion: String
    var kind: SFCCUploadKind
    var status: SFCCUploadStatus

    var fileName: String { relativePath.components(separatedBy: "/").last ?? relativePath }

    var failureMessage: String? {
        if case .failure(let message) = status { return message }
        return nil
    }
}

// MARK: - Diagnostics

enum DiagnosticSeverity: Sendable, Equatable {
    case error, warning, information, hint
}

// MARK: - Claude accounts

struct ClaudeAccount: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// CLI binary to launch — both accounts run the same `claude` executable.
    let binaryName: String
    /// `CLAUDE_CONFIG_DIR` for this account, or `nil` for the default root.
    /// This is exactly what the `claude-work` shell wrapper does, so Athena
    /// can launch the binary directly instead of going through a login shell.
    let configDirectory: String?

    static let personal = ClaudeAccount(
        id: "personal", name: "Personal", binaryName: "claude", configDirectory: nil
    )
    static let work = ClaudeAccount(
        id: "work", name: "Work", binaryName: "claude",
        configDirectory: "\(NSHomeDirectory())/.claude-work"
    )
    static let all: [ClaudeAccount] = [.personal, .work]

    /// Accounts actually set up on this Mac — an alternate account only
    /// counts once its config directory exists, so single-account users
    /// never see an account switcher.
    static var available: [ClaudeAccount] {
        all.filter { account in
            guard let dir = account.configDirectory else { return true }
            return FileManager.default.fileExists(atPath: dir)
        }
    }
}

/// A file staged for (or sent with) a Claude panel message. Athena never
/// reads or transcodes the file itself — it only passes the absolute path
/// through to the `claude` CLI process, which has its own filesystem and
/// Bash access and decodes media (e.g. video via ffmpeg) itself.
struct ClaudeAttachment: Identifiable, Equatable, Sendable {
    let id: UUID = UUID()
    let url: URL

    var fileName: String { url.lastPathComponent }

    private static let videoExtensions: Set<String> = [
        "mp4", "mov", "m4v", "avi", "mkv", "webm", "flv", "wmv", "mpg", "mpeg"
    ]
    private static let audioExtensions: Set<String> = [
        "mp3", "wav", "m4a", "aac", "flac", "ogg", "aiff"
    ]
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp", "svg"
    ]

    var isVideo: Bool { Self.videoExtensions.contains(url.pathExtension.lowercased()) }
    var isAudio: Bool { Self.audioExtensions.contains(url.pathExtension.lowercased()) }
    var isImage: Bool { Self.imageExtensions.contains(url.pathExtension.lowercased()) }

    var iconName: String {
        if isVideo { return "video" }
        if isAudio { return "waveform" }
        if isImage { return "photo" }
        return "doc"
    }
}

// MARK: - Editor commands

/// Editor-level actions dispatched from the keybinding system to the active
/// text view (which can't be reached directly from AppState).
enum EditorCommand: Sendable, Equatable {
    case find
    case findAndReplace
    case goToLine
    case toggleComment
    case indent
    case outdent
    case selectNextOccurrence
    case findReferences
    case renameSymbol
    case quickFix
    /// Refactor menu (⌃T); a group restricts it to one kind of refactoring.
    case refactor(RefactorGroup?)
    case moveLineUp
    case moveLineDown
    case copyLineUp
    case copyLineDown
    case deleteLine
    case fold
    case unfold
    case toggleFold
    case foldAll
    case unfoldAll
    case foldLevel(Int)
    case goToMatchingBracket
    case transformLines(LineTransform)
    case insertCursorAbove
    case insertCursorBelow
    case columnSelect(ColumnSelectDirection)
    case expandEmmet
    /// Ask for an inline suggestion now (⌥\).
    case triggerInlineSuggestion
    /// Accept the visible suggestion up to its next line break.
    case acceptInlineSuggestionLine
    /// Ask for a next-edit prediction now.
    case triggerNextEdit
    /// Give the focused editor keyboard focus (⌘Esc back from Claude).
    case focusEditor
    /// ⌘K: edit the selection (or insert at the caret) with Claude.
    case inlineEdit
    /// An accepted ⌘K edit, for the editor showing that tab.
    case applyInlineEdit(InlineEditApplication)
}

// MARK: - Code folding

/// A foldable span of lines, 0-based and inclusive. Folding hides lines
/// `startLine + 1 ... endLine` and leaves `startLine` (the header) visible.
struct FoldRange: Sendable, Equatable, Hashable {
    var startLine: Int
    var endLine: Int
}

/// Line/selection text transforms dispatched as `EditorCommand.transformLines`.
enum LineTransform: Sendable, Equatable {
    case sortAscending, sortDescending, reverse, removeDuplicates
    case trimTrailingWhitespace, join
    case uppercase, lowercase, titlecase
}

/// Keyboard box-selection step (⌥⇧⌘+arrows).
enum ColumnSelectDirection: Sendable, Equatable { case up, down, left, right }

// MARK: - Workspace & Files

struct WorkspaceModel: Identifiable, Sendable {
    let id = UUID()
    var rootURL: URL

    var name: String { rootURL.lastPathComponent }
}

struct FileNode: Identifiable, Sendable {
    let url: URL
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var isDirectory: Bool
    var children: [FileNode]?
    var isExpanded: Bool = false
    var depth: Int = 0
}

// MARK: - Tabs

struct TabModel: Identifiable, Sendable {
    let id = UUID()
    var fileURL: URL?
    var title: String
    var content: String = ""
    var isDirty: Bool = false
    var language: Language = .plaintext
    var cursorLine: Int = 1
    var cursorColumn: Int = 1
    /// 0-based header lines of the regions folded in the editor (code folding).
    var foldedLines: [Int] = []
    /// Set when the file backing this tab changed on disk while the tab had
    /// unsaved edits (so the silent-reload path in `AppState` couldn't just
    /// overwrite it). Drives the "file changed on disk" banner in
    /// `CodeEditorView`.
    var externallyModified: Bool = false
    /// Markdown-only Source/Preview toggle (plan.md item 26, "G2") — kept on
    /// `TabModel` rather than local `@State` in `CodeEditorView` so it
    /// persists per-tab and doesn't bleed onto the next markdown tab
    /// switched into (a plain `@State` in that view isn't reset by a tab
    /// switch, since the view's identity in the SwiftUI tree doesn't change
    /// when `AppState.activeTab(in:)` swaps out from under it — see
    /// `EditorPaneView.body`). Ignored for every non-markdown language.
    var isMarkdownPreview: Bool = false
    /// A preview tab (italic title), opened by a single click in the
    /// explorer: the next single click replaces it. Editing, saving, a
    /// double click or a deliberate open makes it permanent.
    var isPreview: Bool = false

    static func untitled() -> TabModel {
        TabModel(title: "Untitled")
    }
}

// MARK: - Tool checks

/// A missing external tool, found by the first-run checks or when a file
/// needs a language server that isn't installed. Shown as a dismissible
/// banner so the feature that depends on it doesn't just fail quietly.
struct ToolNotice: Identifiable, Sendable, Equatable {
    /// Stable per tool ("git", "claude", "lsp.typescript"); dismissals are
    /// remembered by it.
    var id: String
    var title: String
    /// What doesn't work without it.
    var detail: String
    /// A command that installs it.
    var installCommand: String
}

// MARK: - Code actions

/// A server-side command attached to a code action, run with
/// `workspace/executeCommand`. `arguments` is the raw JSON array, kept
/// opaque because each server defines its own argument shapes.
struct LSPCommand: Sendable, Equatable {
    var command: String
    var arguments: Data?
}

/// One entry of a `textDocument/codeAction` reply (Quick Fix, ⌘.). An
/// action carries an edit, a command, or both; the edit is applied first.
struct CodeAction: Identifiable, Sendable {
    let id = UUID()
    var title: String
    var kind: String?
    var isPreferred: Bool = false
    var edits: [URL: [LSPTextEdit]] = [:]
    var command: LSPCommand?
    /// The server that produced it, which is also the one that runs `command`.
    var language: Language

    var isQuickFix: Bool { kind?.hasPrefix("quickfix") ?? false }
}

// MARK: - Refactorings

/// The refactoring families of the Refactor menu, from the LSP code action
/// kinds `refactor.extract`, `.inline`, `.move` and `.rewrite` (plain
/// `refactor` and unknown sub-kinds land in `.other`).
enum RefactorGroup: Int, CaseIterable, Sendable {
    case extract, inline, move, rewrite, other

    var title: String {
        switch self {
        case .extract: return "Extract"
        case .inline:  return "Inline"
        case .move:    return "Move"
        case .rewrite: return "Rewrite"
        case .other:   return "Refactor"
        }
    }
}

extension CodeAction {
    /// True for `refactor` and any `refactor.*` kind; quick fixes and
    /// `source.*` actions (organize imports…) are not refactorings.
    var isRefactor: Bool {
        guard let kind else { return false }
        return kind == "refactor" || kind.hasPrefix("refactor.")
    }

    var refactorGroup: RefactorGroup {
        guard let kind, isRefactor else { return .other }
        let parts = kind.split(separator: ".")
        guard parts.count >= 2 else { return .other }
        switch parts[1] {
        case "extract": return .extract
        case "inline":  return .inline
        case "move":    return .move
        case "rewrite": return .rewrite
        default:        return .other
        }
    }

    /// The refactorings among `actions`, grouped in menu order (empty
    /// groups dropped). `only` keeps a single group.
    static func refactorMenu(_ actions: [CodeAction], only: RefactorGroup? = nil) -> [(group: RefactorGroup, actions: [CodeAction])] {
        let refactors = actions.filter(\.isRefactor)
        return RefactorGroup.allCases.compactMap { group in
            if let only, only != group { return nil }
            let inGroup = refactors.filter { $0.refactorGroup == group }
            return inGroup.isEmpty ? nil : (group, inGroup)
        }
    }
}

/// A closed editor tab remembered for Reopen Closed Editor (⇧⌘T): the file
/// and where the caret was, both 1-based.
struct ClosedTab: Sendable, Equatable {
    var fileURL: URL
    var line: Int
    var column: Int
}

extension TabModel {
    /// Computes the tab that should become active after closing `closedId`
    /// within `tabs` — prefer the tab now at the same index, falling back to
    /// the last remaining one; `nil` once none remain. Returns
    /// `previousActiveId` unchanged when the closed tab wasn't the active
    /// one. Mirrors `TerminalSession.nextActiveId`'s rule exactly; shared by
    /// both the primary and secondary editor group's close-tab logic
    /// (plan.md item 22) so "which tab activates next" can't drift between
    /// the two panes.
    static func nextActiveId(
        afterClosing closedId: UUID,
        in tabs: [TabModel],
        previousActiveId: UUID?
    ) -> UUID? {
        guard previousActiveId == closedId else { return previousActiveId }
        guard let index = tabs.firstIndex(where: { $0.id == closedId }) else {
            return previousActiveId
        }
        var remaining = tabs
        remaining.remove(at: index)
        guard !remaining.isEmpty else { return nil }
        let newIndex = min(index, remaining.count - 1)
        return remaining[newIndex].id
    }
}

// MARK: - Editor Groups (Split Editor)

/// Identifies one of the (at most two) editor panes once the editor is split
/// (plan.md item 22, "Split Editor Right"). `.primary` is always present —
/// it's `AppState.openTabs`/`activeTabId` directly, kept as top-level fields
/// rather than wrapped in an `EditorGroup` to minimize disruption to the
/// dozens of call sites already written against "the" active tab from before
/// split editors existed. `.secondary` only exists while
/// `AppState.secondaryGroup != nil`.
enum EditorGroupSide: Sendable, Equatable {
    case primary
    case secondary

    /// The other side — used to check whether a file being closed in one
    /// group is still open as an independent tab in the other before
    /// tearing down its LSP/file-watch/diagnostics state (`AppState.closeTab`).
    var other: EditorGroupSide {
        switch self {
        case .primary:   return .secondary
        case .secondary: return .primary
        }
    }
}

/// The secondary editor pane's tab state (plan.md item 22). `nil` on
/// `AppState.secondaryGroup` means "not split" — matching how `debugState`/
/// other optional-feature state already models "feature not active" in this
/// codebase — and single-pane behavior must be identical to today in that
/// case. The primary pane deliberately isn't wrapped in this same type; see
/// `EditorGroupSide`'s doc comment.
struct EditorGroup: Identifiable, Sendable {
    let id: UUID = UUID()
    var tabs: [TabModel] = []
    var activeTabId: UUID?

    var activeTab: TabModel? {
        tabs.first { $0.id == activeTabId }
    }
}

// MARK: - Terminal Sessions

/// One tab in the integrated terminal panel (plan.md item 21). SwiftTerm's
/// `LocalProcessTerminalView` has no notion of running more than one shell
/// per instance, so each session needs its own view instance — this model
/// just carries the identity/title/shell that view is bound to, letting
/// SwiftUI diff a list of sessions the same way `openTabs`/`TabModel`
/// already works for editor tabs.
struct TerminalSession: Identifiable, Sendable {
    let id: UUID = UUID()
    var title: String
    let shell: String
    /// The open workspace's root, or `nil` with no workspace open — the
    /// shell then falls back to its own default (usually `$HOME`).
    var currentDirectory: String? = nil
    /// Run first, then the shell carries on interactively (e.g. `claude`
    /// for "Open Claude in Terminal").
    var initialCommand: String? = nil

    /// The shell's arguments: interactive login, plus the initial command
    /// followed by a fresh interactive shell when there is one.
    var shellArguments: [String] {
        guard let initialCommand else { return ["-i", "-l"] }
        return ["-i", "-l", "-c", "\(initialCommand); exec \(Self.shellQuoted(shell)) -i -l"]
    }

    /// `'…'`-quotes a word for a POSIX shell.
    static func shellQuoted(_ word: String) -> String {
        "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

extension TerminalSession {
    /// Computes the session that should become active after closing
    /// `closedId`, mirroring `AppState.closeTab`'s adjacent-selection rule:
    /// prefer the session now at the same index, falling back to the last
    /// remaining one; `nil` once none remain. Returns `previousActiveId`
    /// unchanged when the closed session wasn't the active one.
    static func nextActiveId(
        afterClosing closedId: UUID,
        in sessions: [TerminalSession],
        previousActiveId: UUID?
    ) -> UUID? {
        guard previousActiveId == closedId else { return previousActiveId }
        guard let index = sessions.firstIndex(where: { $0.id == closedId }) else {
            return previousActiveId
        }
        var remaining = sessions
        remaining.remove(at: index)
        guard !remaining.isEmpty else { return nil }
        let newIndex = min(index, remaining.count - 1)
        return remaining[newIndex].id
    }
}

// MARK: - Session Restore

/// A single persisted tab within a workspace session — enough to reopen the
/// file via `AppState.openFile(_:)` and restore its last cursor position.
struct SessionTab: Codable, Sendable {
    var path: String
    var cursorLine: Int
    var cursorColumn: Int
}

/// The persisted tab layout for one workspace root. Stored keyed by the
/// workspace's absolute path inside the `"workspaceSessions"` settings entry,
/// so each project folder remembers its own tabs independently of any other.
struct WorkspaceSession: Codable, Sendable {
    var tabs: [SessionTab] = []
    var activePath: String?
}

// MARK: - Hot Exit

/// Size and modification time of a file on disk, taken when a session
/// snapshot is written. Comparing it at restore time tells whether the file
/// changed behind an unsaved buffer's back.
struct DiskStamp: Codable, Sendable, Equatable {
    var mtimeMillis: Int64
    var size: Int64
}

/// One editor tab in a `SessionSnapshot`. `unsavedContent` is set only for a
/// dirty tab; a clean tab is reopened from disk.
struct SessionTabState: Codable, Sendable, Equatable {
    /// `nil` for an Untitled tab.
    var path: String?
    var title: String
    var cursorLine: Int
    var cursorColumn: Int
    var unsavedContent: String?
    /// On-disk state of `path` at snapshot time (dirty file-backed tabs only).
    var diskStamp: DiskStamp?
    /// The tab was already flagged "changed on disk" when the snapshot was taken.
    var externallyModified: Bool = false
    var isMarkdownPreview: Bool = false
    /// 0-based header lines of the folded regions; nil in older snapshots.
    var foldedLines: [Int]? = nil
}

/// Everything hot exit restores on launch: workspace, both editor groups,
/// active tabs, cursors and unsaved buffers. Stored as a single JSON file by
/// `SessionStore`.
struct SessionSnapshot: Codable, Sendable, Equatable {
    static let currentVersion = 1

    var version: Int = SessionSnapshot.currentVersion
    var workspacePath: String?
    var primaryTabs: [SessionTabState] = []
    var primaryActiveIndex: Int?
    /// `nil` when the editor was not split.
    var secondaryTabs: [SessionTabState]?
    var secondaryActiveIndex: Int?
    var secondaryFocused: Bool = false
    /// Claude tabs with a conversation; nil in older snapshots.
    var claudeTabs: [ClaudeTabState]? = nil
    var claudeActiveIndex: Int? = nil

    var isEmpty: Bool {
        workspacePath == nil && primaryTabs.isEmpty && (secondaryTabs ?? []).isEmpty
    }
}

/// One Claude tab in a `SessionSnapshot`: its session, its name, and
/// whether a turn was running (so the CLI may continue it).
struct ClaudeTabState: Codable, Sendable, Equatable {
    var sessionId: String
    var customTitle: String?
    var wasRunning: Bool = false
    /// A worktree tab's folder; nil at the workspace root.
    var workingDirectory: String? = nil
}

// MARK: - Git

struct GitStatus: Sendable {
    var branch: String = ""
    var staged: [GitFileChange] = []
    var unstaged: [GitFileChange] = []
    var untracked: [GitFileChange] = []
    /// Files `git status` reports as unmerged (`UU`/`AA`/`DD`/… porcelain
    /// codes) — an active, unresolved merge/rebase conflict. Kept separate
    /// from `staged`/`unstaged` rather than landing in (or duplicated
    /// across) both, since "conflicted" isn't really either bucket. Feeds
    /// the editor's merge-conflict resolution UI (plan.md item 23, "D5") as
    /// the gate against a false positive on a file that merely *contains*
    /// the literal marker strings for an unrelated reason.
    var conflicted: [GitFileChange] = []
    var ahead: Int = 0
    var behind: Int = 0

    var isClean: Bool {
        staged.isEmpty && unstaged.isEmpty && untracked.isEmpty && conflicted.isEmpty
    }
}

struct GitFileChange: Identifiable, Sendable {
    let id = UUID()
    var path: String
    var status: String
}

struct GitCommit: Identifiable, Sendable {
    let id = UUID()
    var hash: String
    var shortHash: String
    var message: String
    var author: String
    var date: Date
    /// Full parent hashes (empty when the log format didn't request them) —
    /// feeds `GitGraphLayout`.
    var parents: [String] = []
    /// Decorations (`HEAD -> main`, `origin/main`, `tag: v1`), if requested.
    var refs: [String] = []
}

/// One `git stash list` entry, parsed by `GitService.parseStashList(_:)`.
/// `index` is the N in `stash@{N}` — git's own address for apply/pop/drop.
struct GitStash: Identifiable, Sendable, Equatable {
    var index: Int
    var message: String
    var date: Date
    var id: Int { index }
    var ref: String { "stash@{\(index)}" }
}

/// One entry from `git branch -a`, parsed by `GitService.parseBranches(_:)`.
/// Powers the branch-switcher menu in `StatusBarView` (plan.md item 20, "D3").
struct GitBranch: Identifiable, Sendable, Equatable {
    var name: String
    var isCurrent: Bool
    var isRemote: Bool

    /// `name` alone isn't a stable `ForEach` identity across the local and
    /// remote lists (a remote-tracking branch's name already includes its
    /// remote, e.g. `"origin/main"`, but nothing rules out a local branch
    /// sharing that same string), so identity also folds in `isRemote`.
    var id: String { (isRemote ? "remote:" : "local:") + name }
}

// MARK: - Git Blame

struct BlameLine: Sendable, Equatable {
    var hash: String
    var author: String
    var date: Date
    var summary: String
}

// MARK: - Search

struct SearchResult: Identifiable, Sendable {
    let id = UUID()
    var filePath: String
    var lineNumber: Int
    var lineContent: String
    var matchRange: NSRange
}

/// Shared literal/regex match-and-replace engine used by both the in-file
/// find/replace bar (`FindReplaceController`) and workspace-wide "Replace
/// All" (`AppState.replaceAllInWorkspace`), so both apply identical
/// case-sensitivity, whole-word, and regex semantics.
struct TextSearchMatcher: Sendable {
    var query: String
    var isRegex: Bool
    var caseSensitive: Bool
    var wholeWord: Bool

    /// Fails when `query` is empty, or (in regex mode) doesn't compile.
    init?(query: String, isRegex: Bool, caseSensitive: Bool, wholeWord: Bool) {
        guard !query.isEmpty else { return nil }
        self.query = query
        self.isRegex = isRegex
        self.caseSensitive = caseSensitive
        self.wholeWord = wholeWord
        guard Self.compile(query: query, isRegex: isRegex, caseSensitive: caseSensitive, wholeWord: wholeWord) != nil
        else { return nil }
    }

    /// All non-overlapping match ranges in `text`, in order.
    func matches(in text: String) -> [NSRange] {
        guard let re = Self.compile(query: query, isRegex: isRegex, caseSensitive: caseSensitive, wholeWord: wholeWord)
        else { return [] }
        let full = NSRange(location: 0, length: (text as NSString).length)
        return re.matches(in: text, range: full).map(\.range)
    }

    /// Replacement text for one already-located match — honors regex
    /// capture-group references (`$1`) when `isRegex` is true; substitutes
    /// `replacement` literally otherwise.
    func replacementText(forMatchIn text: String, range: NSRange, replacement: String) -> String {
        guard isRegex,
              let re = Self.compile(query: query, isRegex: isRegex, caseSensitive: caseSensitive, wholeWord: wholeWord),
              let match = re.firstMatch(in: text, range: range)
        else { return replacement }
        return re.replacementString(for: match, in: text, offset: 0, template: replacement)
    }

    /// Replaces every match in `text`. Returns the original text and a count
    /// of 0 when there are no matches.
    func replacingAll(in text: String, with replacement: String) -> (result: String, count: Int) {
        guard let re = Self.compile(query: query, isRegex: isRegex, caseSensitive: caseSensitive, wholeWord: wholeWord)
        else { return (text, 0) }
        let full = NSRange(location: 0, length: (text as NSString).length)
        let found = re.matches(in: text, range: full)
        guard !found.isEmpty else { return (text, 0) }

        // Regex mode honors `$1`-style templates; literal mode treats the
        // replacement as plain text (escaped so it can't be misread as one).
        let template = isRegex ? replacement : NSRegularExpression.escapedTemplate(for: replacement)
        let mutable = NSMutableString(string: text)
        // Apply back-to-front so earlier ranges stay valid as later ones shrink/grow.
        for match in found.reversed() {
            let piece = re.replacementString(for: match, in: text, offset: 0, template: template)
            mutable.replaceCharacters(in: match.range, with: piece)
        }
        return (mutable as String, found.count)
    }

    private static func compile(
        query: String, isRegex: Bool, caseSensitive: Bool, wholeWord: Bool
    ) -> NSRegularExpression? {
        var pattern = isRegex ? query : NSRegularExpression.escapedPattern(for: query)
        if wholeWord { pattern = "\\b(?:\(pattern))\\b" }
        var options: NSRegularExpression.Options = []
        if !caseSensitive { options.insert(.caseInsensitive) }
        return try? NSRegularExpression(pattern: pattern, options: options)
    }
}

// MARK: - Diagnostics

struct Diagnostic: Identifiable, Sendable, Equatable {
    let id = UUID()
    var fileURL: URL
    var line: Int
    var column: Int
    var message: String
    var severity: DiagnosticSeverity
    /// Where it came from: nil for LSP `publishDiagnostics`; "eslint",
    /// "biome", "tsc" or "task: <label>" for the external feeds kept in
    /// `DiagnosticsCenter` (never overwritten by LSP publishes).
    var source: String? = nil

    /// Compares by content, not `id` — a fresh `publishDiagnostics` batch
    /// reconstructs every `Diagnostic` with a new random `id` even when
    /// nothing actually changed, so `EditorView`'s "did the diagnostics for
    /// this file change" gate (used to decide whether to recompute squiggle
    /// underlines) needs value equality here, not identity.
    static func == (lhs: Diagnostic, rhs: Diagnostic) -> Bool {
        lhs.fileURL == rhs.fileURL && lhs.line == rhs.line && lhs.column == rhs.column
            && lhs.message == rhs.message && lhs.severity == rhs.severity && lhs.source == rhs.source
    }
}

// MARK: - Completions

struct CompletionItem: Identifiable, Sendable {
    let id = UUID()
    var label: String
    var kind: String
    var detail: String?
    var insertText: String
    /// Populated either directly off the initial `textDocument/completion`
    /// response, or later via `LSPManager.resolve(itemID:language:)` for
    /// servers that only fill it in on `completionItem/resolve`.
    var documentation: String? = nil
    /// The server's own relevance ordering (`sortText`) and, when present, a
    /// filter key distinct from `label` (`filterText`) — both `nil` for
    /// non-LSP items (Drizzle's static snippets), which fall back to
    /// alphabetical/label-based ranking.
    var sortText: String? = nil
    var filterText: String? = nil
}

// MARK: - Signature help (parameter hints)

/// One parameter of a call signature.
struct SignatureParameter: Sendable, Equatable {
    var label: String
    /// Where this parameter sits inside the signature's own label, so the
    /// active one can be emphasised without re-deriving it in the view.
    /// A server may give the label as text or as offsets; both end up here.
    var labelRange: NSRange?
    var documentation: String?
}

/// A `textDocument/signatureHelp` result: the call the caret is inside,
/// and which argument it is on.
struct SignatureHelp: Sendable, Equatable {
    var label: String
    var parameters: [SignatureParameter]
    var activeParameter: Int?
    var documentation: String?

    /// The span to emphasise, or `nil` when the caret is past the last
    /// declared parameter (a variadic call, or one argument too many).
    var activeParameterRange: NSRange? {
        guard let index = activeParameter, parameters.indices.contains(index) else { return nil }
        return parameters[index].labelRange
    }

    /// The same help with the argument index the editor counted locally, so
    /// typing a comma moves the highlight immediately instead of waiting on
    /// another round trip.
    func withActiveParameter(_ index: Int) -> SignatureHelp {
        var copy = self
        copy.activeParameter = index
        return copy
    }
}

// MARK: - Go to Definition

/// A single `textDocument/definition` result. `line`/`character` are
/// 1-based, matching this app's convention (LSP positions are 0-based over
/// the wire — see `LSPManager.parseDiagnostics` for the same conversion).
struct DefinitionLocation: Sendable, Equatable {
    var fileURL: URL
    var line: Int
    var character: Int
}

/// A single "jump to this location" request originating outside the
/// editor's own view hierarchy (e.g. a "Find All References" panel row
/// click, routed via `AppState.pendingNavigationTarget`). Wraps
/// `DefinitionLocation` with a unique `id` so
/// `EditorView.Coordinator.consumePendingNavigation` can tell "already
/// consumed this exact request" (dedup against redundant `updateNSView`
/// calls before the request's async clear lands) apart from "the user asked
/// to jump here again" (same location, but a new request, e.g. clicking the
/// same reference twice) — value equality on `DefinitionLocation` alone
/// can't distinguish those two cases.
struct NavigationRequest: Sendable, Equatable {
    var id: UUID
    var location: DefinitionLocation
}

// MARK: - Document Symbols (Go to Symbol / Outline / Breadcrumbs)

/// One symbol from a `textDocument/documentSymbol` response, normalized from
/// either shape the LSP spec allows — hierarchical `DocumentSymbol` (nested
/// `children`) or the older, flat `SymbolInformation` (`location` instead of
/// `range`/`selectionRange`, never nested) — see
/// `LSPManager.documentSymbols(fileURL:)`. `line`/`character` are 1-based,
/// this app's convention, and mark the symbol's *selection range* (the name
/// token itself) — where "jump to symbol" lands, matching VS Code. `kind` is
/// kept as the raw LSP `SymbolKind` integer rather than a Swift enum case
/// (mirroring how `LSPManager.completionKindName` maps completion kinds) —
/// `iconName` below is the readable lookup built on top of it.
struct DocumentSymbol: Identifiable, Sendable, Equatable {
    let id = UUID()
    var name: String
    var kind: Int
    var line: Int
    var character: Int
    /// 1-based, inclusive start/end line of the symbol's full extent (e.g. a
    /// function's whole body, not just its name) — used by
    /// `AppState.breadcrumbPath` to test whether the cursor sits inside this
    /// symbol.
    var rangeStartLine: Int
    var rangeEndLine: Int
    /// `nil` for leaf symbols (no nested children) rather than an empty
    /// array, so SwiftUI's `List(_:children:)`/`OutlineGroup` (used by
    /// `OutlineView`) doesn't draw a disclosure triangle that expands to
    /// nothing.
    var children: [DocumentSymbol]?

    /// SF Symbol name for `kind`, one per LSP `SymbolKind` (1…26). Falls back
    /// to a generic glyph for anything outside that range.
    var iconName: String { Self.iconName(forKind: kind) }

    static func iconName(forKind kind: Int) -> String {
        switch kind {
        case 1:  return "doc.text"                        // File
        case 2:  return "shippingbox"                      // Module
        case 3:  return "n.square"                         // Namespace
        case 4:  return "shippingbox.fill"                 // Package
        case 5:  return "c.square.fill"                    // Class
        case 6:  return "m.square.fill"                    // Method
        case 7:  return "p.square.fill"                    // Property
        case 8:  return "f.square"                         // Field
        case 9:  return "hammer.fill"                      // Constructor
        case 10: return "e.square.fill"                    // Enum
        case 11: return "i.square.fill"                    // Interface
        case 12: return "function"                         // Function
        case 13: return "v.square"                         // Variable
        case 14: return "v.square.fill"                    // Constant
        case 15: return "textformat.abc"                   // String
        case 16: return "number"                            // Number
        case 17: return "checkmark.square"                  // Boolean
        case 18: return "square.stack"                      // Array
        case 19: return "cube"                              // Object
        case 20: return "key.fill"                          // Key
        case 21: return "circle.slash"                      // Null
        case 22: return "e.square"                          // EnumMember
        case 23: return "s.square.fill"                     // Struct
        case 24: return "bolt.fill"                         // Event
        case 25: return "plus.forwardslash.minus"           // Operator
        case 26: return "t.square"                          // TypeParameter
        default: return "questionmark.square"
        }
    }
}

// MARK: - Document highlight / workspace symbol

/// One `textDocument/documentHighlight` range, 0-based as on the wire.
/// `kind`: 1 text, 2 read, 3 write (nil when the server omits it).
struct DocumentHighlight: Sendable, Equatable {
    var startLine: Int
    var startCharacter: Int
    var endLine: Int
    var endCharacter: Int
    var kind: Int?
}

/// One `workspace/symbol` result. `line`/`character` are 1-based, matching
/// `DefinitionLocation`, so a pick can go straight to `AppState.navigateTo`.
struct WorkspaceSymbol: Identifiable, Sendable, Equatable {
    let id = UUID()
    var name: String
    var kind: Int
    var containerName: String?
    var fileURL: URL
    var line: Int
    var character: Int

    var iconName: String { DocumentSymbol.iconName(forKind: kind) }
    var location: DefinitionLocation { DefinitionLocation(fileURL: fileURL, line: line, character: character) }
}

/// Flattens a document-symbol tree into a depth-first list, pairing each
/// symbol with its nesting depth (0 = top-level) — used by the ⇧⌘O "Go to
/// Symbol" palette mode, which filters/displays a single flat list but still
/// wants to convey structure via indentation.
func flattenDocumentSymbols(_ symbols: [DocumentSymbol], depth: Int = 0) -> [(symbol: DocumentSymbol, depth: Int)] {
    symbols.flatMap { symbol in
        [(symbol, depth)] + flattenDocumentSymbols(symbol.children ?? [], depth: depth + 1)
    }
}

/// Walks `symbols` to find the chain of symbols (outermost → innermost)
/// whose range contains `line` — the deepest containing match wins at each
/// level. Used by `AppState.breadcrumbPath` to compute the breadcrumbs bar
/// from the cursor's current line. Returns an empty array when `line` falls
/// outside every symbol's range. Named distinctly from
/// `AppState.breadcrumbPath` (the computed property callers actually read)
/// to avoid a same-name property/function pair in the same module.
func breadcrumbSymbolPath(in symbols: [DocumentSymbol], containingLine line: Int) -> [DocumentSymbol] {
    for symbol in symbols where line >= symbol.rangeStartLine && line <= symbol.rangeEndLine {
        return [symbol] + breadcrumbSymbolPath(in: symbol.children ?? [], containingLine: line)
    }
    return []
}

/// Computes the sticky-scroll rows to pin above the editor viewport (plan.md
/// item 28, "G3" — VS Code's "sticky scroll"): the chain of symbols currently
/// enclosing `topVisibleLine`, reusing `breadcrumbSymbolPath`'s exact
/// containment walk rather than re-implementing scope containment — sticky
/// scroll and the breadcrumbs bar both answer "which symbols contain this
/// line," just for a different line (the topmost visible line instead of the
/// cursor's). Filtered down to only the symbols whose own opening line has
/// ALREADY scrolled above the viewport (`rangeStartLine < topVisibleLine`) —
/// a symbol whose header line IS the top visible line is already on screen,
/// so pinning a duplicate row for it would be redundant. Capped to
/// `maxLevels`, keeping the DEEPEST (innermost) entries when the chain runs
/// longer than that: the immediately-enclosing scope is what's most worth
/// surfacing while scrolling through deeply nested code; the outermost
/// containers are usually inferable from the file/Outline panel anyway.
func stickyScrollRows(in symbols: [DocumentSymbol], topVisibleLine: Int, maxLevels: Int = 4) -> [DocumentSymbol] {
    let enclosing = breadcrumbSymbolPath(in: symbols, containingLine: topVisibleLine)
        .filter { $0.rangeStartLine < topVisibleLine }
    return Array(enclosing.suffix(maxLevels))
}

/// Given the total line count and the editor's current scroll state
/// (`scrollFraction`/`visibleFraction`, both 0...1 — see
/// `EditorView.onScrollChange`), returns the 1-based line number currently at
/// the top of the viewport. This is the exact fraction→line-index arithmetic
/// `MinimapNSView.draw(_:)` already uses to position its own viewport
/// indicator (uniform per-line height, ignoring word-wrap — the same
/// approximation the minimap already ships with), pulled out as a pure,
/// testable function so sticky scroll and the minimap agree on "what's
/// visible" instead of maintaining two possibly-divergent definitions of it.
func firstVisibleLine(lineCount: Int, scrollFraction: Double, visibleFraction: Double) -> Int {
    guard lineCount > 0 else { return 1 }
    let fraction = max(0, min(1, scrollFraction))
    let visible  = max(0, min(1, visibleFraction))
    let visibleLines = visible * Double(lineCount)
    let firstVisible  = fraction * max(0, Double(lineCount) - visibleLines)
    return Int(firstVisible) + 1
}

// MARK: - Identifier word matching

/// ASCII identifier characters: `A–Z`, `a–z`, `0–9`, `_`, `$`. Shared by
/// `EditorView.Coordinator` (Cmd+Click clickable-target detection, ⌘D
/// "select next occurrence", rename's pre-fill) and `AppState`
/// (References-panel symbol-name lookup) so the definition of "identifier
/// character" can't drift between them.
func isIdentifierChar(_ c: unichar) -> Bool {
    (c >= 65 && c <= 90)  ||   // A–Z
    (c >= 97 && c <= 122) ||   // a–z
    (c >= 48 && c <= 57)  ||   // 0–9
    c == 95 || c == 36         // _ $
}

/// The identifier range containing or touching `location` in `ns` — e.g.
/// the caret placed immediately after a word, or at the end of the string.
/// Shared by `EditorView.Coordinator` and `AppState` for the same reason as
/// `isIdentifierChar` above.
func identifierWordRange(in ns: NSString, around location: Int) -> NSRange? {
    guard ns.length > 0 else { return nil }
    var idx = location
    if idx >= ns.length || !isIdentifierChar(ns.character(at: idx)) {
        idx -= 1
    }
    guard idx >= 0, idx < ns.length, isIdentifierChar(ns.character(at: idx)) else { return nil }

    var start = idx
    while start > 0, isIdentifierChar(ns.character(at: start - 1)) { start -= 1 }
    var end = idx + 1
    while end < ns.length, isIdentifierChar(ns.character(at: end)) { end += 1 }
    return NSRange(location: start, length: end - start)
}

// MARK: - Ghost Text Provider

enum GhostTextProvider: String, CaseIterable, Codable, Sendable {
    case none   = "none"
    case claude = "claude"
    case ollama = "ollama"
    /// Any local (or self-hosted) server speaking the OpenAI `/v1/completions`
    /// shape — LM Studio, llama.cpp's `server`, vLLM, etc.
    case openAICompatible = "openai_compatible"

    var displayName: String {
        switch self {
        case .none:            return "Off"
        case .claude:          return "Claude (Haiku)"
        case .ollama:          return "Local — Ollama"
        case .openAICompatible: return "Local — OpenAI-compatible"
        }
    }
}

/// Lines from `text` that look like import/include statements — mirrors the
/// keyword list `EditorView.addImportLinkAttributes` uses to stamp Cmd+Click
/// import links, reused here to give local-LLM ghost text a compact list of
/// the file's imports without a full per-language parser.
func importLines(in text: String) -> [String] {
    let keywords = ["import ", "require(", " from ", "@import", "#include", "export "]
    return text.components(separatedBy: .newlines).filter { line in
        keywords.contains { line.contains($0) }
    }
}

// MARK: - Inline completion (ghost text)

/// Where the caret sits when a ghost-text request fires. End of line allows
/// a multi-line block; mid-line (only closing punctuation to the right, e.g.
/// `foo(|)`) allows a single line that slots in before that punctuation.
enum InlineCompletionMode: String, Sendable, Equatable {
    case endOfLine
    case midLine
}

/// What the editor asks for: the text around the caret, plus which sampled
/// alternative this is (`0` is the primary suggestion, `1...` the ones
/// fetched on demand by ⌥] / ⌥[).
struct InlineCompletionQuery: Sendable, Equatable {
    var prefix: String
    var suffix: String
    var mode: InlineCompletionMode
    var variant: Int = 0
}

/// A piece of another file the model sees as context, labelled by path.
struct InlineContextSnippet: Sendable, Equatable {
    var path: String
    var text: String
}

/// Everything a provider needs to build its prompt for one suggestion.
struct InlineCompletionRequest: Sendable, Equatable {
    var prefix: String
    var suffix: String
    var mode: InlineCompletionMode
    var variant: Int
    /// Workspace-relative path of the file being edited (or its title).
    var path: String
    var language: Language
    /// Imports and enclosing symbol of the current file ("" when off).
    var header: String
    var snippets: [InlineContextSnippet]
}

/// One step of a streamed inline completion.
enum InlineCompletionEvent: Sendable, Equatable {
    /// The cleaned suggestion so far (cumulative, not a delta).
    case text(String)
    /// The request finished; `String?` is the final cleaned suggestion.
    case finished(String?)
    /// A connectivity, auth, or server error worth showing the user.
    case failed(String)
    /// The provider asked us to slow down; no request before `until`.
    case rateLimited(until: Date)
}

/// Cloud ghost-text requests made on one calendar day (`yyyy-MM-dd`, local
/// time), for the daily cap.
struct GhostTextCloudUsage: Codable, Sendable, Equatable {
    var day: String = ""
    var count: Int = 0
}

/// A predicted follow-up edit elsewhere in the file (next-edit suggestion).
/// `range` is UTF-16, valid only for the buffer `docVersion` it was made from.
struct NextEditPrediction: Sendable, Equatable {
    var range: NSRange
    var original: String
    var replacement: String
}

/// What the editor sends for a next-edit prediction: an excerpt of the
/// buffer around the recent edits, where it starts, the caret's line, and
/// the edits themselves (all lines 1-based).
struct NextEditQuery: Sendable, Equatable {
    var excerpt: String
    var excerptStartLine: Int
    var cursorLine: Int
    var edits: [RecentEdit]
}

/// The model's proposed edit, before it's located in the buffer: replace
/// `original` (copied verbatim from the excerpt) with `replacement`.
struct NextEditCandidate: Sendable, Equatable {
    var original: String
    var replacement: String
}

/// One recent edit, for next-edit prediction: the line it touched (1-based)
/// and that line's text before and after the burst of typing.
struct RecentEdit: Sendable, Equatable {
    var line: Int
    var before: String
    var after: String
}

// MARK: - File Watching

/// Emitted by `FileWatchService` when a watched file or directory changes on
/// disk outside the app (git pull, another editor, a build tool).
enum FileWatchEvent: Sendable, Equatable {
    /// A watched file's contents were written to on disk.
    case fileChanged(URL)
    /// A watched file was deleted, or renamed away from the watched path.
    case fileDeleted(URL)
    /// A watched directory gained/lost/renamed an entry.
    case directoryChanged(URL)
}

// MARK: - App Settings

struct AppSettings: Codable, Sendable {
    var theme: String
    var fontSize: CGFloat
    var fontFamily: String
    var tabSize: Int
    var insertSpaces: Bool
    var wordWrap: Bool
    var claudeApiKey: String
    var showMinimap: Bool

    static var defaults: AppSettings {
        AppSettings(
            theme: "darcula",
            fontSize: 14,
            fontFamily: "JetBrains Mono",
            tabSize: 4,
            insertSpaces: true,
            wordWrap: false,
            claudeApiKey: "",
            showMinimap: true
        )
    }
}

// MARK: - SFCC Script Debugger API (SDAPI)

/// Credentials for one SFCC sandbox debug session. See ADR 0002 for the
/// resolution order (launch config → dw.json → active connection).
struct SFCCDebugCredentials: Sendable, Equatable {
    var hostname: String
    var username: String
    var password: String
    var codeVersion: String?
}

/// `dw.json` as Prophet and the SFCC CLI write it. Only the keys the
/// debugger needs; unknown keys are ignored. Key spelling varies across
/// tools (`code-version`, `codeVersion`, `codeversion`), all accepted.
struct DWJSONConfig: Sendable, Equatable {
    var hostname: String
    var username: String?
    var password: String?
    var codeVersion: String?
    var cartridgesPath: String?

    static func parse(_ data: Data) -> DWJSONConfig? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return from(json: json)
    }

    static func from(json: [String: Any]) -> DWJSONConfig? {
        guard let host = json["hostname"] as? String, !host.isEmpty else { return nil }
        return DWJSONConfig(
            hostname: host,
            username: json["username"] as? String,
            password: json["password"] as? String,
            codeVersion: json["code-version"] as? String
                ?? json["codeVersion"] as? String
                ?? json["codeversion"] as? String,
            cartridgesPath: json["cartridgesPath"] as? String ?? json["cartridgePath"] as? String
        )
    }
}

/// Translates between local file paths and SDAPI Script Paths
/// (`/<cartridge>/cartridge/<rest>`). `cartridges` maps each cartridge name
/// to its local directory (the one containing `cartridge/`), discovered by
/// `SFCCService.discoverCartridges`. Translation to a Script Path works
/// without discovery — it only needs the `cartridge` path component; the
/// reverse direction needs the map to know where the cartridge lives.
struct SFCCCartridgeMap: Sendable, Equatable {
    var cartridges: [String: URL]

    init(cartridges: [String: URL] = [:]) {
        self.cartridges = cartridges
    }

    func scriptPath(for fileURL: URL) -> String? {
        let comps = fileURL.standardizedFileURL.pathComponents
        // The first "cartridge" component whose parent is a known cartridge
        // (or, with no map, any parent) starts the Script Path.
        for (i, comp) in comps.enumerated() where comp == "cartridge" && i > 0 && i < comps.count - 1 {
            let name = comps[i - 1]
            if cartridges.isEmpty || cartridges[name] != nil {
                let rest = comps[(i + 1)...].joined(separator: "/")
                return "/\(name)/cartridge/\(rest)"
            }
        }
        return nil
    }

    func localURL(for scriptPath: String) -> URL? {
        let trimmed = scriptPath.hasPrefix("/") ? String(scriptPath.dropFirst()) : scriptPath
        guard let slash = trimmed.firstIndex(of: "/") else { return nil }
        let name = String(trimmed[..<slash])
        let rest = String(trimmed[trimmed.index(after: slash)...])
        guard let dir = cartridges[name], !rest.isEmpty else { return nil }
        return dir.appendingPathComponent(rest)
    }
}

enum SFCCDebugThreadStatus: String, Sendable, Decodable {
    case halted, running, done
    case unknown

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = SFCCDebugThreadStatus(rawValue: raw) ?? .unknown
    }
}

struct SFCCDebugLocation: Sendable, Decodable, Equatable {
    var functionName: String
    var lineNumber: Int
    var scriptPath: String

    enum CodingKeys: String, CodingKey {
        case functionName = "function_name"
        case lineNumber = "line_number"
        case scriptPath = "script_path"
    }

    init(functionName: String, lineNumber: Int, scriptPath: String) {
        self.functionName = functionName
        self.lineNumber = lineNumber
        self.scriptPath = scriptPath
    }

    /// Top-level script frames may come without a `function_name`; that
    /// must not fail the whole `threads` response.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        functionName = try c.decodeIfPresent(String.self, forKey: .functionName) ?? ""
        lineNumber = try c.decodeIfPresent(Int.self, forKey: .lineNumber) ?? 0
        scriptPath = try c.decodeIfPresent(String.self, forKey: .scriptPath) ?? ""
    }
}

struct SFCCDebugFrame: Sendable, Decodable, Equatable {
    var index: Int
    var location: SFCCDebugLocation
}

struct SFCCDebugThread: Sendable, Decodable, Equatable {
    var id: Int
    var status: SFCCDebugThreadStatus
    var callStack: [SFCCDebugFrame]

    enum CodingKeys: String, CodingKey {
        case id, status
        case callStack = "call_stack"
    }

    init(id: Int, status: SFCCDebugThreadStatus, callStack: [SFCCDebugFrame]) {
        self.id = id
        self.status = status
        self.callStack = callStack
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        status = try c.decodeIfPresent(SFCCDebugThreadStatus.self, forKey: .status) ?? .unknown
        callStack = try c.decodeIfPresent([SFCCDebugFrame].self, forKey: .callStack) ?? []
    }
}

/// One entry of an SDAPI `object_members` list: a variable in a frame, or a
/// member of an object when fetched with an `object_path`.
struct SFCCDebugMember: Sendable, Decodable, Equatable {
    var name: String
    var type: String?
    var value: String?
    var scope: String?
    var parent: String?
}

struct SFCCDebugBreakpoint: Sendable, Decodable, Equatable {
    var id: Int
    var lineNumber: Int
    var scriptPath: String

    enum CodingKeys: String, CodingKey {
        case id
        case lineNumber = "line_number"
        case scriptPath = "script_path"
    }
}

// MARK: - Incremental highlighting

/// One text edit, expressed in post-edit coordinates, handed to
/// `HighlightPlanner` so it can decide how much to re-highlight.
struct HighlightEdit: Sendable, Equatable {
    /// Range the inserted (replacement) text now occupies.
    var range: NSRange
    /// The text that was replaced (empty for a pure insertion).
    var deletedText: String
}

/// How much of the document to re-highlight after an edit.
enum HighlightPlan: Sendable, Equatable {
    /// Re-highlight just this range, in place.
    case window(NSRange)
    /// The edit may change tokens outside any local window (multi-line
    /// comments / strings) — re-highlight the whole document, in place.
    case full
}

// MARK: - Large-file mode

/// Size threshold above which Athena disables highlighting, the minimap,
/// git blame and LSP document sync for a file. `thresholdKB <= 0` disables
/// large-file mode entirely.
struct LargeFilePolicy: Sendable, Equatable {
    static let defaultThresholdKB = 1024
    var thresholdKB: Int = LargeFilePolicy.defaultThresholdKB

    func isLarge(byteCount: Int) -> Bool {
        thresholdKB > 0 && byteCount > thresholdKB * 1024
    }
}

// MARK: - Local History

/// One saved snapshot of a file's content, as listed by `LocalHistoryService`.
struct LocalHistorySnapshot: Sendable, Identifiable, Equatable {
    /// Millisecond timestamp the snapshot was taken at (also its file stem).
    let id: String
    let date: Date
    let byteCount: Int
}

/// Presentation and selection state for `LocalHistoryView`.
struct LocalHistoryState: Sendable {
    var isPresented = false
    var fileURL: URL?
    /// The tab whose live buffer is diffed against and receives a restore.
    var tabID: UUID?
    var snapshots: [LocalHistorySnapshot] = []
    var selectedID: String?
    /// Diff from the selected snapshot (old) to the current buffer (new).
    var diff: ParsedDiff = .empty
    var errorMessage: String?
}

// MARK: - Tasks (.vscode/tasks.json)

/// One entry of `.vscode/tasks.json`'s `tasks` array.
struct TaskDefinition: Identifiable, Sendable, Equatable {
    enum Kind: String, Sendable { case shell, process }
    enum Group: String, Sendable { case build, test, none }

    var id: String { label }
    var label: String
    var kind: Kind = .shell
    var command: String
    var args: [String] = []
    /// `options.cwd`, unsubstituted.
    var cwd: String?
    /// `options.env`, unsubstituted.
    var env: [String: String] = [:]
    var group: Group = .none
    var isDefaultGroup: Bool = false
    var dependsOn: [String] = []
    /// `dependsOrder` was "sequence". Athena runs dependencies one after
    /// another either way; kept so the parse is lossless.
    var dependsSequence: Bool = false
    /// `isBackground` — a watcher that never exits; Athena doesn't wait for
    /// it to finish, so dependents proceed once it has started.
    var isBackground: Bool = false
    var problemMatchers: [TaskProblemMatcher] = []
    var detail: String?
}

/// The built-in problem matcher presets Athena understands.
enum TaskProblemMatcher: String, Sendable, Equatable {
    case tsc = "$tsc"
    case eslintStylish = "$eslint-stylish"
}

/// How a task and its dependencies are scheduled. VS Code's `dependsOrder`
/// defaults to parallel; "sequence" runs dependencies one after another.
indirect enum TaskPlan: Sendable, Equatable {
    case run(TaskDefinition)
    case sequence([TaskPlan])
    case parallel([TaskPlan])

    var containsParallel: Bool {
        switch self {
        case .run: return false
        case .parallel(let p): return p.count > 1 || p.contains { $0.containsParallel }
        case .sequence(let s): return s.contains { $0.containsParallel }
        }
    }
}

enum TaskError: Error, Sendable, Equatable, LocalizedError {
    case malformed(String)
    case unknownTask(String)
    case dependencyCycle([String])

    var errorDescription: String? {
        switch self {
        case .malformed(let why):     return "tasks.json is not valid: \(why)"
        case .unknownTask(let l):     return "No task labelled \"\(l)\""
        case .dependencyCycle(let c): return "Task dependency cycle: \(c.joined(separator: " -> "))"
        }
    }
}

/// Values available to `${…}` substitution in a task's fields.
struct TaskVariableContext: Sendable, Equatable {
    var workspaceFolder: String
    var activeFile: String?
    var environment: [String: String] = [:]
    var home: String = NSHomeDirectory()
}

// MARK: - Language server overrides

/// A user's replacement for a language's built-in server launch command.
/// Empty fields mean "use the default".
struct LanguageServerOverride: Codable, Sendable, Equatable {
    /// Absolute path (`~` allowed) or a bare command name looked up on `$PATH`.
    var path: String = ""
    /// Space-separated arguments replacing the defaults (e.g. `--stdio`).
    var arguments: String = ""

    var isEmpty: Bool {
        path.trimmingCharacters(in: .whitespaces).isEmpty
            && arguments.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

// MARK: - LSP extras (inlay hints, semantic tokens, code lens, hierarchy, linked editing)

/// A 0-based LSP range. UTF-16 character offsets, same as `NSString`.
struct LSPRangeSpan: Sendable, Equatable {
    var startLine: Int
    var startCharacter: Int
    var endLine: Int
    var endCharacter: Int
}

/// One `textDocument/inlayHint` result with its label parts joined.
/// `kind`: 1 type, 2 parameter (nil when the server omits it).
struct InlayHint: Sendable, Equatable {
    var line: Int
    var character: Int
    var label: String
    var kind: Int?
    var paddingLeft: Bool = false
    var paddingRight: Bool = false
}

/// The `legend` from a server's `semanticTokensProvider`.
struct SemanticTokensLegend: Sendable, Equatable {
    var tokenTypes: [String]
    var tokenModifiers: [String]
}

/// One decoded semantic token (absolute position, names rather than indices).
struct SemanticTokenSpan: Sendable, Equatable {
    var line: Int
    var startCharacter: Int
    var length: Int
    var tokenType: String
    var modifiers: [String]
}

/// One `textDocument/codeLens`. `command` is nil until resolved.
struct CodeLens: Identifiable, Sendable, Equatable {
    let id = UUID()
    var line: Int
    var character: Int
    var command: LSPCommand?
    var title: String?
    /// The lens exactly as the server sent it, replayed for `codeLens/resolve`.
    var raw: Data
    static func == (a: CodeLens, b: CodeLens) -> Bool { a.id == b.id }
}

/// A call- or type-hierarchy node.
struct HierarchyItem: Identifiable, Sendable {
    let id = UUID()
    var name: String
    var detail: String?
    var kind: Int
    var fileURL: URL
    /// 0-based start of the item's selection range.
    var line: Int
    var character: Int
    /// For call-hierarchy edges: how many call sites the edge covers.
    var callSiteCount: Int = 0
    /// The item exactly as the server sent it, replayed for the next request.
    var raw: Data
}

/// Which hierarchy relation to follow from an item.
enum HierarchyDirection: String, Sendable, CaseIterable {
    case incomingCalls, outgoingCalls, supertypes, subtypes

    var isCall: Bool { self == .incomingCalls || self == .outgoingCalls }
    var title: String {
        switch self {
        case .incomingCalls: return "Incoming Calls"
        case .outgoingCalls: return "Outgoing Calls"
        case .supertypes:    return "Supertypes"
        case .subtypes:      return "Subtypes"
        }
    }
}

/// Ranges that must be edited together (`textDocument/linkedEditingRange`).
struct LinkedEditingRanges: Sendable, Equatable {
    var ranges: [LSPRangeSpan]
    var wordPattern: String?
}

/// A `workspace.fileOperations` filter (glob + optional file/folder match).
struct FileOperationFilter: Sendable, Equatable {
    var glob: String
    /// "file", "folder" or nil for both.
    var matches: String?
    var ignoreCase: Bool = false
}

/// Server capabilities for the Wave 2 LSP extras, read from `initialize`.
struct LSPExtraCapabilities: Sendable, Equatable {
    var inlayHints = false
    var semanticTokensFull = false
    var semanticLegend: SemanticTokensLegend?
    var codeLens = false
    var codeLensResolve = false
    var callHierarchy = false
    var typeHierarchy = false
    var linkedEditing = false
    var codeActions = false
    var willRenameFilters: [FileOperationFilter] = []
    var didRenameFilters: [FileOperationFilter] = []
}

// MARK: - Framework awareness

/// A route found by scanning a framework's conventions: a Next.js `app/` or
/// `pages/` file, or a NestJS controller handler.
struct FrameworkRoute: Identifiable, Sendable, Equatable {
    enum Framework: String, Sendable { case next = "Next.js", nest = "NestJS" }
    enum Kind: String, Sendable { case page = "Page", api = "API", handler = "Handler" }

    var route: String
    var kind: Kind
    var framework: Framework
    var fileURL: URL
    /// 1-based line of the declaration (1 for file-based routes).
    var line: Int = 1
    /// HTTP method for NestJS handlers.
    var method: String?

    var id: String { "\(framework.rawValue)|\(method ?? "")|\(route)|\(fileURL.path):\(line)" }
}

/// One package of an npm/pnpm/yarn workspace.
struct WorkspacePackage: Identifiable, Sendable, Equatable {
    var name: String
    var directory: URL
    /// Path below the workspace root.
    var relativePath: String
    var scriptNames: [String]
    var id: String { directory.path }
}

/// What `WorkspaceDetector` learned about the opened folder.
struct WorkspaceLayout: Sendable, Equatable {
    enum Orchestrator: String, Sendable { case turbo = "Turborepo", nx = "Nx", lerna = "Lerna" }
    var manager: NPMPackageManager
    var orchestrator: Orchestrator?
    var packages: [WorkspacePackage]
    var isMonorepo: Bool { !packages.isEmpty }
}

/// One row of the generic framework palette (routes, workspace packages).
struct FrameworkPaletteItem: Identifiable, Sendable {
    enum Target: Sendable {
        case file(URL, line: Int)
        case npmPackage(id: String)
    }
    var id: String
    var title: String
    var subtitle: String
    var badge: String
    var icon: String
    var target: Target
}

/// Content of the generic framework palette (routes, workspace packages).
struct FrameworkPalette: Sendable {
    var title: String
    var items: [FrameworkPaletteItem]
}

// MARK: - Git depth (PRD item 11)

/// A local tag from `git tag -l --format=…`, parsed by `GitParsing.parseTags`.
struct GitTag: Identifiable, Sendable, Equatable {
    var name: String
    var shortHash: String
    var isAnnotated: Bool
    var subject: String
    var id: String { name }
}

/// A multi-step git operation that is paused mid-way (conflicts, or waiting
/// for `--continue`), detected from marker files in the git dir.
enum GitOperation: String, Sendable, Equatable {
    case merge, rebase, cherryPick

    var title: String {
        switch self {
        case .merge:      return "Merge"
        case .rebase:     return "Rebase"
        case .cherryPick: return "Cherry-pick"
        }
    }
}

/// One row of the commit graph: which lane the commit sits in and which
/// lanes enter/leave it. Produced by `GitGraphLayout.layout(_:)`.
struct GitGraphRow: Sendable, Equatable {
    var hash: String
    /// Lane (column) of the commit's node.
    var lane: Int
    /// Lanes whose line arrives at this commit from above (includes `lane`
    /// when the commit was already expected there).
    var incomingLanes: [Int]
    /// Lanes where a line leaves toward the parents below (the first parent
    /// normally continues in `lane` itself).
    var outgoingLanes: [Int]
    /// Lanes that run straight through this row without touching the node.
    var passThroughLanes: [Int]
    /// Total lanes occupied at this row (for sizing the graph column).
    var laneCount: Int
}

/// The open pull request for the current branch (`gh pr status --json`).
struct GitPullRequestInfo: Sendable, Equatable {
    var number: Int
    var title: String
    var state: String
    var url: String
    var headBranch: String
    var isDraft: Bool
    var reviewDecision: String
}

/// One CI check (`gh pr checks --json`). `bucket` is gh's own grouping:
/// pass, fail, pending, skipping, cancel.
struct GitCICheck: Identifiable, Sendable, Equatable {
    var name: String
    var workflow: String
    var bucket: String
    var link: String
    var id: String { workflow + "/" + name }
}

/// Source Control extras that don't belong in the core `AppState` fields:
/// paused operation, tags, merge editor / tags / PR presentation, graph and
/// line-history modes. One struct so `AppState.swift` takes a single property.
struct GitExtrasState: Sendable {
    var operation: GitOperation?
    var tags: [GitTag] = []
    var showTags = false
    /// Pre-fills the tag sheet's target (a commit hash from a history row).
    var tagTarget: String?
    /// Repo-relative path open in the merge editor, if any.
    var mergeEditorPath: String?
    var showGraph = false
    var graphRows: [GitGraphRow] = []
    var lineHistoryLabel: String?
    /// Absolute path of the `gh` CLI, nil when it isn't installed.
    var ghPath: String?
    var showPullRequests = false
    var pullRequest: GitPullRequestInfo?
    var checks: [GitCICheck] = []
    var pullRequestMessage: String?
    var isLoadingPullRequest = false
}

// MARK: - Test runner

enum TestFramework: String, Sendable, CaseIterable, Equatable {
    case jest, vitest, pytest, swiftTest

    var displayName: String {
        switch self {
        case .jest: return "Jest"
        case .vitest: return "Vitest"
        case .pytest: return "pytest"
        case .swiftTest: return "swift test"
        }
    }
}

enum TestStatus: String, Sendable, Equatable {
    case unknown, running, passed, failed, skipped
}

/// One test (or suite) declaration found by scanning a test file.
struct TestDeclaration: Sendable, Equatable, Identifiable {
    var id: String { "\(line):\(fullName)" }
    /// 1-based line.
    var line: Int
    var title: String
    /// Ancestors + title in the framework's own naming: jest "a b c",
    /// pytest "Class::test", swift "Class/testName".
    var fullName: String
    var isSuite: Bool
    /// Nesting level (0 = top level), for indenting the tree.
    var depth: Int = 0
}

/// What one test run produced.
struct TestRunOutcome: Sendable {
    var results: [TestCaseResult]
    var output: String
    var exitStatus: Int32
    /// Set when the run could not start or produced nothing parseable.
    var error: String?
}

/// A discovered test file with its declarations.
struct TestFileNode: Sendable, Equatable, Identifiable {
    var id: String { path }
    var path: String
    var framework: TestFramework
    var declarations: [TestDeclaration]
}

/// One reported test outcome.
struct TestCaseResult: Sendable, Equatable, Identifiable {
    var id: String { filePath + "\u{1F}" + fullName }
    /// Absolute path, or "" when the framework did not say (swift test).
    var filePath: String
    var fullName: String
    var title: String
    var status: TestStatus
    var message: String? = nil
    var duration: Double? = nil
}

enum TestRunScope: Sendable, Equatable {
    case all
    case file(path: String)
    case test(path: String, fullName: String)
    case failed([TestCaseResult])
}

// MARK: - Diagnostics tools

enum LintTool: String, Sendable, CaseIterable, Equatable {
    case eslint, biome, tsc, ruff, pyright, cargo

    /// Lints one file at a time on save (the rest check the whole project).
    var isPerFile: Bool {
        switch self {
        case .eslint, .biome, .ruff: return true
        case .tsc, .pyright, .cargo: return false
        }
    }

    /// The file types it checks.
    var extensions: Set<String> {
        switch self {
        case .eslint, .biome, .tsc: return ["js", "jsx", "ts", "tsx", "mjs", "cjs", "mts", "cts"]
        case .ruff, .pyright:       return ["py", "pyi"]
        case .cargo:                return ["rs"]
        }
    }
}

struct AuditVulnerability: Sendable, Equatable {
    var name: String
    var severity: String
    var title: String
    var url: String?
    var range: String?
    var isDirect: Bool
    var fixAvailable: Bool
}

struct AuditReport: Sendable, Equatable {
    var vulnerabilities: [AuditVulnerability]
    /// severity -> count, from the report's own metadata when present.
    var counts: [String: Int]
}

// MARK: - Debugger extras (breakpoint options, exception breakpoints)

/// What a user attached to one breakpoint beyond "stop here". `condition` is
/// an expression in the debuggee's language; `hitCondition` is `N`, `==N`,
/// `>N`, `>=N`, `<N`, `<=N` or `%N`; `logMessage` turns the breakpoint into a
/// logpoint (`{expr}` interpolated, no stop).
struct BreakpointOptions: Sendable, Codable, Equatable {
    var condition: String?
    var hitCondition: String?
    var logMessage: String?
    var isEnabled: Bool = true

    init(condition: String? = nil, hitCondition: String? = nil,
         logMessage: String? = nil, isEnabled: Bool = true) {
        self.condition = condition
        self.hitCondition = hitCondition
        self.logMessage = logMessage
        self.isEnabled = isEnabled
    }

    /// True when this is an ordinary, enabled stop-here breakpoint.
    var isPlain: Bool {
        isEnabled && Self.blank(condition) && Self.blank(hitCondition) && Self.blank(logMessage)
    }

    var glyphStyle: BreakpointGlyphStyle {
        if !isEnabled { return .disabled }
        if !Self.blank(logMessage) { return .logpoint }
        if !Self.blank(condition) || !Self.blank(hitCondition) { return .conditional }
        return .standard
    }

    static func blank(_ s: String?) -> Bool {
        (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum BreakpointGlyphStyle: Sendable, Equatable {
    case standard, conditional, logpoint, disabled
}

/// Which exceptions pause the debuggee. `all` implies uncaught.
struct ExceptionBreakpointSettings: Sendable, Codable, Equatable {
    var breakOnAll: Bool = false
    var breakOnUncaught: Bool = false
}

/// One breakpoint as written to the per-workspace breakpoints file.
struct PersistedBreakpoint: Sendable, Codable, Equatable {
    var filePath: String
    var line: Int
    var options: BreakpointOptions
}

struct PersistedDebugConfiguration: Sendable, Codable, Equatable {
    var breakpoints: [PersistedBreakpoint] = []
    var exceptions: ExceptionBreakpointSettings = ExceptionBreakpointSettings()
}

// MARK: - HTTP client

struct HTTPRequestSpec: Sendable, Equatable, Identifiable {
    var id: Int { startLine }
    /// Optional `### name` / `# @name x` label.
    var name: String?
    var method: String
    var url: String
    var headers: [HTTPHeader]
    var body: String?
    /// 1-based line of the `METHOD url` line (where the Send link is drawn).
    var startLine: Int
    /// 1-based last line belonging to this request.
    var endLine: Int
}

struct HTTPHeader: Sendable, Equatable {
    var name: String
    var value: String
}

struct HTTPResponseResult: Sendable, Equatable {
    var requestMethod: String
    var requestURL: String
    var statusCode: Int
    var statusText: String
    var headers: [HTTPHeader]
    var bodyText: String
    var prettyBody: String
    var isJSON: Bool
    var byteCount: Int
    var durationMs: Double
    var contentType: String?
}

// MARK: - SQL console

struct SQLHistoryEntry: Sendable, Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var sql: String
    var connectionName: String
    var date: Date
}

// MARK: - Codebase search

/// A chunk of code the codebase index ranked for a query.
struct CodebaseHit: Sendable, Equatable, Identifiable {
    var id: String { "\(fileURL.path):\(startLine)" }
    let fileURL: URL
    let relativePath: String
    /// 1-based, inclusive.
    let startLine: Int
    let endLine: Int
    let score: Double
    let code: String
}
