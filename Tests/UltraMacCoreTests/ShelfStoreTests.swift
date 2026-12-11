import Foundation
import Testing
@testable import UltraMacCore

/// An in-memory disk. Paths are plain strings; a path "exists" if it is in `existing`
/// or is a directory prefix of one that is.
final class FakeShelfFiles: ShelfFiles, @unchecked Sendable {
    private let lock = NSLock()
    private var existing: Set<String> = []
    private var directories: Set<String> = []
    private var index: Data?
    var moved: [String: String] = [:]
    var failBookmarks = false

    let storageDirectory = "/support/Shelf"

    func addFile(_ path: String) { locked { existing.insert(path) } }
    func has(_ path: String) -> Bool { locked { existing.contains(path) || directories.contains(path) } }
    var fileCount: Int { locked { existing.count } }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    func fileExists(_ path: String) -> Bool { has(path) }
    func createDirectory(_ path: String) throws { locked { _ = directories.insert(path) } }
    func write(_ data: Data, to path: String) throws { locked { _ = existing.insert(path) } }
    func copy(from source: String, to destination: String) throws { locked { _ = existing.insert(destination) } }

    func remove(_ path: String) {
        locked {
            existing = existing.filter { $0 != path && !$0.hasPrefix(path + "/") }
            directories = directories.filter { $0 != path && !$0.hasPrefix(path + "/") }
        }
    }

    func contents(of directory: String) -> [String] {
        locked {
            let prefix = directory + "/"
            let names = (existing.union(directories)).compactMap { path -> String? in
                guard path.hasPrefix(prefix) else { return nil }
                return path.dropFirst(prefix.count).split(separator: "/").first.map(String.init)
            }
            return Array(Set(names))
        }
    }

    func bookmark(for path: String) -> Data? { failBookmarks ? nil : Data(path.utf8) }

    func resolve(bookmark: Data) -> String? {
        let original = String(decoding: bookmark, as: UTF8.self)
        return moved[original] ?? original
    }

    func readIndex() -> Data? { locked { index } }
    func writeIndex(_ data: Data) throws { locked { index = data } }
}

@MainActor
struct ShelfStoreTests {
    let files = FakeShelfFiles()

    private func makeStore() -> ShelfStore { ShelfStore(files: files) }

    @Test func addsLinksNotCopies() {
        files.addFile("/Users/me/a.png")
        let store = makeStore()
        let ids = store.add([.file(path: "/Users/me/a.png")])
        #expect(ids.count == 1)
        #expect(store.items.count == 1)
        #expect(store.items[0].name == "a.png")
        #expect(!store.items[0].isStored)
        #expect(files.fileCount == 1)
        #expect(store.path(for: store.items[0]) == "/Users/me/a.png")
    }

    @Test func ignoresMissingFiles() {
        let store = makeStore()
        #expect(store.add([.file(path: "/nope.txt")]).isEmpty)
        #expect(store.items.isEmpty)
    }

    @Test func dedupesTheSameFile() {
        files.addFile("/Users/me/a.png")
        let store = makeStore()
        let first = store.add([.file(path: "/Users/me/a.png")])
        let second = store.add([.file(path: "/Users/me/./a.png"), .file(path: "/Users/me/a.png")])
        #expect(store.items.count == 1)
        #expect(second == [first[0], first[0]])
    }

    @Test func newestFirstKeepingDropOrder() {
        for name in ["a", "b", "c"] { files.addFile("/f/\(name)") }
        let store = makeStore()
        store.add([.file(path: "/f/a")])
        store.add([.file(path: "/f/b"), .file(path: "/f/c")])
        #expect(store.items.map(\.name) == ["b", "c", "a"])
    }

    @Test func storedItemsLiveInTheirOwnFolderAndAreDeletedWithTheItem() throws {
        let store = makeStore()
        let id = try #require(store.addStored(data: Data("hi".utf8), named: "note.txt"))
        let item = try #require(store.items.first)
        #expect(item.id == id)
        #expect(item.isStored)
        let path = try #require(store.path(for: item))
        #expect(path == "/support/Shelf/\(id.uuidString)/note.txt")
        #expect(files.has(path))

        store.remove([id])
        #expect(store.items.isEmpty)
        #expect(!files.has(path))
        #expect(!files.has("/support/Shelf/\(id.uuidString)"))
    }

    @Test func removingLinksNeverTouchesTheOriginal() {
        files.addFile("/Users/me/keep.pdf")
        let store = makeStore()
        store.add([.file(path: "/Users/me/keep.pdf")])
        store.clear()
        #expect(store.items.isEmpty)
        #expect(files.has("/Users/me/keep.pdf"))
    }

    @Test func droppingAStoredFileBackOnTheShelfDoesNotLinkIt() throws {
        let store = makeStore()
        let id = try #require(store.addStored(data: Data(), named: "x.txt"))
        let path = try #require(store.path(for: store.items[0]))
        let again = store.add([.file(path: path)])
        #expect(again == [id])
        #expect(store.items.count == 1)
        #expect(store.items[0].isStored)
    }

    @Test func aStoredPieceWhoseFileNeverArrivedIsDropped() throws {
        let store = makeStore()
        let slot = try #require(ShelfStore.reserveSlot(files: files, named: "ghost.png"))
        #expect(files.has("/support/Shelf/\(slot.id.uuidString)"))
        store.add([.stored(slot)])
        #expect(store.items.isEmpty)
        #expect(!files.has("/support/Shelf/\(slot.id.uuidString)"))
    }

    @Test func survivesRelaunch() throws {
        files.addFile("/Users/me/a.png")
        let first = makeStore()
        first.add([.file(path: "/Users/me/a.png")])
        first.addStored(data: Data("x".utf8), named: "t.txt")
        let saved = first.items

        let second = makeStore()
        #expect(second.items == saved)
    }

    @Test func pruneDropsVanishedFilesAndDeletesTheirStoredFolders() throws {
        files.addFile("/Users/me/a.png")
        let store = makeStore()
        store.add([.file(path: "/Users/me/a.png")])
        let storedID = try #require(store.addStored(data: Data(), named: "t.txt"))
        files.remove("/Users/me/a.png")
        files.remove("/support/Shelf/\(storedID.uuidString)/t.txt")

        #expect(store.prune())
        #expect(store.items.isEmpty)
        #expect(!files.has("/support/Shelf/\(storedID.uuidString)"))
        #expect(!store.prune())
    }

    @Test func loadDropsVanishedItems() {
        files.addFile("/Users/me/a.png")
        files.addFile("/Users/me/b.png")
        let first = makeStore()
        first.add([.file(path: "/Users/me/a.png"), .file(path: "/Users/me/b.png")])
        files.remove("/Users/me/a.png")

        let second = makeStore()
        #expect(second.items.map(\.name) == ["b.png"])
    }

    @Test func followsAMovedFileThroughItsBookmark() throws {
        files.addFile("/Users/me/a.png")
        let store = makeStore()
        store.add([.file(path: "/Users/me/a.png")])
        files.remove("/Users/me/a.png")
        files.addFile("/Users/me/Archive/renamed.png")
        files.moved["/Users/me/a.png"] = "/Users/me/Archive/renamed.png"

        #expect(store.prune())
        #expect(store.items.count == 1)
        #expect(store.items[0].name == "renamed.png")
        #expect(store.path(for: store.items[0]) == "/Users/me/Archive/renamed.png")
    }

    @Test func worksWithoutABookmark() {
        files.failBookmarks = true
        files.addFile("/Users/me/a.png")
        let store = makeStore()
        store.add([.file(path: "/Users/me/a.png")])
        #expect(store.items.count == 1)
        #expect(store.prune() == false)
    }

    @Test func orphanedStoredFoldersAreCleanedAtLaunch() throws {
        let first = makeStore()
        let id = try #require(first.addStored(data: Data(), named: "t.txt"))
        let orphan = UUID().uuidString
        try files.createDirectory("/support/Shelf/\(orphan)")
        files.addFile("/support/Shelf/\(orphan)/leftover.txt")
        try files.createDirectory("/support/Shelf/not-a-uuid")

        _ = makeStore()
        #expect(!files.has("/support/Shelf/\(orphan)"))
        #expect(files.has("/support/Shelf/\(id.uuidString)/t.txt"))
        #expect(files.has("/support/Shelf/not-a-uuid"))
    }

    @Test func tellsListenersAboutEveryChange() {
        files.addFile("/f/a")
        let store = makeStore()
        var calls = 0
        store.onChange = { calls += 1 }
        store.add([.file(path: "/f/a")])
        store.add([.file(path: "/f/a")])
        store.clear()
        #expect(calls == 2)
    }

    @Test func urlsFollowShelfOrder() {
        for name in ["a", "b", "c"] { files.addFile("/f/\(name)") }
        let store = makeStore()
        store.add([.file(path: "/f/a"), .file(path: "/f/b"), .file(path: "/f/c")])
        let ids = Set(store.items.map(\.id))
        #expect(store.urls(for: ids).map(\.lastPathComponent) == ["a", "b", "c"])
    }
}

struct ShelfIndexTests {
    @Test func roundTrips() throws {
        let item = ShelfItem(id: UUID(), source: .link(path: "/a/b.png", bookmark: Data([1, 2, 3])), name: "b.png", addedAt: Date(timeIntervalSince1970: 100))
        let stored = ShelfItem(id: UUID(), source: .stored(fileName: "n.txt"), name: "n.txt", addedAt: Date(timeIntervalSince1970: 200))
        let data = try #require(ShelfIndex(items: [item, stored]).encoded())
        #expect(ShelfIndex.decode(data) == [item, stored])
    }

    @Test func garbageDecodesToNil() {
        #expect(ShelfIndex.decode(Data("not json".utf8)) == nil)
    }
}

struct ShelfNamingTests {
    @Test func safeNamesLoseSlashesColonsAndLeadingDots() {
        #expect(ShelfNaming.safeFileName("a/b:c.txt") == "a-b-c.txt")
        #expect(ShelfNaming.safeFileName("..hidden") == "hidden")
        #expect(ShelfNaming.safeFileName("   ") == "Item")
        #expect(ShelfNaming.safeFileName("", fallback: "X") == "X")
    }

    @Test func longNamesKeepTheirExtension() {
        let name = ShelfNaming.safeFileName(String(repeating: "a", count: 300) + ".pdf")
        #expect(name.count == 100)
        #expect(name.hasSuffix(".pdf"))
    }

    @Test func textNamesComeFromTheFirstLine() {
        #expect(ShelfNaming.textFileName(for: "\n\n  Hello   world \nsecond") == "Hello world.txt")
        #expect(ShelfNaming.textFileName(for: "   ") == "Text.txt")
        #expect(ShelfNaming.textFileName(for: String(repeating: "x", count: 100)).count == 36)
    }

    @Test func webLocNamesUseTheHost() {
        #expect(ShelfNaming.webLocName(for: URL(string: "https://www.apple.com/mac")!) == "apple.com.webloc")
        #expect(ShelfNaming.webLocName(for: URL(string: "mailto:a@b.c")!) == "Link.webloc")
    }

    @Test func webLocDataIsAPropertyListWithTheURL() throws {
        let data = try #require(ShelfNaming.webLocData(for: URL(string: "https://example.com/x")!))
        let plist = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
        #expect(plist["URL"] == "https://example.com/x")
    }

    @Test func zipNames() {
        #expect(ShelfNaming.zipName(for: ["Report.pdf"]) == "Report.pdf.zip")
        #expect(ShelfNaming.zipName(for: ["a", "b"]) == "Archive.zip")
        #expect(ShelfNaming.zipName(for: []) == "Archive.zip")
    }

    @Test func uniqueNamesCountUp() {
        #expect(ShelfNaming.uniqueName("a.txt", avoiding: []) == "a.txt")
        #expect(ShelfNaming.uniqueName("a.txt", avoiding: ["a.txt"]) == "a 2.txt")
        #expect(ShelfNaming.uniqueName("a.txt", avoiding: ["a.txt", "a 2.txt"]) == "a 3.txt")
        #expect(ShelfNaming.uniqueName("dir", avoiding: ["dir"]) == "dir 2")
    }
}

struct ShelfZipTests {
    @Test func dittoArgumentsMatchTheSpec() {
        #expect(ShelfZip.dittoArguments(source: "/a", destination: "/b.zip") == ["-c", "-k", "--sequesterRsrc", "--keepParent", "/a", "/b.zip"])
    }

    @Test func zipsASingleFileAndSeveralFilesForReal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-zip-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt")
        let b = root.appendingPathComponent("b.txt")
        try Data("one".utf8).write(to: a)
        try Data("two".utf8).write(to: b)

        let single = StoredSlot(id: UUID(), fileName: "a.txt.zip", path: root.appendingPathComponent("a.zip").path)
        try ShelfZip.zip(paths: [a.path], into: single)
        #expect(FileManager.default.fileExists(atPath: single.path))

        let many = StoredSlot(id: UUID(), fileName: "Archive.zip", path: root.appendingPathComponent("many.zip").path)
        try ShelfZip.zip(paths: [a.path, b.path], into: many)
        #expect(FileManager.default.fileExists(atPath: many.path))

        #expect(throws: ShelfZip.Failure.self) { try ShelfZip.zip(paths: [], into: single) }
    }

    @Test func onlyImagesPdfsAndVideosCanShrink() {
        #expect(ShelfShrink.canShrink(path: "/a/photo.JPG"))
        #expect(ShelfShrink.canShrink(path: "/a/doc.pdf"))
        #expect(ShelfShrink.canShrink(path: "/a/clip.mov"))
        #expect(!ShelfShrink.canShrink(path: "/a/notes.txt"))
        #expect(!ShelfShrink.canShrink(path: "/a/folder"))
    }
}
