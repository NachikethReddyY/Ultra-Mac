import Foundation

/// Pure name matching between an app's identity and file names found in the user's library.
/// Matching is case-insensitive. Strict matches use the bundle id; enhanced matches also use the app name.
public enum LeftoverMatcher {
    private static let suffixes = [".plist", ".savedState", ".binarycookies"]
    private static let uuidTail = "\\.[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"
    private static let genericNames: Set<String> = [
        "google", "microsoft", "apple", "adobe", "mozilla", "helper", "update", "updater", "settings",
        "support", "library", "system", "service", "services", "agent", "daemon", "launcher",
        "installer", "uninstaller", "plugin", "plugins",
    ]

    /// File name without `.plist`, `.savedState`, `.binarycookies`, and without the
    /// `.<UUID>` part of ByHost names (`com.x.y.<UUID>.plist` -> `com.x.y`).
    public static func stem(of fileName: String) -> String {
        var name = fileName
        for suffix in suffixes where name.lowercased().hasSuffix(suffix.lowercased()) {
            name.removeLast(suffix.count)
            break
        }
        if let range = name.range(of: uuidTail, options: .regularExpression) {
            name.removeSubrange(range)
        }
        return name
    }

    /// Reverse-DNS with at least three components of `[A-Za-z0-9-]`, e.g. `com.example.App`.
    public static func looksLikeBundleID(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { c in (c.isASCII && (c.isLetter || c.isNumber)) || c == "-" }
        }
    }

    /// The tier that matched, or nil.
    public static func match(fileName: String, bundleID: String, appName: String, tier: MatchTier) -> MatchTier? {
        let id = bundleID.lowercased()
        guard id.count >= 5, !id.hasPrefix("com.apple.") else { return nil }
        let name = stem(of: fileName)
        if strictMatch(name, id: id) { return .strict }
        guard tier == .enhanced else { return nil }
        let wanted = normalised(appName)
        guard wanted.count >= 5, !genericNames.contains(wanted), normalised(name) == wanted else { return nil }
        return .enhanced
    }

    /// `rest` of a `TEAMID.rest` stem, where TEAMID is 10 uppercase letters or digits. nil otherwise.
    static func withoutTeamPrefix(_ text: String) -> String? {
        let parts = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 10,
              parts[0].allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else { return nil }
        return String(parts[1])
    }

    private static func strictMatch(_ stem: String, id: String) -> Bool {
        let s = stem.lowercased()
        if s == id || s.hasPrefix(id + ".") { return true }
        guard let rest = withoutTeamPrefix(stem)?.lowercased() else { return false }
        if rest == id || rest.hasPrefix(id + ".") { return true }
        return rest.split(separator: ".").count >= 2 && id.hasSuffix("." + rest)
    }

    private static func normalised(_ text: String) -> String {
        text.lowercased().filter { !" -_".contains($0) }
    }
}
