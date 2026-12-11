import SwiftUI

/// One page of the Cleaner, shown in the main window. ⌘1 to ⌘8 switch pages through the sidebar.
struct CleanerFeatureView: View {
    let model: LauncherModel
    let service: CleanerService
    let page: CleanerPage

    var body: some View {
        // The page is given exactly the room there is, so SwiftUI does not
        // also measure the whole of a long form to find its ideal size.
        GeometryReader { proxy in
            pageContent.frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background { pageShortcuts }
        .navigationTitle(page.title)
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .checkup: CheckupView(model: model, service: service)
        case .cleanup: CleanupView(service: service)
        case .protection: ProtectionView(model: model, service: service)
        case .performance: PerformanceView(model: model, service: service)
        case .applications: ApplicationsView(service: service)
        case .clutter: ClutterView(service: service)
        case .diskAnalyzer: DiskAnalyzerView(service: service)
        case .settings: ModuleDetailView(model: model, moduleID: CleanerModule.moduleID)
        }
    }

    /// Hidden buttons that carry the ⌘1 to ⌘8 shortcuts. Zero size, not visible, not in the accessibility tree.
    private var pageShortcuts: some View {
        HStack(spacing: 0) {
            ForEach(Array(CleanerPage.allCases.enumerated()), id: \.offset) { index, page in
                Button(page.title) { model.sidebarSelection = .cleaner(page) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}
