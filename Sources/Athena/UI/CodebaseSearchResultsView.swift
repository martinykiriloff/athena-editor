// CodebaseSearchResultsView.swift
// Athena — Search panel results when searching by meaning: the best
// chunks of code, each with its file, lines and a preview.
// Swift 6, strict concurrency.

import SwiftUI

struct CodebaseSearchResultsView: View {
    @Environment(AppState.self) private var appState
    /// Lines of each chunk the preview shows.
    static let previewLines = 8

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: appState.sf(6)) {
                ForEach(appState.codebaseSearchHits) { hit in
                    Button {
                        Task {
                            await appState.navigateTo(DefinitionLocation(
                                fileURL: hit.fileURL, line: hit.startLine, character: 1))
                        }
                    } label: {
                        row(hit)
                    }
                    .buttonStyle(.plain)
                    .help("Open \(hit.relativePath) at line \(hit.startLine)")
                    .contextMenu {
                        Button("Ask Claude About This") {
                            appState.addClaudeContext(ClaudeContextRef(
                                url: hit.fileURL, lineRange: hit.startLine...hit.endLine, kind: .selection))
                            appState.showClaudePanel = true
                            appState.claudeFocusRequest += 1
                        }
                        Button("Copy Path") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("\(hit.relativePath):\(hit.startLine)", forType: .string)
                        }
                    }
                    .accessibilityLabel("\(hit.relativePath), lines \(hit.startLine) to \(hit.endLine)")
                }
            }
            .padding(appState.sf(6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ hit: CodebaseHit) -> some View {
        VStack(alignment: .leading, spacing: appState.sf(3)) {
            HStack(spacing: appState.sf(4)) {
                Image(systemName: "doc.text")
                    .font(.system(size: appState.sf(10)))
                    .foregroundStyle(.secondary)
                Text(hit.fileURL.lastPathComponent)
                    .font(.system(size: appState.sf(12), weight: .medium))
                    .lineLimit(1)
                Text(folder(of: hit))
                    .font(.system(size: appState.sf(10)))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 0)
                Text("\(hit.startLine)–\(hit.endLine)")
                    .font(.system(size: appState.sf(10)).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(preview(hit))
                .font(.system(size: appState.sf(10.5), design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(Self.previewLines)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(appState.sf(5))
                .background(Color(nsColor: .textBackgroundColor).opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .contentShape(Rectangle())
        .padding(.vertical, appState.sf(2))
    }

    private func folder(of hit: CodebaseHit) -> String {
        let parent = (hit.relativePath as NSString).deletingLastPathComponent
        return parent.isEmpty ? "" : parent
    }

    /// The first lines of the chunk, with their common indentation removed.
    private func preview(_ hit: CodebaseHit) -> String {
        let lines = hit.code.components(separatedBy: "\n").prefix(Self.previewLines)
        let indent = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
        return lines.map { String($0.dropFirst(min(indent, $0.count))) }.joined(separator: "\n")
    }
}
