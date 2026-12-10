import Foundation

/// Where a launch agent or daemon is installed.
public enum StartupScope: String, Codable, CaseIterable, Sendable, Hashable {
    case userAgent, allUsersAgent, systemDaemon

    public var title: String {
        switch self {
        case .userAgent: "Your Login Agents"
        case .allUsersAgent: "Agents for All Users"
        case .systemDaemon: "System Daemons"
        }
    }
}

/// One launchd property list, read without loading or changing it.
public struct StartupItem: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let label: String
    public let program: String?        // Program, or ProgramArguments[0]
    public let scope: StartupScope
    public let isDisabled: Bool        // plist "Disabled" == true
    public let runsAtLoad: Bool
    public let keepsAlive: Bool        // KeepAlive true or a dictionary
}

/// Read-only listing of launch agents and daemons. Nothing here loads, unloads or edits a job.
public enum StartupItems {
    public static func standardRoots(home: URL) -> [(URL, StartupScope)] {
        [
            (home.appendingPathComponent("Library/LaunchAgents", isDirectory: true), .userAgent),
            (URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true), .allUsersAgent),
            (URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true), .systemDaemon),
        ]
    }

    /// Items sorted by scope, then label. Unreadable folders and plists without a Label are skipped.
    public static func list(roots: [(URL, StartupScope)]) -> [StartupItem] {
        let items = roots.flatMap { pair in plists(in: pair.0, scope: pair.1) }
        return items.sorted { lhs, rhs in
            let lhsScope = StartupScope.allCases.firstIndex(of: lhs.scope) ?? 0
            let rhsScope = StartupScope.allCases.firstIndex(of: rhs.scope) ?? 0
            if lhsScope != rhsScope { return lhsScope < rhsScope }
            if lhs.label != rhs.label { return lhs.label < rhs.label }
            return lhs.id < rhs.id
        }
    }

    private static func plists(in root: URL, scope: StartupScope) -> [StartupItem] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return names
            .filter { $0.hasSuffix(".plist") }
            .sorted()
            .compactMap { item(at: root.appendingPathComponent($0), scope: scope) }
    }

    private static func item(at url: URL, scope: StartupScope) -> StartupItem? {
        guard let data = try? Data(contentsOf: url),
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let plist = object as? [String: Any],
              let label = plist["Label"] as? String, !label.isEmpty
        else { return nil }
        let arguments = plist["ProgramArguments"] as? [String]
        let program = (plist["Program"] as? String) ?? arguments?.first
        let keepAlive: Any = plist["KeepAlive"] ?? false
        let keepsAlive = (keepAlive as? Bool) == true || keepAlive is [String: Any]
        return StartupItem(
            url: url,
            label: label,
            program: program,
            scope: scope,
            isDisabled: (plist["Disabled"] as? Bool) ?? false,
            runsAtLoad: (plist["RunAtLoad"] as? Bool) ?? false,
            keepsAlive: keepsAlive
        )
    }
}
