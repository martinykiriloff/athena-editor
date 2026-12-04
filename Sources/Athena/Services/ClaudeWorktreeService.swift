// ClaudeWorktreeService.swift
// Athena — "Create Worktree", as the extension makes one: a git worktree in
// <repo>/.claude/worktrees/<name> on branch worktree-<name>, from the
// remote's default branch.
// Swift 6, strict concurrency.

import Foundation

enum ClaudeWorktreeError: Error, Sendable, Equatable {
    case invalidName(String)
    case notARepository
    case failed(String)

    var message: String {
        switch self {
        case .invalidName(let why): return why
        case .notARepository:       return "Not inside a git repository"
        case .failed(let why):      return why
        }
    }
}

actor ClaudeWorktreeService {

    private static let git = URL(fileURLWithPath: "/usr/bin/git")

    /// The extension's rules for a worktree name; nil when it's fine.
    static func validate(_ name: String) -> String? {
        if name.isEmpty { return "Name is required" }
        if name.count > 64 { return "Name must be 64 characters or fewer" }
        if name.range(of: #"^[a-zA-Z0-9._-]+$"#, options: .regularExpression) == nil {
            return "Only letters, numbers, dots, hyphens, and underscores"
        }
        if name == "." || name == ".." || name.contains("..") { return #"Name cannot be "." or ".." or contain "..""# }
        if name.hasSuffix(".") || name.hasSuffix(".lock") { return #"Name cannot end with "." or ".lock""# }
        if name.lowercased().replacingOccurrences(of: #"\.+$"#, with: "", options: .regularExpression) == ".git" {
            return #"Name cannot be ".git""#
        }
        return nil
    }

    /// Where `name`'s worktree lives under `repository`.
    static func path(for name: String, in repository: URL) -> URL {
        repository.appendingPathComponent(".claude/worktrees/\(name)", isDirectory: true)
    }

    /// Makes the worktree (or finds it already made) and returns its folder.
    ///
    /// One difference from the extension, on purpose: it deletes an existing
    /// `worktree-<name>` branch before adding the worktree (`git branch -D`),
    /// which would throw away commits nothing else holds. Here an existing
    /// branch of that name is checked out instead.
    func create(name: String, from directory: URL) async throws -> URL {
        if let why = Self.validate(name) { throw ClaudeWorktreeError.invalidName("Invalid worktree name: \(why)") }
        guard let repository = await repositoryRoot(of: directory) else { throw ClaudeWorktreeError.notARepository }
        let path = Self.path(for: name, in: repository)

        // Already there from an earlier run: use it.
        if let top = try? await run(["rev-parse", "--show-toplevel"], in: path), top.status == 0,
           URL(fileURLWithPath: top.stdout.trimmingCharacters(in: .whitespacesAndNewlines)).standardizedFileURL.path
            == path.standardizedFileURL.path {
            return path
        }

        try? FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        let branch = "worktree-\(name)"
        let defaultBranch = await defaultBranch(in: repository)
        let fetched = (try? await run(["fetch", "origin", defaultBranch], in: repository, timeout: .seconds(30)))?.status == 0
        let base = fetched ? "origin/\(defaultBranch)" : "HEAD"

        let branchExists = (try? await run(["rev-parse", "--verify", "--quiet", "refs/heads/\(branch)"], in: repository))?.status == 0
        let args = branchExists
            ? ["worktree", "add", path.path, branch]
            : ["worktree", "add", "-b", branch, path.path, base]
        let added = try await run(args, in: repository)
        guard added.status == 0 else {
            let stderr = added.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if stderr.contains("is already checked out") || stderr.contains("is already used by worktree") {
                throw ClaudeWorktreeError.failed("Cannot create worktree: the branch \(branch) is already checked out elsewhere in this repository. Use another name for this worktree.")
            }
            throw ClaudeWorktreeError.failed("Failed to create worktree: \(stderr.isEmpty ? "git worktree add failed" : stderr)")
        }
        return path
    }

    // MARK: - Git

    /// The main checkout's folder, also from inside a worktree.
    private func repositoryRoot(of directory: URL) async -> URL? {
        guard let result = try? await run(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: directory),
              result.status == 0
        else { return nil }
        let common = URL(fileURLWithPath: result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
        guard common.lastPathComponent == ".git" else { return nil }
        return common.deletingLastPathComponent()
    }

    /// origin's HEAD, else main or master if the remote has it, else main.
    private func defaultBranch(in repository: URL) async -> String {
        if let head = try? await run(["symbolic-ref", "refs/remotes/origin/HEAD"], in: repository), head.status == 0 {
            let ref = head.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let prefix = "refs/remotes/origin/"
            if ref.hasPrefix(prefix), ref.count > prefix.count { return String(ref.dropFirst(prefix.count)) }
        }
        for candidate in ["main", "master"] {
            if (try? await run(["rev-parse", "--verify", "--quiet", "refs/remotes/origin/\(candidate)"], in: repository))?.status == 0 {
                return candidate
            }
        }
        return "main"
    }

    private func run(_ arguments: [String], in directory: URL, timeout: Duration = .seconds(15)) async throws -> ProcessResult {
        let handle = ProcessHandle()
        let timer = Task {
            let clock = ContinuousClock()
            try? await clock.sleep(until: clock.now + timeout)
            guard !Task.isCancelled else { return }
            handle.terminate()
        }
        defer { timer.cancel() }
        return try await ProcessCapture.run(executable: Self.git, arguments: arguments, cwd: directory,
                                            environment: ["LC_ALL": "C", "GIT_TERMINAL_PROMPT": "0"], handle: handle)
    }
}
