// ClaudeQuestionPrompt.swift
// Athena — AskUserQuestion as the extension asks it, in the composer's place: tabs, choices, Other, Submit answers.
// Swift 6, strict concurrency.

@preconcurrency import AppKit
import SwiftUI

// MARK: - ClaudeQuestionPrompt

/// Claude's questions, drawn as the extension's question card: a tab per
/// question (the header), the question, radio buttons or checkboxes with
/// descriptions, "Other" with a text field, a preview beside the choices
/// when they have one, "1 Submit answers" and "Esc to cancel". ← → change
/// question, ↑ ↓ move between choices, Space or ↩ choose, 1 submits.
struct ClaudeQuestionPrompt: View {
    @Environment(AppState.self) private var appState

    let request: ClaudePermissionRequest
    let questions: [ClaudeQuestion]
    /// The answers keyed by question text, or `nil` when the user cancels.
    let onAnswer: ([String: String]?) -> Void

    private enum Field: Hashable { case card, other }

    @State private var current = 0
    /// Chosen labels per question, in the order they were chosen.
    @State private var selections: [String: [String]] = [:]
    @State private var otherText: [String: String] = [:]
    /// The row whose preview is shown, per question index.
    @State private var highlightedRow: [Int: Int] = [:]
    /// The row the arrow keys are on.
    @State private var keyRow = 0
    @State private var hoveredRow: Int?
    @State private var confirming: String?
    @State private var folded = false
    @State private var ready = false
    @State private var width: CGFloat = 0
    @FocusState private var focus: Field?

    private static let other = "Other"

    var body: some View {
        let style = appState.claudeStyle
        let shape = RoundedRectangle(cornerRadius: appState.sf(8))

        VStack(alignment: .leading, spacing: 0) {
            navigationBar
            if !folded, questions.indices.contains(current) {
                let question = questions[current]
                if hasPreview(question) && width >= appState.sf(544) {
                    // The extension's 2fr / 3fr grid beside a wide panel.
                    let gap = appState.sf(12)
                    let inner = max(width - 2 * (appState.sf(8) + 1) - gap, 0)
                    HStack(alignment: .top, spacing: gap) {
                        questionBlock(question)
                            .frame(width: inner * 2 / 5, alignment: .leading)
                        previewPane(question)
                            .frame(width: inner * 3 / 5)
                    }
                    .padding(.bottom, appState.sf(8))
                } else {
                    questionBlock(question)
                    if hasPreview(question) {
                        previewPane(question).padding(.bottom, appState.sf(8))
                    }
                }
                ClaudePromptOptionButton(
                    number: 1, isPrimary: focus != .other, ready: ready, enabled: isComplete,
                    action: submit
                ) { Text("Submit answers") }
                .padding(.top, appState.sf(8))
                Text("Esc to cancel")
                    .font(.system(size: appState.sf(11.05)))
                    .foregroundStyle(style.secondaryForeground)
                    .claudeLineHeight(.systemFont(ofSize: appState.sf(11.05)))
                    .padding(.top, appState.sf(8))
            }
        }
        .padding(appState.sf(8) + 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                shape.fill(style.menuBackground)
                shape.fill(style.inputBackground)
            }
        }
        .overlay(shape.strokeBorder(focus != nil ? style.inputActiveBorder.opacity(0.65) : style.inputBorder, lineWidth: 1))
        .clipShape(shape)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .card)
        .onKeyPress(phases: .down) { press in handleKey(press) }
        .padding(.bottom, appState.sf(6))
        .onAppear(perform: start)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(questions.count == 1 ? "Claude has a question" : "Claude has \(questions.count) questions")
    }

    // MARK: - Tabs

    private var navigationBar: some View {
        let style = appState.claudeStyle
        return HStack(spacing: appState.sf(10)) {
            ForEach(Array(questions.enumerated()), id: \.offset) { index, question in
                let answered = !answer(for: question).isEmpty
                Button {
                    current = index
                    keyRow = 0
                    if folded { folded = false }
                } label: {
                    Text(question.header.isEmpty ? "Question \(index + 1)" : question.header)
                        .font(.system(size: appState.sf(12.155), weight: answered ? .regular : .medium))
                        .foregroundStyle(answered ? style.secondaryForeground : style.foreground)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: appState.sf(120), alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.vertical, appState.sf(4))
                        .padding(.horizontal, appState.sf(2))
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(index == current ? style.buttonBackground : .clear)
                                .frame(height: 2)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == current ? .isSelected : [])
                .accessibilityValue(answered ? "Answered" : "Not answered")
            }
            Spacer(minLength: 0)
            iconButton(folded ? .chevronUp : .chevronDown, help: folded ? "Expand" : "Collapse") {
                folded.toggle()
                if !folded { focus = .card }
            }
            iconButton(.close, help: "Close") { onAnswer(nil) }
        }
        .padding(.vertical, appState.sf(4))
        .padding(.top, folded ? 0 : -appState.sf(4))
        .padding(.bottom, folded ? 0 : appState.sf(12))
    }

    private func iconButton(_ icon: ClaudeIcon, help: String, action: @escaping () -> Void) -> some View {
        ClaudePromptIconButton(icon: icon, help: help, action: action)
    }

    // MARK: - A question

    private func questionBlock(_ question: ClaudeQuestion) -> some View {
        let style = appState.claudeStyle
        let rows = question.options.count + 1
        return ScrollView {
            VStack(alignment: .leading, spacing: appState.sf(8)) {
                Text(question.question)
                    .font(.system(size: appState.sf(13.585), weight: .medium))
                    .foregroundStyle(style.foreground)
                    .claudeLineHeight(.systemFont(ofSize: appState.sf(13.585), weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: appState.sf(2)) {
                    ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                        optionRow(question, row: index, label: option.label, description: option.description)
                    }
                    optionRow(question, row: rows - 1, label: Self.other, description: "")
                }
            }
            .padding(.vertical, 1)
        }
        .frame(maxHeight: appState.sf(320))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func optionRow(_ question: ClaudeQuestion, row: Int, label: String, description: String) -> some View {
        let style = appState.claudeStyle
        let selected = selections[question.question]?.contains(label) == true
        let previewed = hasPreview(question) && previewRow(question) == row
        let keyed = focus == .card && keyRow == row
        return HStack(alignment: .top, spacing: appState.sf(10)) {
            indicator(multiSelect: question.multiSelect, selected: selected)
                .padding(.top, appState.sf(2))
                .frame(maxHeight: .infinity, alignment: .center)
                .fixedSize()
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .font(.system(size: appState.sf(12.87), weight: .medium))
                    .foregroundStyle(style.foreground)
                    .claudeLineHeight(.systemFont(ofSize: appState.sf(12.87), weight: .medium))
                if !description.isEmpty {
                    Text(description)
                        .font(.system(size: appState.sf(12.155)))
                        .foregroundStyle(style.secondaryForeground)
                        .claudeLineHeight(.systemFont(ofSize: appState.sf(12.155)), multiple: 1.4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if label == Self.other && selected {
                    otherField(question)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, appState.sf(4))
        .padding(.horizontal, appState.sf(8))
        .background(hoveredRow == row ? style.hoverBackground : .clear, in: RoundedRectangle(cornerRadius: 4))
        .overlay(alignment: .leading) {
            if previewed { Rectangle().fill(style.buttonBackground).frame(width: 2) }
        }
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(keyed ? style.buttonBackground : .clear, lineWidth: 1))
        .scaleEffect(confirming == label ? 0.98 : 1)
        .contentShape(Rectangle())
        .onHover { inside in
            hoveredRow = inside ? row : (hoveredRow == row ? nil : hoveredRow)
            if inside { highlightedRow[current] = row }
        }
        .onTapGesture { choose(label, in: question) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// The extension's 16pt radio or checkbox, blue once chosen.
    @ViewBuilder
    private func indicator(multiSelect: Bool, selected: Bool) -> some View {
        let style = appState.claudeStyle
        let side = appState.sf(16)
        if multiSelect {
            RoundedRectangle(cornerRadius: 3)
                .fill(selected ? style.buttonBackground : .clear)
                .overlay(RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(selected ? style.buttonBackground : style.secondaryForeground, lineWidth: 1.5))
                .overlay {
                    if selected {
                        Path { path in
                            path.move(to: CGPoint(x: 2, y: 6))
                            path.addLine(to: CGPoint(x: 5, y: 9))
                            path.addLine(to: CGPoint(x: 10, y: 3))
                        }
                        .stroke(style.buttonForeground, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .frame(width: 12, height: 12)
                    }
                }
                .frame(width: side, height: side)
        } else {
            Circle()
                .fill(selected ? style.buttonBackground : .clear)
                .overlay(Circle().strokeBorder(selected ? style.buttonBackground : style.secondaryForeground, lineWidth: 1.5))
                .overlay {
                    if selected { Circle().fill(style.buttonForeground).frame(width: side / 2, height: side / 2) }
                }
                .frame(width: side, height: side)
        }
    }

    /// "Type your answer…" under Other once it is chosen.
    private func otherField(_ question: ClaudeQuestion) -> some View {
        let style = appState.claudeStyle
        let text = Binding(
            get: { otherText[question.question] ?? "" },
            set: { otherText[question.question] = $0 }
        )
        return TextField("", text: text,
                         prompt: Text("Type your answer…").foregroundStyle(style.placeholder),
                         axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: appState.sf(12.87)))
            .foregroundStyle(style.foreground)
            .lineLimit(1...4)
            .focused($focus, equals: .other)
            .padding(.vertical, appState.sf(6))
            .padding(.horizontal, appState.sf(8))
            .background(style.toolBackground, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4)
                .strokeBorder(focus == .other ? style.inputActiveBorder : style.inputBorder, lineWidth: 1))
            .padding(.top, appState.sf(6))
            .onKeyPress(phases: .down) { press in
                guard press.key == .return, !press.modifiers.contains(.shift) else { return .ignored }
                if !answer(for: question).isEmpty, current < questions.count - 1 {
                    current += 1
                    keyRow = 0
                    focus = .card
                } else if isComplete {
                    submit()
                } else {
                    NSAccessibility.post(element: NSApp.mainWindow as Any, notification: .announcementRequested,
                                         userInfo: [.announcement: "Answer needed before you continue"])
                }
                return .handled
            }
            .onExitCommand { focus = .card }
    }

    // MARK: - Preview

    private func hasPreview(_ question: ClaudeQuestion) -> Bool {
        !question.multiSelect && question.options.contains { $0.preview != nil }
    }

    private func previewRow(_ question: ClaudeQuestion) -> Int { highlightedRow[current] ?? 0 }

    /// The highlighted choice's preview, captioned with its label.
    private func previewPane(_ question: ClaudeQuestion) -> some View {
        let style = appState.claudeStyle
        let row = previewRow(question)
        let option = question.options.indices.contains(row) ? question.options[row] : nil
        let caption = option?.label ?? Self.other
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(caption)
                    .font(.system(size: appState.sf(11.05)))
                    .foregroundStyle(style.secondaryForeground)
                    .padding(.vertical, appState.sf(4))
                    .padding(.bottom, appState.sf(4))
                if let preview = option?.preview {
                    AssistantTextRow(text: preview, isStreaming: false)
                } else {
                    Text("No preview for this option")
                        .font(.system(size: appState.sf(12.87)))
                        .foregroundStyle(style.secondaryForeground)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, appState.sf(8))
            .padding(.bottom, appState.sf(8))
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: appState.sf(110), maxHeight: appState.sf(320), alignment: .top)
        .background(style.codeBackground, in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(style.border, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview: \(caption)")
    }

    // MARK: - Choosing

    private func choose(_ label: String, in question: ClaudeQuestion) {
        guard ready else { return }
        var chosen = selections[question.question] ?? []
        if question.multiSelect {
            if let index = chosen.firstIndex(of: label) { chosen.remove(at: index) } else { chosen.append(label) }
            selections[question.question] = chosen
            if label == Self.other, chosen.contains(label) { focus = .other }
            return
        }
        selections[question.question] = [label]
        if label == Self.other {
            focus = .other
        } else if confirming == nil, current < questions.count - 1 {
            // A single choice moves on to the next question after a beat.
            confirming = label
            let from = current
            Task { @MainActor in
                try? await ContinuousClock().sleep(until: .now + .milliseconds(300))
                confirming = nil
                if current == from { current += 1; keyRow = 0 }
            }
        }
    }

    /// A question's answer, as the extension builds it: the choices in the
    /// order made, with Other replaced by what was typed.
    private func answer(for question: ClaudeQuestion) -> String {
        let chosen = selections[question.question] ?? []
        guard chosen.contains(Self.other) else { return chosen.joined(separator: ", ") }
        let rest = chosen.filter { $0 != Self.other }
        let typed = (otherText[question.question] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (typed.isEmpty ? rest : rest + [typed]).joined(separator: ", ")
    }

    private var answers: [String: String] {
        var result: [String: String] = [:]
        for question in questions {
            let text = answer(for: question)
            if !text.isEmpty { result[question.question] = text }
        }
        return result
    }

    private var isComplete: Bool { answers.count == questions.count }

    private func submit() {
        guard ready, isComplete else { return }
        onAnswer(answers)
    }

    // MARK: - Keys

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard focus == .card, !folded else { return .ignored }
        if press.modifiers.contains(.command) || press.modifiers.contains(.control) { return .ignored }
        guard ready, questions.indices.contains(current) else { return .handled }
        let question = questions[current]
        let rows = question.options.count + 1
        switch press.key {
        case .escape:
            onAnswer(nil)
        case .leftArrow where current > 0:
            current -= 1
            keyRow = 0
        case .rightArrow where current < questions.count - 1:
            current += 1
            keyRow = 0
        case .upArrow:
            keyRow = (keyRow - 1 + rows) % rows
            highlightedRow[current] = keyRow
        case .downArrow:
            keyRow = (keyRow + 1) % rows
            highlightedRow[current] = keyRow
        case .space, .return:
            let label = keyRow < question.options.count ? question.options[keyRow].label : Self.other
            if press.key == .return, selections[question.question]?.contains(label) == true {
                submit()
            } else {
                choose(label, in: question)
            }
        default:
            guard press.characters == "1" else { return .ignored }
            submit()
        }
        return .handled
    }

    // MARK: - Setup

    private func start() {
        let window = NSApp.keyWindow
        let takesFocus = window?.firstResponder == nil || window?.firstResponder === window
        let id = request.id
        Task { @MainActor in
            try? await ContinuousClock().sleep(until: .now + .milliseconds(500))
            guard id == request.id else { return }
            ready = true
            if takesFocus { focus = .card }
        }
    }
}

// MARK: - ClaudePromptIconButton

/// The extension's 20pt icon button (fold, close): secondary until hovered.
struct ClaudePromptIconButton: View {
    @Environment(AppState.self) private var appState

    let icon: ClaudeIcon
    let help: String
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        let style = appState.claudeStyle
        Button(action: action) {
            ClaudeIconView(icon: icon, size: appState.sf(20))
                .padding(appState.sf(4))
                .foregroundStyle(hovered ? style.foreground : style.secondaryForeground)
                .background(hovered ? style.hoverBackground : .clear, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
