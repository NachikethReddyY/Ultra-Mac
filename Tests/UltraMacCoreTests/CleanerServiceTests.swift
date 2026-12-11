import Foundation
import Testing
@testable import UltraMacCore

/// Fake running-app list: no app is open unless the test names it.
private struct ServiceFakeRunning: RunningAppChecking {
    var bundleIDs: Set<String> = []
    func isRunning(bundleID: String) -> Bool { bundleIDs.contains(bundleID) }
}

/// Fake permission: Full Disk Access is off unless the test turns it on.
private struct ServiceFakePermission: PermissionChecking {
    var granted = false
    func isGranted(_ kind: PermissionKind) -> Bool { granted }
}

/// Every test gets its own `TempTree` (the fake home), a `FolderTrasher`, a log and reports inside the
/// tree, and a suite of `UserDefaults`. `CleanerService.shared` is never touched.
@MainActor
private struct ServiceFixture {
    let tree: TempTree
    let suite: String
    let defaults: UserDefaults

    init(_ label: String) throws {
        tree = try TempTree(label)
        suite = "ultramac.test.\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    func service(running: Set<String> = []) -> CleanerService {
        CleanerService(
            home: tree.root,
            defaults: defaults,
            trasher: FolderTrasher(folder: tree.url("trash")),
            running: ServiceFakeRunning(bundleIDs: running),
            log: OperationLog(url: tree.url("logs/ops.log")),
            reportsURL: tree.url("reports/reports.json"),
            permission: ServiceFakePermission(),
            appRoots: [tree.url("Applications")]
        )
    }

    func cleanUp() {
        tree.remove()
        defaults.removePersistentDomain(forName: suite)
    }
}

private func isFinished(_ phase: CleanerService.Phase) -> Bool {
    if case .finished = phase { return true }
    return false
}

private func isWorking(_ phase: CleanerService.Phase) -> Bool {
    if case .working = phase { return true }
    return false
}

/// Polls until `condition` holds (scans finish on the main actor), for up to 10 seconds.
@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<500 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("Timed out waiting for a scan to finish")
}

@Suite(.serialized) @MainActor
struct CleanerServiceTests {
    @Test func scansJunkThenMovesOnlyTheReviewedCacheToTrashAndUndoesIt() async throws {
        let fixture = try ServiceFixture("service-junk")
        defer { fixture.cleanUp() }
        try fixture.tree.file("Library/Caches/com.example.app/data.bin", bytes: 64 * 1024, random: true)
        let service = fixture.service()

        service.scanJunk()
        try await waitUntil { isFinished(service.junkPhase) }
        let cache = try #require(service.items(in: .userCaches).first)
        #expect(cache.url.lastPathComponent == "com.example.app")
        #expect(service.junkReviewItems.contains { $0.id == cache.id })

        service.excludedItemIDs.insert(cache.id)
        #expect(service.junkReviewItems.isEmpty)
        service.excludedItemIDs.remove(cache.id)

        service.setCategory(.userCaches, selected: false)
        #expect(!service.junkReviewItems.contains { $0.id == cache.id })
        service.setCategory(.userCaches, selected: true)

        let dry = await service.remove([cache], mode: .trash, dryRun: true)
        #expect(dry.dryRun)
        #expect(dry.removed.count == 1)
        #expect(FileManager.default.fileExists(atPath: cache.url.path))
        #expect(service.reports.isEmpty)

        let report = await service.remove([cache], mode: .trash, dryRun: false)
        #expect(report.removed.count == 1)
        #expect(!FileManager.default.fileExists(atPath: cache.url.path))
        #expect(!service.items(in: .userCaches).contains { $0.id == cache.id })
        #expect(service.reports.count == 1)
        #expect(FileManager.default.fileExists(atPath: fixture.tree.url("reports/reports.json").path))

        let restored = await service.undo(report)
        #expect(restored == 1)
        #expect(FileManager.default.fileExists(atPath: cache.url.path))
        #expect(service.reports.isEmpty)
    }

    @Test func aCacheOwnedByARunningAppIsSkippedAndReported() async throws {
        let fixture = try ServiceFixture("service-running")
        defer { fixture.cleanUp() }
        try fixture.tree.file("Library/Caches/com.example.app/data.bin", bytes: 64 * 1024, random: true)
        let service = fixture.service(running: ["com.example.app"])

        service.scanJunk()
        try await waitUntil { isFinished(service.junkPhase) }
        let cache = try #require(service.items(in: .userCaches).first)

        let report = await service.remove([cache], mode: .trash, dryRun: false)
        #expect(report.removed.isEmpty)
        #expect(report.skipped.first?.reason == .ownerRunning)
        #expect(FileManager.default.fileExists(atPath: cache.url.path))
    }

    @Test func ignoredItemIsLeftAloneByRemoval() async throws {
        let fixture = try ServiceFixture("service-ignore")
        defer { fixture.cleanUp() }
        try fixture.tree.file("Library/Caches/com.example.app/data.bin", bytes: 64 * 1024, random: true)
        let service = fixture.service()

        service.scanJunk()
        try await waitUntil { isFinished(service.junkPhase) }
        let cache = try #require(service.items(in: .userCaches).first)
        service.ignore(cache.url)

        let report = await service.remove([cache], mode: .trash, dryRun: false)
        #expect(report.removed.isEmpty)
        #expect(report.skipped.first?.reason == .ignoredByUser)
        #expect(FileManager.default.fileExists(atPath: cache.url.path))
    }

    @Test func aRecentScanIsNotRepeatedUnlessForced() async throws {
        let fixture = try ServiceFixture("service-fresh")
        defer { fixture.cleanUp() }
        let service = fixture.service()

        service.scanJunk()
        try await waitUntil { isFinished(service.junkPhase) }
        let finishedPhase = service.junkPhase

        service.scanJunk()
        #expect(service.junkPhase == finishedPhase)

        service.scanJunk(force: true)
        #expect(isWorking(service.junkPhase))
    }

    @Test func cancelReturnsAStartedScanToIdleAndAppliesNothing() async throws {
        let fixture = try ServiceFixture("service-cancel")
        defer { fixture.cleanUp() }
        try fixture.tree.file("Library/Caches/com.example.app/data.bin", bytes: 64 * 1024, random: true)
        let service = fixture.service()

        service.scanJunk()
        service.cancel()
        #expect(service.junkPhase == .idle)

        try await Task.sleep(for: .milliseconds(300))
        #expect(service.junkPhase == .idle)
        #expect(service.items(in: .userCaches).isEmpty)
    }

    @Test func findsDuplicatesSelectsNothingAndKeepsTheNewestCopy() async throws {
        let fixture = try ServiceFixture("service-duplicates")
        defer { fixture.cleanUp() }
        let tree = fixture.tree
        try tree.file("Downloads/a.bin", bytes: 300 * 1024, fill: 0x42,
                      modified: Date(timeIntervalSince1970: 1_600_000_000))
        try tree.file("Downloads/b.bin", bytes: 300 * 1024, fill: 0x42, modified: Date(timeIntervalSinceNow: -3600))
        let service = fixture.service()
        service.updateSettings { $0.findSimilarImages = false }

        service.scanFiles()
        try await waitUntil { isFinished(service.filesPhase) }
        let group = try #require(service.duplicates.first)
        #expect(service.duplicates.count == 1)
        #expect(group.items.count == 2)
        #expect(service.selectedFileIDs.isEmpty)
        #expect(service.selectedFileItems.isEmpty)

        service.selectAllButNewest(group)
        let selected = service.selectedFileItems
        #expect(selected.map(\.name) == ["a.bin"])

        let report = await service.remove(selected, mode: .trash, dryRun: false)
        #expect(report.removed.count == 1)
        #expect(service.duplicates.isEmpty)
        #expect(service.selectedFileIDs.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: tree.url("Downloads/a.bin").path))
        #expect(FileManager.default.fileExists(atPath: tree.url("Downloads/b.bin").path))
    }

    @Test func settingsAndTheIgnoreListSurviveARestart() throws {
        let fixture = try ServiceFixture("service-settings")
        defer { fixture.cleanUp() }
        let keep = try fixture.tree.dir("Documents/keep")
        let service = fixture.service()

        service.updateSettings {
            $0.largeFileMinMB = 250
            $0.findSimilarImages = false
        }
        service.ignore(keep)
        service.ignore(keep)

        let again = fixture.service()
        #expect(again.settings.largeFileMinMB == 250)
        #expect(again.settings.findSimilarImages == false)
        #expect(again.settings.ignoredPaths == [keep.path])

        again.unignore(keep.path)
        #expect(again.settings.ignoredPaths.isEmpty)
    }

    @Test func loadsAppsAndPlansTheBundleFirst() async throws {
        let fixture = try ServiceFixture("service-apps")
        defer { fixture.cleanUp() }
        try fixture.tree.text("Applications/Fake.app/Contents/Info.plist", """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>com.example.fake</string>
        <key>CFBundleName</key><string>Fake</string>
        </dict></plist>
        """)
        let service = fixture.service()

        service.loadApps(force: true)
        try await waitUntil { isFinished(service.appsPhase) }
        let app = try #require(service.apps.first { $0.bundleID == "com.example.fake" })

        let plan = await service.plan(for: app)
        let first = try #require(plan.items.first)
        #expect(first.source == .appBundle(bundleID: "com.example.fake"))
        #expect(plan.blockedReason == nil)
    }

    @Test func scanSpaceCountsTheFolderAndReadsTheVolume() async throws {
        let fixture = try ServiceFixture("service-space")
        defer { fixture.cleanUp() }
        try fixture.tree.file("Documents/big.bin", bytes: 256 * 1024, random: true)
        let service = fixture.service()

        service.scanSpace(root: fixture.tree.root)
        try await waitUntil { isFinished(service.spacePhase) }

        let node = try #require(service.space)
        #expect(node.allocated >= 256 * 1024)
        #expect(service.volume != nil)
    }
}
