import Foundation

/// Finds the library files of one app (leftovers), and files that look app-owned but match no installed app (orphans).
public struct LeftoverScanner: Sendable {
    private static let orphanRoots = [
        "Library/Containers", "Library/Group Containers", "Library/Saved Application State",
        "Library/Preferences", "Library/HTTPStorages", "Library/WebKit", "Library/Application Scripts",
    ]

    private let home: URL

    public init(home: URL) {
        self.home = home
    }

    public func leftovers(bundleID: String, appName: String, tier: MatchTier, sizer: DirectorySizer) async -> [CleanableItem] {
        var items: [CleanableItem] = []
        var seen = Set<String>()
        for relative in LeftoverLocations.relativeRoots {
            let folder = home.appendingPathComponent(relative, isDirectory: true)
            for child in Self.children(of: folder) {
                var matched = LeftoverMatcher.match(fileName: child.lastPathComponent, bundleID: bundleID,
                                                    appName: appName, tier: tier)
                if matched == nil, relative == "Library/LaunchAgents", labelMatches(child, bundleID: bundleID) {
                    matched = .strict
                }
                guard let matched else { continue }
                let strict = matched == .strict
                guard let item = await CleanableItem.make(
                    url: child, source: .appLeftover(bundleID: bundleID), risk: strict ? .safe : .caution,
                    sizer: sizer, ownerBundleID: bundleID,
                    note: strict ? "" : "Matched by name, not by bundle id."
                ), seen.insert(item.url.path).inserted else { continue }
                items.append(item)
            }
        }
        return items
    }

    public func orphans(knownBundleIDs: Set<String>, sizer: DirectorySizer) async -> [CleanableItem] {
        let known = knownBundleIDs.map { $0.lowercased() }
        var items: [CleanableItem] = []
        var seen = Set<String>()
        for relative in Self.orphanRoots {
            let folder = home.appendingPathComponent(relative, isDirectory: true)
            let isGroupContainers = relative == "Library/Group Containers"
            for child in Self.children(of: folder) {
                let stem = LeftoverMatcher.stem(of: child.lastPathComponent)
                let candidate: String
                if isGroupContainers {
                    guard let rest = LeftoverMatcher.withoutTeamPrefix(stem) else { continue }
                    candidate = rest
                } else {
                    candidate = stem
                }
                let lower = candidate.lowercased()
                guard LeftoverMatcher.looksLikeBundleID(candidate), !lower.hasPrefix("com.apple."),
                      !Self.isKnown(lower, known: known) else { continue }
                guard let item = await CleanableItem.make(
                    url: child, source: .orphan, risk: .caution, sizer: sizer,
                    note: "No installed app uses this."
                ), seen.insert(item.url.path).inserted else { continue }
                items.append(item)
            }
        }
        return items
    }

    /// Direct children of `folder`, never symlinks. Empty when the folder cannot be read.
    static func children(of folder: URL) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [])) ?? []
        return entries.filter { url in
            (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true
        }
    }

    private func labelMatches(_ plist: URL, bundleID: String) -> Bool {
        guard plist.pathExtension.lowercased() == "plist",
              let data = try? Data(contentsOf: plist),
              let dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              let label = dict["Label"] as? String else { return false }
        return LeftoverMatcher.match(fileName: label, bundleID: bundleID, appName: "", tier: .strict) == .strict
    }

    /// A candidate is known when it equals a known id, sits under one, or is a parent of one.
    private static func isKnown(_ candidate: String, known: [String]) -> Bool {
        known.contains { $0 == candidate || candidate.hasPrefix($0 + ".") || $0.hasPrefix(candidate + ".") }
    }
}
