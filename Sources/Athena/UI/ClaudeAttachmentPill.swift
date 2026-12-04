// ClaudeAttachmentPill.swift
// Athena — an attached file as the extension shows it: images with a
// thumbnail and their size, click for a large preview; other files open.
// Swift 6, strict concurrency.

@preconcurrency import AppKit
import ImageIO
import SwiftUI

struct ClaudeAttachmentPill: View {
    @Environment(AppState.self) private var appState

    let attachment: ClaudeAttachment
    /// Composer pills can be removed; sent ones can't.
    var onRemove: (() -> Void)? = nil

    @State private var thumbnail: NSImage?
    @State private var pixelSize: String?
    @State private var previewOpen = false

    var body: some View {
        HStack(spacing: appState.sf(4)) {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: appState.sf(14), height: appState.sf(14))
                    .clipShape(RoundedRectangle(cornerRadius: appState.sf(2)))
            } else {
                Image(systemName: attachment.iconName)
                    .font(.system(size: appState.sf(9)))
            }
            Text(attachment.fileName)
                .font(.system(size: appState.sf(10)))
                .lineLimit(1)
                .help(attachment.fileName)
            if let pixelSize {
                Text(pixelSize)
                    .font(.system(size: appState.sf(9)).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: appState.sf(7), weight: .bold))
                }
                .buttonStyle(.plain)
                .help("Remove attachment")
                .accessibilityLabel("Remove attachment")
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, appState.sf(6))
        .padding(.vertical, appState.sf(3))
        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: appState.sf(4)))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .task(id: attachment.url) { await loadThumbnail() }
        .sheet(isPresented: $previewOpen) {
            ClaudeImagePreview(url: attachment.url, title: attachment.fileName)
        }
    }

    private func open() {
        if attachment.isImage, thumbnail != nil {
            previewOpen = true
        } else {
            Task { await appState.openFile(attachment.url) }
        }
    }

    /// Reads the file off the main thread; the image is made here.
    private func loadThumbnail() async {
        guard attachment.isImage else { return }
        let url = attachment.url
        let loaded = await Task.detached(priority: .utility) { () -> (Data, Int, Int)? in
            guard let data = try? Data(contentsOf: url),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int
            else { return nil }
            return (data, width, height)
        }.value
        guard let (data, width, height) = loaded else { return }
        thumbnail = NSImage(data: data)
        pixelSize = Self.sizeText(width: width, height: height)
    }

    /// "1280×720", as the extension labels an image.
    static func sizeText(width: Int, height: Int) -> String { "\(width)×\(height)" }
}

// MARK: - Preview

struct ClaudeImagePreview: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let title: String

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(title).font(.headline).lineLimit(1)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .help("Close preview (Esc)")
                    .accessibilityLabel("Close preview")
            }
            if let image = NSImage(contentsOf: url) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 900, maxHeight: 680)
            } else {
                Text("The image can't be shown.").foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(minWidth: 320, minHeight: 200)
    }
}
