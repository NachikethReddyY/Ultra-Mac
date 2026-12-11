import Foundation

/// One thing on the shelf.
struct ShelfItem: Codable, Identifiable, Hashable, Sendable {
    enum Source: Codable, Hashable, Sendable {
        /// The user's own file, left where it is. `bookmark` follows it if it moves.
        case link(path: String, bookmark: Data?)
        /// A file the shelf made (dropped text, a web link, image data, a zip). It lives in
        /// `Shelf/<item id>/<fileName>` and is deleted with the item.
        case stored(fileName: String)
    }

    let id: UUID
    var source: Source
    /// The name shown under the tile.
    var name: String
    var addedAt: Date

    var isStored: Bool {
        if case .stored = source { return true }
        return false
    }
}

/// The saved shelf. Versioned so the format can change later.
struct ShelfIndex: Codable, Sendable {
    static let currentVersion = 1
    var version = ShelfIndex.currentVersion
    var items: [ShelfItem]

    func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(self)
    }

    /// nil when the data is not a shelf index.
    static func decode(_ data: Data) -> [ShelfItem]? {
        (try? JSONDecoder().decode(ShelfIndex.self, from: data))?.items
    }
}

/// A place reserved for a file the shelf is about to create.
struct StoredSlot: Sendable, Hashable {
    let id: UUID
    let fileName: String
    /// Full path of the file to write.
    let path: String
}

/// What a drop or an action hands to the store.
enum ShelfPiece: Sendable, Hashable {
    /// A file somewhere else. The shelf links to it.
    case file(path: String)
    /// A file already written into a reserved slot.
    case stored(StoredSlot)
}

/// Everything the shelf needs from the disk. Behind a protocol so the store's logic is tested
/// without touching real files.
protocol ShelfFiles: Sendable {
    /// Where stored items live, one folder per item.
    var storageDirectory: String { get }
    func fileExists(_ path: String) -> Bool
    func createDirectory(_ path: String) throws
    func write(_ data: Data, to path: String) throws
    func copy(from source: String, to destination: String) throws
    func remove(_ path: String)
    /// Names inside a folder, or empty if it does not exist.
    func contents(of directory: String) -> [String]
    func bookmark(for path: String) -> Data?
    /// Where the bookmark points now, nil when it cannot be resolved.
    func resolve(bookmark: Data) -> String?
    func readIndex() -> Data?
    func writeIndex(_ data: Data) throws
}

/// The real disk, under `~/Library/Application Support/UltraMac/`.
struct SystemShelfFiles: ShelfFiles {
    let root: String

    init(root: String = URL.applicationSupportDirectory.appendingPathComponent("UltraMac", isDirectory: true).path) {
        self.root = root
    }

    var storageDirectory: String { root + "/Shelf" }
    private var indexPath: String { root + "/shelf-index.json" }

    func fileExists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    func createDirectory(_ path: String) throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    func write(_ data: Data, to path: String) throws {
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    func copy(from source: String, to destination: String) throws {
        try FileManager.default.copyItem(atPath: source, toPath: destination)
    }

    func remove(_ path: String) {
        try? FileManager.default.removeItem(atPath: path)
    }

    func contents(of directory: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
    }

    func bookmark(for path: String) -> Data? {
        try? URL(fileURLWithPath: path).bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func resolve(bookmark: Data) -> String? {
        var stale = false
        let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale)
        return url?.path
    }

    func readIndex() -> Data? {
        try? Data(contentsOf: URL(fileURLWithPath: indexPath))
    }

    func writeIndex(_ data: Data) throws {
        try createDirectory(root)
        try data.write(to: URL(fileURLWithPath: indexPath), options: .atomic)
    }
}

/// Names for the files the shelf creates. Pure, for tests.
enum ShelfNaming {
    private static let maxLength = 100

    /// A name that is safe as one path component: no slashes or colons, no leading dot,
    /// not too long, and never empty. Keeps the extension when it shortens.
    static func safeFileName(_ raw: String, fallback: String = "Item") -> String {
        var cleaned = String(raw.unicodeScalars.map { scalar -> Character in
            if scalar == "/" || scalar == ":" || scalar.value < 32 || scalar.value == 127 { return "-" }
            return Character(scalar)
        })
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        if cleaned.isEmpty { return fallback }
        if cleaned.count > maxLength {
            let ext = (cleaned as NSString).pathExtension
            let extPart = ext.isEmpty || ext.count > 10 ? "" : "." + ext
            let stem = String(cleaned.dropLast(extPart.count).prefix(maxLength - extPart.count))
            cleaned = stem + extPart
        }
        return cleaned
    }

    /// "Meeting notes for Thursday.txt" from the first line of a dropped snippet.
    static func textFileName(for text: String) -> String {
        let firstLine = text
            .split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .first { !$0.isEmpty } ?? ""
        let stem = safeFileName(String(firstLine.prefix(32)), fallback: "Text")
        return stem + ".txt"
    }

    /// "apple.com.webloc" for a dropped web address.
    static func webLocName(for url: URL) -> String {
        var host = url.host() ?? ""
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return safeFileName(host, fallback: "Link") + ".webloc"
    }

    /// The zip's name: the item's own name for one item, "Archive" for several.
    static func zipName(for names: [String]) -> String {
        if names.count == 1, let only = names.first { return safeFileName(only) + ".zip" }
        return "Archive.zip"
    }

    /// A name unused in `taken`, adding " 2", " 3" before the extension.
    static func uniqueName(_ name: String, avoiding taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        let ns = name as NSString
        let ext = ns.pathExtension
        let stem = ext.isEmpty ? name : ns.deletingPathExtension
        var counter = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) \(counter)" : "\(stem) \(counter).\(ext)"
            if !taken.contains(candidate) { return candidate }
            counter += 1
        }
    }

    /// The contents of a `.webloc` file for `url`.
    static func webLocData(for url: URL) -> Data? {
        try? PropertyListSerialization.data(fromPropertyList: ["URL": url.absoluteString], format: .xml, options: 0)
    }
}
