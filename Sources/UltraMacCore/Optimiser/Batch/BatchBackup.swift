import Foundation

/// Keeps a copy of every original a batch run replaces, and can put them back.
/// Each run gets its own folder with a `manifest.json` listing the copies.
public actor BatchBackup {
    public static var defaultRoot: URL {
        URL.applicationSupportDirectory.appendingPathComponent("FunMac/Optimiser/Backups", isDirectory: true)
    }

    /// This run's folder: `<root>/<yyyy-MM-dd HH.mm.ss>` (a ` 2`, ` 3` suffix if taken). Created lazily.
    public let folder: URL
    private var recorded: [BatchBackupEntry] = []

    public init(root: URL = BatchBackup.defaultRoot, date: Date = Date()) {
        let base = Self.stamp(for: date)
        var candidate = root.appendingPathComponent(base, isDirectory: true)
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = root.appendingPathComponent("\(base) \(suffix)", isDirectory: true)
            suffix += 1
        }
        folder = candidate
    }

    public nonisolated var manifestURL: URL { folder.appendingPathComponent("manifest.json") }

    /// Copies `original` to `folder/files/<relativePath>` and records it in `folder/manifest.json`.
    public func save(_ original: URL, relativePath: String) throws -> URL {
        let destination = folder.appendingPathComponent("files", isDirectory: true).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: original, to: destination)
        recorded.append(BatchBackupEntry(
            originalPath: original.path,
            backupPath: destination.path,
            finalPath: original.path,
            bytes: BatchFileSignature(url: destination)?.size ?? 0,
            date: Date()
        ))
        try writeManifest()
        return destination
    }

    /// Records where the result ended up when the name changed.
    public func recordFinal(originalPath: String, finalPath: String) {
        for index in recorded.indices where recorded[index].originalPath == originalPath {
            recorded[index].finalPath = finalPath
        }
        try? writeManifest()
    }

    public func entries() -> [BatchBackupEntry] { recorded }

    public static func load(manifest: URL) throws -> [BatchBackupEntry] {
        try JSONDecoder().decode([BatchBackupEntry].self, from: Data(contentsOf: manifest))
    }

    /// Puts originals back. A file that is in the way is replaced only if it still carries the optimised
    /// marker (so later edits by the user are never overwritten); anything else is listed in `skipped`.
    public static func restore(manifest: URL) -> (restored: Int, skipped: [String]) {
        guard let entries = try? load(manifest: manifest) else { return (0, []) }
        let fm = FileManager.default
        var restored = 0
        var skipped: [String] = []
        for entry in entries {
            let original = URL(fileURLWithPath: entry.originalPath)
            let final = URL(fileURLWithPath: entry.finalPath)
            let backup = URL(fileURLWithPath: entry.backupPath)
            let blocked = [original, final].contains { fm.fileExists(atPath: $0.path) && !FileFactsReader.hasMarker($0) }
            guard !blocked, fm.fileExists(atPath: backup.path) else {
                skipped.append(entry.originalPath)
                continue
            }
            do {
                // Copy beside the original first, so a failed copy never costs the optimised file.
                let temp = original.deletingLastPathComponent().appendingPathComponent(".ultramac-restore-\(UUID().uuidString)")
                try fm.copyItem(at: backup, to: temp)
                if fm.fileExists(atPath: original.path) {
                    _ = try fm.replaceItemAt(original, withItemAt: temp)
                } else {
                    try fm.moveItem(at: temp, to: original)
                }
                if final.path != original.path, fm.fileExists(atPath: final.path) {
                    try fm.removeItem(at: final)
                }
                restored += 1
            } catch {
                skipped.append(entry.originalPath)
            }
        }
        return (restored, skipped)
    }

    /// Manifest URLs of every run under `root`, newest first.
    public static func runs(root: URL = BatchBackup.defaultRoot) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        return items
            .map { $0.appendingPathComponent("manifest.json") }
            .filter { fm.fileExists(atPath: $0.path) }
            .sorted { $0.deletingLastPathComponent().lastPathComponent > $1.deletingLastPathComponent().lastPathComponent }
    }

    /// Removes one run's folder (its manifest and copies).
    public static func deleteRun(manifest: URL) throws {
        try FileManager.default.removeItem(at: manifest.deletingLastPathComponent())
    }

    private func writeManifest() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try encoder.encode(recorded).write(to: manifestURL, options: .atomic)
    }

    private static func stamp(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: date)
    }
}

public struct BatchBackupEntry: Codable, Hashable, Sendable {
    public var originalPath: String
    public var backupPath: String
    public var finalPath: String
    public var bytes: Int64
    public var date: Date

    public init(originalPath: String, backupPath: String, finalPath: String, bytes: Int64, date: Date) {
        self.originalPath = originalPath
        self.backupPath = backupPath
        self.finalPath = finalPath
        self.bytes = bytes
        self.date = date
    }
}
