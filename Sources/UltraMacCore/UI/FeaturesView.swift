import SwiftUI

/// Every feature the app can install, as a grouped list in the style of
/// System Settings: a section per category, and a row per feature with its
/// icon, name and summary, and a Get or Open button. All state changes go
/// through `HubModel`.
struct FeaturesView: View {
    let model: LauncherModel

    var body: some View {
        let rows = Dictionary(uniqueKeysWithValues: model.hub.libraryRows.map { ($0.id, $0) })
        let sections = ModuleCatalog.grouped(matching: model.featuresQuery)

        Group {
            if sections.isEmpty {
                ContentUnavailableView.search(text: model.featuresQuery)
            } else {
                Form {
                    if model.featuresQuery.isEmpty {
                        Section {
                            PaneHeader(
                                title: "All Features",
                                summary: "Get only the features you want. Each one adds a row to the sidebar and its commands to the menu bar.",
                                symbol: "square.grid.2x2",
                                tint: .gray
                            )
                        }
                    }
                    ForEach(sections, id: \.0) { category, entries in
                        Section(category.title) {
                            ForEach(entries.compactMap { rows[$0.id] }) { row in
                                featureRow(row, category: category)
                            }
                        }
                    }
                }
                .formStyle(.grouped)
            }
        }
        .searchable(
            text: Binding(get: { model.featuresQuery }, set: { model.featuresQuery = $0 }),
            placement: .toolbar, prompt: "Search Features"
        )
        .navigationTitle("All Features")
    }

    private func featureRow(_ row: HubModel.LibraryRow, category: ModuleCategory) -> some View {
        HStack(alignment: .center, spacing: Look.Space.medium) {
            FeatureIcon(symbol: row.symbol, tint: category.tint, side: Look.Icon.cell)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(row.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Look.Space.medium)
            actionButton(row)
        }
        .padding(.vertical, 2)
        .contextMenu {
            if row.isInstalled {
                Button("Open") { model.sidebarSelection = .module(row.id) }
                Divider()
                Button("Remove…") { remove(row) }
            } else {
                Button("Get") { model.hub.install(id: row.id) }
            }
        }
    }

    /// Get for a feature not yet installed, Open for one that is: a standard
    /// capsule button, as the App Store uses.
    private func actionButton(_ row: HubModel.LibraryRow) -> some View {
        Button(row.isInstalled ? "Open" : "Get") {
            if row.isInstalled {
                model.sidebarSelection = .module(row.id)
            } else {
                model.hub.install(id: row.id)
            }
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .accessibilityLabel(row.isInstalled ? "Open \(row.name)" : "Get \(row.name)")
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
