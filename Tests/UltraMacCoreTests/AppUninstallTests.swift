import Foundation
import Testing
@testable import UltraMacCore

struct AppUninstallTests {
    private func writeApp(_ tree: TempTree, _ relative: String, bundleID: String, name: String,
                          receipt: Bool = false) throws {
        try tree.dir("\(relative)/Contents")
        let info: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleName": name,
            "CFBundleShortVersionString": "1.2",
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: tree.url("\(relative)/Contents/Info.plist"))
        if receipt { try tree.text("\(relative)/Contents/_MASReceipt/receipt", "r") }
    }

    private func writePlist(_ tree: TempTree, _ relative: String, _ dict: [String: Any]) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        let url = try tree.text(relative, "")
        try data.write(to: url)
    }

    /// A fake home with strict leftovers of com.example.App, an enhanced "Example App" folder,
    /// and an unrelated container.
    private func makeHome(_ tree: TempTree, withEnhanced: Bool = true) throws -> URL {
        try tree.text("home/Library/Application Support/com.example.App/state.dat", "x")
        try tree.file("home/Library/Caches/com.example.App/cache.db", bytes: 300_000)
        try tree.dir("home/Library/Containers/com.example.App")
        try tree.text("home/Library/Preferences/com.example.App.plist", "p")
        try tree.text("home/Library/Saved Application State/com.example.App.savedState/data.plist", "s")
        try writePlist(tree, "home/Library/LaunchAgents/helper.plist", ["Label": "com.example.App.agent"])
        try tree.dir("home/Library/Containers/com.other.Thing")
        if withEnhanced { try tree.dir("home/Library/Application Support/Example App") }
        return tree.url("home")
    }

    @Test func inventoryFindsBundlesOneFolderDeepOnly() async throws {
        let tree = try TempTree("apps")
        defer { tree.remove() }
        try writeApp(tree, "Applications/Example.app", bundleID: "com.example.App", name: "Example App", receipt: true)
        try writeApp(tree, "Applications/Vendor/Tool.app", bundleID: "com.vendor.Tool", name: "Tool")
        try writeApp(tree, "Applications/Deep/A/B.app", bundleID: "com.deep.B", name: "B")

        let apps = await AppInventory(roots: [tree.url("Applications")]).apps(sizer: DirectorySizer())
        #expect(apps.map(\.bundleID).sorted() == ["com.example.App", "com.vendor.Tool"])
        let example = try #require(apps.first { $0.bundleID == "com.example.App" })
        #expect(example.name == "Example App")
        #expect(example.version == "1.2")
        #expect(example.isAppStoreApp)
        #expect(!example.isAppleApp)
        #expect(example.url.path == tree.url("Applications/Example.app").path)
    }

    @Test func standardRootsAreSystemAndHomeApplications() {
        let home = URL(fileURLWithPath: "/tmp/fake-home", isDirectory: true)
        #expect(AppInventory.standardRoots(home: home).map(\.path) == ["/Applications", "/tmp/fake-home/Applications"])
    }

    @Test func strictLeftoversAreFoundAndOthersIgnored() async throws {
        let tree = try TempTree("leftovers")
        defer { tree.remove() }
        let home = try makeHome(tree, withEnhanced: false)

        let items = await LeftoverScanner(home: home).leftovers(
            bundleID: "com.example.App", appName: "Example App", tier: .strict, sizer: DirectorySizer())
        #expect(items.count == 6)
        #expect(items.allSatisfy { $0.risk == .safe && $0.ownerBundleID == "com.example.App" })
        #expect(items.allSatisfy { $0.source == .appLeftover(bundleID: "com.example.App") })
        let names = Set(items.map(\.name))
        #expect(names.contains("helper.plist"))
        #expect(!names.contains("com.other.Thing"))
    }

    @Test func enhancedLeftoverIsCautionAndOnlyInEnhancedTier() async throws {
        let tree = try TempTree("enhanced")
        defer { tree.remove() }
        let home = try makeHome(tree)
        let scanner = LeftoverScanner(home: home)
        let sizer = DirectorySizer()

        let strict = await scanner.leftovers(bundleID: "com.example.App", appName: "Example App", tier: .strict, sizer: sizer)
        #expect(!strict.contains { $0.name == "Example App" })

        let enhanced = await scanner.leftovers(bundleID: "com.example.App", appName: "Example App", tier: .enhanced, sizer: sizer)
        let byName = try #require(enhanced.first { $0.name == "Example App" })
        #expect(byName.risk == .caution)
        #expect(!byName.note.isEmpty)
    }

    @Test func orphansExcludeKnownAndPrefixRelatedIDs() async throws {
        let tree = try TempTree("orphans")
        defer { tree.remove() }
        let home = try makeHome(tree, withEnhanced: false)
        let scanner = LeftoverScanner(home: home)
        let sizer = DirectorySizer()

        let orphans = await scanner.orphans(knownBundleIDs: ["com.example.App"], sizer: sizer)
        #expect(orphans.map(\.name) == ["com.other.Thing"])
        #expect(orphans.allSatisfy { $0.source == .orphan && $0.risk == .caution })

        let none = await scanner.orphans(knownBundleIDs: ["com.example.App", "com.other.Thing"], sizer: sizer)
        #expect(none.isEmpty)

        let parentOfKnown = await scanner.orphans(knownBundleIDs: ["com.example.App", "com.other.Thing.helper"], sizer: sizer)
        #expect(parentOfKnown.isEmpty)
    }

    @Test func appleAppIsBlockedWithNothingPreselected() async throws {
        let tree = try TempTree("apple")
        defer { tree.remove() }
        try writeApp(tree, "Applications/Safari.app", bundleID: "com.apple.Safari", name: "Safari")
        let sizer = DirectorySizer()
        let apps = await AppInventory(roots: [tree.url("Applications")]).apps(sizer: sizer)
        let app = try #require(apps.first)

        let plan = await UninstallPlanner(home: tree.url("home")).plan(for: app, tier: .strict, sizer: sizer)
        #expect(plan.blockedReason == "Apple apps are part of macOS.")
        #expect(plan.preselected.isEmpty)
    }

    @Test func normalAppPlanPutsBundleFirstAndPreselectsStrictOnly() async throws {
        let tree = try TempTree("plan")
        defer { tree.remove() }
        let home = try makeHome(tree)
        try writeApp(tree, "Applications/Example.app", bundleID: "com.example.App", name: "Example App")
        let sizer = DirectorySizer()
        let apps = await AppInventory(roots: [tree.url("Applications")]).apps(sizer: sizer)
        let app = try #require(apps.first)

        let plan = await UninstallPlanner(home: home).plan(for: app, tier: .enhanced, sizer: sizer)
        #expect(plan.blockedReason == nil)
        #expect(plan.items.first?.source == .appBundle(bundleID: "com.example.App"))
        let bundleID = try #require(plan.items.first?.id)
        #expect(plan.preselected.contains(bundleID))

        let enhanced = try #require(plan.items.first { $0.name == "Example App" && $0.risk == .caution })
        #expect(!plan.preselected.contains(enhanced.id))
        let strictLeftovers = plan.items.dropFirst().filter { $0.risk == .safe }
        #expect(!strictLeftovers.isEmpty)
        #expect(strictLeftovers.allSatisfy { plan.preselected.contains($0.id) })
    }

    @Test func leftoversAreListedLargestFirst() async throws {
        let tree = try TempTree("order")
        defer { tree.remove() }
        let home = try makeHome(tree)
        try writeApp(tree, "Applications/Example.app", bundleID: "com.example.App", name: "Example App")
        let sizer = DirectorySizer()
        let app = try #require(await AppInventory(roots: [tree.url("Applications")]).apps(sizer: sizer).first)

        let plan = await UninstallPlanner(home: home).plan(for: app, tier: .strict, sizer: sizer)
        let sizes = plan.items.dropFirst().map(\.allocatedBytes)
        #expect(sizes.count >= 2)
        #expect(sizes == sizes.sorted(by: >))
    }
}
