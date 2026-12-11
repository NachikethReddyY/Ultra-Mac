import AppKit
import SwiftUI

/// The body of GIF mode: the results, or why there are none.
struct GIFGridView: View {
    let model: GIFPanelModel

    private static let columnCount = 4

    var body: some View {
        switch model.phase {
        case .noKey: fill(noKey)
        case .loading where model.items.isEmpty: fill(ProgressView("Loading GIFs…"))
        // Earlier results stay, dimmed, while newer ones are on their way. One
        // branch for both, so the grid is not rebuilt between them.
        case .loading, .loaded: grid.opacity(model.phase == .loading ? 0.5 : 1)
        case .empty:
            if model.query.isEmpty {
                fill(ContentUnavailableView.search)
            } else {
                fill(ContentUnavailableView.search(text: model.query))
            }
        case .failed(let error): fill(failure(error))
        }
    }

    private func fill(_ content: some View) -> some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noKey: some View {
        ContentUnavailableView {
            Label("Add a KLIPY Key", systemImage: "key")
        } description: {
            Text("Enter your free key in Ultra Mac → Emoji & Symbols. Nothing is sent until you do.")
        } actions: {
            Link("Get a Free Key", destination: KlipyAPI.keyPage)
        }
    }

    private func failure(_ error: GIFError) -> some View {
        ContentUnavailableView {
            Label(GIFPanelModel.message(for: error), systemImage: error == .offline ? "wifi.slash" : "exclamationmark.triangle")
        } actions: {
            // Asking again with the same key cannot help.
            if error != .invalidKey {
                Button("Try Again") { model.retry() }
            }
        }
    }

    private var grid: some View {
        GeometryReader { geometry in
            let count = Self.columnCount
            let side = EmojiPanelView.side(width: geometry.size.width, columns: count)
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.fixed(side), spacing: EmojiPanelView.spacing), count: count),
                        spacing: EmojiPanelView.spacing
                    ) {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                            cell(item, index: index, side: side)
                                .id(item.id)
                                .onAppear { model.itemAppeared(at: index) }
                        }
                    }
                    .padding(.horizontal, EmojiPanelView.inset)
                    .padding(.vertical, 8)
                }
                .onAppear {
                    model.columns = count
                    scrollToSelection(scroller)
                }
                .onChange(of: model.selection.index) { _, _ in scrollToSelection(scroller) }
                .onChange(of: model.items.first?.id) { _, id in
                    if let id { scroller.scrollTo(id, anchor: .top) }
                }
            }
        }
    }

    private func scrollToSelection(_ scroller: ScrollViewProxy) {
        guard model.items.indices.contains(model.selection.index) else { return }
        scroller.scrollTo(model.items[model.selection.index].id)
    }

    private func cell(_ item: GIFItem, index: Int, side: CGFloat) -> some View {
        let selected = index == model.selection.index
        return GIFCell(item: item, loader: model.loader, selected: selected)
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: Look.Radius.tile, style: .continuous))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: Look.Radius.tile, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Look.Radius.tile, style: .continuous))
            .onTapGesture { model.select(index: index) }
            .simultaneousGesture(TapGesture(count: 2).onEnded { model.perform(.paste, on: item) })
            .contextMenu { GIFContextMenu(item: item, model: model) }
            .help(item.title)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.title.isEmpty ? "GIF" : item.title)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.select(index: index) }
            .accessibilityAction(named: "Paste") { model.perform(.paste, on: item) }
    }
}

private struct GIFCell: View {
    private static let thumbnailLimit = 5 << 20

    let item: GIFItem
    let loader: GIFMediaLoader
    let selected: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var data: Data?
    @State private var failed = false

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let data {
                AnimatedGIFView(data: data, animates: !reduceMotion || selected)
            } else {
                if let preview = item.placeholder.flatMap(NSImage.init(data:)) {
                    Color.clear.overlay {
                        Image(nsImage: preview).resizable().scaledToFill().blur(radius: 6)
                    }
                    .clipped()
                }
                if failed {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                }
            }
        }
        .task(id: item.thumbnail.url) { await load() }
        // The loader's cache is bounded; cells off screen keep nothing.
        .onDisappear { data = nil }
    }

    private func load() async {
        failed = false
        do {
            let bytes = try await loader.data(for: item.thumbnail.url, maxBytes: Self.thumbnailLimit)
            guard !Task.isCancelled else { return }
            if SystemGIFPaster.isGIF(bytes) { data = bytes } else { failed = true }
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
