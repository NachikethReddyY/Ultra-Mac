import Darwin
import Foundation

public enum CleanerPath {
    /// `realpath(3)` of an existing path. nil when it does not exist.
    public static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// The canonical form of `url`: absolute, no `.`/`..` components, parent folder fully
    /// resolved with `realpath`, last component kept as is (so a symlink item stays the link,
    /// never its target). nil for relative paths, `/`, dot components, or an unresolvable parent.
    public static func canonical(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let path = url.path
        guard path.hasPrefix("/"), path != "/" else { return nil }
        let components = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !components.isEmpty, !components.contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        let name = String(components.last!)
        let parent = "/" + components.dropLast().joined(separator: "/")
        guard let resolvedParent = realPath(parent) else { return nil }
        let base = resolvedParent == "/" ? "" : resolvedParent
        return URL(fileURLWithPath: base + "/" + name)
    }

    /// Path components compared case-insensitively after Unicode canonical composition (APFS default).
    static func key(_ url: URL) -> [String] {
        url.standardizedFileURL.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).precomposedStringWithCanonicalMapping.lowercased() }
    }

    /// True when `child` is strictly inside `parent`.
    public static func isInside(_ child: URL, _ parent: URL) -> Bool {
        let c = key(child), p = key(parent)
        return c.count > p.count && Array(c.prefix(p.count)) == p
    }

    public static func isSameOrInside(_ child: URL, _ parent: URL) -> Bool {
        key(child) == key(parent) || isInside(child, parent)
    }

    /// Number of components between `parent` and `child` (1 = direct child). nil when not inside.
    public static func depth(of child: URL, in parent: URL) -> Int? {
        guard isInside(child, parent) else { return nil }
        return key(child).count - key(parent).count
    }

    /// `~/…` for display.
    public static func display(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}
