import Darwin
import Foundation
import Testing
@testable import UltraMacCore

/// Every test works in its own `TempTree` and removes it with `defer`.
@Suite struct CleanerFoundationTests {
    @Test func canonicalResolvesParentButKeepsSymlinkItem() throws {
        let tree = try TempTree("canon")
        defer { tree.remove() }
        let real = try tree.file("real.txt", bytes: 10)
        let link = try tree.symlink("link.txt", to: real)

        let canonical = try #require(CleanerPath.canonical(link))
        #expect(canonical.path == link.path)
        #expect(canonical.path != real.path)
    }

    @Test func canonicalRejectsDotDotAndRelative() throws {
        let tree = try TempTree("dotdot")
        defer { tree.remove() }
        let dotDot = URL(fileURLWithPath: tree.root.path + "/../escape")
        #expect(CleanerPath.canonical(dotDot) == nil)
        let relative = try #require(URL(string: "relative/file"))
        #expect(CleanerPath.canonical(relative) == nil)
        #expect(CleanerPath.canonical(URL(fileURLWithPath: "/")) == nil)
    }

    @Test func canonicalOfPathUnderSymlinkedFolderDiffers() throws {
        let tree = try TempTree("folderlink")
        defer { tree.remove() }
        let realDir = try tree.dir("real")
        _ = try tree.file("real/file.txt", bytes: 4)
        try tree.symlink("L", to: realDir)

        let canonical = try #require(CleanerPath.canonical(tree.url("L/file.txt")))
        #expect(canonical.path == tree.url("real/file.txt").path)
    }

    @Test func isInsideIsCaseInsensitiveAndStrict() {
        let parent = URL(fileURLWithPath: "/Users/someone/Library")
        #expect(CleanerPath.isInside(URL(fileURLWithPath: "/users/SOMEONE/library/Caches/x"), parent))
        #expect(!CleanerPath.isInside(parent, parent))
        #expect(CleanerPath.isSameOrInside(parent, parent))
        #expect(!CleanerPath.isInside(URL(fileURLWithPath: "/Users/someone/Libraryish/x"), parent))
    }

    @Test func depthCountsComponents() {
        let parent = URL(fileURLWithPath: "/a/b")
        #expect(CleanerPath.depth(of: URL(fileURLWithPath: "/a/b/c"), in: parent) == 1)
        #expect(CleanerPath.depth(of: URL(fileURLWithPath: "/a/b/c/d"), in: parent) == 2)
        #expect(CleanerPath.depth(of: parent, in: parent) == nil)
        #expect(CleanerPath.depth(of: URL(fileURLWithPath: "/x"), in: parent) == nil)
    }

    @Test func snapshotMatchesFolderAfterNewChild() throws {
        let tree = try TempTree("snapdir")
        defer { tree.remove() }
        let folder = try tree.dir("folder")
        let before = try #require(ItemSnapshot.capture(folder))
        _ = try tree.file("folder/new.txt", bytes: 50)
        let after = try #require(ItemSnapshot.capture(folder))
        #expect(before.matches(after))
    }

    @Test func snapshotFailsFileAfterRewrite() throws {
        let tree = try TempTree("snapfile")
        defer { tree.remove() }
        let file = try tree.file("f.bin", bytes: 100)
        let before = try #require(ItemSnapshot.capture(file))
        _ = try tree.file("f.bin", bytes: 200)
        let after = try #require(ItemSnapshot.capture(file))
        #expect(!before.matches(after))
    }

    @Test func sizerCountsHardLinksOnce() async throws {
        let tree = try TempTree("hardlink")
        defer { tree.remove() }
        let original = try tree.file("d/a.bin", bytes: 100_000, random: true)
        _ = try tree.hardLink("d/b.bin", to: original)

        let single = await DirectorySizer().size(of: original).allocated
        let folder = await DirectorySizer().size(of: tree.url("d")).allocated
        #expect(single > 0)
        #expect(folder == single)
    }

    @Test func sizerDoesNotFollowSymlinks() async throws {
        let tree = try TempTree("symlinksize")
        defer { tree.remove() }
        let outside = try tree.file("outside/big.bin", bytes: 1_000_000, random: true)
        _ = try tree.dir("d")
        _ = try tree.symlink("d/link.bin", to: outside)

        let totals = await DirectorySizer().size(of: tree.url("d"))
        #expect(totals.allocated < 16 * 1024)
    }

    @Test func allJunkCategoriesHaveRoots() {
        for category in JunkCategory.allCases {
            #expect(!category.relativeRoots.isEmpty, "\(category)")
        }
    }

    @Test func onlySafeCategoriesSelectedByDefault() {
        let selected = CleanerSettings().selectedCategories
        #expect(!selected.isEmpty)
        #expect(selected.allSatisfy { $0.risk == .safe })
        #expect(selected == Set(JunkCategory.allCases.filter { $0.risk == .safe }))
    }

    @MainActor
    @Test func cleanerEntryBuildsCleanerModule() throws {
        let entry = try #require(ModuleCatalog.entry(id: "cleaner"))
        let module = try #require(entry.makeModule() as? CleanerModule)
        #expect(module.id == CleanerModule.moduleID)
        #expect(entry.category == .files)
        #expect(module.category == .files)
        #expect(!entry.enabledByDefault)
        #expect(!module.enabledByDefault)
    }
}
