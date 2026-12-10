import Darwin
import Foundation
import Testing
@testable import UltraMacCore

/// Runs the large and old finder over files in a temporary tree.
@Suite struct LargeOldFinderTests {
    /// Sets access and modification times, which FileManager cannot do.
    private func setTimes(_ url: URL, accessed: Date, modified: Date) throws {
        func spec(_ date: Date) -> timespec {
            timespec(tv_sec: Int(date.timeIntervalSince1970), tv_nsec: 0)
        }
        let times = [spec(accessed), spec(modified)]
        guard utimensat(AT_FDCWD, url.path, times, 0) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    private func monthsAgo(_ months: Int) -> Date {
        Date().addingTimeInterval(-Double(months) * 30 * 86_400)
    }

    @Test func findsLargeFile() async throws {
        let tree = try TempTree("large")
        defer { tree.remove() }
        let file = try tree.file("Movies/big.bin", bytes: 2_000_000)
        try setTimes(file, accessed: monthsAgo(6), modified: monthsAgo(6))
        let options = LargeOldOptions(roots: [tree.root], minLargeBytes: 1_000_000)
        let items = await LargeOldFinder().find(options, sizer: DirectorySizer())

        let big = try #require(items.first { $0.name == "big.bin" })
        #expect(big.source == .largeFile)
        #expect(big.risk == .caution)
        #expect(big.allocatedBytes >= 2_000_000)
        #expect(big.note.hasPrefix("Not opened since"))
    }

    @Test func recentlyUsedLargeFileIsNotListed() async throws {
        let tree = try TempTree("recentLarge")
        defer { tree.remove() }
        try tree.file("Downloads/video.mp4", bytes: 2_000_000)
        let options = LargeOldOptions(roots: [tree.root], minLargeBytes: 1_000_000)
        let items = await LargeOldFinder().find(options, sizer: DirectorySizer())
        #expect(items.isEmpty)
    }

    @Test func installerLeftForADayIsListedWithAReason() async throws {
        let tree = try TempTree("installer")
        defer { tree.remove() }
        let dmg = try tree.file("Downloads/App.dmg", bytes: 2_000_000)
        let fiveDaysAgo = Date().addingTimeInterval(-5 * 86_400)
        try setTimes(dmg, accessed: fiveDaysAgo, modified: fiveDaysAgo)
        try tree.file("Downloads/fresh.dmg", bytes: 2_000_000)   // just downloaded: left alone
        let options = LargeOldOptions(roots: [tree.root], minLargeBytes: 1_000_000)
        let items = await LargeOldFinder().find(options, sizer: DirectorySizer())

        #expect(items.map(\.name) == ["App.dmg"])
        #expect(items.first?.note.hasPrefix("Installer that has probably done its job.") == true)
    }

    @Test func findsOldFileByAccessAndModificationDate() async throws {
        let tree = try TempTree("old")
        defer { tree.remove() }
        let url = try tree.file("Archive/old.bin", bytes: 1_500_000)
        let twoYearsAgo = Date().addingTimeInterval(-2 * 365 * 86_400)
        try setTimes(url, accessed: twoYearsAgo, modified: twoYearsAgo)

        // The default large threshold (100 MB) is not reached, so the file can only be old.
        let options = LargeOldOptions(roots: [tree.root], minLargeBytes: 100 * 1_048_576, minOldBytes: 1_000_000)
        let items = await LargeOldFinder().find(options, sizer: DirectorySizer())

        let old = try #require(items.first { $0.name == "old.bin" })
        #expect(old.source == .oldFile)
        #expect(old.note.hasPrefix("Not opened since"))
        #expect(old.lastUsed != nil)
    }

    @Test func recentlyOpenedFileIsNotOld() async throws {
        let tree = try TempTree("recent")
        defer { tree.remove() }
        try tree.file("Archive/fresh.bin", bytes: 1_500_000)
        let options = LargeOldOptions(roots: [tree.root], minLargeBytes: 100 * 1_048_576, minOldBytes: 1_000_000)
        let items = await LargeOldFinder().find(options, sizer: DirectorySizer())
        #expect(!items.contains { $0.name == "fresh.bin" })
    }

    @Test func excludedFoldersAndPackageContentsAreSkipped() async throws {
        let tree = try TempTree("excluded")
        defer { tree.remove() }
        try tree.file("Library/Caches/huge.bin", bytes: 2_000_000)
        try tree.file("Apps/X.app/Contents/Resources/inside.bin", bytes: 2_000_000)
        let keep = try tree.file("Apps/keep.bin", bytes: 2_000_000)
        try setTimes(keep, accessed: monthsAgo(6), modified: monthsAgo(6))
        let options = LargeOldOptions(roots: [tree.root], minLargeBytes: 1_000_000,
                                      excluded: [tree.url("Library")])
        let items = await LargeOldFinder().find(options, sizer: DirectorySizer())

        #expect(items.map(\.name) == ["keep.bin"])
    }

    @Test func symlinksAreNotFollowedOrListed() async throws {
        let tree = try TempTree("links")
        defer { tree.remove() }
        let target = try tree.file("real/big.bin", bytes: 2_000_000)
        try tree.symlink("links/alias.bin", to: target)
        let options = LargeOldOptions(roots: [tree.url("links")], minLargeBytes: 1_000_000)
        let items = await LargeOldFinder().find(options, sizer: DirectorySizer())
        #expect(items.isEmpty)
    }

    @Test func largestFirst() async throws {
        let tree = try TempTree("sorted")
        defer { tree.remove() }
        let small = try tree.file("a/small.bin", bytes: 2_000_000)
        let large = try tree.file("a/large.bin", bytes: 4_000_000)
        for url in [small, large] { try setTimes(url, accessed: monthsAgo(6), modified: monthsAgo(6)) }
        let options = LargeOldOptions(roots: [tree.root], minLargeBytes: 1_000_000)
        let items = await LargeOldFinder().find(options, sizer: DirectorySizer())
        #expect(items.map(\.name) == ["large.bin", "small.bin"])
    }
}
