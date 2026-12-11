import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Words for the shelf card. Pure, for tests.
enum ShelfWidgetLogic {
    /// How many thumbnails sit in the overlapped stack.
    static let stackSize = 3

    /// "item" or "items" under the count.
    static func noun(count: Int) -> String { count == 1 ? "item" : "items" }

    /// The items whose thumbnails are drawn: the newest few, in shelf order.
    static func stack(_ items: [ShelfItem]) -> [ShelfItem] { Array(items.prefix(stackSize)) }
}

/// The Home card for the shelf: how many things it holds and the newest three,
/// and a drop target that keeps whatever is dropped on it.
enum ShelfWidget {
    static let id = "home.shelf"

    @MainActor
    static func make(store: ShelfStore, center: IslandCenter) -> IslandWidget {
        IslandWidget(
            id: id, title: "Shelf", symbol: "tray.full.fill", order: 40,
            shownByDefault: false, tabID: IslandTabID.shelf
        ) {
            ShelfWidgetView(store: store, center: center)
        }
    }
}

private struct ShelfWidgetView: View {
    let store: ShelfStore
    let center: IslandCenter
    @State private var isTargeted = false

    private static let dropTypes: [UTType] = [.fileURL, .url, .plainText, .image, .data]
    private let tint = IslandStyle.blue

    var body: some View {
        Group {
            if store.items.isEmpty {
                WidgetQuietState(symbol: "tray.and.arrow.down.fill", title: "Drop files", detail: "to keep them here")
            } else {
                filled
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opensTab(IslandTabID.shelf, in: center)
        .background {
            // Reaches the card's edges (Home pads the content by 12pt).
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(tint.opacity(isTargeted ? 0.28 : 0))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(tint.opacity(isTargeted ? 0.9 : 0), style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                }
                .padding(-12)
        }
        .onDrop(of: Self.dropTypes, isTargeted: $isTargeted) { providers in
            ShelfIngest.accept(providers, into: store)
        }
        .animation(.easeOut(duration: 0.15), value: isTargeted)
        .onAppear { store.prune() }
    }

    private var filled: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(store.items.count)")
                .font(IslandStyle.figure)
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(ShelfWidgetLogic.noun(count: store.items.count))
                .font(IslandStyle.caption)
                .foregroundStyle(tint)
            Spacer(minLength: 6)
            thumbnails
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.snappy(duration: 0.25), value: store.items.count)
    }

    private var thumbnails: some View {
        HStack(spacing: -14) {
            ForEach(Array(ShelfWidgetLogic.stack(store.items).enumerated()), id: \.element.id) { index, item in
                ShelfWidgetThumbnail(url: store.url(for: item))
                    .zIndex(Double(ShelfWidgetLogic.stackSize - index))
            }
        }
    }
}

/// A small QuickLook thumbnail with a dark rim so overlapped ones stay apart.
private struct ShelfWidgetThumbnail: View {
    let url: URL?
    @State private var image: NSImage?

    private static let side: CGFloat = 38

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit().padding(4)
            } else {
                Image(systemName: "questionmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(width: Self.side, height: Self.side)
        .background(shape.fill(Color(white: 0.22)))
        .clipShape(shape)
        .overlay(shape.strokeBorder(.black.opacity(0.6), lineWidth: 2))
        .task(id: url) {
            image = nil
            guard let url else { return }
            let request = QLThumbnailGenerator.Request(
                fileAt: url, size: CGSize(width: Self.side, height: Self.side),
                scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail
            )
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}
