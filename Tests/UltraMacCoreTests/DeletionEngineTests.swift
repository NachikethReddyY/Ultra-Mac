import Foundation
import Testing
@testable import UltraMacCore

/// Fake running-app list: no app is open unless the test names it.
private struct FakeRunningApps: RunningAppChecking {
    var bundleIDs: Set<String> = []
    func isRunning(bundleID: String) -> Bool { bundleIDs.contains(bundleID) }
}

/// Every test works in its own `TempTree`, a `FolderTrasher` and a log inside the tree.
@Suite struct DeletionEngineTests {
    private struct Fixture {
        let tree: TempTree
        let trash: FolderTrasher
        let log: OperationLog
        let policy: CleanerPathPolicy

        init(_ label: String) throws {
            tree = try TempTree(label)
            trash = FolderTrasher(folder: tree.url("trash"))
            log = OperationLog(url: tree.url("logs/ops.log"))
            try tree.dir("Applications")
            try tree.dir("Downloads")
            policy = CleanerPathPolicy(home: tree.root, appRoots: [tree.url("Applications")], scanRoots: [tree.root],
                                       duplicateRoots: [tree.url("Downloads")], ignored: [])
        }

        func engine(running: Set<String> = []) -> DeletionEngine {
            DeletionEngine(policy: policy, trasher: trash, running: FakeRunningApps(bundleIDs: running), log: log)
        }

        func item(_ relative: String, source: CleanableSource, owner: String? = nil) async throws -> CleanableItem {
            try #require(await CleanableItem.make(url: tree.url(relative), source: source, risk: .safe,
                                                  sizer: DirectorySizer(), ownerBundleID: owner))
        }

        func logLines() throws -> [String] {
            guard FileManager.default.fileExists(atPath: log.url.path) else { return [] }
            return try String(contentsOf: log.url, encoding: .utf8).split(separator: "\n").map(String.init)
        }
    }

    @Test func trashesAllowedCacheFolderAndRecordsWhere() async throws {
        let fixture = try Fixture("engine-trash")
        defer { fixture.tree.remove() }
        try fixture.tree.file("Library/Caches/com.example/data.bin", bytes: 4096)
        let item = try await fixture.item("Library/Caches/com.example", source: .junk(.userCaches))

        let report = fixture.engine().delete([item], mode: .trash, dryRun: false)

        #expect(report.skipped.isEmpty)
        let record = try #require(report.removed.first)
        let trashed = try #require(record.trashedPath)
        #expect(!FileManager.default.fileExists(atPath: item.url.path))
        #expect(FileManager.default.fileExists(atPath: trashed))
        #expect(report.canUndo)
        #expect(try fixture.logLines().contains { $0.contains("\tTRASH\t") })
    }

    @Test func dryRunRemovesNothingAndReportsBytes() async throws {
        let fixture = try Fixture("engine-dry")
        defer { fixture.tree.remove() }
        try fixture.tree.file("Library/Caches/blob.bin", bytes: 8192)
        let item = try await fixture.item("Library/Caches/blob.bin", source: .junk(.userCaches))

        let report = fixture.engine().delete([item], mode: .trash, dryRun: true)

        #expect(report.removed.count == 1)
        #expect(report.bytesFreed > 0)
        #expect(report.removed.first?.trashedPath == nil)
        #expect(!report.canUndo)
        #expect(FileManager.default.fileExists(atPath: item.url.path))
        let lines = try fixture.logLines()
        #expect(lines.contains { $0.contains("\tDRYRUN\t") })
        #expect(!lines.contains { $0.contains("\tTRASH\t") })
    }

    @Test func rewrittenFileIsChangedSinceScan() async throws {
        let fixture = try Fixture("engine-changed")
        defer { fixture.tree.remove() }
        try fixture.tree.file("Library/Caches/blob.bin", bytes: 1024)
        let item = try await fixture.item("Library/Caches/blob.bin", source: .junk(.userCaches))
        try fixture.tree.file("Library/Caches/blob.bin", bytes: 2048)

        let report = fixture.engine().delete([item], mode: .trash, dryRun: false)

        #expect(report.removed.isEmpty)
        #expect(report.skipped.first?.reason == .changedSinceScan)
        #expect(FileManager.default.fileExists(atPath: item.url.path))
    }

    @Test func ancestorReplacedByLinkIsSymlinkInPathAndTargetUntouched() async throws {
        let fixture = try Fixture("engine-ancestor")
        defer { fixture.tree.remove() }
        try fixture.tree.file("Library/Caches/com.example/data.bin", bytes: 512)
        let item = try await fixture.item("Library/Caches/com.example", source: .junk(.userCaches))
        try FileManager.default.removeItem(at: fixture.tree.url("Library/Caches"))
        try fixture.tree.file("elsewhere/com.example/data.bin", bytes: 512)
        try fixture.tree.symlink("Library/Caches", to: fixture.tree.url("elsewhere"))

        let report = fixture.engine().delete([item], mode: .trash, dryRun: false)

        #expect(report.removed.isEmpty)
        #expect(report.skipped.first?.reason == .symlinkInPath)
        #expect(FileManager.default.fileExists(atPath: fixture.tree.url("elsewhere/com.example/data.bin").path))
    }

    @Test func runningOwnerIsSkipped() async throws {
        let fixture = try Fixture("engine-owner")
        defer { fixture.tree.remove() }
        try fixture.tree.file("Library/Developer/Xcode/DerivedData/Proj/build.o", bytes: 256)
        let item = try await fixture.item("Library/Developer/Xcode/DerivedData/Proj", source: .junk(.xcodeDerivedData),
                                          owner: JunkCategory.xcodeDerivedData.ownerBundleID)

        let report = fixture.engine(running: ["com.apple.dt.Xcode"]).delete([item], mode: .trash, dryRun: false)

        #expect(report.skipped.first?.reason == .ownerRunning)
        #expect(FileManager.default.fileExists(atPath: item.url.path))
    }

    @Test func permanentDeleteOfCacheIsNotAllowed() async throws {
        let fixture = try Fixture("engine-perm")
        defer { fixture.tree.remove() }
        try fixture.tree.file("Library/Caches/blob.bin", bytes: 256)
        let item = try await fixture.item("Library/Caches/blob.bin", source: .junk(.userCaches))

        let report = fixture.engine().delete([item], mode: .permanent, dryRun: false)

        #expect(report.skipped.first?.reason == .permanentNotAllowed)
        #expect(FileManager.default.fileExists(atPath: item.url.path))
    }

    @Test func trashItemsAreOnlyRemovedPermanently() async throws {
        let fixture = try Fixture("engine-trashcat")
        defer { fixture.tree.remove() }
        try fixture.tree.file(".Trash/old.txt", bytes: 64)
        let item = try await fixture.item(".Trash/old.txt", source: .junk(.trash))
        let engine = fixture.engine()

        let refused = engine.delete([item], mode: .trash, dryRun: false)
        #expect(refused.skipped.first?.reason == .alreadyInTrash)

        let removed = engine.delete([item], mode: .permanent, dryRun: false)
        #expect(removed.removed.count == 1)
        #expect(!FileManager.default.fileExists(atPath: item.url.path))
    }

    @Test func requestingEveryCopyOfDuplicateGroupKeepsAll() async throws {
        let fixture = try Fixture("engine-copies")
        defer { fixture.tree.remove() }
        try fixture.tree.file("Downloads/a.jpg", bytes: 300, random: true)
        try fixture.tree.file("Downloads/b.jpg", bytes: 300, random: true)
        let source = CleanableSource.duplicate(groupID: "g1", copies: 2)
        let first = try await fixture.item("Downloads/a.jpg", source: source)
        let second = try await fixture.item("Downloads/b.jpg", source: source)
        let engine = fixture.engine()

        let both = engine.delete([first, second], mode: .trash, dryRun: false)
        #expect(both.removed.isEmpty)
        #expect(both.skipped.count == 2)
        #expect(both.skipped.allSatisfy { $0.reason == .lastCopy })

        let one = engine.delete([first], mode: .trash, dryRun: false)
        #expect(one.removed.count == 1)
        #expect(!FileManager.default.fileExists(atPath: first.url.path))
    }

    @Test func parentAndChildRequestedRemovesOnce() async throws {
        let fixture = try Fixture("engine-nested")
        defer { fixture.tree.remove() }
        try fixture.tree.file("Documents/proj/a.txt", bytes: 128)
        let parent = try await fixture.item("Documents/proj", source: .largeFile)
        let child = try await fixture.item("Documents/proj/a.txt", source: .largeFile)

        let report = fixture.engine().delete([parent, child], mode: .trash, dryRun: false)

        #expect(report.removed.count == 1)
        #expect(report.skipped.isEmpty)
        #expect(report.removed.first?.id == parent.id)
    }

    @Test func undoPutsItemBackByteIdentical() async throws {
        let fixture = try Fixture("engine-undo")
        defer { fixture.tree.remove() }
        let original = try fixture.tree.file("Library/Caches/blob.bin", bytes: 4096, random: true)
        let before = try Data(contentsOf: original)
        let item = try await fixture.item("Library/Caches/blob.bin", source: .junk(.userCaches))
        let engine = fixture.engine()
        let report = engine.delete([item], mode: .trash, dryRun: false)

        let result = engine.undo(report)

        #expect(result.failed.isEmpty)
        #expect(result.restored.count == 1)
        #expect(try Data(contentsOf: original) == before)
    }

    @Test func undoFailsWhenOriginalPlaceIsTaken() async throws {
        let fixture = try Fixture("engine-taken")
        defer { fixture.tree.remove() }
        try fixture.tree.file("Library/Caches/blob.bin", bytes: 512)
        let item = try await fixture.item("Library/Caches/blob.bin", source: .junk(.userCaches))
        let engine = fixture.engine()
        let report = engine.delete([item], mode: .trash, dryRun: false)
        let newcomer = try fixture.tree.text("Library/Caches/blob.bin", "something new")

        let result = engine.undo(report)

        #expect(result.restored.isEmpty)
        #expect(result.failed.count == 1)
        #expect(result.failed.first?.reason == .failed)
        #expect(try String(contentsOf: newcomer, encoding: .utf8) == "something new")
    }

    @Test func logHasOneLinePerAction() async throws {
        let fixture = try Fixture("engine-log")
        defer { fixture.tree.remove() }
        try fixture.tree.file("Library/Caches/a.bin", bytes: 64)
        try fixture.tree.file("Library/Caches/b.bin", bytes: 64)
        try fixture.tree.file("Library/Caches/c.bin", bytes: 64)
        let a = try await fixture.item("Library/Caches/a.bin", source: .junk(.userCaches))
        let b = try await fixture.item("Library/Caches/b.bin", source: .junk(.userCaches))
        let c = try await fixture.item("Library/Caches/c.bin", source: .junk(.userCaches))
        let engine = fixture.engine()

        let trashed = engine.delete([a], mode: .trash, dryRun: false)        // TRASH
        _ = engine.delete([b], mode: .trash, dryRun: true)                   // DRYRUN
        _ = engine.delete([c], mode: .permanent, dryRun: false)              // SKIP
        _ = engine.undo(trashed)                                             // UNDO

        let actions = try fixture.logLines().map { String($0.split(separator: "\t")[1]) }
        #expect(actions == ["TRASH", "DRYRUN", "SKIP", "UNDO"])
    }
}
