// InlineEditBar.swift
// Athena — the ⌘K bar above the editor: the instruction, Claude working,
// then the proposed change as a diff with Accept / Reject and a follow-up.
// Swift 6, strict concurrency.

import SwiftUI

struct InlineEditBar: View {
    let session: InlineEditSession
    @Environment(AppState.self) private var appState
    @State private var instruction = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: appState.sf(6)) {
            inputRow
            if case .failed(let message) = session.phase {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: appState.sf(11)))
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
            if let proposal = session.proposal {
                preview(proposal)
            }
        }
        .padding(.horizontal, appState.sf(10))
        .padding(.vertical, appState.sf(7))
        .background(Color.accentColor.opacity(0.08))
        .overlay(alignment: .bottom) { Divider() }
        .onAppear { fieldFocused = true }
        .onChange(of: appState.inlineEditFocusRequest) { fieldFocused = true }
        .onChange(of: session.id) { instruction = "" }
    }

    // MARK: - Input

    private var inputRow: some View {
        HStack(spacing: appState.sf(8)) {
            Image(systemName: "sparkles")
                .foregroundStyle(Color.accentColor)
            TextField(placeholder, text: $instruction)
                .textFieldStyle(.plain)
                .font(.system(size: appState.sf(12)))
                .focused($fieldFocused)
                .disabled(session.isWorking)
                .onSubmit(submit)
                .onExitCommand { appState.rejectInlineEdit() }
                .accessibilityLabel("Instruction for Claude")
            if session.isWorking {
                ProgressView().controlSize(.small)
                Button("Stop") { appState.stopInlineEdit() }
                    .controlSize(.small)
            } else if session.phase == .ready {
                Button("Reject") { appState.rejectInlineEdit() }
                    .controlSize(.small)
                    .help("Close without changing the code (Esc)")
                Button("Accept") { appState.acceptInlineEdit() }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .help("Put the change into the file (Return with an empty field)")
            } else {
                Button("Cancel") { appState.rejectInlineEdit() }
                    .controlSize(.small)
                    .help("Close (Esc)")
            }
        }
    }

    private var placeholder: String {
        if session.isWorking { return "Claude is editing…" }
        if session.proposal != nil { return "Ask for a change to this, or press Return to accept" }
        return session.target.isInsertion
            ? "Tell Claude what to write here"
            : "Tell Claude how to change the selected code"
    }

    private func submit() {
        let text = instruction
        instruction = ""
        appState.submitInlineEdit(text)
    }

    // MARK: - Preview

    private func preview(_ proposal: String) -> some View {
        let lines = LineDiff.lines(from: session.target.selectedText, to: proposal)
        let counts = LineDiff.summary(lines)
        return VStack(alignment: .leading, spacing: appState.sf(3)) {
            Text("+\(counts.added)  −\(counts.removed)")
                .font(.system(size: appState.sf(10), weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        row(line)
                    }
                }
                .textSelection(.enabled)
            }
            .frame(maxHeight: appState.sf(240))
            .fixedSize(horizontal: false, vertical: true)
            .background(Color(nsColor: .textBackgroundColor).opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
    }

    private func row(_ line: LineDiff.Line) -> some View {
        let (sign, text, color): (String, String, Color?) = switch line {
        case .same(let t): (" ", t, nil)
        case .removed(let t): ("−", t, .red)
        case .added(let t): ("+", t, .green)
        }
        return Text(sign + " " + (text.isEmpty ? " " : text))
            .font(.system(size: appState.sf(11), design: .monospaced))
            .foregroundStyle(color ?? Color.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, appState.sf(4))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((color ?? .clear).opacity(0.12))
    }
}
