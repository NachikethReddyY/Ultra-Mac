import Foundation

public enum JunkGroup: String, CaseIterable, Hashable, Sendable, Identifiable {
    case appJunk, developer, packageManagers, downloads, backups, trash
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .appJunk: "App Caches and Logs"
        case .developer: "Developer Tools"
        case .packageManagers: "Package Manager Caches"
        case .downloads: "Old Downloads"
        case .backups: "Device Backups"
        case .trash: "Trash"
        }
    }
    public var symbol: String {
        switch self {
        case .appJunk: "shippingbox"
        case .developer: "hammer"
        case .packageManagers: "terminal"
        case .downloads: "arrow.down.circle"
        case .backups: "iphone"
        case .trash: "trash"
        }
    }
    public var categories: [JunkCategory] {
        switch self {
        case .appJunk: [.userCaches, .userLogs]
        case .developer: [.xcodeDerivedData, .xcodeDeviceSupport, .xcodeArchives, .simulatorCaches]
        case .packageManagers: [.homebrewCache, .npmCache, .pipCache, .yarnCache, .cocoaPodsCache, .gradleCache]
        case .downloads: [.oldInstallers, .partialDownloads, .mailDownloads]
        case .backups: [.iosBackups]
        case .trash: [.trash]
        }
    }
    public static func group(of category: JunkCategory) -> JunkGroup {
        switch category {
        case .userCaches, .userLogs: .appJunk
        case .xcodeDerivedData, .xcodeDeviceSupport, .xcodeArchives, .simulatorCaches: .developer
        case .homebrewCache, .npmCache, .pipCache, .yarnCache, .cocoaPodsCache, .gradleCache: .packageManagers
        case .oldInstallers, .partialDownloads, .mailDownloads: .downloads
        case .iosBackups: .backups
        case .trash: .trash
        }
    }
    /// Highest risk among the group's categories.
    public var risk: CleanerRisk {
        categories.map(\.risk).max() ?? .safe
    }
}

public enum GroupSelection: Sendable, Hashable { case none, some, all }

public extension JunkGroup {
    /// Selection over the group's categories that are in `nonEmpty`. `.none` when none of them is non-empty.
    func selection(selected: Set<JunkCategory>, nonEmpty: Set<JunkCategory>) -> GroupSelection {
        let relevant = categories.filter { nonEmpty.contains($0) }
        guard !relevant.isEmpty else { return .none }
        let chosen = relevant.filter { selected.contains($0) }.count
        if chosen == 0 { return .none }
        return chosen == relevant.count ? .all : .some
    }
}
