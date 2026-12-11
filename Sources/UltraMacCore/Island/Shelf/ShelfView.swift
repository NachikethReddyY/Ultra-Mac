import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// The Shelf tab. "Shelf" and a count sit left of the camera, the AirDrop, zip
/// and clear buttons right of it; the body is a row of large file tiles, or a
/// big drop zone while the shelf is empty.
struct ShelfView: View {
    let actions: ShelfActions
    private var store: ShelfStore { actions.store }

    @State private var isDropTargeted = false
    @State private var selection: Set<ShelfItem.ID> = []

    private static let dropTypes: [UTType] = [.fileURL, .url, .plainText, .image, .data]

    var body: some View {
        IslandPage {
            leading
        } trailing: {
            trailing
        } content: {
            Group {
                if store.items.isEmpty {
                    emptyState
                } else {
                    tiles
                }
            }
            .overlay(alignment: .bottom) { statusPill }
        }
        .onDrop(of: Self.dropTypes, isTargeted: $isDropTargeted) { providers in
            ShelfIngest.accept(providers, into: store)
        }
        .animation(.snappy(duration: 0.25), value: store.items.isEmpty)
        .animation(.easeOut(duration: 0.15), value: isDropTargeted)
        .onAppear { store.prune() }
        .onChange(of: store.items) { _, items in
            selection.formIntersection(items.map(\.id))
        }
    }

    // MARK: Header

    private var leading: some View {
        HStack(spacing: 8) {
            Text("Shelf").font(IslandStyle.title)
            if !store.items.isEmpty { countCapsule }
        }
    }

    private var countCapsule: some View {
        let count = store.items.count
        let selected = !selection.isEmpty
        return Text(selected ? "\(selection.count) of \(count)" : "\(count)")
            .font(IslandStyle.caption.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(selected ? IslandStyle.blue : .white.opacity(0.75))
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(Capsule().fill(selected ? IslandStyle.blue.opacity(0.26) : IslandStyle.fill))
            .contentTransition(.numericText())
            .accessibilityLabel(selected ? "\(selection.count) of \(count) selected" : "\(count) \(count == 1 ? "item" : "items")")
    }

    /// The buttons act on the selection, or on everything when nothing is selected.
    private var targets: Set<ShelfItem.ID> {
        selection.isEmpty ? Set(store.items.map(\.id)) : selection
    }

    @ViewBuilder
    private var trailing: some View {
        if !store.items.isEmpty {
            HStack(spacing: 6) {
                if !selection.isEmpty, actions.canShrink(selection) {
                    shrinkCapsule
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
                IslandCircleButton("airplayaudio", label: "AirDrop", size: 28) { actions.airDrop(targets) }
                IslandCircleButton("doc.zipper", label: "Compress to Zip", size: 28) { actions.zip(targets) }
                    .disabled(actions.isBusy)
                    .opacity(actions.isBusy ? 0.45 : 1)
                IslandCircleButton(
                    selection.isEmpty ? "trash" : "xmark.bin",
                    label: selection.isEmpty ? "Clear All" : "Remove Selected",
                    size: 28
                ) {
                    if selection.isEmpty { actions.clearAll() } else { actions.remove(selection) }
                }
            }
            .animation(.snappy(duration: 0.25), value: selection.isEmpty)
        }
    }

    private var shrinkCapsule: some View {
        Button { actions.shrink(selection) } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 10, weight: .bold))
                Text("Shrink").font(IslandStyle.caption.weight(.bold))
            }
            .foregroundStyle(IslandStyle.green)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(IslandStyle.green.opacity(0.26)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(actions.isBusy)
        .opacity(actions.isBusy ? 0.45 : 1)
        .help("Shrink with Optimiser")
        .accessibilityLabel("Shrink with Optimiser")
    }

    /// Short-lived result messages (zipped, shrunk, AirDrop trouble) float over the foot of the body.
    @ViewBuilder
    private var statusPill: some View {
        if let status = actions.status {
            Text(status)
                .font(IslandStyle.caption.weight(.bold))
                .foregroundStyle(IslandStyle.green)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 24)
                .background(Capsule().fill(IslandStyle.green.opacity(0.26)))
                .background(Capsule().fill(.black.opacity(0.35)))
                .padding(.bottom, 2)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
        }
    }

    // MARK: Empty

    private var emptyState: some View {
        let tint = isDropTargeted ? IslandStyle.blue : Color.white
        return RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(tint.opacity(isDropTargeted ? 0.9 : 0.3), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(isDropTargeted ? IslandStyle.blue.opacity(0.18) : Color.white.opacity(0.04))
            )
            .overlay {
                VStack(spacing: 8) {
                    Image(systemName: isDropTargeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
                        .font(.system(size: 34, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                    Text("Drop files here").font(IslandStyle.body)
                }
                .foregroundStyle(isDropTargeted ? IslandStyle.blue : .white.opacity(0.65))
            }
            .padding(.bottom, 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Shelf is empty. Drop files here.")
    }

    // MARK: Tiles

    private var tiles: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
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
            .padding(.horizontal, 4)
            .frame(maxHeight: .infinity)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(IslandStyle.blue.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(IslandStyle.blue.opacity(0.12)))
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

/// One item: a large rounded thumbnail over a middle-truncated name. A
/// selected tile gets a blue ring and a blue name.
private struct ShelfTile: View {
    static let thumbnailSize: CGFloat = 84

    let item: ShelfItem
    let url: URL?
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 7) {
            ShelfThumbnail(url: url)
                .frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(IslandStyle.blue, lineWidth: 3)
                        .opacity(isSelected ? 1 : 0)
                }
                .overlay {
                    if url == nil {
                        // The file vanished since the last check; the next pass removes the tile.
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.black.opacity(0.5))
                    }
                }
            Text(item.name)
                .font(IslandStyle.caption)
                .foregroundStyle(isSelected ? IslandStyle.blue : .white.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: Self.thumbnailSize + 8)
        }
        .padding(.vertical, 4)
        .animation(.easeOut(duration: 0.12), value: isSelected)
        .contentShape(Rectangle())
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
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit().padding(8)
            } else {
                Image(systemName: "questionmark.square.dashed").resizable().scaledToFit().padding(20).foregroundStyle(.secondary)
            }
        }
        .frame(width: ShelfTile.thumbnailSize, height: ShelfTile.thumbnailSize)
        .background(Color.white.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: url) {
            image = nil
            guard let url else { return }
            image = await Self.thumbnail(for: url)
        }
    }

    private static func thumbnail(for url: URL) async -> NSImage? {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let side = ShelfTile.thumbnailSize
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: side, height: side), scale: scale,
            representationTypes: .thumbnail
        )
        let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        return representation?.nsImage
    }
}
