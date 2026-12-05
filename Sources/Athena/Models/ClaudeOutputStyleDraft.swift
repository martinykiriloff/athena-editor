// ClaudeOutputStyleDraft.swift
// Athena — "Build a custom style": what the builder collects, the
// extension's rules for it, and the Markdown file it becomes.
// Swift 6, strict concurrency.

import Foundation

struct ClaudeOutputStyleDraft: Sendable, Equatable {
    var name = ""
    var description = ""
    var instructions = ""
    var keepCodingInstructions = true

    /// Where a style is saved: this project's `.claude/output-styles`, or
    /// the user's own folder for every project.
    enum Level: String, Sendable, CaseIterable, Identifiable {
        case project, user
        var id: String { rawValue }
        var label: String { self == .project ? "Project" : "User" }
        var help: String { self == .project ? "This project only" : "All your projects" }
    }

    /// How a save went.
    enum SaveOutcome: Sendable, Equatable {
        /// Saved, and the CLI lists it.
        case saved
        /// A file of that name is there; Save becomes Replace.
        case exists
        /// Saved, but the CLI didn't list it: it shows in new sessions.
        case savedWithoutReload
        case failed(String)
    }

    enum NameProblem: Sendable, Equatable {
        case empty, characters, taken
    }

    /// The builder's steps, in order.
    enum Step: Int, Sendable, CaseIterable {
        case name, description, instructions, save
    }

    // MARK: - Rules (the extension's)

    /// What's wrong with `name`, if anything: empty, a character a file
    /// name can't hold (or a `---` that would end the front matter), or a
    /// style that already exists (ignoring case).
    static func nameProblem(_ name: String, existing: [String]) -> NameProblem? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .empty }
        let forbidden = CharacterSet(charactersIn: "\\/:*?\"<>|")
        let control = CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(0x1f)).union(CharacterSet(charactersIn: "\u{7f}"))
        if trimmed.unicodeScalars.contains(where: { forbidden.contains($0) || control.contains($0) })
            || trimmed.hasPrefix(".")
            || trimmed.range(of: #"^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)"#, options: [.regularExpression, .caseInsensitive]) != nil
            || trimmed.contains("---") {
            return .characters
        }
        let lower = trimmed.lowercased()
        if existing.contains(where: { $0.lowercased() == lower }) { return .taken }
        return nil
    }

    static func nameProblemText(_ problem: NameProblem, name: String) -> String {
        switch problem {
        case .empty:      return "Enter a name"
        case .taken:      return "\(name.trimmingCharacters(in: .whitespacesAndNewlines)) is already a style name. Choose another."
        case .characters: return #"A name can't contain / \ : * ? " < > | or ---"#
        }
    }

    /// A `---` would end the front matter early.
    static func descriptionIsValid(_ description: String) -> Bool { !description.contains("---") }

    static func instructionsAreValid(_ instructions: String) -> Bool {
        !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// `<name>.md`.
    static func fileName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines) + ".md"
    }

    /// Front matter, then the instructions — as the extension writes it.
    var fileContents: String {
        var lines = ["name: \(Self.yamlScalar(name.trimmingCharacters(in: .whitespacesAndNewlines)))"]
        let about = description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !about.isEmpty { lines.append("description: \(Self.yamlScalar(about))") }
        if keepCodingInstructions { lines.append("keep-coding-instructions: true") }
        return "---\n" + lines.joined(separator: "\n") + "\n---\n\n"
            + instructions.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// Plain text stays plain; anything YAML could misread (a colon, a
    /// leading digit, `yes`/`no`/`null`…) is written as a JSON string,
    /// which YAML reads back unchanged.
    static func yamlScalar(_ text: String) -> String {
        let plain = text.range(of: #"^[A-Za-z][A-Za-z0-9 ,.!?'()-]*[A-Za-z0-9.!?')]$"#, options: .regularExpression) != nil
        let reserved = text.range(of: #"^(true|false|yes|no|on|off|null)$"#, options: [.regularExpression, .caseInsensitive]) != nil
        if plain && !reserved { return text }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let data = (try? encoder.encode(text)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
