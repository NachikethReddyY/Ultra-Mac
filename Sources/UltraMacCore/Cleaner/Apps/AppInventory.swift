import Foundation

public struct InstalledApp: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let bundleID: String
    public let name: String
    public let version: String
    public let bytes: Int64
    public let lastUsed: Date?
    public let isAppleApp: Bool        // bundle id starts "com.apple."
    public let isAppStoreApp: Bool     // Contents/_MASReceipt/receipt exists
    public let isRemovable: Bool       // FileManager.isDeletableFile(atPath:)
}

public struct AppInventory: Sendable {
    private let roots: [URL]

    public init(roots: [URL]) {
        self.roots = roots
    }

    /// `/Applications` and `home/Applications`.
    public static func standardRoots(home: URL) -> [URL] {
        [URL(fileURLWithPath: "/Applications", isDirectory: true),
         home.appendingPathComponent("Applications", isDirectory: true)]
    }

    /// `.app` bundles directly in each root and one folder deeper. Sorted by name.
    public func apps(sizer: DirectorySizer) async -> [InstalledApp] {
        var bundles: [URL] = []
        for root in roots {
            for entry in LeftoverScanner.children(of: root) {
                if Self.isBundle(entry) {
                    bundles.append(entry)
                } else if Self.isDirectory(entry) {
                    bundles += LeftoverScanner.children(of: entry).filter(Self.isBundle)
                }
            }
        }
        var seen = Set<String>()
        var apps: [InstalledApp] = []
        for url in bundles where seen.insert(url.path).inserted {
            if let app = await Self.describe(url, sizer: sizer) { apps.append(app) }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func describe(_ url: URL, sizer: DirectorySizer) async -> InstalledApp? {
        let infoURL = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let info = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { return nil }
        let folderName = url.deletingPathExtension().lastPathComponent
        let name = (info["CFBundleName"] as? String) ?? (info["CFBundleDisplayName"] as? String) ?? folderName
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String) ?? ""
        let totals = await sizer.size(of: url)
        let lastUsed = (try? url.resourceValues(forKeys: [.contentAccessDateKey]))?.contentAccessDate
        let receipt = url.appendingPathComponent("Contents/_MASReceipt/receipt").path
        return InstalledApp(
            url: url,
            bundleID: bundleID,
            name: name,
            version: version,
            bytes: totals.allocated,
            lastUsed: lastUsed,
            isAppleApp: bundleID.lowercased().hasPrefix("com.apple."),
            isAppStoreApp: FileManager.default.fileExists(atPath: receipt),
            isRemovable: FileManager.default.isDeletableFile(atPath: url.path)
        )
    }

    private static func isBundle(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "app" && isDirectory(url)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }
}
