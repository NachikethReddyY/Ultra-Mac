import Foundation

/// Decides whether one path may be removed as one kind of cleanable item.
/// An allowlist: an item must sit strictly inside a root its source allows, at the allowed depth.
public struct CleanerPathPolicy: Sendable {
    public let home: URL
    public let appRoots: [URL]
    public let scanRoots: [URL]        // large and old files
    public let duplicateRoots: [URL]   // duplicates and similar images
    public let ignored: [URL]

    /// Every root is canonicalised with `CleanerPath.realPath` when it exists.
    public init(home: URL, appRoots: [URL], scanRoots: [URL], duplicateRoots: [URL], ignored: [URL]) {
        self.home = Self.canonicalRoot(home)
        self.appRoots = appRoots.map(Self.canonicalRoot)
        self.scanRoots = scanRoots.map(Self.canonicalRoot)
        self.duplicateRoots = duplicateRoots.map(Self.canonicalRoot)
        self.ignored = ignored.map(Self.canonicalRoot)
    }

    /// appRoots = [/Applications, home/Applications]; scanRoots = [home].
    public static func standard(home: URL, ignored: [URL], duplicateRoots: [URL]) -> CleanerPathPolicy {
        CleanerPathPolicy(
            home: home,
            appRoots: [URL(fileURLWithPath: "/Applications", isDirectory: true),
                       home.appendingPathComponent("Applications", isDirectory: true)],
            scanRoots: [home],
            duplicateRoots: duplicateRoots,
            ignored: ignored
        )
    }

    public func allowedRoots(for source: CleanableSource) -> [URL] {
        switch source {
        case .junk(let category):
            return category.relativeRoots.map { home.appendingPathComponent($0, isDirectory: true) }
        case .largeFile, .oldFile:
            return scanRoots
        case .duplicate, .similarImage:
            return duplicateRoots
        case .appBundle:
            return appRoots
        case .appLeftover, .orphan:
            return LeftoverLocations.relativeRoots.map { home.appendingPathComponent($0, isDirectory: true) }
        }
    }

    /// nil when `url` may be removed as `source`; otherwise why not. Checks run in order; the first failure wins.
    public func check(_ url: URL, source: CleanableSource) -> DeletionSkipReason? {
        guard let canonical = CleanerPath.canonical(url) else { return .notCanonical }
        guard canonical.path == url.path else { return .symlinkInPath }

        if Self.systemPrefixes.contains(where: { CleanerPath.isSameOrInside(canonical, $0) }) {
            return .protectedPath
        }
        if isProtected(canonical) { return .protectedPath }
        if Self.isSizeSource(source), CleanerPath.isSameOrInside(canonical, homeLibrary) {
            return .protectedPath
        }
        if ignored.contains(where: { CleanerPath.isSameOrInside(canonical, $0) }) {
            return .ignoredByUser
        }
        guard allowedRoots(for: source).contains(where: { isAllowed(canonical, source: source, root: $0) }) else {
            return .outsideAllowedRoots
        }
        if case .appBundle(let bundleID) = source, bundleID.hasPrefix("com.apple.") {
            return .appleApp
        }
        return nil
    }

    /// True when the item is visible but must never be selectable (for the space map).
    public func isProtected(_ url: URL) -> Bool {
        if Self.systemPrefixes.contains(where: { CleanerPath.isSameOrInside(url, $0) }) { return true }
        if exactlyProtectedRoots.contains(where: { CleanerPath.key($0) == CleanerPath.key(url) }) { return true }
        if Self.protectedHomeFolders.contains(where: { CleanerPath.isSameOrInside(url, home.appendingPathComponent($0, isDirectory: true)) }) {
            return true
        }
        return url.pathComponents.contains { component in
            let lowered = component.lowercased()
            return Self.protectedSuffixes.contains { lowered.hasSuffix("." + $0) }
        }
    }

    // MARK: - Private

    private static let systemPrefixes: [URL] = [
        "/System", "/usr", "/bin", "/sbin", "/Library", "/private/etc", "/private/var/db", "/cores", "/Applications/Utilities",
    ].map { URL(fileURLWithPath: $0, isDirectory: true) }

    /// Relative to home. The item itself and everything inside it are protected.
    private static let protectedHomeFolders: [String] = [
        "Library/Application Support/FunMac", "Library/Logs/FunMac", "Library/Mobile Documents",
        "Library/CloudStorage", "Library/Keychains", "Library/Mail", "Library/Messages", "Library/Photos",
    ]

    private static let protectedSuffixes: [String] = ["photoslibrary", "musiclibrary", "tvlibrary", "fcpbundle", "logicx"]

    private static func isSizeSource(_ source: CleanableSource) -> Bool {
        switch source {
        case .largeFile, .oldFile, .duplicate, .similarImage: true
        default: false
        }
    }

    private static func canonicalRoot(_ url: URL) -> URL {
        if let real = CleanerPath.realPath(url.path) {
            return URL(fileURLWithPath: real, isDirectory: true)
        }
        return url.standardizedFileURL
    }

    private var homeLibrary: URL { home.appendingPathComponent("Library", isDirectory: true) }

    /// Only these exact folders are protected; their children may still be allowed.
    private var exactlyProtectedRoots: [URL] {
        var roots = [home, homeLibrary] + appRoots + scanRoots + duplicateRoots
        roots += JunkCategory.allCases.flatMap { $0.relativeRoots }.map { home.appendingPathComponent($0, isDirectory: true) }
        roots += LeftoverLocations.relativeRoots.map { home.appendingPathComponent($0, isDirectory: true) }
        return roots
    }

    private func isAllowed(_ url: URL, source: CleanableSource, root: URL) -> Bool {
        guard let depth = CleanerPath.depth(of: url, in: root) else { return false }
        switch source {
        case .junk, .appLeftover, .orphan:
            return depth == 1
        case .appBundle:
            return (depth == 1 || depth == 2) && url.pathExtension.lowercased() == "app"
        case .largeFile, .oldFile, .duplicate, .similarImage:
            return true
        }
    }
}
