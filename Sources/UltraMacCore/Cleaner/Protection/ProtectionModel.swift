import Foundation

/// What kind of thing a protection finding is about.
public enum FindingKind: String, Codable, CaseIterable, Sendable, Hashable {
    case loginProgram, browserExtension, app, browserPolicy, networkProxy

    public var title: String {
        switch self {
        case .loginProgram: "Login Programs"
        case .browserExtension: "Browser Extensions"
        case .app: "Apps"
        case .browserPolicy: "Browser Policies"
        case .networkProxy: "Network"
        }
    }

    public var symbol: String {
        switch self {
        case .loginProgram: "person.badge.clock"
        case .browserExtension: "puzzlepiece.extension"
        case .app: "app.dashed"
        case .browserPolicy: "building.columns"
        case .networkProxy: "network"
        }
    }
}

/// How strongly a finding stands out. Never a verdict of malware: only "worth a look" or "likely adware".
public enum FindingLevel: Int, Codable, Comparable, Sendable, Hashable {
    case worthALook = 0, likelyAdware = 1

    public var title: String {
        switch self {
        case .worthALook: "Worth a Look"
        case .likelyAdware: "Likely Adware"
        }
    }

    public static func < (lhs: FindingLevel, rhs: FindingLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// One thing Protection wants the user to look at. Read-only; the only action is moving a user login agent to the Trash.
public struct ProtectionFinding: Identifiable, Hashable, Sendable {
    public let id: String            // "\(kind.rawValue):\(stable path or key)"
    public let kind: FindingKind
    public let level: FindingLevel
    public let title: String
    public let subtitle: String
    public let reasons: [String]     // at least one, full sentences
    public let revealURL: URL?
    public let removableURL: URL?    // only for plists directly in ~/Library/LaunchAgents
    public let appBundleID: String?  // only for kind == .app

    public init(id: String, kind: FindingKind, level: FindingLevel, title: String, subtitle: String,
                reasons: [String], revealURL: URL?, removableURL: URL?, appBundleID: String?) {
        self.id = id
        self.kind = kind
        self.level = level
        self.title = title
        self.subtitle = subtitle
        self.reasons = reasons
        self.revealURL = revealURL
        self.removableURL = removableURL
        self.appBundleID = appBundleID
    }
}

public enum SignatureStatus: Hashable, Sendable {
    case apple, appStore, developerID(team: String), adHoc, unsigned, invalid, unreadable
}

public struct SignatureInfo: Hashable, Sendable {
    public let status: SignatureStatus
    public let isNotarized: Bool?    // nil when unknown
    public let isQuarantined: Bool

    public init(status: SignatureStatus, isNotarized: Bool?, isQuarantined: Bool) {
        self.status = status
        self.isNotarized = isNotarized
        self.isQuarantined = isQuarantined
    }
}

public protocol SignatureReading: Sendable {
    func read(_ url: URL) -> SignatureInfo
}

public enum ProtectionRules {
    /// Lower-case adware family names from public security research.
    public static let adwareNames: [String] = [
        "genieo", "vsearch", "pirrit", "bundlore", "shlayer", "adload",
        "searchmine", "maxofferdeal", "mughthesec", "crossrider", "installcore",
    ]

    /// First adware family name contained in `text` (case-insensitive), lower-cased.
    public static func adwareMatch(_ text: String) -> String? {
        let lowered = text.lowercased()
        return adwareNames.first { lowered.contains($0) }
    }

    /// The reason line shown for an adware name match.
    static func adwareReason(_ match: String) -> String {
        "Its name matches adware reported by security researchers (\(match.prefix(1).uppercased() + match.dropFirst()))."
    }

    public static let scriptRunners: Set<String> = ["sh", "bash", "zsh", "python", "python3", "perl", "ruby", "osascript", "curl", "node"]
    public static let unusualPrefixes: [String] = ["/tmp/", "/private/tmp/", "/var/folders/", "/private/var/folders/", "/Users/Shared/"]
    public static let storeUpdateHosts: Set<String> = ["clients2.google.com", "edge.microsoft.com", "update.googleapis.com"]
    public static let riskyExtensionPermissions: Set<String> = ["proxy", "management", "debugger"]
}
