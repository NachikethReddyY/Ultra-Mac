import Foundation

/// What a junk scan found. Items are largest first within each scanned category.
public struct JunkScanResult: Sendable {
    public var items: [JunkCategory: [CleanableItem]]
    /// Categories whose root exists but could not be read (usually: Full Disk Access is off).
    public var unreadable: Set<JunkCategory>

    public init(items: [JunkCategory: [CleanableItem]] = [:], unreadable: Set<JunkCategory> = []) {
        self.items = items
        self.unreadable = unreadable
    }
}

/// Finds the junk the Cleaner offers. Only reads folders under `home`; never follows symlinks.
public struct JunkScanner: Sendable {
    private let home: URL
    private let now: Date

    public init(home: URL, now: Date = Date()) {
        self.home = home
        self.now = now
    }

    public func scan(categories: Set<JunkCategory>, sizer: DirectorySizer,
                     progress: @escaping @Sendable (JunkCategory) -> Void = { _ in }) async -> JunkScanResult {
        var result = JunkScanResult()
        for category in JunkCategory.allCases where categories.contains(category) {
            if Task.isCancelled { break }
            progress(category)
            let listing = listing(for: category)
            if !listing.readable { result.unreadable.insert(category) }
            var items: [CleanableItem] = []
            for candidate in listing.candidates {
                if Task.isCancelled { break }
                guard let item = await CleanableItem.make(url: candidate.url, source: .junk(category), risk: category.risk,
                                                          sizer: sizer, ownerBundleID: candidate.owner,
                                                          note: candidate.note),
                      item.allocatedBytes > 0 else { continue }
                items.append(item)
            }
            result.items[category] = items.sorted { $0.allocatedBytes > $1.allocatedBytes }
        }
        return result
    }

    private struct Candidate {
        let url: URL
        let owner: String?
        let note: String
    }

    private struct Listing {
        var candidates: [Candidate] = []
        var readable = true
    }

    private static let cacheExcluded: Set<String> = [
        "CloudKit", "FamilyCircle", "Homebrew", "pip", "Yarn", "CocoaPods",
    ]

    private func listing(for category: JunkCategory) -> Listing {
        switch category {
        case .userCaches:
            return children(of: "Library/Caches", keep: { name in
                !name.hasPrefix("com.apple.") && !Self.cacheExcluded.contains(name)
            }, owner: Self.bundleIdentifier)
        case .userLogs:
            return children(of: "Library/Logs", keep: { $0 != "FunMac" }, owner: Self.bundleIdentifier)
        case .xcodeDerivedData, .xcodeDeviceSupport, .xcodeArchives, .simulatorCaches,
             .homebrewCache, .trash, .mailDownloads, .iosBackups:
            var combined = Listing()
            for root in category.relativeRoots {
                let part = children(of: root, includeHidden: category == .trash, owner: { _ in category.ownerBundleID })
                combined.candidates += part.candidates
                combined.readable = combined.readable && part.readable
            }
            return combined
        case .npmCache:
            return fixed([".npm/_cacache"])
        case .pipCache:
            return fixed(["Library/Caches/pip"])
        case .yarnCache:
            return fixed(["Library/Caches/Yarn"])
        case .cocoaPodsCache:
            return fixed(["Library/Caches/CocoaPods"])
        case .gradleCache:
            return fixed([".gradle/caches"], note: "Stop Gradle first.")
        case .oldInstallers:
            return downloads(extensions: ["dmg", "pkg", "mpkg", "xip", "iso"], olderThanDays: 30)
        case .partialDownloads:
            return downloads(extensions: ["download", "crdownload", "part", "partial"], olderThanDays: 7)
        }
    }

    /// Direct children of a folder under home. A folder that is missing or a link yields nothing.
    private func children(of relative: String, includeHidden: Bool = false,
                          keep: (String) -> Bool = { _ in true },
                          owner: (String) -> String? = { _ in nil }) -> Listing {
        let folder = home.appendingPathComponent(relative, isDirectory: true)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: folder.path),
              (attributes[.type] as? FileAttributeType) == .typeDirectory else { return Listing() }
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            let candidates = names.filter { name in
                name != ".DS_Store" && (includeHidden || !name.hasPrefix(".")) && keep(name)
            }.map { name in
                Candidate(url: folder.appendingPathComponent(name), owner: owner(name), note: "")
            }
            return Listing(candidates: candidates, readable: true)
        } catch {
            return Listing(candidates: [], readable: false)
        }
    }

    private func fixed(_ relatives: [String], note: String = "") -> Listing {
        Listing(candidates: relatives.map { Candidate(url: home.appendingPathComponent($0), owner: nil, note: note) },
                readable: true)
    }

    /// Direct children of Downloads with one of the extensions and untouched for `olderThanDays`.
    private func downloads(extensions: Set<String>, olderThanDays days: Int) -> Listing {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        var listing = children(of: "Downloads", keep: { name in
            extensions.contains((name as NSString).pathExtension.lowercased())
        })
        listing.candidates = listing.candidates.filter { candidate in
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: candidate.url.path),
                  let modified = attributes[.modificationDate] as? Date else { return false }
            return modified < cutoff
        }
        return listing
    }

    /// The name itself when it looks like a reverse-DNS bundle identifier, else nil.
    private static func bundleIdentifier(_ name: String) -> String? {
        guard name.filter({ $0 == "." }).count >= 2,
              name.allSatisfy({ $0 == "." || $0 == "-" || ($0.isASCII && ($0.isLetter || $0.isNumber)) }) else {
            return nil
        }
        return name
    }
}
