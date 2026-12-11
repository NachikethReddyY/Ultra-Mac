import SwiftUI

/// Every feature the app can install, laid out like an app store: a large
/// title, a section per category, and a two-column list of cells with an
/// icon, a name and summary, and a Get or Open pill. All state changes go
/// through `HubModel`.
struct FeaturesView: View {
    let model: LauncherModel

    /// Two columns once the window is wide enough, one when it is narrow.
    private let columns = [GridItem(.adaptive(minimum: 320), spacing: 32, alignment: .top)]

    var body: some View {
        let rows = Dictionary(uniqueKeysWithValues: model.hub.libraryRows.map { ($0.id, $0) })
        let sections = ModuleCatalog.grouped(matching: model.featuresQuery)

        Group {
            if sections.isEmpty {
                ContentUnavailableView.search(text: model.featuresQuery)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 40) {
                        Text("All Features")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                        ForEach(sections, id: \.0) { category, entries in
                            VStack(alignment: .leading, spacing: Look.Space.medium) {
                                Text(category.title)
                                    .font(.title2.bold())
                                    .accessibilityAddTraits(.isHeader)
                                LazyVGrid(columns: columns, alignment: .leading, spacing: 0) {
                                    ForEach(entries.compactMap { rows[$0.id] }) { row in
                                        featureCell(row, category: category)
                                    }
                                }
                            }
                        }
                    }
                    .padding(32)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .searchable(
            text: Binding(get: { model.featuresQuery }, set: { model.featuresQuery = $0 }),
            placement: .toolbar, prompt: "Search"
        )
        .navigationTitle("All Features")
    }

    private func featureCell(_ row: HubModel.LibraryRow, category: ModuleCategory) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: Look.Space.medium) {
                FeatureIcon(symbol: row.symbol, tint: Self.tint(for: category))
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                    Text(row.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Look.Space.small)
                actionPill(row)
            }
            .padding(.vertical, 12)
            Divider()
        }
        .contentShape(Rectangle())
        .contextMenu {
            if row.isInstalled {
                Button("Open") { model.sidebarSelection = .module(row.id) }
                Button("Remove…") { remove(row) }
            } else {
                Button("Get") { model.hub.install(id: row.id) }
            }
        }
    }

    /// The pill on the right: Get for a feature not yet installed, Open for one that is.
    private func actionPill(_ row: HubModel.LibraryRow) -> some View {
        Button {
            if row.isInstalled {
                model.sidebarSelection = .module(row.id)
            } else {
                model.hub.install(id: row.id)
            }
        } label: {
            Text(row.isInstalled ? "Open" : "Get")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, Look.Space.large)
                .padding(.vertical, Look.Space.tight)
                .background(.quinary, in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .accessibilityLabel(row.isInstalled ? "Open \(row.name)" : "Get \(row.name)")
    }

    /// One accent per category, so related features look related.
    private static func tint(for category: ModuleCategory) -> Color {
        switch category {
        case .voice: .blue
        case .keyboard: .purple
        case .pointer: .orange
        case .fun: .pink
        case .files: .teal
        }
    }

    private func remove(_ row: HubModel.LibraryRow) {
        guard Confirm.destructive(
            "Remove \(row.name)?", "It stops and leaves the sidebar. Its settings are kept.", action: "Remove"
        ) else { return }
        model.hub.remove(id: row.id)
    }
}

/// The icon tile used for every feature and Cleaner area, in the style of
/// System Settings: a white symbol on a rounded square filled with a system
/// color. The corner radius scales with the tile (about 22% of its side), so a
/// 20-point sidebar icon and a 64-point empty-state icon have the same shape.
/// The glyph is artwork scaled to the tile, so it is sized from the side rather
/// than from a text style.
struct FeatureIcon: View {
    let symbol: String
    let tint: Color
    var side: CGFloat = 40

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Look.Radius.icon(for: side), style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: side * 0.5, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(tint.gradient, in: shape)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Color.primary.opacity(0.5), lineWidth: 1)
                }
            }
            .accessibilityHidden(true)
    }
}
