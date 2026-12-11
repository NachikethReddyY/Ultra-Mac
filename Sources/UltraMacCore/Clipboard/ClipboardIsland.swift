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
        IslandTab(id: IslandTabID.clipboard, title: "Clipboard", symbol: "doc.on.clipboard", order: 4, tint: IslandStyle.teal) {
            ClipboardIslandView(model: model)
        }
    }
}

/// The kinds the island's header filter shows.
enum ClipboardIslandFilter: CaseIterable, Equatable {
    case all
    case text
    case images

    var title: String {
        switch self {
        case .all: "All"
        case .text: "Text"
        case .images: "Images"
        }
    }

    var symbol: String {
        switch self {
        case .all: "rectangle.stack"
        case .text: "text.alignleft"
        case .images: "photo"
        }
    }

    /// The message when this filter hides everything.
    var emptyTitle: String {
        switch self {
        case .all: "Nothing copied yet"
        case .text: "No text copied yet"
        case .images: "No images copied yet"
        }
    }

    func matches(_ item: ClipboardItem) -> Bool {
        switch self {
        case .all: true
        case .text: item.kind == .text || item.kind == .richText
        case .images: item.kind == .image
        }
    }

    /// The items this filter keeps, in their order.
    func matching(_ items: [ClipboardItem]) -> [ClipboardItem] {
        items.filter(matches)
    }

    /// The next filter, wrapping around to All.
    func cycled() -> ClipboardIslandFilter {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// The words a card shows beside its time. Pure, so it is unit-tested.
enum ClipboardIslandText {
    /// The app the copy came from, or what it is when the app is unknown.
    static func source(for item: ClipboardItem) -> String {
        if let app = item.sourceAppName, !app.isEmpty { return app }
        switch item.kind {
        case .text, .richText: return "Text"
        case .image: return "Image"
        case .file: return "File"
        }
    }

    /// A short age: "now", "2m", "3h", "4d".
    static func age(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        guard seconds >= 60 else { return "now" }
        let minutes = Int(seconds / 60)
        guard minutes >= 60 else { return "\(minutes)m" }
        let hours = minutes / 60
        guard hours >= 24 else { return "\(hours)h" }
        return "\(hours / 24)d"
    }
}

/// A row of cards, newest first. Click one to copy it back.
private struct ClipboardIslandView: View {
    let model: ClipboardIslandModel
    @State private var filter: ClipboardIslandFilter = .all

    var body: some View {
        IslandPage {
            Text("Clipboard")
                .font(IslandStyle.title)
        } trailing: {
            HStack(spacing: 8) {
                Text(filter.title)
                    .font(IslandStyle.caption)
                    .foregroundStyle(filter == .all ? IslandStyle.secondary : tint(filter))
                IslandCircleButton(filter.symbol, label: "Filter: \(filter.title). Change filter", size: 28, tint: filter == .all ? nil : tint(filter)) {
                    withAnimation(.snappy(duration: 0.25)) { filter = filter.cycled() }
                }
            }
        } content: {
            // Relative ages ("2m") refresh once a minute while the tab is open.
            TimelineView(.everyMinute) { context in
                cards(now: context.date)
            }
        }
        // New copies appear while the tab is open.
        .task {
            while !Task.isCancelled {
                model.reload()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder
    private func cards(now: Date) -> some View {
        let visible = filter.matching(model.items)
        if model.items.isEmpty {
            IslandEmptyState(symbol: "doc.on.clipboard", title: ClipboardIslandFilter.all.emptyTitle)
        } else if visible.isEmpty {
            IslandEmptyState(symbol: filter.symbol, title: filter.emptyTitle)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(visible) { item in
                        ClipboardIslandCard(item: item, now: now, imageStore: model.imageStore) {
                            model.choose(item)
                        }
                    }
                }
                // Room for the hover lift so the scaled card is not clipped.
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func tint(_ filter: ClipboardIslandFilter) -> Color {
        switch filter {
        case .all: .white
        case .text: IslandStyle.blue
        case .images: IslandStyle.purple
        }
    }
}

/// One copy as a 130 × 120 card. Hover lifts it and shows Copy; a click flashes
/// a checkmark and then hands the item back to the pasteboard.
private struct ClipboardIslandCard: View {
    let item: ClipboardItem
    let now: Date
    let imageStore: ClipboardImageStore
    let action: () -> Void

    @State private var thumbnail: NSImage?
    @State private var hovering = false
    @State private var copied = false

    private static let size = CGSize(width: 130, height: 120)
    private static let corner: CGFloat = 14
    private static let thumbnailPixels = 240

    var body: some View {
        Button(action: copy) {
            ZStack {
                cardContent
                    .frame(width: Self.size.width, height: Self.size.height)
                    .background(hovering || copied ? Color.white.opacity(0.22) : IslandStyle.fill)
                    .clipShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
                    .overlay { if hovering || copied { copyBadge } }
                    .scaleEffect(hovering ? 1.03 : 1)
                    .animation(.snappy(duration: 0.2), value: hovering)
                    .animation(.snappy(duration: 0.2), value: copied)
            }
            .contentShape(RoundedRectangle(cornerRadius: Self.corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Copy")
        .accessibilityLabel("Copy \(ClipboardFormat.title(for: item))")
    }

    /// The small capsule over the card: "Copy" on hover, a checkmark once clicked.
    private var copyBadge: some View {
        Group {
            if copied {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(IslandStyle.green)
                    .frame(width: 44, height: 26)
                    .background(Capsule().fill(IslandStyle.green.opacity(0.26)))
            } else {
                Text("Copy")
                    .font(IslandStyle.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(Capsule().fill(.black.opacity(0.5)))
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.9)))
    }

    @ViewBuilder
    private var cardContent: some View {
        switch item.payload {
        case .image:
            imageCard
        case .files(let urls):
            textCard {
                VStack(alignment: .leading, spacing: 4) {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.white.opacity(0.6))
                    Text(urls.map(\.lastPathComponent).joined(separator: "\n"))
                        .font(IslandStyle.caption)
                        .foregroundStyle(.white)
                        .lineLimit(3)
                }
            }
        case .text(let text), .richText(_, let text):
            textCard {
                Text(ClipboardFormat.preview(text, limit: 200).text)
                    .font(
                        ClipboardFormat.looksLikeCode(text)
                            ? .system(size: 12, design: .monospaced)
                            : IslandStyle.body
                    )
                    .foregroundStyle(.white)
                    .lineLimit(5)
            }
        }
    }

    /// Text up to the top, the caption footer at the bottom.
    private func textCard<Preview: View>(@ViewBuilder preview: () -> Preview) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            preview()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            footer
        }
        .padding(10)
    }

    /// The thumbnail fills the card, with the footer on a dark gradient.
    private var imageCard: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let fileName = imageFileName,
                   let image = thumbnail ?? ClipboardImages.cachedThumbnail(fileName: fileName, maxPixels: Self.thumbnailPixels) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .task(id: imageFileName) {
                guard let fileName = imageFileName else { return }
                thumbnail = await ClipboardImages.thumbnail(fileName: fileName, in: imageStore, maxPixels: Self.thumbnailPixels)
            }

            LinearGradient(colors: [.black.opacity(0), .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
            footer
                .padding(10)
        }
    }

    private var imageFileName: String? {
        if case .image(let fileName, _, _) = item.payload { return fileName }
        return nil
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text(ClipboardIslandText.source(for: item))
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(ClipboardIslandText.age(item.lastUsedAt, now: now))
                .monospacedDigit()
        }
        .font(IslandStyle.caption)
        .foregroundStyle(.white.opacity(0.6))
    }

    /// Flashes the checkmark, then hands the item back. The island closes in
    /// `choose`, so the pause must come first.
    private func copy() {
        guard !copied else { return }
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(380))
            action()
        }
    }
}
