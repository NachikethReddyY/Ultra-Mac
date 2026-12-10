import CoreGraphics
import Foundation
import Testing
@testable import UltraMacCore

/// Space map scanner, volume numbers and treemap layout. Every file lives in a TempTree.
@Suite struct SpaceMapTests {
    @Test func hardLinksCountOnceAndSymlinksAreLinksOnly() async throws {
        let t = try TempTree("space-links")
        let outside = try TempTree("space-outside")
        defer { t.remove(); outside.remove() }
        for name in ["1.txt", "2.txt", "3.txt"] {
            try t.file("a/\(name)", bytes: 100)
        }
        let big = try t.file("b.bin", bytes: 1_000_000)
        _ = try t.hardLink("b-link.bin", to: big)
        let huge = try outside.file("huge.bin", bytes: 5_000_000)
        try t.symlink("link", to: huge)

        let root = try await SpaceScanner().scan(t.root)

        let a = try #require(root.children.first { $0.name == "a" })
        let b = try #require(root.children.first { $0.name == "b.bin" })
        let linked = try #require(root.children.first { $0.name == "b-link.bin" })
        let link = try #require(root.children.first { $0.name == "link" })
        #expect(linked.allocated == 0)
        #expect(b.allocated >= 1_000_000)
        #expect(!link.isDirectory)
        #expect(link.allocated < 1_000_000)
        #expect(root.allocated == a.allocated + b.allocated + link.allocated)
        #expect(root.allocated < 2_000_000)
    }

    @Test func childrenAreSortedLargestFirst() async throws {
        let t = try TempTree("space-sort")
        defer { t.remove() }
        try t.file("small.bin", bytes: 10_000)
        try t.file("big.bin", bytes: 1_000_000)
        try t.file("mid.bin", bytes: 100_000)

        let root = try await SpaceScanner().scan(t.root)

        #expect(root.children.map(\.name) == ["big.bin", "mid.bin", "small.bin"])
        #expect(root.children.map(\.allocated) == root.children.map(\.allocated).sorted(by: >))
    }

    @Test func smallerChildrenFoldIntoAnAggregate() async throws {
        let t = try TempTree("space-aggregate")
        defer { t.remove() }
        try t.file("one.bin", bytes: 1_000_000)
        try t.file("two.bin", bytes: 900_000)
        for name in ["c.txt", "d.txt", "e.txt"] {
            try t.text(name, "x")
        }

        let root = try await SpaceScanner(keepChildren: 2).scan(t.root)

        #expect(root.children.count == 3)
        let aggregate = try #require(root.children.last)
        #expect(aggregate.isAggregate)
        #expect(aggregate.aggregateCount == 3)
        #expect(aggregate.id == t.root.path + "/…")
        #expect(root.children.prefix(2).map(\.name) == ["one.bin", "two.bin"])
    }

    @Test func unreadableFolderIsRestricted() async throws {
        let t = try TempTree("space-restricted")
        defer { t.remove() }
        let locked = try t.dir("locked")
        try t.text("locked/secret.txt", "hidden")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)

        let root = try await SpaceScanner().scan(t.root)

        let node = try #require(root.children.first { $0.name == "locked" })
        #expect(node.isRestricted)
        #expect(node.children.isEmpty)
    }

    @Test func packageIsSizedButItsChildrenAreDropped() async throws {
        let t = try TempTree("space-package")
        defer { t.remove() }
        try t.file("Thing.app/Contents/payload.bin", bytes: 500_000)

        let root = try await SpaceScanner().scan(t.root)

        let package = try #require(root.children.first { $0.name == "Thing.app" })
        #expect(package.isPackage)
        #expect(package.children.isEmpty)
        #expect(package.allocated >= 500_000)
    }

    @Test func cancelledScanThrows() async throws {
        let t = try TempTree("space-cancel")
        defer { t.remove() }
        try t.file("a.bin", bytes: 1000)
        let scanner = SpaceScanner()
        let root = t.root

        let work = Task<SpaceNode, Error> {
            // Wait until cancelled so the scan starts with cancellation already set.
            while !Task.isCancelled { await Task.yield() }
            return try await scanner.scan(root)
        }
        work.cancel()

        await #expect(throws: CancellationError.self) {
            _ = try await work.value
        }
    }

    @Test func volumeSpaceArithmetic() {
        let space = VolumeSpace(total: 1000, available: 300, availableForImportantUsage: 400)

        #expect(space.used == 700)
        #expect(space.purgeable == 100)
        #expect(space.elsewhere(scanned: 500) == 200)
        #expect(space.elsewhere(scanned: 900) == 0)
    }

    @Test func volumeSpaceReadsTempVolume() throws {
        let t = try TempTree("space-volume")
        defer { t.remove() }

        let space = try #require(VolumeSpace.read(for: t.root))

        #expect(space.total > 0)
        #expect(space.used > 0)
    }

    @Test func treemapTilesAreProportionalAndNonOverlapping() throws {
        let rect = CGRect(x: 0, y: 0, width: 600, height: 400)
        let sizes: [Double] = [6, 6, 4, 3, 2, 2, 1]
        let tiles = TreemapLayout.squarify(sizes, in: rect)

        #expect(tiles.count == 7)
        let total = sizes.reduce(0, +)
        for tile in tiles {
            #expect(rect.insetBy(dx: -0.001, dy: -0.001).contains(tile.rect))
            let expected = Double(rect.width * rect.height) * sizes[tile.index] / total
            let area = Double(tile.rect.width * tile.rect.height)
            #expect(abs(area - expected) <= expected * 0.01)
        }
        for (i, a) in tiles.enumerated() {
            for b in tiles.dropFirst(i + 1) {
                let overlap = a.rect.intersection(b.rect)
                #expect(overlap.isNull || overlap.width * overlap.height < 0.5)
            }
        }
        let covered = tiles.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }
        #expect(abs(covered - 240_000) < 1)
    }

    @Test func treemapIgnoresZeroSizesAndFillsForOneItem() throws {
        let rect = CGRect(x: 10, y: 20, width: 300, height: 200)

        let tiles = TreemapLayout.squarify([0, 5, 0], in: rect)
        #expect(tiles.map(\.index) == [1])

        let single = TreemapLayout.squarify([42], in: rect)
        #expect(single.count == 1)
        let tile = try #require(single.first)
        #expect(abs(tile.rect.width - 300) < 0.001 && abs(tile.rect.height - 200) < 0.001)
        #expect(TreemapLayout.squarify([0, 0], in: rect).isEmpty)
    }
}
