// ClaudePermissionCard.swift
// Athena — the extension's permission prompt, in the composer's place: 1 Yes, 2 Yes and don't ask again, 3 No.
// Swift 6, strict concurrency.

@preconcurrency import AppKit
import SwiftUI

// MARK: - ClaudePermissionCard

/// The prompt a `can_use_tool` request raises, drawn as the extension draws
/// it where the composer was: the tool's question, its input, numbered
/// buttons, "Tell Claude what to do instead" and "Esc to cancel". Keys: 1–3
/// answer, 4 goes to the text, ↑ ↓ move, ↩ answers, Esc says No, ← → change
/// where "always allow" is saved.
struct ClaudePermissionCard: View {
    @Environment(AppState.self) private var appState

    let request: ClaudePermissionRequest
    let onDecision: (ClaudePermissionDecision) -> Void
    /// The answer to an `ExitPlanMode` request.
    var onPlan: ((ClaudePlanDecision) -> Void)? = nil
    /// Reopens the side-by-side review of an edit, from the title.
    var onReview: (() -> Void)? = nil

    private enum Field: Hashable { case card, command, reason }

    /// The buttons and the text field, in keyboard order.
    private enum Slot: Hashable { case yes, save, no, reason }

    @State private var focusedIndex = 0
    @State private var reasonText = ""
    @State private var command: String?
    @State private var destination: ClaudePermissionDestination = .session
    @State private var folded = false
    /// Answers are refused for the first half second, as in the extension,
    /// so a keystroke meant for the composer can't approve anything.
    @State private var ready = false
    @State private var commandHovered = false
    @State private var detailsOpen = false
    @FocusState private var focus: Field?

    private var prompt: ClaudePermissionPrompt {
        if isPlan {
            var prompt = ClaudePermissionPrompt(lead: comments.isEmpty ? "Accept this plan?" : "Continue planning")
            prompt.descriptions = [comments.isEmpty
                ? "Select text in the preview to add comments"
                : "\(comments.count) comment\(comments.count == 1 ? "" : "s") will be included as feedback"]
            return prompt
        }
        return ClaudePermissionPrompt(request: request) { name in
            appState.claudeSlashCommands.first { $0.name == name }?.description
        }
    }

    private var isPlan: Bool { request.plan != nil }

    /// Comments made on the plan in the conversation.
    private var comments: [ClaudePlanComment] { appState.claudePlanComments[request.id] ?? [] }

    /// Approving a plan goes to auto mode where the model offers it.
    private var approvalMode: ClaudePermissionMode {
        appState.claudeCurrentModel?.supportsAutoMode == true ? .auto : .acceptEdits
    }

    private var offersSave: Bool { isPlan || !request.suggestions.isEmpty }

    private var slots: [Slot] {
        // With comments on the plan, the only answer is to send them.
        if isPlan && !comments.isEmpty { return [.no, .reason] }
        return offersSave ? [.yes, .save, .no, .reason] : [.yes, .no, .reason]
    }

    /// The digit shown on, and typed for, each answer.
    private func number(of slot: Slot) -> Int { (slots.firstIndex(of: slot) ?? 0) + 1 }

    /// ← → change the destination only when the option names one.
    private var choosesDestination: Bool { !isPlan && request.saveLabel.contains(.destination) }

    var body: some View {
        let style = appState.claudeStyle
        let shape = RoundedRectangle(cornerRadius: appState.sf(8))
        let holdsFocus = focus != nil

        VStack(alignment: .leading, spacing: 0) {
            content
            if !folded {
                if let reason = request.reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
                    Text(Self.oneLine(reason))
                        .font(.system(size: appState.sf(12.87)))
                        .foregroundStyle(style.foreground)
                        .claudeLineHeight(.systemFont(ofSize: appState.sf(12.87)))
                        .fixedSize(horizontal: false, vertical: true)
                }
                buttons
                    .padding(.top, appState.sf(8))
                Text("Esc to cancel")
                    .font(.system(size: appState.sf(11.05)))
                    .foregroundStyle(style.secondaryForeground)
                    .claudeLineHeight(.systemFont(ofSize: appState.sf(11.05)))
                    .padding(.top, appState.sf(8))
            }
        }
        // 8pt inside the 1pt border.
        .padding(appState.sf(8) + 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                shape.fill(style.menuBackground)
                shape.fill(style.inputBackground)
            }
        }
        .overlay(shape.strokeBorder(holdsFocus ? style.inputActiveBorder.opacity(0.65) : style.inputBorder, lineWidth: 1))
        .overlay(alignment: .topTrailing) { foldButton }
        .clipShape(shape)
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .card)
        .onKeyPress(phases: .down) { press in handleKey(press) }
        .padding(.bottom, appState.sf(6))
        .onAppear(perform: start)
        .onChange(of: request.id) { _, _ in start() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(prompt.title)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        let style = appState.claudeStyle
        let prompt = prompt
        VStack(alignment: .leading, spacing: 0) {
            if isPlan && !comments.isEmpty && !folded {
                planComments
            }
            title(prompt)
                .claudeLineHeight(.boldSystemFont(ofSize: appState.sf(14.3)))
                .onTapGesture { onReview?() }
                .help(onReview == nil ? "" : "Review the change side by side")
                .lineLimit(folded ? 1 : nil)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: !folded)
                .padding(.trailing, appState.sf(28))
                .padding(.vertical, folded ? appState.sf(4) : 0)
                .padding(.bottom, folded ? 0 : appState.sf(4))

            if !folded {
                ForEach(Array(prompt.inputs.enumerated()), id: \.offset) { index, line in
                    if index == 0 && prompt.editsCommand {
                        commandEditor
                    } else {
                        Text(line)
                            .font(style.mono(appState.sf(12.87)))
                            .foregroundStyle(style.foreground)
                            .claudeLineHeight(style.monoNSFont(appState.sf(12.87)))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, appState.sf(4))
                    }
                }
                if let note = prompt.note {
                    Text(note)
                        .font(.system(size: appState.sf(11.7)))
                        .foregroundStyle(style.foreground)
                        .claudeLineHeight(.systemFont(ofSize: appState.sf(11.7)))
                        .padding(.bottom, appState.sf(6))
                }
                ForEach(prompt.descriptions, id: \.self) { line in
                    Text(line)
                        .font(.system(size: appState.sf(12.87)))
                        .foregroundStyle(style.secondaryForeground)
                        .claudeLineHeight(.systemFont(ofSize: appState.sf(12.87)))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, appState.sf(6))
                }
                if prompt.showsDetails {
                    details
                }
            }
        }
        .foregroundStyle(style.foreground)
    }

    /// The bold question, with any path in the monospaced font.
    private func title(_ prompt: ClaudePermissionPrompt) -> Text {
        let style = appState.claudeStyle
        let size = appState.sf(14.3)
        var text = Text(prompt.lead).font(.system(size: size, weight: .bold))
        if let path = prompt.path {
            text = text + Text(" ") + Text(path).font(Font(style.monoNSFont(size, bold: true)))
        }
        return text + Text(prompt.tail).font(.system(size: size, weight: .bold))
    }

    /// Bash and PowerShell: the command can be changed before approving it.
    private var commandEditor: some View {
        let style = appState.claudeStyle
        let binding = Binding(
            get: { command ?? prompt.inputs.first ?? "" },
            set: { command = $0 }
        )
        return TextField("", text: binding, axis: .vertical)
            .textFieldStyle(.plain)
            .font(style.mono(appState.sf(12.87)))
            .foregroundStyle(style.foreground)
            .claudeLineHeight(style.monoNSFont(appState.sf(12.87)))
            .lineLimit(1...12)
            .focused($focus, equals: .command)
            // A 1pt border, transparent until hovered or focused.
            .padding(1)
            .overlay(
                Rectangle().strokeBorder(
                    focus == .command || commandHovered ? style.inputActiveBorder : .clear,
                    lineWidth: 1
                )
            )
            .onHover { commandHovered = $0 }
            .onKeyPress(.tab) {
                focus = .card
                return .handled
            }
            .onExitCommand { focus = .card }
            .padding(.bottom, appState.sf(4))
            .help("Edit the command before allowing it")
    }

    /// "Details ⌄" and the input as JSON, for tools with no wording of their own.
    private var details: some View {
        let style = appState.claudeStyle
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                detailsOpen.toggle()
            } label: {
                HStack(spacing: appState.sf(4)) {
                    Text("Details")
                    Image(systemName: "chevron.down")
                        .font(.system(size: appState.sf(8), weight: .semibold))
                        .rotationEffect(.degrees(detailsOpen ? 180 : 0))
                }
                .font(.system(size: appState.sf(12.87)))
                .foregroundStyle(style.secondaryForeground)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if detailsOpen {
                ScrollView {
                    Text(request.input.prettyJSON)
                        .font(style.mono(appState.sf(11.58)))
                        .foregroundStyle(style.secondaryForeground)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(appState.sf(8))
                }
                .frame(maxHeight: appState.sf(220))
                .fixedSize(horizontal: false, vertical: true)
                .background(style.toolBackground, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(style.inputBorder, lineWidth: 1))
                .padding(.top, appState.sf(8))
            }
        }
        .padding(.bottom, appState.sf(6))
    }

    /// Collapse / expand, at the top right.
    private var foldButton: some View {
        let style = appState.claudeStyle
        return Button {
            folded.toggle()
            if !folded { focus = .card }
        } label: {
            ClaudeIconView(icon: folded ? .chevronUp : .chevronDown, size: appState.sf(20))
                .padding(appState.sf(4))
                .foregroundStyle(hoveredFold ? style.foreground : style.secondaryForeground)
                .background(hoveredFold ? style.hoverBackground : .clear, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredFold = $0 }
        .help(folded ? "Expand" : "Collapse")
        .padding(.top, appState.sf(folded ? 8 : 4))
        .padding(.trailing, appState.sf(4))
    }

    @State private var hoveredFold = false

    // MARK: - Buttons

    private var buttons: some View {
        VStack(alignment: .leading, spacing: appState.sf(8)) {
            if slots.contains(.yes) {
                optionButton(.yes, number: number(of: .yes)) {
                    Text(!isPlan ? "Yes" : approvalMode == .auto ? "Yes, and use auto mode" : "Yes, and auto-accept")
                }
            }
            if slots.contains(.save) {
                optionButton(.save, number: number(of: .save)) {
                    if isPlan { Text("Yes, and manually approve edits") } else { saveLabel }
                }
            }
            optionButton(.no, number: number(of: .no)) {
                Text(!isPlan ? "No" : comments.isEmpty ? "No, keep planning" : "Send feedback and keep planning")
            }
            reasonField
        }
    }

    /// "Comments (2)" and each comment on the plan, quoted, with ×.
    private var planComments: some View {
        let style = appState.claudeStyle
        return VStack(alignment: .leading, spacing: 0) {
            Text("Comments (\(comments.count))")
                .font(.system(size: appState.sf(13), weight: .semibold))
                .padding(.bottom, appState.sf(4))
            ScrollView {
                VStack(alignment: .leading, spacing: appState.sf(6)) {
                    ForEach(comments) { comment in
                        HStack(alignment: .top, spacing: 0) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text("\"" + (comment.selectedText.count > 80 ? String(comment.selectedText.prefix(80)) + "…" : comment.selectedText) + "\"")
                                    .font(.system(size: appState.sf(11.7))).italic()
                                    .opacity(0.7)
                                Text(comment.comment)
                                    .font(.system(size: appState.sf(13)))
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Button("×") {
                                appState.claudePlanComments[request.id]?.removeAll { $0.id == comment.id }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: appState.sf(13)))
                            .foregroundStyle(style.secondaryForeground)
                            .padding(.horizontal, appState.sf(4))
                            .help("Remove comment")
                        }
                        .padding(.leading, appState.sf(8))
                        .overlay(alignment: .leading) {
                            Rectangle().fill(style.secondaryForeground).frame(width: 2)
                        }
                    }
                }
                .padding(.trailing, 2)
                .padding(.top, 2)
            }
            .frame(maxHeight: appState.sf(160))
            .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(style.foreground)
        .padding(.bottom, appState.sf(8))
    }

    /// One numbered answer. The keyboard's choice is drawn as the primary
    /// button: blue, white and bold.
    private func optionButton(_ slot: Slot, number: Int, @ViewBuilder label: @escaping () -> some View) -> some View {
        ClaudePromptOptionButton(
            number: number,
            isPrimary: slots.firstIndex(of: slot) == focusedIndex && focus != .reason,
            ready: ready,
            action: { activate(slot) },
            label: label
        )
    }

    /// "Yes, allow npm test for this project (just you)" — the destination
    /// is a dotted link; clicking it changes where the rule is saved.
    @ViewBuilder
    private var saveLabel: some View {
        let parts = request.saveLabel
        if let split = parts.firstIndex(of: .destination) {
            let before = Self.text(parts[..<split])
            let after = Self.text(parts[(split + 1)...])
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    Text(before)
                    destinationLink
                    Text(after)
                }
                Text(before + destination.label + after)
            }
        } else {
            Text(Self.text(parts[...]))
        }
    }

    private var destinationLink: some View {
        Text(destination.label)
            .underline(pattern: .dot)
            .onHover { inside in
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
            .onTapGesture { cycleDestination(1) }
            .help(destination.hint)
    }

    /// "Tell Claude what to do instead" — typing here and pressing ↩ says No
    /// with that message.
    private var reasonField: some View {
        let style = appState.claudeStyle
        let index = slots.firstIndex(of: .reason) ?? 3
        let active = focus == .reason || (ready && focusedIndex == index && focus == .card)
        return TextField("", text: $reasonText,
                         prompt: Text("Tell Claude what to do instead").foregroundStyle(style.placeholder),
                         axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: appState.sf(13)))
            .foregroundStyle(style.foreground)
            .lineLimit(1...6)
            .focused($focus, equals: .reason)
            // The extension's 6/8 padding inside a 1pt border of its own.
            .padding(.vertical, appState.sf(6) + 1)
            .padding(.horizontal, appState.sf(8) + 1)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(style.transparentInnerBorder, lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(active ? style.inputActiveBorder : .clear, lineWidth: 1))
            .onKeyPress(phases: .down) { press in
                switch press.key {
                case .return where !press.modifiers.contains(.shift):
                    if ready { deny(saying: reasonText) }
                    return .handled
                case .upArrow where !reasonText.contains("\n"):
                    move(-1)
                    return .handled
                case .downArrow where !reasonText.contains("\n"):
                    move(1)
                    return .handled
                default:
                    return .ignored
                }
            }
            .onExitCommand { if ready { deny(saying: nil) } }
            .onChange(of: focus) { _, field in
                if field == .reason { focusedIndex = index }
            }
    }

    // MARK: - Keys

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        guard focus == .card else { return .ignored }
        guard !folded else { return .ignored }
        if press.modifiers.contains(.command) || press.modifiers.contains(.control) { return .ignored }
        guard ready else { return .handled }

        switch press.key {
        case .escape:
            deny(saying: nil)
        case .return:
            activate(slots[min(focusedIndex, slots.count - 1)])
        case .upArrow:
            move(-1)
        case .downArrow:
            move(1)
        case .leftArrow where slots[safe: focusedIndex] == .save && choosesDestination:
            cycleDestination(-1)
        case .rightArrow where slots[safe: focusedIndex] == .save && choosesDestination:
            cycleDestination(1)
        default:
            // 1… answer in order; the last digit, and 4, go to the text.
            var digits: [String: Slot] = ["4": .reason]
            for (index, slot) in slots.enumerated() { digits[String(index + 1)] = slot }
            guard let slot = digits[press.characters] else { return .ignored }
            activate(slot)
        }
        return .handled
    }

    private func move(_ step: Int) {
        let count = slots.count
        focusedIndex = ((focusedIndex + step) % count + count) % count
        focus = slots[focusedIndex] == .reason ? .reason : .card
    }

    // MARK: - Answers

    private func activate(_ slot: Slot) {
        guard ready else { return }
        switch slot {
        case .yes:    allow(saving: false)
        case .save:   allow(saving: true)
        case .no:     deny(saying: reasonText)
        case .reason:
            focusedIndex = slots.firstIndex(of: .reason) ?? 0
            focus = .reason
        }
    }

    private func allow(saving: Bool) {
        if isPlan {
            onPlan?(.approve(saving ? .normal : approvalMode, comments: comments))
            return
        }
        let edited = command.flatMap { text -> JSONValue? in
            guard text != prompt.inputs.first, var object = request.input.objectValue else { return nil }
            object["command"] = .string(text)
            return .object(object)
        }
        let saved = saving ? request.savedSuggestions(destination: destination) : []
        switch (edited, saved.isEmpty) {
        case (let input?, true):  onDecision(.allowEdited(input: input))
        case (let input?, false): onDecision(.allowEditedAlways(input: input, suggestions: saved))
        case (nil, true):         onDecision(.allowOnce)
        case (nil, false):        onDecision(.allowAlways(suggestions: saved))
        }
    }

    private func deny(saying text: String?) {
        if isPlan {
            onPlan?(.keepPlanning(feedback: text ?? "", comments: comments))
            return
        }
        onDecision(.denied(saying: text))
    }

    private func cycleDestination(_ step: Int) {
        destination = destination.stepped(step)
        UserDefaults.standard.set(destination.rawValue, forKey: ClaudePermissionDestination.storageKey)
        NSAccessibility.post(
            element: NSApp.mainWindow as Any,
            notification: .announcementRequested,
            userInfo: [.announcement: destination.label, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }

    // MARK: - Setup

    private func start() {
        ready = false
        focusedIndex = 0
        reasonText = ""
        command = nil
        folded = false
        destination = .initial(
            stored: UserDefaults.standard.string(forKey: ClaudePermissionDestination.storageKey),
            suggestions: request.suggestions
        )
        // Take the keyboard only when nothing else holds it — the composer
        // this card replaced, typically — never from the editor.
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

    // MARK: - Helpers

    private static func text(_ parts: ArraySlice<ClaudeSaveLabelPart>) -> String {
        parts.map { part in
            switch part {
            case .text(let text):            return text
            case .grant(let label, _):       return oneLine(label)
            case .destination:               return ""
            }
        }.joined()
    }

    /// Line breaks shown as ⏎, as the extension does in these labels.
    static func oneLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "⏎")
            .components(separatedBy: .newlines).joined(separator: "⏎")
    }
}

// MARK: - ClaudePromptOptionButton

/// A numbered answer on a prompt card ("1 Yes"): a hairline box, or, when
/// it is the keyboard's choice, the blue primary button. Dimmed and inert
/// until the card is ready.
struct ClaudePromptOptionButton<Label: View>: View {
    @Environment(AppState.self) private var appState

    let number: Int
    let isPrimary: Bool
    let ready: Bool
    var enabled = true
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var hovered = false

    var body: some View {
        let style = appState.claudeStyle
        let active = ready && enabled
        let primary = isPrimary && active
        let shape = RoundedRectangle(cornerRadius: 4)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("\(number)")
                .opacity(0.6)
                .padding(.trailing, appState.sf(4))
            Text(" ")
            label()
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: appState.sf(13), weight: primary ? .bold : .medium))
        .foregroundStyle(primary ? style.buttonForeground : style.foreground)
        .padding(.vertical, appState.sf(6))
        .padding(.horizontal, appState.sf(8))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(primary ? style.buttonBackground : .clear, in: shape)
        .overlay(shape.strokeBorder(primary ? .clear : style.transparentInnerBorder, lineWidth: 1))
        .brightness(hovered && active ? 0.04 : 0)
        .opacity(active ? 1 : 0.5)
        .contentShape(shape)
        .onHover { hovered = $0 }
        .onTapGesture { if active { action() } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if active { action() } }
    }
}

// MARK: - Line height

extension View {
    /// CSS `line-height: 1.5` for text in `font`: the extra space goes
    /// between lines and, halved, above the first and below the last.
    func claudeLineHeight(_ font: NSFont, multiple: CGFloat = 1.5) -> some View {
        let natural = NSLayoutManager().defaultLineHeight(for: font)
        let extra = max(font.pointSize * multiple - natural, 0)
        return lineSpacing(extra).padding(.vertical, extra / 2)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
