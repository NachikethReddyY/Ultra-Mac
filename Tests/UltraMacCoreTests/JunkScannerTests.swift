import Foundation
import Testing
@testable import UltraMacCore

/// Runs the junk scanner over a fake home folder in a temporary tree.
@Suite struct JunkScannerTests {
    /// Builds the fake home used by most tests. Every root derives from the tree, never the real home.
    private func makeHome(_ tree: TempTree) throws {
        try tree.file("Library/Caches/com.example.app/blob", bytes: 50_000)
        try tree.file("Library/Caches/com.example.big/blob", bytes: 200_000)
        try tree.file("Library/Caches/com.apple.Safari/x", bytes: 20_000)
        try tree.file("Library/Caches/pip/x", bytes: 20_000)
        try tree.dir("Library/Caches/com.example.empty")
        try tree.file("Library/Logs/FunMac/x", bytes: 20_000)
        try tree.file("Library/Logs/App/x", bytes: 20_000)
        try tree.file(".npm/_cacache/x", bytes: 20_000)
        let now = Date()
        let sixtyDaysAgo = now.addingTimeInterval(-60 * 86_400)
        let tenDaysAgo = now.addingTimeInterval(-10 * 86_400)
        try tree.file("Downloads/old.dmg", bytes: 20_000, modified: sixtyDaysAgo)
        try tree.file("Downloads/new.dmg", bytes: 20_000, modified: now)
        try tree.file("Downloads/stuck.crdownload", bytes: 20_000, modified: tenDaysAgo)
        try tree.file(".Trash/thing", bytes: 20_000)
    }

    private func names(_ result: JunkScanResult, _ category: JunkCategory) -> [String] {
        (result.items[category] ?? []).map(\.name)
    }

    @Test func findsExpectedNamesPerCategory() async throws {
        let tree = try TempTree("junk")
        defer { tree.remove() }
        try makeHome(tree)
        let scanner = JunkScanner(home: tree.root)
        let wanted: Set<JunkCategory> = [.userCaches, .userLogs, .npmCache, .pipCache,
                                         .oldInstallers, .partialDownloads, .trash]
        let result = await scanner.scan(categories: wanted, sizer: DirectorySizer())

        #expect(names(result, .userCaches) == ["com.example.big", "com.example.app"])
        #expect(names(result, .userLogs) == ["App"])
        #expect(names(result, .npmCache) == ["_cacache"])
        #expect(names(result, .pipCache) == ["pip"])
        #expect(names(result, .oldInstallers) == ["old.dmg"])
        #expect(names(result, .partialDownloads) == ["stuck.crdownload"])
        #expect(names(result, .trash) == ["thing"])
        #expect(result.unreadable.isEmpty)
    }

    @Test func ownerBundleIDComesFromTheCacheFolderName() async throws {
        let tree = try TempTree("owner")
        defer { tree.remove() }
        try makeHome(tree)
        let result = await JunkScanner(home: tree.root).scan(categories: [.userCaches, .pipCache],
                                                             sizer: DirectorySizer())
        let app = try #require((result.items[.userCaches] ?? []).first { $0.name == "com.example.app" })
        #expect(app.ownerBundleID == "com.example.app")
        #expect(app.risk == .safe)
        #expect(app.source == .junk(.userCaches))
        let pip = try #require(result.items[.pipCache]?.first)
        #expect(pip.ownerBundleID == nil)
    }

    @Test func itemsAreLargestFirst() async throws {
        let tree = try TempTree("order")
        defer { tree.remove() }
        try makeHome(tree)
        let result = await JunkScanner(home: tree.root).scan(categories: [.userCaches], sizer: DirectorySizer())
        let sizes = (result.items[.userCaches] ?? []).map(\.allocatedBytes)
        #expect(sizes == sizes.sorted(by: >))
        #expect(sizes.count == 2)
    }

    @Test func unrequestedCategoriesAreAbsent() async throws {
        let tree = try TempTree("requested")
        defer { tree.remove() }
        try makeHome(tree)
        let result = await JunkScanner(home: tree.root).scan(categories: [.userCaches], sizer: DirectorySizer())
        #expect(result.items[.trash] == nil)
        #expect(result.items[.userLogs] == nil)
        #expect(result.items.keys.allSatisfy { $0 == .userCaches })
    }

    @Test func trashKeepsDotFilesButNotDSStore() async throws {
        let tree = try TempTree("trash")
        defer { tree.remove() }
        try tree.file(".Trash/.hidden", bytes: 20_000)
        try tree.file(".Trash/.DS_Store", bytes: 20_000)
        let result = await JunkScanner(home: tree.root).scan(categories: [.trash], sizer: DirectorySizer())
        #expect(names(result, .trash) == [".hidden"])
    }

    @Test func unreadableRootIsReportedNotSkippedSilently() async throws {
        let tree = try TempTree("unreadable")
        defer { tree.remove() }
        try tree.file("Library/Logs/App/x", bytes: 20_000)
        let logs = tree.url("Library/Logs")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: logs.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: logs.path) }

        let result = await JunkScanner(home: tree.root).scan(categories: [.userLogs], sizer: DirectorySizer())
        #expect(result.unreadable.contains(.userLogs))
    }

    @Test func emptyFoldersAreLeftOut() async throws {
        let tree = try TempTree("empty")
        defer { tree.remove() }
        try makeHome(tree)
        let result = await JunkScanner(home: tree.root).scan(categories: [.userCaches], sizer: DirectorySizer())
        #expect(!names(result, .userCaches).contains("com.example.empty"))
    }

    @Test func cancelledScanReturnsWithoutScanning() async throws {
        let tree = try TempTree("cancel")
        defer { tree.remove() }
        try makeHome(tree)
        let task = Task {
            await JunkScanner(home: tree.root).scan(categories: Set(JunkCategory.allCases), sizer: DirectorySizer())
        }
        task.cancel()
        let result = await task.value
        #expect(result.items.count < JunkCategory.allCases.count)
    }
}
