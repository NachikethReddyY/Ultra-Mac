import Darwin
import Foundation
import Testing
@testable import UltraMacCore

private struct ScanFakeOptimiser: FileOptimiser {
    let id = "scan-fake"
    let categories: Set<FileCategory>
    var isAvailable = true

    func optimise(input: URL, output: URL, options: BatchOptions) async throws {}
}

@Suite struct BatchScannerTests {
    private let optimisers: [any FileOptimiser] = [ScanFakeOptimiser(categories: [.image, .pdf])]

    /// a.png, sub/b.pdf, .hidden.png, notes.txt, a symlink, a hard-linked pair, a .ultramac- temp file
    /// and an already-marked png.
    private func makeTree() throws -> TempTree {
        let tree = try TempTree("scan")
        try tree.file("a.png", bytes: 100)
        try tree.file("sub/b.pdf", bytes: 100)
        try tree.file(".hidden.png", bytes: 100)
        try tree.text("notes.txt", "hello")
        try tree.symlink("link.png", to: tree.url("a.png"))
        let original = try tree.file("h1.pdf", bytes: 100)
        try tree.hardLink("h2.pdf", to: original)
        try tree.file(".ultramac-x.png", bytes: 100)
        let marked = try tree.file("marked.png", bytes: 100)
        FileFactsReader.setMarker(marked)
        return tree
    }

    private func reasons(_ skipped: [BatchItemResult]) -> [String: BatchSkipReason] {
        var map: [String: BatchSkipReason] = [:]
        for item in skipped {
            if case .skipped(let reason) = item.outcome { map[item.relativePath] = reason }
        }
        return map
    }

    @Test func listsWorkableFilesAndExplainsTheRest() throws {
        let tree = try makeTree()
        defer { tree.remove() }
        let options = BatchOptions(categories: [.image, .pdf])
        let (files, skipped) = try BatchScanner.scan(folder: tree.root, options: options, optimisers: optimisers)

        #expect(files.map(\.relativePath) == ["a.png", "sub/b.pdf"])
        let map = reasons(skipped)
        #expect(map["link.png"] == .symlink)
        #expect(map["h1.pdf"] == .hardLinked)
        #expect(map["h2.pdf"] == .hardLinked)
        #expect(map["notes.txt"] == .unsupported)
        #expect(map["marked.png"] == .alreadyOptimised)
        #expect(map[".hidden.png"] == nil)
        #expect(map[".ultramac-x.png"] == nil)
        #expect(!skipped.contains { $0.relativePath.hasPrefix(".") })
    }

    @Test func categoryOffWhenPDFSwitchedOff() throws {
        let tree = try makeTree()
        defer { tree.remove() }
        let options = BatchOptions(categories: [.image])
        let (files, skipped) = try BatchScanner.scan(folder: tree.root, options: options, optimisers: optimisers)

        #expect(files.map(\.relativePath) == ["a.png"])
        #expect(reasons(skipped)["sub/b.pdf"] == .categoryOff)
    }

    @Test func tooLargeAboveTheLimit() throws {
        let tree = try makeTree()
        defer { tree.remove() }
        let options = BatchOptions(categories: [.image, .pdf], maxFileBytes: 10)
        let (files, skipped) = try BatchScanner.scan(folder: tree.root, options: options, optimisers: optimisers)

        #expect(files.isEmpty)
        #expect(reasons(skipped)["a.png"] == .tooLarge)
        #expect(reasons(skipped)["sub/b.pdf"] == .tooLarge)
    }

    @Test func noAvailableOptimiserMakesImagesUnsupported() throws {
        let tree = try makeTree()
        defer { tree.remove() }
        let off = [ScanFakeOptimiser(categories: [.image], isAvailable: false)]
        let (files, skipped) = try BatchScanner.scan(folder: tree.root, options: BatchOptions(categories: [.image]), optimisers: off)

        #expect(files.isEmpty)
        #expect(reasons(skipped)["a.png"] == .unsupported)
    }

    @Test func throwsWhenFolderIsMissing() throws {
        let tree = try TempTree("missing")
        defer { tree.remove() }
        #expect(throws: (any Error).self) {
            try BatchScanner.scan(folder: tree.url("nope"), options: .standard, optimisers: optimisers)
        }
    }
}
