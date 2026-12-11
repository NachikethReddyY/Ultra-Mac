import Darwin
import Foundation

public enum CleanerRisk: Int, Codable, CaseIterable, Comparable, Sendable, Hashable {
    case safe = 0, caution = 1, risky = 2
    public static func < (lhs: CleanerRisk, rhs: CleanerRisk) -> Bool { lhs.rawValue < rhs.rawValue }
    public var title: String {
        switch self {
        case .safe: "Safe to Remove"
        case .caution: "Check First"
        case .risky: "Keep Unless Sure"
        }
    }
}

public enum JunkCategory: String, Codable, CaseIterable, Sendable, Hashable, Identifiable {
    case userCaches, userLogs, xcodeDerivedData, xcodeDeviceSupport, xcodeArchives, simulatorCaches,
         homebrewCache, npmCache, pipCache, yarnCache, cocoaPodsCache, gradleCache,
         trash, mailDownloads, iosBackups, oldInstallers, partialDownloads

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .userCaches: "App Caches"
        case .userLogs: "Logs"
        case .xcodeDerivedData: "Xcode Build Data"
        case .xcodeDeviceSupport: "Xcode Device Support"
        case .xcodeArchives: "Xcode Archives"
        case .simulatorCaches: "Simulator Caches"
        case .homebrewCache: "Homebrew Downloads"
        case .npmCache: "npm Cache"
        case .pipCache: "pip Cache"
        case .yarnCache: "Yarn Cache"
        case .cocoaPodsCache: "CocoaPods Cache"
        case .gradleCache: "Gradle Cache"
        case .trash: "Trash"
        case .mailDownloads: "Mail Downloads"
        case .iosBackups: "iPhone and iPad Backups"
        case .oldInstallers: "Old Installers"
        case .partialDownloads: "Unfinished Downloads"
        }
    }

    /// One sentence: what it is and what happens when it is removed.
    public var detail: String {
        switch self {
        case .userCaches: "Files apps keep to start faster. Apps rebuild them, so the next launch may be slower."
        case .userLogs: "Records apps write about what they did. Apps start new ones."
        case .xcodeDerivedData: "Build products and indexes. Xcode rebuilds them on the next build."
        case .xcodeDeviceSupport: "Debug symbols for devices you connected. Xcode copies them again when a device connects."
        case .xcodeArchives: "Builds you archived for release. They cannot be rebuilt exactly."
        case .simulatorCaches: "Caches of the iOS Simulator. Rebuilt when needed."
        case .homebrewCache: "Downloaded packages Homebrew already installed."
        case .npmCache: "Packages npm downloaded before. Downloaded again when needed."
        case .pipCache: "Packages pip downloaded before. Downloaded again when needed."
        case .yarnCache: "Packages Yarn downloaded before. Downloaded again when needed."
        case .cocoaPodsCache: "Pods CocoaPods downloaded before. Downloaded again when needed."
        case .gradleCache: "Gradle dependencies and build caches. Stop Gradle first; the next build downloads them again."
        case .trash: "Items already in the Trash. Removing them is permanent."
        case .mailDownloads: "Attachments Mail saved when you opened them. The messages keep their attachments."
        case .iosBackups: "Backups of your devices. Removing one cannot be undone once the Trash is emptied."
        case .oldInstallers: "Disk images and installer packages in Downloads, untouched for 30 days."
        case .partialDownloads: "Downloads that never finished, untouched for 7 days."
        }
    }

    public var symbol: String {
        switch self {
        case .userCaches: "shippingbox"
        case .userLogs: "doc.text"
        case .xcodeDerivedData, .xcodeDeviceSupport, .xcodeArchives, .simulatorCaches: "hammer"
        case .homebrewCache, .npmCache, .pipCache, .yarnCache, .cocoaPodsCache, .gradleCache: "terminal"
        case .trash: "trash"
        case .mailDownloads: "envelope"
        case .iosBackups: "iphone"
        case .oldInstallers: "opticaldiscdrive"
        case .partialDownloads: "arrow.down.circle.dotted"
        }
    }

    public var risk: CleanerRisk {
        switch self {
        case .userCaches, .userLogs, .xcodeDerivedData, .simulatorCaches,
             .homebrewCache, .npmCache, .pipCache, .yarnCache, .cocoaPodsCache: .safe
        case .xcodeDeviceSupport, .gradleCache, .trash, .mailDownloads, .oldInstallers, .partialDownloads: .caution
        case .xcodeArchives, .iosBackups: .risky
        }
    }

    /// Only safe categories start selected.
    public var selectedByDefault: Bool { risk == .safe }

    /// Items already in the Trash can only be removed permanently.
    public var requiresPermanentDelete: Bool { self == .trash }

    /// Bundle id of the app that owns these files; the engine skips them while it runs.
    public var ownerBundleID: String? {
        switch self {
        case .xcodeDerivedData, .xcodeDeviceSupport, .xcodeArchives: "com.apple.dt.Xcode"
        case .simulatorCaches: "com.apple.iphonesimulator"
        case .mailDownloads: "com.apple.mail"
        default: nil
        }
    }

    /// Folders, relative to the home folder, whose DIRECT children are this category's items.
    /// The deletion engine refuses an item of this category anywhere else.
    public var relativeRoots: [String] {
        switch self {
        case .userCaches: ["Library/Caches"]
        case .userLogs: ["Library/Logs"]
        case .xcodeDerivedData: ["Library/Developer/Xcode/DerivedData"]
        case .xcodeDeviceSupport: ["Library/Developer/Xcode/iOS DeviceSupport", "Library/Developer/Xcode/watchOS DeviceSupport",
                                   "Library/Developer/Xcode/tvOS DeviceSupport", "Library/Developer/Xcode/visionOS DeviceSupport"]
        case .xcodeArchives: ["Library/Developer/Xcode/Archives"]
        case .simulatorCaches: ["Library/Developer/CoreSimulator/Caches"]
        case .homebrewCache: ["Library/Caches/Homebrew"]
        case .npmCache: [".npm"]
        case .pipCache, .yarnCache, .cocoaPodsCache: ["Library/Caches"]
        case .gradleCache: [".gradle"]
        case .trash: [".Trash"]
        case .mailDownloads: ["Library/Containers/com.apple.mail/Data/Library/Mail Downloads"]
        case .iosBackups: ["Library/Application Support/MobileSync/Backup"]
        case .oldInstallers, .partialDownloads: ["Downloads"]
        }
    }
}

/// Where app leftovers live, relative to home. Items are always DIRECT children.
public enum LeftoverLocations {
    public static let relativeRoots: [String] = [
        "Library/Application Support", "Library/Caches", "Library/Containers", "Library/Group Containers",
        "Library/Preferences", "Library/Preferences/ByHost", "Library/Saved Application State",
        "Library/HTTPStorages", "Library/WebKit", "Library/Cookies", "Library/Logs",
        "Library/LaunchAgents", "Library/Application Scripts",
    ]
}

public enum MatchTier: String, Codable, CaseIterable, Sendable, Hashable {
    /// Bundle id only. Default.
    case strict
    /// Also the app's name. Matches are shown as "Check First" and never preselected.
    case enhanced
}

/// Where an item came from. Decides which roots the engine allows it under.
public enum CleanableSource: Codable, Hashable, Sendable {
    case junk(JunkCategory)
    case largeFile
    case oldFile
    /// `copies` = number of files in the whole group. The engine always keeps at least one.
    case duplicate(groupID: String, copies: Int)
    case similarImage(groupID: String, copies: Int)
    case appBundle(bundleID: String)
    case appLeftover(bundleID: String)
    case orphan
}

/// What an item looked like when it was reviewed. Compared again right before deleting.
public struct ItemSnapshot: Codable, Hashable, Sendable {
    public let device: Int64
    public let inode: UInt64
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let size: Int64
    public let modified: Date

    public init(device: Int64, inode: UInt64, isDirectory: Bool, isSymlink: Bool, size: Int64, modified: Date) {
        self.device = device
        self.inode = inode
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.size = size
        self.modified = modified
    }

    /// `lstat` of the path (does not follow a final symlink). nil when missing.
    public static func capture(_ url: URL) -> ItemSnapshot? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let type = info.st_mode & S_IFMT
        let seconds = TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1_000_000_000
        return ItemSnapshot(
            device: Int64(info.st_dev),
            inode: UInt64(info.st_ino),
            isDirectory: type == S_IFDIR,
            isSymlink: type == S_IFLNK,
            size: Int64(info.st_size),
            modified: Date(timeIntervalSince1970: seconds)
        )
    }

    /// Same item as reviewed. Folders: same device, inode and type (apps keep writing into
    /// cache folders). Files and links: also the same size and modification date.
    public func matches(_ now: ItemSnapshot) -> Bool {
        guard device == now.device, inode == now.inode,
              isDirectory == now.isDirectory, isSymlink == now.isSymlink else { return false }
        if isDirectory { return true }
        return size == now.size && abs(modified.timeIntervalSince(now.modified)) < 0.001
    }
}

/// One thing the user may remove. `url` is always canonical (see `CleanerPath.canonical`).
public struct CleanableItem: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let url: URL
    public let name: String
    public let source: CleanableSource
    public let risk: CleanerRisk
    /// On-disk bytes (hard links counted once). Clone savings are not known here.
    public let allocatedBytes: Int64
    public let snapshot: ItemSnapshot
    public let ownerBundleID: String?
    public let note: String
    public let lastUsed: Date?

    public init(id: UUID = UUID(), url: URL, name: String? = nil, source: CleanableSource, risk: CleanerRisk,
                allocatedBytes: Int64, snapshot: ItemSnapshot, ownerBundleID: String? = nil,
                note: String = "", lastUsed: Date? = nil) {
        self.id = id
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.source = source
        self.risk = risk
        self.allocatedBytes = allocatedBytes
        self.snapshot = snapshot
        self.ownerBundleID = ownerBundleID
        self.note = note
        self.lastUsed = lastUsed
    }

    /// Builds an item for an existing path: canonicalises it, snapshots it and sizes it.
    /// nil when the path is missing or cannot be canonicalised.
    public static func make(url: URL, source: CleanableSource, risk: CleanerRisk, sizer: DirectorySizer,
                            name: String? = nil, ownerBundleID: String? = nil, note: String = "",
                            lastUsed: Date? = nil) async -> CleanableItem? {
        guard let canonical = CleanerPath.canonical(url),
              let snapshot = ItemSnapshot.capture(canonical) else { return nil }
        let totals = await sizer.size(of: canonical)
        return CleanableItem(url: canonical, name: name, source: source, risk: risk,
                             allocatedBytes: totals.allocated, snapshot: snapshot,
                             ownerBundleID: ownerBundleID, note: note, lastUsed: lastUsed)
    }
}

public enum DeletionMode: String, Codable, Sendable, Hashable {
    case trash, permanent
}

public enum DeletionSkipReason: String, Codable, CaseIterable, Sendable, Hashable {
    case notCanonical, symlinkInPath, outsideAllowedRoots, protectedPath, ignoredByUser, changedSinceScan,
         missing, ownerRunning, alreadyInTrash, permanentNotAllowed, appleApp, lastCopy, noPermission, failed

    public var message: String {
        switch self {
        case .notCanonical: "The path is not a plain absolute path."
        case .symlinkInPath: "A folder on the way is a link, so the real place could differ."
        case .outsideAllowedRoots: "Not in a place Cleaner removes things from."
        case .protectedPath: "Protected: system, iCloud, libraries or Ultra Mac's own data."
        case .ignoredByUser: "On your ignore list."
        case .changedSinceScan: "Changed since the scan. Scan again to include it."
        case .missing: "Already gone."
        case .ownerRunning: "Its app is open. Quit the app and try again."
        case .alreadyInTrash: "Already in the Trash. Use Empty Trash Items instead."
        case .permanentNotAllowed: "Only items already in the Trash are removed permanently."
        case .appleApp: "Apple apps are part of macOS."
        case .lastCopy: "The last copy is always kept."
        case .noPermission: "Needs an administrator. Drag it to the Trash in Finder."
        case .failed: "macOS refused."
        }
    }
}

public struct DeletionRecord: Codable, Hashable, Sendable, Identifiable {
    /// The `CleanableItem.id`.
    public let id: UUID
    public let originalPath: String
    /// Where it went in the Trash. nil for permanent deletes and dry runs.
    public let trashedPath: String?
    public let bytes: Int64

    public init(id: UUID, originalPath: String, trashedPath: String?, bytes: Int64) {
        self.id = id
        self.originalPath = originalPath
        self.trashedPath = trashedPath
        self.bytes = bytes
    }
}

public struct DeletionSkip: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let path: String
    public let reason: DeletionSkipReason
    public let detail: String

    public init(id: UUID, path: String, reason: DeletionSkipReason, detail: String = "") {
        self.id = id
        self.path = path
        self.reason = reason
        self.detail = detail
    }
}

public struct DeletionReport: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let date: Date
    public let mode: DeletionMode
    public let dryRun: Bool
    public var removed: [DeletionRecord]
    public var skipped: [DeletionSkip]

    public init(id: UUID = UUID(), date: Date = Date(), mode: DeletionMode, dryRun: Bool,
                removed: [DeletionRecord] = [], skipped: [DeletionSkip] = []) {
        self.id = id
        self.date = date
        self.mode = mode
        self.dryRun = dryRun
        self.removed = removed
        self.skipped = skipped
    }

    public var bytesFreed: Int64 { removed.reduce(0) { $0 + $1.bytes } }
    public var canUndo: Bool { !dryRun && mode == .trash && removed.contains { $0.trashedPath != nil } }
}

/// Moves an item to a trash and says where it went.
public protocol Trashing: Sendable {
    func trash(_ url: URL) throws -> URL
}

public protocol RunningAppChecking: Sendable {
    func isRunning(bundleID: String) -> Bool
}

/// Kept for API stability; pages are `CleanerPage`. The Cleaner's pages, in toolbar order.
public enum CleanerSection: String, CaseIterable, Sendable, Hashable {
    case overview, files, apps, space, system, settings
    public var title: String {
        switch self {
        case .overview: "Overview"
        case .files: "Files"
        case .apps: "Apps"
        case .space: "Space"
        case .system: "System"
        case .settings: "Settings"
        }
    }
}

/// Saved as JSON under `CleanerSettings.key`.
public struct CleanerSettings: Codable, Hashable, Sendable {
    public static let key = "funmac.cleaner.settings"

    /// Absolute paths never offered for removal (the item or anything inside it).
    public var ignoredPaths: [String]
    public var selectedCategories: Set<JunkCategory>
    public var largeFileMinMB: Int
    public var oldFileDays: Int
    /// Absolute folders searched for duplicates. Empty means Downloads, Documents and Desktop.
    public var duplicateRoots: [String]
    public var duplicateMinKB: Int
    public var findSimilarImages: Bool
    public var matchTier: MatchTier
    /// Whether the Applications page asks each app's update feed. Off means "Unknown" with no request.
    public var checkUpdatesOnline: Bool
    /// `ProtectionFinding.id` values the user chose to hide.
    public var ignoredFindingIDs: [String]

    public init(
        ignoredPaths: [String] = [],
        selectedCategories: Set<JunkCategory> = Set(JunkCategory.allCases.filter(\.selectedByDefault)),
        largeFileMinMB: Int = 100,
        oldFileDays: Int = 365,
        duplicateRoots: [String] = [],
        duplicateMinKB: Int = 100,
        findSimilarImages: Bool = true,
        matchTier: MatchTier = .strict,
        checkUpdatesOnline: Bool = true,
        ignoredFindingIDs: [String] = []
    ) {
        self.ignoredPaths = ignoredPaths
        self.selectedCategories = selectedCategories
        self.largeFileMinMB = largeFileMinMB
        self.oldFileDays = oldFileDays
        self.duplicateRoots = duplicateRoots
        self.duplicateMinKB = duplicateMinKB
        self.findSimilarImages = findSimilarImages
        self.matchTier = matchTier
        self.checkUpdatesOnline = checkUpdatesOnline
        self.ignoredFindingIDs = ignoredFindingIDs
    }

    private enum CodingKeys: String, CodingKey {
        case ignoredPaths, selectedCategories, largeFileMinMB, oldFileDays, duplicateRoots, duplicateMinKB,
             findSimilarImages, matchTier, checkUpdatesOnline, ignoredFindingIDs
    }

    /// Settings saved before a field existed keep their values; missing fields take the init defaults.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = CleanerSettings()
        ignoredPaths = try container.decodeIfPresent([String].self, forKey: .ignoredPaths) ?? fallback.ignoredPaths
        selectedCategories = try container.decodeIfPresent(Set<JunkCategory>.self, forKey: .selectedCategories)
            ?? fallback.selectedCategories
        largeFileMinMB = try container.decodeIfPresent(Int.self, forKey: .largeFileMinMB) ?? fallback.largeFileMinMB
        oldFileDays = try container.decodeIfPresent(Int.self, forKey: .oldFileDays) ?? fallback.oldFileDays
        duplicateRoots = try container.decodeIfPresent([String].self, forKey: .duplicateRoots) ?? fallback.duplicateRoots
        duplicateMinKB = try container.decodeIfPresent(Int.self, forKey: .duplicateMinKB) ?? fallback.duplicateMinKB
        findSimilarImages = try container.decodeIfPresent(Bool.self, forKey: .findSimilarImages) ?? fallback.findSimilarImages
        matchTier = try container.decodeIfPresent(MatchTier.self, forKey: .matchTier) ?? fallback.matchTier
        checkUpdatesOnline = try container.decodeIfPresent(Bool.self, forKey: .checkUpdatesOnline) ?? fallback.checkUpdatesOnline
        ignoredFindingIDs = try container.decodeIfPresent([String].self, forKey: .ignoredFindingIDs) ?? fallback.ignoredFindingIDs
    }
}
