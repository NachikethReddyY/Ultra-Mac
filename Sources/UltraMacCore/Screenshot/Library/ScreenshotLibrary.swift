import CoreGraphics
import Foundation
import GRDB

/// One capture in the library: its file, where it came from, and the text read from it.
public struct LibraryShot: Identifiable, Equatable, Sendable, Codable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "shots"

    public var id: String
    public var createdAt: Date
    public var appName: String?
    public var width: Int
    public var height: Int
    /// The file's path inside the library's `files` folder.
    public var fileName: String
    /// The recognized lines in reading order, one per line.
    public var ocrText: String
    /// QR and barcode payloads, one per line.
    public var codes: String
    /// The on-device model's title, when it ran.
    public var summary: String?

    public init(
        id: String = UUID().uuidString, createdAt: Date, appName: String?, width: Int, height: Int,
        fileName: String, ocrText: String, codes: String, summary: String?
    ) {
        self.id = id
        self.createdAt = createdAt
        self.appName = appName
        self.width = width
        self.height = height
        self.fileName = fileName
        self.ocrText = ocrText
        self.codes = codes
        self.summary = summary
    }

    /// The text that gets copied for this shot: the lines, then any codes.
    public var copyableText: String {
        codes.isEmpty ? ocrText : (ocrText.isEmpty ? codes : ocrText + "\n\n" + codes)
    }
}

/// A search hit: the shot, and a short excerpt around the match.
public struct LibraryHit: Identifiable, Equatable, Sendable {
    public var shot: LibraryShot
    public var snippet: String?
    public var id: String { shot.id }
}

/// Every capture, kept with the text read from it, so screenshots can be found by
/// what they show. Files live in `files/yyyy-MM/` beside `library.sqlite`, which
/// has a full-text index over the text, the title and the app name.
public final class ScreenshotLibrary: Sendable {
    public let directory: URL
    public let filesDirectory: URL
    private let queue: DatabaseQueue

    public init(directory: URL) throws {
        self.directory = directory
        filesDirectory = directory.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(
            at: filesDirectory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        queue = try DatabaseQueue(path: directory.appendingPathComponent("library.sqlite").path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: LibraryShot.databaseTableName) { t in
                t.primaryKey("id", .text)
                t.column("createdAt", .datetime).notNull().indexed()
                t.column("appName", .text)
                t.column("width", .integer).notNull()
                t.column("height", .integer).notNull()
                t.column("fileName", .text).notNull()
                t.column("ocrText", .text).notNull()
                t.column("codes", .text).notNull()
                t.column("summary", .text)
            }
            // Kept in step with `shots` by triggers GRDB installs.
            try db.create(virtualTable: "shots_fts", using: FTS5()) { t in
                t.synchronize(withTable: LibraryShot.databaseTableName)
                t.tokenizer = .unicode61(diacritics: .remove)
                t.column("ocrText")
                t.column("summary")
                t.column("appName")
                t.column("codes")
            }
        }
        try migrator.migrate(queue)
    }

    public static func defaultDirectory() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return support.appendingPathComponent("FunMac/Screenshots", isDirectory: true)
    }

    public static func openDefault() throws -> ScreenshotLibrary {
        try ScreenshotLibrary(directory: defaultDirectory())
    }

    // MARK: files

    /// A new, unused file path for a capture taken at `date`, as a path relative
    /// to `filesDirectory`, in a folder per month.
    public static func newFileName(date: Date, fileExtension: String, id: String = UUID().uuidString) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let month = String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
        let stamp = String(
            format: "%04d%02d%02d-%02d%02d%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0
        )
        return "\(month)/\(stamp)-\(id.prefix(8)).\(fileExtension)"
    }

    public func url(for fileName: String) -> URL {
        filesDirectory.appendingPathComponent(fileName)
    }

    public func url(for shot: LibraryShot) -> URL {
        url(for: shot.fileName)
    }

    // MARK: records

    public func add(_ shot: LibraryShot) throws {
        try queue.write { try shot.insert($0) }
    }

    public func count() throws -> Int {
        try queue.read { try LibraryShot.fetchCount($0) }
    }

    public func recent(limit: Int = 200) throws -> [LibraryShot] {
        try queue.read { db in
            try LibraryShot.order(Column("createdAt").desc).limit(limit).fetchAll(db)
        }
    }

    /// Shots whose text, title, app or codes contain every word of `query`, as
    /// prefixes ("inv tot" finds "Invoice total"), best match first. An empty
    /// query lists the most recent.
    public func search(_ query: String, limit: Int = 200) throws -> [LibraryHit] {
        guard let pattern = Self.pattern(for: query) else {
            return try recent(limit: limit).map { LibraryHit(shot: $0, snippet: nil) }
        }
        return try queue.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT shots.*, snippet(shots_fts, 0, '', '', '…', 10) AS hitSnippet
                FROM shots
                JOIN shots_fts ON shots_fts.rowid = shots.rowid
                WHERE shots_fts MATCH ?
                ORDER BY bm25(shots_fts, 1.0, 2.0, 0.5, 1.0), shots.createdAt DESC
                LIMIT ?
                """, arguments: [pattern, limit])
            return try rows.map { row in
                let snippet: String? = row["hitSnippet"]
                return LibraryHit(
                    shot: try LibraryShot(row: row),
                    snippet: snippet.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
                )
            }
        }
    }

    /// The FTS5 pattern for what the user typed, or nil when there is nothing to search for.
    static func pattern(for query: String) -> FTS5Pattern? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return FTS5Pattern(matchingAllPrefixesIn: trimmed)
    }

    /// Removes a shot and its file.
    public func delete(_ shot: LibraryShot) throws {
        _ = try queue.write { try LibraryShot.deleteOne($0, key: shot.id) }
        try? FileManager.default.removeItem(at: url(for: shot))
    }

    /// Removes shots taken before `date`, and shots whose file is gone (trashed
    /// from the clothesline, say). Returns how many were removed.
    @discardableResult
    public func prune(before date: Date?) throws -> Int {
        let all = try queue.read { try LibraryShot.fetchAll($0) }
        let doomed = all.filter { shot in
            if let date, shot.createdAt < date { return true }
            return !FileManager.default.fileExists(atPath: url(for: shot).path)
        }
        guard !doomed.isEmpty else { return 0 }
        _ = try queue.write { db in
            try LibraryShot.deleteAll(db, keys: doomed.map(\.id))
        }
        for shot in doomed {
            try? FileManager.default.removeItem(at: url(for: shot))
        }
        return doomed.count
    }
}
