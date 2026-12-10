import Darwin
import Foundation
import Testing
@testable import UltraMacCore

@Suite struct DuplicateFinderTests {
    @Test func identicalCopiesFormOneGroupAndATailDifferenceSplitsThem() async throws {
        let tree = try TempTree("dupes")
        defer { tree.remove() }
        let one = try tree.file("a/one.bin", bytes: 200_000, random: true)
        try tree.dir("b")
        try FileManager.default.copyItem(at: one, to: tree.url("b/two.bin"))
        // Same length, differs only in the last byte: the partial hash must see the tail.
        var changed = try Data(contentsOf: one)
        changed[changed.count - 1] ^= 0xFF
        try tree.dir("c")
        try changed.write(to: tree.url("c/three.bin"))

        let groups = try await DuplicateFinder().find(in: [tree.root], sizer: DirectorySizer())
        #expect(groups.count == 1)
        let group = try #require(groups.first)
        #expect(group.items.count == 2)
        #expect(Set(group.items.map(\.name)) == ["one.bin", "two.bin"])
        #expect(group.fileBytes == 200_000)
        #expect(group.items.allSatisfy { $0.risk == .caution })
        #expect(group.items.allSatisfy { $0.snapshot.size == 200_000 })
    }

    @Test func hardLinkIsNotADuplicate() async throws {
        let tree = try TempTree("hardlink")
        defer { tree.remove() }
        let one = try tree.file("one.bin", bytes: 150_000, random: true)
        try tree.hardLink("link.bin", to: one)

        let groups = try await DuplicateFinder().find(in: [tree.root], sizer: DirectorySizer())
        #expect(groups.isEmpty)
    }

    @Test func filesInsidePackagesAreIgnored() async throws {
        let tree = try TempTree("package")
        defer { tree.remove() }
        try tree.file("X.app/Contents/a.bin", bytes: 150_000, fill: 0x41)
        try tree.file("X.app/Contents/b.bin", bytes: 150_000, fill: 0x41)

        let groups = try await DuplicateFinder().find(in: [tree.root], sizer: DirectorySizer())
        #expect(groups.isEmpty)
    }

    @Test func excludedFoldersAreIgnored() async throws {
        let tree = try TempTree("excluded")
        defer { tree.remove() }
        try tree.file("keep/a.bin", bytes: 150_000, fill: 0x42)
        try tree.file("skip/b.bin", bytes: 150_000, fill: 0x42)

        let groups = try await DuplicateFinder().find(in: [tree.root], excluded: [tree.url("skip")], sizer: DirectorySizer())
        #expect(groups.isEmpty)
    }

    @Test func minBytesIsRespected() async throws {
        let tree = try TempTree("minbytes")
        defer { tree.remove() }
        try tree.file("a.bin", bytes: 50_000, fill: 0x43)
        try tree.file("b.bin", bytes: 50_000, fill: 0x43)

        let defaults = try await DuplicateFinder().find(in: [tree.root], sizer: DirectorySizer())
        #expect(defaults.isEmpty)
        let lowered = try await DuplicateFinder(minBytes: 10_000).find(in: [tree.root], sizer: DirectorySizer())
        #expect(lowered.count == 1)
    }

    @Test func partialHashIgnoresTheMiddleButFullHashDoesNot() throws {
        let tree = try TempTree("hashes")
        defer { tree.remove() }
        let original = try tree.file("a.bin", bytes: 300_000, random: true)
        var middle = try Data(contentsOf: original)
        middle[150_000] ^= 0x01
        try middle.write(to: tree.url("b.bin"))

        let first = try DuplicateFinder.partialHash(original, chunk: 64 * 1024)
        let second = try DuplicateFinder.partialHash(tree.url("b.bin"), chunk: 64 * 1024)
        #expect(first == second)
        #expect(try DuplicateFinder.fullHash(original) != DuplicateFinder.fullHash(tree.url("b.bin")))
    }

    @Test func clonedCopyIsFlaggedAndFreesLessThanTwoCopies() async throws {
        let tree = try TempTree("clone")
        defer { tree.remove() }
        let original = try tree.file("orig.bin", bytes: 300_000, random: true)
        // APFS clone. On a volume without clones this fails and the clone checks are skipped.
        guard clonefile(original.path, tree.url("clone.bin").path, 0) == 0 else { return }

        let groups = try await DuplicateFinder().find(in: [tree.root], sizer: DirectorySizer())
        let group = try #require(groups.first)
        #expect(group.items.count == 2)
        #expect(group.clonedItemIDs.count == 2)
        // Both copies share blocks, so keeping one frees nothing.
        #expect(group.reclaimableBytes == 0)
    }

    @Test func cloneOfTheKeptCopyFreesNothingButAnIndependentCopyStillCounts() async throws {
        let tree = try TempTree("clone-mixed")
        defer { tree.remove() }
        let original = try tree.file("orig.bin", bytes: 300_000, random: true)
        guard clonefile(original.path, tree.url("clone.bin").path, 0) == 0 else { return }
        // Same bytes, separate storage: the only copy that frees space.
        let bytes = try Data(contentsOf: original)
        try bytes.write(to: tree.url("independent.bin"))
        let oldest = Date(timeIntervalSinceNow: -3_000)
        let middle = Date(timeIntervalSinceNow: -2_000)
        let newest = Date(timeIntervalSinceNow: -1_000)
        try FileManager.default.setAttributes([.modificationDate: oldest], ofItemAtPath: original.path)
        try FileManager.default.setAttributes([.modificationDate: middle], ofItemAtPath: tree.url("clone.bin").path)
        try FileManager.default.setAttributes([.modificationDate: newest], ofItemAtPath: tree.url("independent.bin").path)

        let groups = try await DuplicateFinder().find(in: [tree.root], sizer: DirectorySizer())
        let group = try #require(groups.first)
        #expect(group.items.count == 3)
        #expect(group.items.first?.name == "orig.bin")
        let independent = try #require(group.items.first { $0.name == "independent.bin" })
        #expect(!group.clonedItemIDs.contains(independent.id))
        // The kept original and its clone share blocks: only the independent copy is reclaimed.
        #expect(group.reclaimableBytes == independent.allocatedBytes)
    }
}
