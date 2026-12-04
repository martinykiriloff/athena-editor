// ClaudeLogView.swift
// Athena — "Claude: Show Logs": the Claude processes' log, refreshed while open.
// Swift 6, strict concurrency.

@preconcurrency import AppKit
import SwiftUI

struct ClaudeLogView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ClaudeLog.shared.text

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Claude Code Logs").font(.headline)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                Button("Clear") {
                    ClaudeLog.shared.clear()
                    text = ""
                }
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    Text(text.isEmpty ? "Nothing logged yet." : text)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(text.isEmpty ? .secondary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                    Color.clear.frame(height: 1).id("end")
                }
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 4))
                .onAppear { proxy.scrollTo("end") }
                .onChange(of: text) { _, _ in proxy.scrollTo("end") }
            }
        }
        .padding(16)
        .frame(width: 760, height: 520)
        .task {
            // The log is written from other threads; poll while open.
            let clock = ContinuousClock()
            while !Task.isCancelled {
                try? await clock.sleep(until: clock.now + .seconds(1))
                let latest = ClaudeLog.shared.text
                if latest != text { text = latest }
            }
        }
    }
}
