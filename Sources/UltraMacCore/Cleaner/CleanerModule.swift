import SwiftUI

/// The Cleaner as a hub module. It does no background work; its pages run scans on demand.
@MainActor
public final class CleanerModule: FunModule {
    public static let moduleID = "cleaner"
    public static let summaryText = "Finds caches, leftovers, duplicates and large files, shows what fills your disk, and moves only what you choose to the Trash."

    public let id = CleanerModule.moduleID
    public let name = "Cleaner"
    public let symbol = "bubbles.and.sparkles"
    public let summary = CleanerModule.summaryText
    public let category: ModuleCategory = .files
    public let enabledByDefault = false

    public var actions: [FunAction] {
        [FunAction(id: "cleaner.scan", title: "Run Checkup", symbol: "stethoscope") { _ in
            CleanerService.shared.runCheckup()
        }]
    }

    public init() {}

    /// Created only when a Cleaner page is shown, so `CleanerService.shared` is not built earlier.
    public var settingsView: AnyView? {
        AnyView(CleanerSettingsSections(service: .shared))
    }

    public func start(context: ActionContext) {}
    public func stop() {}
}
