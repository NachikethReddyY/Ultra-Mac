import Foundation

public enum MaintenanceAction: Hashable, Sendable {
    case openURL(URL)                 // System Settings panes
    case openPage(CleanerPage)
    case showProcesses
    case info
}

public struct MaintenanceTask: Identifiable, Hashable, Sendable {
    public let id: String
    public let symbol: String
    public let title: String
    public let detail: String
    public let actionTitle: String?   // nil for .info
    public let action: MaintenanceAction

    public init(id: String, symbol: String, title: String, detail: String, actionTitle: String?, action: MaintenanceAction) {
        self.id = id
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.actionTitle = actionTitle
        self.action = action
    }
}

public struct MaintenanceFacts: Hashable, Sendable {
    public var uptimeDays: Double = 0
    public var freeBytes: Int64 = 0
    public var totalBytes: Int64 = 0
    public var trashBytes: Int64 = 0
    public var pressure: MemoryPressure = .normal
    public var swapUsed: UInt64 = 0
    public var enabledStartupItems: Int = 0
    public var hasFullDiskAccess: Bool = true
    public var macOSUpdatesAvailable: Int? = nil
    public var busyApps: [String] = []    // regular apps at >= 80 % CPU
    public init() {}

    /// Days since boot (sysctl kern.boottime). 0 when the boot time cannot be read.
    public static func uptimeDays(now: Date = Date()) -> Double {
        var boot = timeval()
        var size = MemoryLayout<timeval>.stride
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return 0 }
        let booted = Double(boot.tv_sec) + Double(boot.tv_usec) / 1_000_000
        return max(0, now.timeIntervalSince1970 - booted) / 86_400
    }

    /// Updates Software Update reports as waiting. Nil when the key or the file is missing.
    public static func macOSUpdatesAvailable(plist: URL = URL(fileURLWithPath:
        "/Library/Preferences/com.apple.SoftwareUpdate.plist")) -> Int? {
        guard let data = try? Data(contentsOf: plist),
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = object as? [String: Any]
        else { return nil }
        return (dictionary["LastRecommendedUpdatesAvailable"] as? NSNumber)?.intValue
    }
}

public enum SettingsLinks {
    public static let loginItems = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
    public static let fullDiskAccess = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    public static let softwareUpdate = URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!
    public static let network = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")!
}

/// Turns the facts about the Mac into suggestions. Each suggestion has a real action or none at all.
public enum MaintenanceAdvisor {
    private static let lowDiskFraction = 10          // free < total / 10
    private static let lowDiskFloor: Int64 = 20_000_000_000
    private static let swapLimit: UInt64 = 2_147_483_648
    private static let trashLimit: Int64 = 1_073_741_824
    private static let startupLimit = 10
    private static let restartDays = 7.0

    /// Pure. Fixed order: macOS updates, Full Disk Access, low disk, memory, busy apps, trash, login items, restart.
    public static func tasks(_ facts: MaintenanceFacts) -> [MaintenanceTask] {
        var result: [MaintenanceTask] = []
        let updates = facts.macOSUpdatesAvailable ?? 0
        if updates > 0 {
            result.append(MaintenanceTask(
                id: "macosUpdates", symbol: "arrow.down.circle", title: "Install macOS Updates",
                detail: "\(updates) \(updates == 1 ? "update" : "updates") waiting in Software Update.",
                actionTitle: "Open Settings", action: .openURL(SettingsLinks.softwareUpdate)))
        }
        if !facts.hasFullDiskAccess {
            result.append(MaintenanceTask(
                id: "fullDiskAccess", symbol: "lock.open", title: "Allow Full Disk Access",
                detail: "Some caches and mail downloads can’t be checked without it.",
                actionTitle: "Open Settings", action: .openURL(SettingsLinks.fullDiskAccess)))
        }
        let lowDisk = facts.totalBytes > 0
            && (facts.freeBytes < facts.totalBytes / Int64(lowDiskFraction) || facts.freeBytes < lowDiskFloor)
        if lowDisk {
            result.append(MaintenanceTask(
                id: "lowDisk", symbol: "internaldrive", title: "Your Disk Is Almost Full",
                detail: "\(CleanerFormat.bytes(facts.freeBytes)) free. macOS needs room for updates and swap.",
                actionTitle: "Open Disk Analyzer", action: .openPage(.diskAnalyzer)))
        }
        if facts.pressure == .warning || facts.pressure == .critical || facts.swapUsed > swapLimit {
            result.append(MaintenanceTask(
                id: "memory", symbol: "memorychip", title: "Memory Is Under Pressure",
                detail: "Quitting apps you are not using gives memory back.",
                actionTitle: "Show Processes", action: .showProcesses))
        }
        if let first = facts.busyApps.first {
            let count = facts.busyApps.count
            result.append(MaintenanceTask(
                id: "busyApps", symbol: "flame",
                title: count == 1 ? "\(first) Is Very Busy" : "\(count) Apps Are Very Busy",
                detail: "It has used most of a processor core for a while.",
                actionTitle: "Show Processes", action: .showProcesses))
        }
        if facts.trashBytes >= trashLimit {
            result.append(MaintenanceTask(
                id: "trash", symbol: "trash", title: "Empty the Trash",
                detail: "\(CleanerFormat.bytes(facts.trashBytes)) is still in the Trash.",
                actionTitle: "Review…", action: .openPage(.cleanup)))
        }
        if facts.enabledStartupItems >= startupLimit {
            result.append(MaintenanceTask(
                id: "startup", symbol: "person.badge.clock", title: "Review Login Items",
                detail: "\(facts.enabledStartupItems) programs start when you log in.",
                actionTitle: "Open Settings", action: .openURL(SettingsLinks.loginItems)))
        }
        if facts.uptimeDays >= restartDays {
            result.append(MaintenanceTask(
                id: "restart", symbol: "restart", title: "Restart Your Mac",
                detail: "It has been running for \(Int(facts.uptimeDays)) days. A restart finishes updates and clears temporary files.",
                actionTitle: nil, action: .info))
        }
        return result
    }
}
