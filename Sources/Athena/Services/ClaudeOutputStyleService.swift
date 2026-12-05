// ClaudeOutputStyleService.swift
// Athena — saves a built output style as the extension does: never over an
// existing file unless asked to replace it, and never into a project folder
// that is a link to somewhere else.
// Swift 6, strict concurrency.

import Darwin
import Foundation

enum ClaudeOutputStyleError: Error, Sendable, Equatable {
    case invalidName
    case invalidDescription
    case linkedProjectFolder
    case failed(String)

    var message: String {
        switch self {
        case .invalidName:         return "Invalid output style name"
        case .invalidDescription:  return "Invalid output style description"
        case .linkedProjectFolder: return "This project's output styles folder is a link to another location. Save at the User level instead."
        case .failed(let why):     return why
        }
    }
}

actor ClaudeOutputStyleService {

    enum SaveResult: Sendable, Equatable {
        case saved(URL)
        /// A file of that name is already there; ask before replacing it.
        case exists
    }

    /// The project's folder: `<root>/.claude/output-styles`.
    static func projectDirectory(_ root: URL) -> URL {
        root.appendingPathComponent(".claude/output-styles", isDirectory: true)
    }

    /// The user's folder: what the CLI said it reads (when it's a plain
    /// absolute `…/output-styles` path), else `<config home>/output-styles`.
    static func userDirectory(reported: String?, configHome: String?) -> URL {
        if let reported, reported.hasPrefix("/"),
           URL(fileURLWithPath: reported).standardizedFileURL.path == reported,
           (reported as NSString).lastPathComponent == "output-styles" {
            return URL(fileURLWithPath: reported, isDirectory: true)
        }
        let home = configHome ?? (NSHomeDirectory() as NSString).appendingPathComponent(".claude")
        return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("output-styles", isDirectory: true)
    }

    func save(_ draft: ClaudeOutputStyleDraft, level: ClaudeOutputStyleDraft.Level,
              projectRoot: URL, userDirectory: URL, replace: Bool) throws -> SaveResult {
        guard ClaudeOutputStyleDraft.nameProblem(draft.name, existing: []) == nil else { throw ClaudeOutputStyleError.invalidName }
        guard ClaudeOutputStyleDraft.descriptionIsValid(draft.description) else { throw ClaudeOutputStyleError.invalidDescription }

        let directory = level == .user ? userDirectory : Self.projectDirectory(projectRoot)
        let file = directory.appendingPathComponent(ClaudeOutputStyleDraft.fileName(draft.name))
        let fm = FileManager.default

        if level == .project { try refuseLinks(projectRoot: projectRoot, directory: directory) }
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw ClaudeOutputStyleError.failed(error.localizedDescription)
        }
        if level == .project {
            // The folder must really be inside the project, then and now.
            let real = directory.resolvingSymlinksInPath().path
            let root = projectRoot.resolvingSymlinksInPath().path
            guard real.hasPrefix(root.hasSuffix("/") ? root : root + "/") else { throw ClaudeOutputStyleError.linkedProjectFolder }
            try refuseLinks(projectRoot: projectRoot, directory: directory)
        }

        let data = Data(draft.fileContents.utf8)
        if replace {
            // Written beside it, then moved over it in one step.
            let temporary = directory.appendingPathComponent(".\(UUID().uuidString).tmp")
            do {
                try data.write(to: temporary, options: .withoutOverwriting)
                if rename(temporary.path, file.path) != 0 {
                    let why = String(cString: strerror(errno))
                    try? fm.removeItem(at: temporary)
                    throw ClaudeOutputStyleError.failed(why)
                }
            } catch let error as ClaudeOutputStyleError {
                throw error
            } catch {
                try? fm.removeItem(at: temporary)
                throw ClaudeOutputStyleError.failed(error.localizedDescription)
            }
            return .saved(file)
        }

        // Created only if nothing is there; a link isn't followed.
        let descriptor = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
        if descriptor < 0 {
            if errno == EEXIST { return .exists }
            throw ClaudeOutputStyleError.failed(String(cString: strerror(errno)))
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
        } catch {
            try? fm.removeItem(at: file)
            throw ClaudeOutputStyleError.failed(error.localizedDescription)
        }
        return .saved(file)
    }

    /// `.claude` and `.claude/output-styles` may not be symbolic links.
    private func refuseLinks(projectRoot: URL, directory: URL) throws {
        for url in [projectRoot.appendingPathComponent(".claude"), directory] {
            var info = stat()
            if lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFLNK {
                throw ClaudeOutputStyleError.linkedProjectFolder
            }
        }
    }
}
