import SwiftUI

/// The main window: a sidebar of features and the selected page.
public struct MainView: View {
    private let model: LauncherModel
    @AppStorage("funmac.cleaner.sidebarExpanded") private var cleanerExpanded = true

    public init(model: LauncherModel) {
        self.model = model
    }

    public var body: some View {
        NavigationSplitView {
            List(selection: selection) {
                SidebarLabel(title: "All Features", symbol: "square.grid.2x2", tint: .gray)
                    .tag(SidebarItem.features)
                if !features.isEmpty {
                    Section("Features") {
                        ForEach(features) { row in
                            SidebarLabel(title: row.name, symbol: row.symbol, tint: ModuleCatalog.tint(id: row.id))
                                .badge(row.isEnabled ? nil : Text("Off"))
                                .tag(SidebarItem.module(row.id))
                        }
                    }
                }
                if model.row(CleanerModule.moduleID) != nil {
                    Section("Cleaner", isExpanded: $cleanerExpanded) {
                        ForEach(CleanerPage.allCases) { page in
                            SidebarLabel(title: page.title, symbol: page.symbol, tint: page.tint)
                                .badge(cleanerBadge(page))
                                .tag(SidebarItem.cleaner(page))
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } detail: {
            detail
                .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Sidebar badges for the Cleaner pages. Only shown once a scan has produced something to count.
    private func cleanerBadge(_ page: CleanerPage) -> Text? {
        let service = CleanerService.shared
        let count: Int
        switch page {
        case .cleanup:
            guard service.junkPhase.isDone, service.junkTotalBytes > 0 else { return nil }
            return Text(CleanerFormat.bytes(service.junkTotalBytes))
        case .protection: count = service.protectionFindings.count
        case .performance: count = service.performance.tasks.count
        case .applications: count = service.updates.available.count
        default: return nil
        }
        return count > 0 ? Text("\(count)") : nil
    }

    private var selection: Binding<SidebarItem?> {
        Binding(
            get: { model.currentPage },
            set: { model.sidebarSelection = $0 }
        )
    }

    /// Installed features, in catalog category order. The Cleaner has its own section.
    private var features: [HubModel.InstalledRow] {
        let order = ModuleCategory.allCases
        func rank(_ id: String) -> Int {
            order.firstIndex(of: ModuleCatalog.entry(id: id)?.category ?? .fun) ?? order.count
        }
        return model.hub.installedRows
            .enumerated()
            .filter { $0.element.id != CleanerModule.moduleID }
            .sorted { (rank($0.element.id), $0.offset) < (rank($1.element.id), $1.offset) }
            .map(\.element)
    }

    @ViewBuilder
    private var detail: some View {
        switch model.currentPage {
        case .features:
            FeaturesView(model: model)
        case .module(let id):
            if let dictation = model.dictation, id == dictation.id {
                DictationFeatureView(model: model, dictation: dictation)
            } else {
                ModuleDetailView(model: model, moduleID: id)
                    .id(id)
            }
        case .cleaner(let page):
            CleanerFeatureView(model: model, service: .shared, page: page)
        }
    }
}

/// A sidebar row as in System Settings: a small colored icon tile and a name.
struct SidebarLabel: View {
    let title: String
    let symbol: String
    let tint: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            FeatureIcon(symbol: symbol, tint: tint, side: 20)
        }
    }
}
