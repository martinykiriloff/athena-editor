// ClaudeOutputStyleBuilder.swift
// Athena — "Build a custom style", step by step as in the extension: name,
// description, instructions, then where to save it.
// Swift 6, strict concurrency.

import SwiftUI

struct ClaudeOutputStyleBuilder: View {
    @Environment(AppState.self) private var appState

    @State private var step: ClaudeOutputStyleDraft.Step = .name
    @State private var draft = ClaudeOutputStyleDraft()
    @State private var level: ClaudeOutputStyleDraft.Level = .project
    @State private var switchNow = true
    /// Problems show only once Next was pressed with something wrong.
    @State private var showProblems = false
    @State private var saving = false
    @State private var outcome: ClaudeOutputStyleDraft.SaveOutcome?
    @FocusState private var focused: Bool

    private var nameProblem: ClaudeOutputStyleDraft.NameProblem? {
        ClaudeOutputStyleDraft.nameProblem(draft.name, existing: appState.claudeOutputStyles)
    }
    private var isLastStep: Bool { step == .save }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Build a custom style").font(.headline)
                Spacer()
                Button { close() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close")
                    .accessibilityLabel("Close")
            }
            Text("Step \(step.rawValue + 1) of \(ClaudeOutputStyleDraft.Step.allCases.count)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            switch step {
            case .name:         nameStep
            case .description:  descriptionStep
            case .instructions: instructionsStep
            case .save:         saveStep
            }

            HStack {
                if outcome == .savedWithoutReload {
                    Button("Done") { done() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(primaryLabel) { primary() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(saving)
                    if step != .name {
                        Button("Back") { back() }.disabled(saving)
                    }
                }
                Spacer()
                if saving { ProgressView().controlSize(.small) }
            }
        }
        .padding(18)
        .frame(width: 460)
        .onAppear { focused = true }
        .onChange(of: step) { _, _ in focused = true }
    }

    // MARK: - Steps

    private var nameStep: some View {
        field("Name") {
            TextField("Diagrams first", text: $draft.name)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .focused($focused)
                .onSubmit(primary)
            if showProblems, let problem = nameProblem {
                problemText(ClaudeOutputStyleDraft.nameProblemText(problem, name: draft.name))
            } else {
                helpText("Shows in the Output styles menu and becomes the file name")
            }
        }
    }

    private var descriptionStep: some View {
        field("Description") {
            TextField("Lead every explanation with a diagram", text: $draft.description)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(primary)
            if showProblems, !ClaudeOutputStyleDraft.descriptionIsValid(draft.description) {
                problemText("A description can't contain ---")
            } else {
                helpText("Optional. One line about what the style does")
            }
        }
    }

    private var instructionsStep: some View {
        field("Instructions") {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $draft.instructions)
                    .font(.system(size: 12))
                    .focused($focused)
                    .frame(height: 110)
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.15)))
                if draft.instructions.isEmpty {
                    Text("When explaining code, architecture, or data flow, start with a diagram, then explain in prose.")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .allowsHitTesting(false)
                }
            }
            if showProblems, !ClaudeOutputStyleDraft.instructionsAreValid(draft.instructions) {
                problemText("Enter the instructions")
            } else {
                helpText("Added to Claude's system prompt whenever this style is active")
            }
            Toggle("Include the coding instructions", isOn: $draft.keepCodingInstructions)
                .font(.system(size: 12))
            helpText("Keeps the default coding instructions alongside your style. Turn off for styles that are not about writing code.")
        }
    }

    private var saveStep: some View {
        field("Save to") {
            ForEach(ClaudeOutputStyleDraft.Level.allCases) { option in
                Button {
                    level = option
                    outcome = nil
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.label).font(.system(size: 12.5))
                            Text("\(path(for: option)) · \(option.help)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        if level == option {
                            Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        }
                    }
                    .padding(8)
                    .background(Color.secondary.opacity(level == option ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(level == option ? [.isSelected] : [])
            }
            Toggle("Switch to this style now", isOn: $switchNow)
                .font(.system(size: 12))
            switch outcome {
            case .exists?:
                problemText("A style file named \(ClaudeOutputStyleDraft.fileName(draft.name)) already exists here.")
            case .failed(let why)?:
                problemText("Couldn't save the style. \(why)")
            case .savedWithoutReload?:
                helpText("Saved. The style will appear in the Output styles menu in new sessions.")
            default:
                EmptyView()
            }
        }
    }

    // MARK: - Pieces

    private func field<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 12, weight: .semibold))
            content()
        }
    }

    private func helpText(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func problemText(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isStaticText)
    }

    /// Where the file will go, as the extension shows it.
    private func path(for option: ClaudeOutputStyleDraft.Level) -> String {
        let file = ClaudeOutputStyleDraft.fileName(draft.name)
        switch option {
        case .project:
            return ".claude/output-styles/\(file)"
        case .user:
            let folder = appState.claudeUserOutputStylesDirectory.path
            let home = NSHomeDirectory()
            let shown = folder.hasPrefix(home + "/") ? "~" + folder.dropFirst(home.count) : folder
            return "\(shown)/\(file)"
        }
    }

    // MARK: - Actions

    private var primaryLabel: String {
        guard isLastStep else { return "Next" }
        return outcome == .exists ? "Replace" : "Save"
    }

    private func primary() {
        guard isLastStep else { next(); return }
        let replace = outcome == .exists
        saving = true
        Task {
            let result = await appState.saveClaudeOutputStyle(draft, level: level, replace: replace, switchNow: switchNow)
            saving = false
            outcome = result == .saved ? nil : result
        }
    }

    private func next() {
        let invalid: Bool
        switch step {
        case .name:         invalid = nameProblem != nil
        case .description:  invalid = !ClaudeOutputStyleDraft.descriptionIsValid(draft.description)
        case .instructions: invalid = !ClaudeOutputStyleDraft.instructionsAreValid(draft.instructions)
        case .save:         invalid = false
        }
        if invalid { showProblems = true; return }
        showProblems = false
        if let following = ClaudeOutputStyleDraft.Step(rawValue: step.rawValue + 1) { step = following }
    }

    private func back() {
        showProblems = false
        outcome = nil
        if let previous = ClaudeOutputStyleDraft.Step(rawValue: step.rawValue - 1) { step = previous }
    }

    /// Closing drops the draft and the style menu with it, as the extension does.
    private func close() {
        appState.claudeOutputStyleBuilderOpen = false
        appState.claudeOutputStylePickerOpen = false
    }

    /// After "Saved… in new sessions": back to the style menu.
    private func done() {
        appState.claudeOutputStyleBuilderOpen = false
        appState.claudeOutputStylePickerOpen = true
    }
}
