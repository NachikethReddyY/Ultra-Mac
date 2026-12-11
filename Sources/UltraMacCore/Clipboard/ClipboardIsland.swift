import AppKit
import Observation
import SwiftUI

/// The latest clipboard items for the island's Clipboard tab, and what a click does.
@MainActor
@Observable
final class ClipboardIslandModel {
    /// How many items the tab lists.
    static let itemLimit = 12

    private(set) var items: [ClipboardItem] = []
    let imageStore: ClipboardImageStore

    @ObservationIgnored private let store: ClipboardStore
    @ObservationIgnored private let paster: ClipboardPaster
    @ObservationIgnored private let center: IslandCenter

    init(store: ClipboardStore, paster: ClipboardPaster, center: IslandCenter = .shared) {
        self.store = store
        self.paster = paster
        self.center = center
        imageStore = store.images
        reload()
    }

    func reload() {
        let latest = (try? store.items(limit: Self.itemLimit)) ?? []
        if latest != items { items = latest }
    }

    /// Puts the item back on the pasteboard and closes the island. Never presses Command-V:
    /// the island is not in front of an app, so the user pastes where they want it.
    func choose(_ item: ClipboardItem) {
        paster.write(item)
        center.close()
    }

    /// The island tab, in the order the island lists its pages.
    static func tab(model: ClipboardIslandModel) -> IslandTab {
        IslandTab(id: IslandTabID.clipboard, title: "Clipboard", symbol: "doc.on.clipboard", order: 4) {
            ClipboardIslandView(model: model)
        }
    }
}

/// A row of cards, newest first. Click one to copy it back.
private struct ClipboardIslandView: View {
    let model: ClipboardIslandModel

    var body: some View {
        Group {
            if model.items.isEmpty {
                Text("Nothing copied yet")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.items) { item in
                            ClipboardIslandCard(item: item, imageStore: model.imageStore) { model.choose(item) }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // New copies appear while the tab is open.
        .task {
            while !Task.isCancelled {
                model.reload()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct ClipboardIslandCard: View {
    let item: ClipboardItem
    let imageStore: ClipboardImageStore
    let action: () -> Void

    @State private var thumbnail: NSImage?
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
                Text(ClipboardFormat.subtitle(for: item))
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
            .padding(8)
            .frame(width: 112, height: 118)
            .background(.white.opacity(hovering ? 0.18 : 0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Copy")
        .accessibilityLabel("Copy \(ClipboardFormat.title(for: item))")
    }

    @ViewBuilder
    private var content: some View {
        switch item.payload {
        case .image(let fileName, _, _):
            Group {
                if let image = thumbnail ?? ClipboardImages.cachedThumbnail(fileName: fileName, maxPixels: Self.thumbnailPixels) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    Image(systemName: "photo").font(.system(size: 22)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .task(id: fileName) {
                thumbnail = await ClipboardImages.thumbnail(fileName: fileName, in: imageStore, maxPixels: Self.thumbnailPixels)
            }
        case .files(let urls):
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: "doc.fill").font(.system(size: 18)).foregroundStyle(.white.opacity(0.6))
                Text(urls.map(\.lastPathComponent).joined(separator: "\n"))
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .lineLimit(3)
            }
        case .text(let text), .richText(_, let text):
            Text(ClipboardFormat.preview(text, limit: 160).text)
                .font(.system(size: 11, design: ClipboardFormat.looksLikeCode(text) ? .monospaced : .default))
                .foregroundStyle(.white)
                .lineLimit(5)
        }
    }

    private static let thumbnailPixels = 240
}
