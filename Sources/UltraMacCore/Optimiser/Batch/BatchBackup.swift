import Foundation
import CryptoKit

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
    public func save(_ original: URL, relativePath: String, result: URL) throws -> URL {
        let destination = folder.appendingPathComponent("files", isDirectory: true).appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Task.checkCancellation()
        try FileManager.default.copyItem(at: original, to: destination)
        var saved = false
        defer { if !saved { try? FileManager.default.removeItem(at: destination) } }
        var entry = BatchBackupEntry(
            originalPath: original.path,
            backupPath: destination.path,
            finalPath: original.path,
            bytes: BatchFileSignature(url: destination)?.size ?? 0,
            date: Date()
        )
        entry.resultDigest = try Self.digest(result)
        entry.backupDigest = try Self.digest(destination)
        recorded.append(entry)
        do {
            try writeManifest()
            saved = true
            return destination
        } catch {
            recorded.removeLast()
            throw error
        }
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

    /// Stream large movies instead of loading them into memory.
    private static func digest(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let block = try handle.read(upToCount: 1024 * 1024), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
        }
        return Data(hash.finalize())
    }

    /// Legacy manifests lack digests. Leave existing files alone in that case.
    public static func restore(manifest: URL) -> (restored: Int, skipped: [String]) {
        guard let entries = try? load(manifest: manifest) else { return (0, []) }
        let fm = FileManager.default
        var restored = 0
        var skipped: [String] = []
        for entry in entries {
            let original = URL(fileURLWithPath: entry.originalPath)
            let final = URL(fileURLWithPath: entry.finalPath)
            let backup = URL(fileURLWithPath: entry.backupPath)
            let converted = original.path != final.path
            let temp = original.deletingLastPathComponent().appendingPathComponent(".ultramac-restore-\(UUID().uuidString)")
            defer { try? fm.removeItem(at: temp) }
            do {
                guard let backupInfo = BatchScanner.lstatInfo(backup), backupInfo.st_mode & S_IFMT == S_IFREG,
                      backupInfo.st_size == entry.bytes else { throw CocoaError(.fileReadCorruptFile) }
                try fm.copyItem(at: backup, to: temp)
                if let expected = entry.backupDigest, try digest(temp) != expected {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let before = BatchFileSignature(url: final)
                if before != nil {
                    guard let info = BatchScanner.lstatInfo(final), info.st_mode & S_IFMT == S_IFREG,
                          FileFactsReader.hasMarker(final), let expected = entry.resultDigest,
                          try digest(final) == expected else {
                        skipped.append(entry.originalPath)
                        continue
                    }
                }
                guard (!converted || BatchFileSignature(url: original) == nil),
                      BatchFileSignature(url: final) == before else {
                    skipped.append(entry.originalPath)
                    continue
                }
                if !converted, before != nil {
                    _ = try fm.replaceItemAt(original, withItemAt: temp)
                } else {
                    try fm.moveItem(at: temp, to: original)
                }
                if converted, before != nil, BatchFileSignature(url: final) == before {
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
    var resultDigest: Data?
    var backupDigest: Data?

    public init(originalPath: String, backupPath: String, finalPath: String, bytes: Int64, date: Date) {
        self.originalPath = originalPath
        self.backupPath = backupPath
        self.finalPath = finalPath
        self.bytes = bytes
        self.date = date
    }
}
