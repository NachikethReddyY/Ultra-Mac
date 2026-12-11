import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// The Shelf tab: a drop zone when empty, otherwise a row of tiles and a few buttons.
struct ShelfView: View {
    let actions: ShelfActions
    private var store: ShelfStore { actions.store }

    @State private var isDropTargeted = false
    @State private var selection: Set<ShelfItem.ID> = []

    private static let dropTypes: [UTType] = [.fileURL, .url, .plainText, .image, .data]

    var body: some View {
        Group {
            if store.items.isEmpty {
                emptyState
            } else {
                VStack(spacing: 6) {
                    toolbar
                    tiles
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDrop(of: Self.dropTypes, isTargeted: $isDropTargeted) { providers in
            ShelfIngest.accept(providers, into: store)
        }
        .onAppear { store.prune() }
        .onChange(of: store.items) { _, items in
            selection.formIntersection(items.map(\.id))
        }
    }

    // MARK: Empty

    private var emptyState: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            .foregroundStyle(.white.opacity(isDropTargeted ? 0.85 : 0.3))
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.white.opacity(isDropTargeted ? 0.12 : 0))
            )
            .overlay {
                VStack(spacing: 6) {
                    Image(systemName: isDropTargeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
                        .font(.system(size: 22, weight: .regular))
                    Text("Drop files here")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.white.opacity(isDropTargeted ? 1 : 0.65))
            }
            .padding(.vertical, 2)
            .animation(.easeOut(duration: 0.15), value: isDropTargeted)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Shelf is empty. Drop files here.")
    }

    // MARK: Toolbar

    /// The buttons act on the selection, or on everything when nothing is selected.
    private var targets: Set<ShelfItem.ID> {
        selection.isEmpty ? Set(store.items.map(\.id)) : selection
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            Text(summary)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
            if let status = actions.status {
                Text(status)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .transition(.opacity)
            }
            Spacer(minLength: 8)
            toolButton("Reveal in Finder", symbol: "folder") { actions.reveal(targets) }
            toolButton("AirDrop", symbol: "airplayaudio") { actions.airDrop(targets) }
            ShareLink(items: store.urls(for: targets)) {
                toolLabel("square.and.arrow.up")
            }
            .buttonStyle(.plain)
            .help("Share…")
            toolButton("Compress to Zip", symbol: "doc.zipper") { actions.zip(targets) }
                .disabled(actions.isBusy)
            if actions.canShrink(targets) {
                toolButton("Shrink with Optimiser", symbol: "arrow.down.right.and.arrow.up.left") { actions.shrink(targets) }
                    .disabled(actions.isBusy)
            }
            toolButton(selection.isEmpty ? "Clear All" : "Remove Selected", symbol: selection.isEmpty ? "trash" : "xmark.bin") {
                if selection.isEmpty { actions.clearAll() } else { actions.remove(selection) }
            }
        }
        .frame(height: 24)
        .animation(.easeOut(duration: 0.15), value: actions.status)
    }

    private var summary: String {
        let count = store.items.count
        let noun = count == 1 ? "item" : "items"
        return selection.isEmpty ? "\(count) \(noun)" : "\(selection.count) of \(count) selected"
    }

    private func toolButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { toolLabel(symbol) }
            .buttonStyle(.plain)
            .help(title)
            .accessibilityLabel(title)
    }

    private func toolLabel(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: 26, height: 22)
            .background(Capsule().fill(.white.opacity(0.1)))
            .contentShape(Capsule())
    }

    // MARK: Tiles

    private var tiles: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 8) {
                ForEach(store.items) { item in
                    ShelfTile(
                        item: item,
                        url: store.url(for: item),
                        isSelected: selection.contains(item.id)
                    )
                    .onTapGesture(count: 2) { actions.open([item.id]) }
                    .onTapGesture { click(item) }
                    .onDrag { dragProvider(for: item) }
                    .contextMenu { menu(for: item) }
                }
            }
            .padding(.horizontal, 2)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .allowsHitTesting(false)
            }
        }
    }

    private func click(_ item: ShelfItem) {
        if NSEvent.modifierFlags.contains(.command) {
            if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
        } else {
            selection = selection == [item.id] ? [] : [item.id]
        }
    }

    /// Dragging a tile out hands over the file itself, so Finder, Mail and others receive the real thing.
    private func dragProvider(for item: ShelfItem) -> NSItemProvider {
        guard let url = store.url(for: item) else { return NSItemProvider() }
        return NSItemProvider(contentsOf: url) ?? NSItemProvider(object: url as NSURL)
    }

    /// Right-clicking a tile outside the selection acts on that tile alone.
    private func menuTargets(for item: ShelfItem) -> Set<ShelfItem.ID> {
        selection.contains(item.id) ? selection : [item.id]
    }

    @ViewBuilder
    private func menu(for item: ShelfItem) -> some View {
        let ids = menuTargets(for: item)
        Button("Open") { actions.open(ids) }
        Button("Reveal in Finder") { actions.reveal(ids) }
        Divider()
        Button("AirDrop") { actions.airDrop(ids) }
        ShareLink(items: store.urls(for: ids)) { Text("Share…") }
        Button("Compress to Zip") { actions.zip(ids) }
            .disabled(actions.isBusy)
        if actions.canShrink(ids) {
            Button("Shrink with Optimiser") { actions.shrink(ids) }
                .disabled(actions.isBusy)
        }
        Divider()
        Button("Remove") { actions.remove(ids) }
        Button("Clear All") { actions.clearAll() }
    }
}

/// One item: a thumbnail over a middle-truncated name.
private struct ShelfTile: View {
    let item: ShelfItem
    let url: URL?
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 4) {
            ShelfThumbnail(url: url)
                .frame(width: 56, height: 56)
            Text(item.name)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 76)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.white.opacity(isSelected ? 0.2 : 0.06))
        )
        .overlay {
            if url == nil {
                // The file vanished since the last check; the next pass removes the tile.
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.5))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A QuickLook thumbnail, with the file's icon showing until it arrives.
private struct ShelfThumbnail: View {
    let url: URL?
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit()
            } else {
                Image(systemName: "questionmark.square.dashed").resizable().scaledToFit().foregroundStyle(.secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .task(id: url) {
            image = nil
            guard let url else { return }
            image = await Self.thumbnail(for: url)
        }
    }

    private static func thumbnail(for url: URL) async -> NSImage? {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: 56, height: 56), scale: scale,
            representationTypes: .thumbnail
        )
        let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        return representation?.nsImage
    }
}
