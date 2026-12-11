import Foundation
import Observation
import OSLog

private let log = Logger(subsystem: "com.funmac.app", category: "Island")

/// The shelf's items, newest first, saved across launches.
///
/// Files from the user's disk are linked, never copied. Anything with no file of its own
/// (text, web links, image data, promised files) is written under `Shelf/<item id>/` and
/// deleted when its item goes.
@MainActor
@Observable
final class ShelfStore {
    private(set) var items: [ShelfItem] = []
    /// Called after every change, so the island activity can follow the count.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored let files: any ShelfFiles
    @ObservationIgnored private let clock: () -> Date

    init(files: any ShelfFiles = SystemShelfFiles(), clock: @escaping () -> Date = Date.init) {
        self.files = files
        self.clock = clock
        load()
    }

    // MARK: Reading

    /// Where the item's file is now, or nil if it is gone.
    func path(for item: ShelfItem) -> String? {
        Self.resolvedPath(for: item, files: files).path
    }

    func url(for item: ShelfItem) -> URL? {
        path(for: item).map { URL(fileURLWithPath: $0) }
    }

    /// Files for these ids, in shelf order.
    func urls(for ids: Set<ShelfItem.ID>) -> [URL] {
        items.filter { ids.contains($0.id) }.compactMap { url(for: $0) }
    }

    // MARK: Adding

    /// Reserves a place for a file the shelf is about to write. Safe from any thread.
    nonisolated static func reserveSlot(files: any ShelfFiles, named raw: String, id: UUID = UUID()) -> StoredSlot? {
        let fileName = ShelfNaming.safeFileName(raw)
        let folder = files.storageDirectory + "/" + id.uuidString
        do {
            try files.createDirectory(folder)
        } catch {
            log.error("Shelf could not create \(folder, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
        return StoredSlot(id: id, fileName: fileName, path: folder + "/" + fileName)
    }

    /// Puts files and made-here files on the shelf, newest first, keeping their order.
    /// A file that is already there (or lives in the shelf's own folder) is not added twice.
    /// Returns the ids of the items the pieces ended up as.
    @discardableResult
    func add(_ pieces: [ShelfPiece]) -> [ShelfItem.ID] {
        var added: [ShelfItem] = []
        var ids: [ShelfItem.ID] = []
        for piece in pieces {
            switch piece {
            case .stored(let slot):
                guard files.fileExists(slot.path) else {
                    files.remove(files.storageDirectory + "/" + slot.id.uuidString)
                    continue
                }
                added.append(ShelfItem(id: slot.id, source: .stored(fileName: slot.fileName), name: slot.fileName, addedAt: clock()))
                ids.append(slot.id)
            case .file(let raw):
                let path = Self.normalised(raw)
                if let existing = existingItem(forPath: path, among: items + added) {
                    ids.append(existing.id)
                    continue
                }
                guard files.fileExists(path) else { continue }
                let item = ShelfItem(
                    id: UUID(),
                    source: .link(path: path, bookmark: files.bookmark(for: path)),
                    name: (path as NSString).lastPathComponent,
                    addedAt: clock()
                )
                added.append(item)
                ids.append(item.id)
            }
        }
        guard !added.isEmpty else { return ids }
        items = added + items
        save()
        return ids
    }

    /// Writes `data` as a new stored item.
    @discardableResult
    func addStored(data: Data, named name: String) -> ShelfItem.ID? {
        guard let slot = Self.reserveSlot(files: files, named: name) else { return nil }
        do {
            try files.write(data, to: slot.path)
        } catch {
            log.error("Shelf could not write \(slot.fileName, privacy: .public): \(error.localizedDescription, privacy: .public)")
            files.remove(files.storageDirectory + "/" + slot.id.uuidString)
            return nil
        }
        return add([.stored(slot)]).first
    }

    // MARK: Removing

    func remove(_ ids: Set<ShelfItem.ID>) {
        let gone = items.filter { ids.contains($0.id) }
        guard !gone.isEmpty else { return }
        items.removeAll { ids.contains($0.id) }
        for item in gone where item.isStored { files.remove(storageFolder(for: item)) }
        save()
    }

    func clear() {
        remove(Set(items.map(\.id)))
    }

    // MARK: Keeping it true

    /// Drops items whose file vanished and follows files that moved. Returns true if anything changed.
    @discardableResult
    func prune() -> Bool {
        var kept: [ShelfItem] = []
        var changed = false
        for var item in items {
            let resolved = Self.resolvedPath(for: item, files: files)
            guard let path = resolved.path else {
                if item.isStored { files.remove(storageFolder(for: item)) }
                changed = true
                continue
            }
            if case .link(let old, let bookmark) = item.source, old != path {
                item.source = .link(path: path, bookmark: bookmark)
                item.name = (path as NSString).lastPathComponent
                changed = true
            }
            kept.append(item)
        }
        if changed {
            items = kept
            save()
        }
        return changed
    }

    // MARK: Private

    private func load() {
        items = files.readIndex().flatMap(ShelfIndex.decode) ?? []
        removeOrphans()
        prune()
    }

    /// Deletes stored folders no item owns, left behind by a crash. Only UUID-named folders.
    private func removeOrphans() {
        let owned = Set(items.filter(\.isStored).map(\.id.uuidString))
        for name in files.contents(of: files.storageDirectory) where UUID(uuidString: name) != nil && !owned.contains(name) {
            files.remove(files.storageDirectory + "/" + name)
        }
    }

    private func save() {
        if let data = ShelfIndex(items: items).encoded() {
            do { try files.writeIndex(data) } catch {
                log.error("Shelf could not save its list: \(error.localizedDescription, privacy: .public)")
            }
        }
        onChange?()
    }

    private func storageFolder(for item: ShelfItem) -> String {
        files.storageDirectory + "/" + item.id.uuidString
    }

    /// The item already standing for `path`, whether as a link or as a stored file.
    private func existingItem(forPath path: String, among candidates: [ShelfItem]) -> ShelfItem? {
        let prefix = files.storageDirectory + "/"
        if path.hasPrefix(prefix) {
            let folder = path.dropFirst(prefix.count).split(separator: "/").first.map(String.init)
            return candidates.first { $0.isStored && $0.id.uuidString == folder }
        }
        return candidates.first { item in
            if case .link(let linked, _) = item.source { return linked == path }
            return false
        }
    }

    nonisolated static func normalised(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.path
    }

    /// The live path for an item, and whether it differs from the saved one.
    nonisolated static func resolvedPath(for item: ShelfItem, files: any ShelfFiles) -> (path: String?, moved: Bool) {
        switch item.source {
        case .stored(let fileName):
            let path = files.storageDirectory + "/" + item.id.uuidString + "/" + fileName
            return (files.fileExists(path) ? path : nil, false)
        case .link(let saved, let bookmark):
            if let bookmark, let followed = files.resolve(bookmark: bookmark), files.fileExists(followed) {
                return (followed, followed != saved)
            }
            return (files.fileExists(saved) ? saved : nil, false)
        }
    }
}
