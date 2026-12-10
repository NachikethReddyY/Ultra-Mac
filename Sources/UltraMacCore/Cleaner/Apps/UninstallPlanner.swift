import Foundation

public struct UninstallPlan: Hashable, Sendable {
    public let app: InstalledApp
    /// App bundle first, then leftovers largest first.
    public let items: [CleanableItem]
    /// Ids preselected: the bundle and strict matches. Enhanced matches are not.
    public let preselected: Set<UUID>
    /// Why this app cannot be uninstalled here, or nil.
    public let blockedReason: String?
}

/// Builds the removal plan for one app. Pure discovery: nothing is removed here.
public struct UninstallPlanner: Sendable {
    private let scanner: LeftoverScanner

    public init(home: URL) {
        scanner = LeftoverScanner(home: home)
    }

    public func plan(for app: InstalledApp, tier: MatchTier, sizer: DirectorySizer) async -> UninstallPlan {
        let blocked: String?
        if app.isAppleApp {
            blocked = "Apple apps are part of macOS."
        } else if !app.isRemovable {
            blocked = "Ultra Mac cannot remove this app. Drag it to the Trash in Finder."
        } else {
            blocked = nil
        }
        let bundle = await CleanableItem.make(url: app.url, source: .appBundle(bundleID: app.bundleID), risk: .safe,
                                              sizer: sizer, ownerBundleID: app.bundleID)
        let leftovers = await scanner.leftovers(bundleID: app.bundleID, appName: app.name, tier: tier, sizer: sizer)
        let items = (bundle.map { [$0] } ?? []) + leftovers.sorted { $0.allocatedBytes > $1.allocatedBytes }
        let preselected = blocked == nil ? Set(items.filter { $0.risk == .safe }.map(\.id)) : []
        return UninstallPlan(app: app, items: items, preselected: preselected, blockedReason: blocked)
    }
}
