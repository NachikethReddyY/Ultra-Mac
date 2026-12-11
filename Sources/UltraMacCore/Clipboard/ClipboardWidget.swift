import AppKit
import SwiftUI

/// Which copy the Home card shows. Pure, for tests.
enum ClipboardWidgetLogic {
    /// The most recently copied or used item. The tab lists pinned items first,
    /// so the first row is not always the newest.
    static func latest(_ items: [ClipboardItem]) -> ClipboardItem? {
        items.max { ($0.lastUsedAt, $0.id.uuidString) < ($1.lastUsedAt, $1.id.uuidString) }
    }

    /// The text the card shows for a text, rich text or file item, cut short
    /// so a huge copy does not lay out thousands of characters.
    static func previewText(for item: ClipboardItem) -> String? {
        switch item.payload {
        case .text(let text), .richText(_, let text):
            return ClipboardFormat.preview(text.trimmingCharacters(in: .whitespacesAndNewlines), limit: 160).text
        case .files(let urls):
            return urls.map(\.lastPathComponent).joined(separator: "\n")
        case .image:
            return nil
        }
    }
}

/// The Home card for the latest copy. Click it to put it back on the pasteboard;
/// nothing is ever pasted.
enum ClipboardWidget {
    static let id = "home.clipboard"

    @MainActor
    static func make(model: ClipboardIslandModel) -> IslandWidget {
        IslandWidget(
            id: id, title: "Clipboard", symbol: "doc.on.clipboard", order: 50,
            shownByDefault: false, tabID: IslandTabID.clipboard
        ) {
            ClipboardWidgetView(model: model)
        }
    }
}

private struct ClipboardWidgetView: View {
    let model: ClipboardIslandModel
    @State private var thumbnail: NSImage?
    @State private var hovering = false

    private let tint = IslandStyle.purple
    private static let thumbnailPixels = 240

    var body: some View {
        Group {
            if let item = ClipboardWidgetLogic.latest(model.items) {
                Button { model.choose(item) } label: { card(item) }
                    .buttonStyle(.plain)
                    .help("Copy again")
                    .accessibilityLabel("Copy \(ClipboardFormat.title(for: item))")
            } else {
                WidgetQuietState(symbol: "doc.on.clipboard", title: "Nothing copied", detail: "Copies show up here")
            }
        }
        // New copies appear while Home is open; stops when it closes.
        .task {
            while !Task.isCancelled {
                model.reload()
                try? await Task.sleep(for: .milliseconds(1500))
            }
        }
        .onHover { hovering = $0 }
    }

    private func card(_ item: ClipboardItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: hovering ? "doc.on.doc.fill" : "doc.on.clipboard")
                    .font(.system(size: 11, weight: .bold))
                Text(hovering ? "Copy again" : "Clipboard")
                    .font(IslandStyle.title)
            }
            .foregroundStyle(tint)
            content(item)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            Text(ClipboardFormat.subtitle(for: item))
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(IslandStyle.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func content(_ item: ClipboardItem) -> some View {
        if case .image(let fileName, _, _) = item.payload {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            Group {
                if let image = thumbnail ?? ClipboardImages.cachedThumbnail(fileName: fileName, maxPixels: Self.thumbnailPixels) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").font(.system(size: 20)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(.white.opacity(0.1)))
            .clipShape(shape)
            .task(id: fileName) {
                thumbnail = nil
                thumbnail = await ClipboardImages.thumbnail(fileName: fileName, in: model.imageStore, maxPixels: Self.thumbnailPixels)
            }
        } else if let text = ClipboardWidgetLogic.previewText(for: item) {
            Text(text)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
        }
    }
}
