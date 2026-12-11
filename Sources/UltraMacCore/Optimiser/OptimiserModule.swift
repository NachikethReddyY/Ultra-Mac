import AppKit
import SwiftUI

/// The file optimiser as a hub module. Its background work lives in `OptimiserService.shared`;
/// the module only starts and stops it with the module's enabled state.
@MainActor
public final class OptimiserModule: FunModule {
    public let id = "optimiser"
    public let name = "Optimiser"
    public let symbol = "arrow.down.right.and.arrow.up.left.circle"
    public let summary = "Shrinks, converts and cleans images that land in folders you choose, optimises whole folders of images, PDFs, videos and documents on demand, and shows what it saved."
    public let category: ModuleCategory = .files
    public let enabledByDefault = true

    public var actions: [FunAction] {
        [FunAction(id: "optimiser.pause", title: "Pause or Resume Optimising", symbol: "pause.circle") { _ in
            let service = OptimiserService.shared
            service.setPaused(!service.settings.isPaused)
        }]
    }

    private var island: OptimiserIsland?

    public init() {}

    public var settingsView: AnyView? {
        AnyView(OptimiserSettingsView(service: OptimiserService.shared))
    }

    public func start(context: ActionContext) {
        OptimiserService.shared.start()
        if island == nil { island = OptimiserIsland() }
    }

    public func stop() {
        island?.stop()
        island = nil
        OptimiserService.shared.stop()
    }
}
