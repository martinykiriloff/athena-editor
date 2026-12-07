// BackgroundAgentService.swift
// Athena — background agents' records and git work: where they're kept,
// what they changed, and committing, merging, pushing or discarding it.
// The Claude side (the tab that does the work) is in AppState.
// Swift 6, strict concurrency.

import Foundation

enum BackgroundAgentError: Error, Sendable, Equatable {
    case notARepository
    case failed(String)

    var message: String {
        switch self {
        case .notARepository: return "Background agents need a git repository: this folder isn't one."
        case .failed(let why): return why
        }
    }
}

actor BackgroundAgentService {

    private let git: GitService

    init(git: GitService = GitService()) {
        self.git = git
    }

    // MARK: - Records

    /// `<common git dir>/athena-agents`, shared by the main checkout and its
    /// worktrees; nil outside a repository.
    func recordsDirectory(for directory: URL) async -> URL? {
        guard let common = try? await git.run(args: ["rev-parse", "--path-format=absolute", "--git-common-dir"], at: directory)
        else { return nil }
        let path = common.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("athena-agents", isDirectory: true)
    }

    func save(_ record: BackgroundAgentRecord) async throws {
        guard let folder = await recordsDirectory(for: record.repository) else { throw BackgroundAgentError.notARepository }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: folder.appendingPathComponent("\(record.name).json"), options: .atomic)
    }

    /// The repository's agents, oldest first. Records whose worktree is gone
    /// (removed outside Athena) are deleted.
    func load(for directory: URL) async -> [BackgroundAgentRecord] {
        guard let folder = await recordsDirectory(for: directory),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var records: [BackgroundAgentRecord] = []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let record = try? decoder.decode(BackgroundAgentRecord.self, from: data) else { continue }
            guard FileManager.default.fileExists(atPath: record.worktree.path) else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            records.append(record)
        }
        return records.sorted { $0.startedAt < $1.startedAt }
    }

    private func deleteRecord(_ record: BackgroundAgentRecord) async {
        guard let folder = await recordsDirectory(for: record.repository) else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(record.name).json"))
    }

    // MARK: - Git

    /// The main checkout's folder, also from inside a worktree.
    func repositoryRoot(of directory: URL) async -> URL? {
        guard let folder = await recordsDirectory(for: directory) else { return nil }
        let common = folder.deletingLastPathComponent()
        guard common.lastPathComponent == ".git" else { return nil }
        return common.deletingLastPathComponent()
    }

    func headCommit(at directory: URL) async throws -> String {
        try await run(["rev-parse", "HEAD"], at: directory).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Every file the agent changed since the base commit: committed or not,
    /// and new files git doesn't track yet.
    func changes(of record: BackgroundAgentRecord) async throws -> [BackgroundAgentChange] {
        let tracked = try await run(["diff", "--name-status", "--no-renames", record.baseCommit], at: record.worktree)
        var changes: [BackgroundAgentChange] = tracked.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            return BackgroundAgentChange(path: parts[1], status: String(parts[0].prefix(1)))
        }
        let untracked = try await run(["ls-files", "--others", "--exclude-standard"], at: record.worktree)
        changes += untracked.split(separator: "\n").map { BackgroundAgentChange(path: String($0), status: "??") }
        return changes.sorted { $0.path < $1.path }
    }

    /// One file's diff against the base commit.
    func diff(of change: BackgroundAgentChange, in record: BackgroundAgentRecord) async throws -> String {
        try await run(["diff", "--no-color", "--no-ext-diff", record.baseCommit, "--", change.path], at: record.worktree)
    }

    /// Stages everything in the worktree and returns the staged diff, for
    /// the commit message.
    func stageAll(in record: BackgroundAgentRecord) async throws -> String {
        _ = try await run(["add", "-A"], at: record.worktree)
        return try await git.stagedDiff(at: record.worktree)
    }

    /// Whether the worktree has changes that aren't committed.
    func hasUncommittedChanges(in record: BackgroundAgentRecord) async throws -> Bool {
        !(try await run(["status", "--porcelain"], at: record.worktree)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Commits what's staged; returns the new commit's short hash.
    func commit(_ record: BackgroundAgentRecord, message: String) async throws -> String {
        _ = try await run(["commit", "-m", message], at: record.worktree)
        return try await run(["rev-parse", "--short", "HEAD"], at: record.worktree).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The newest commit's subject on the agent's branch, if it has one of
    /// its own.
    func lastSubject(of record: BackgroundAgentRecord) async -> String? {
        guard (try? await commitCount(of: record)) ?? 0 > 0,
              let subject = try? await run(["log", "-1", "--format=%s"], at: record.worktree)
        else { return nil }
        let trimmed = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Commits on the agent's branch since it started.
    func commitCount(of record: BackgroundAgentRecord) async throws -> Int {
        Int(try await run(["rev-list", "--count", "\(record.baseCommit)..HEAD"], at: record.worktree)
            .trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    /// Merges the agent's branch into what the main checkout has checked
    /// out. Returns that branch's name. A conflict is aborted, leaving the
    /// checkout as it was.
    func merge(_ record: BackgroundAgentRecord) async throws -> String {
        let target = try await run(["rev-parse", "--abbrev-ref", "HEAD"], at: record.repository)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await run(["merge", "--no-ff", "--no-edit", record.branch], at: record.repository)
        } catch let error as BackgroundAgentError {
            _ = try? await run(["merge", "--abort"], at: record.repository)
            throw BackgroundAgentError.failed("The merge into \(target) stopped and was undone: \(error.message)")
        }
        return target
    }

    func push(_ record: BackgroundAgentRecord) async throws {
        _ = try await run(["push", "-u", "origin", record.branch], at: record.worktree)
    }

    /// Removes the worktree and its branch, and forgets the agent.
    func discard(_ record: BackgroundAgentRecord) async throws {
        if FileManager.default.fileExists(atPath: record.worktree.path) {
            _ = try await run(["worktree", "remove", "--force", record.worktree.path], at: record.repository)
        }
        _ = try? await run(["worktree", "prune"], at: record.repository)
        _ = try? await run(["branch", "-D", record.branch], at: record.repository)
        await deleteRecord(record)
    }

    /// Forgets the agent but keeps its worktree and branch.
    func forget(_ record: BackgroundAgentRecord) async {
        await deleteRecord(record)
    }

    // MARK: - Private helper

    private func run(_ args: [String], at directory: URL) async throws -> String {
        do {
            return try await git.run(args: args, at: directory)
        } catch GitError.commandFailed(let message) {
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            throw BackgroundAgentError.failed(trimmed.isEmpty ? "git \(args.first ?? "") failed" : trimmed)
        }
    }
}
