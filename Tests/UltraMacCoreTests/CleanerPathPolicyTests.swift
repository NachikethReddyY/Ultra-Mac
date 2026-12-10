import Foundation
import Testing
@testable import UltraMacCore

/// Every test works in its own `TempTree` (a fake home) and removes it with `defer`.
@Suite struct CleanerPathPolicyTests {
    private func makePolicy(_ tree: TempTree, ignored: [URL] = []) throws -> CleanerPathPolicy {
        try tree.dir("Applications")
        try tree.dir("Downloads")
        return CleanerPathPolicy(home: tree.root, appRoots: [tree.url("Applications")], scanRoots: [tree.root],
                                 duplicateRoots: [tree.url("Downloads")], ignored: ignored)
    }

    @Test func cacheChildIsAllowed() throws {
        let tree = try TempTree("policy-cache")
        defer { tree.remove() }
        let policy = try makePolicy(tree)
        let child = try tree.dir("Library/Caches/com.example.app")

        #expect(policy.check(child, source: .junk(.userCaches)) == nil)
    }

    @Test func cacheRootItselfIsProtected() throws {
        let tree = try TempTree("policy-root")
        defer { tree.remove() }
        let policy = try makePolicy(tree)
        let root = try tree.dir("Library/Caches")

        #expect(policy.check(root, source: .junk(.userCaches)) == .protectedPath)
    }

    @Test func grandchildOfCacheIsOutsideAllowedRoots() throws {
        let tree = try TempTree("policy-grand")
        defer { tree.remove() }
        let policy = try makePolicy(tree)
        let grandchild = try tree.dir("Library/Caches/com.example.app/nested")

        #expect(policy.check(grandchild, source: .junk(.userCaches)) == .outsideAllowedRoots)
    }

    @Test func funMacDataIsProtected() throws {
        let tree = try TempTree("policy-funmac")
        defer { tree.remove() }
        let policy = try makePolicy(tree)
        let file = try tree.text("Library/Application Support/FunMac/x", "data")

        #expect(policy.check(file, source: .junk(.userCaches)) == .protectedPath)
    }

    @Test func photoLibraryBundleIsProtected() throws {
        let tree = try TempTree("policy-photos")
        defer { tree.remove() }
        let policy = try makePolicy(tree)
        let file = try tree.file("Pictures/My.photoslibrary/x", bytes: 10)

        #expect(policy.check(file, source: .largeFile) == .protectedPath)
    }

    @Test func libraryFolderIsProtectedForLargeFiles() throws {
        let tree = try TempTree("policy-library")
        defer { tree.remove() }
        let policy = try makePolicy(tree)
        let file = try tree.file("Library/x", bytes: 10)

        #expect(policy.check(file, source: .largeFile) == .protectedPath)
    }

    @Test func ignoredFolderChildIsIgnored() throws {
        let tree = try TempTree("policy-ignored")
        defer { tree.remove() }
        let keep = try tree.dir("Documents/keep")
        let policy = try makePolicy(tree, ignored: [keep])
        let file = try tree.file("Documents/keep/big.bin", bytes: 10)

        #expect(policy.check(file, source: .largeFile) == .ignoredByUser)
    }

    @Test func systemPathIsProtected() throws {
        let tree = try TempTree("policy-system")
        defer { tree.remove() }
        let policy = try makePolicy(tree)

        #expect(policy.check(URL(fileURLWithPath: "/System/Library/x"), source: .largeFile) == .protectedPath)
    }

    @Test func pathThroughSymlinkedFolderIsRejected() throws {
        let tree = try TempTree("policy-link")
        defer { tree.remove() }
        let policy = try makePolicy(tree)
        let real = try tree.dir("real")
        try tree.file("real/x.bin", bytes: 10)
        try tree.symlink("linked", to: real)

        #expect(policy.check(tree.url("linked/x.bin"), source: .largeFile) == .symlinkInPath)
    }

    @Test func appleAppIsRefused() throws {
        let tree = try TempTree("policy-apple")
        defer { tree.remove() }
        let policy = try makePolicy(tree)
        let app = try tree.dir("Applications/Safari.app")

        #expect(policy.check(app, source: .appBundle(bundleID: "com.apple.Safari")) == .appleApp)
    }

    @Test func appDepthRules() throws {
        let tree = try TempTree("policy-apps")
        defer { tree.remove() }
        let policy = try makePolicy(tree)
        let direct = try tree.dir("Applications/Tool.app")
        let nested = try tree.dir("Applications/Suite/Tool.app")
        let deep = try tree.dir("Applications/A/B/Tool.app")

        #expect(policy.check(direct, source: .appBundle(bundleID: "com.example.tool")) == nil)
        #expect(policy.check(nested, source: .appBundle(bundleID: "com.example.tool")) == nil)
        #expect(policy.check(deep, source: .appBundle(bundleID: "com.example.tool")) == .outsideAllowedRoots)
    }

    @Test func homeAndLibraryAreProtected() throws {
        let tree = try TempTree("policy-home")
        defer { tree.remove() }
        let policy = try makePolicy(tree)

        #expect(policy.isProtected(tree.root))
        #expect(policy.isProtected(tree.url("Library")))
        #expect(!policy.isProtected(tree.url("Library/Caches/com.example.app")))
    }

    @Test func standardPolicyUsesApplicationsAndHome() throws {
        let tree = try TempTree("policy-standard")
        defer { tree.remove() }
        let policy = CleanerPathPolicy.standard(home: tree.root, ignored: [], duplicateRoots: [])

        #expect(policy.scanRoots == [policy.home])
        #expect(policy.allowedRoots(for: .appBundle(bundleID: "com.example.tool")).count == 2)
    }
}
