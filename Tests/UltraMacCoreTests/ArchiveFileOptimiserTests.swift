import Foundation
import Testing
@testable import UltraMacCore

@Suite struct ArchiveFileOptimiserTests {
    private let unzip = URL(fileURLWithPath: "/usr/bin/unzip")
    private let zip = URL(fileURLWithPath: "/usr/bin/zip")

    @Test func cancellingStopsAnActiveTool() async throws {
        let task = Task {
            try await ProcessRunner.runCancellable(URL(fileURLWithPath: "/bin/sleep"), ["10"])
        }
        try await Task.sleep(for: .milliseconds(100))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    /// Creates `archive` from `names` (relative to `folder`) with /usr/bin/zip, in the order given.
    private func makeArchive(_ archive: URL, from names: [String], in folder: URL,
                             stored: Bool = true, password: String? = nil) throws {
        var arguments = ["-X", stored ? "-0" : "-9", "-q", "-nw"]
        if let password { arguments += ["-P", password] }
        arguments += [archive.path, "-@"]
        let list = Data((names.joined(separator: "\n") + "\n").utf8)
        let result = try ProcessRunner.run(zip, arguments, in: folder, stdin: list)
        guard result.status == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    private func entryNames(_ archive: URL) throws -> [String] {
        let result = try ProcessRunner.run(unzip, ["-Z1", archive.path])
        return String(decoding: result.stdout, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    private func verifies(_ archive: URL) throws -> Bool {
        try ProcessRunner.run(unzip, ["-tqq", archive.path]).status == 0
    }

    /// Runs `optimise` and returns the skip reason, nil when it succeeds or fails otherwise.
    private func skipReason(_ body: () async throws -> Void) async -> BatchSkipReason? {
        do {
            try await body()
            return nil
        } catch let skip as BatchSkip {
            return skip.reason
        } catch {
            return nil
        }
    }

    /// Replaces every occurrence of `target` with `replacement` (same length, so offsets stay valid).
    private func patching(_ data: Data, _ target: String, with replacement: String) -> Data {
        let from = Data(target.utf8)
        let to = Data(replacement.utf8)
        var result = data
        var index = result.startIndex
        while let range = result.range(of: from, in: index..<result.endIndex) {
            result.replaceSubrange(range, with: to)
            index = result.index(range.lowerBound, offsetBy: to.count)
        }
        return result
    }

    private func repeatedXML(_ count: Int) -> String {
        String(repeating: "<w:p><w:r><w:t>Hello world, this is repeated text.</w:t></w:r></w:p>", count: count)
    }

    /// Stand-in image optimiser: every image becomes 10 bytes.
    private struct TinyImageShrinker: FileOptimiser {
        let id = "test-shrinker"
        let categories: Set<FileCategory> = [.image]
        var isAvailable: Bool { true }

        func optimise(input: URL, output: URL, options: BatchOptions) async throws {
            try Data(repeating: 1, count: 10).write(to: output)
        }
    }

    @Test func docxShrinksKeepsEntriesAndVerifies() async throws {
        let tree = try TempTree("archive")
        defer { tree.remove() }
        try tree.text("pkg/[Content_Types].xml", "<Types/>")
        try tree.text("pkg/word/document.xml", repeatedXML(300))
        try tree.file("pkg/word/media/image1.png", bytes: 4096, random: true)
        let docx = tree.url("doc.docx")
        let names = ["[Content_Types].xml", "word/document.xml", "word/media/image1.png"]
        try makeArchive(docx, from: names, in: tree.url("pkg"))
        let originalBytes = try Data(contentsOf: docx)
        let output = tree.url("doc-out.docx")

        try await ArchiveFileOptimiser().optimise(input: docx, output: output, options: .standard)

        #expect(try Data(contentsOf: output).count < originalBytes.count)
        #expect(try entryNames(output) == names)
        #expect(try verifies(output))
        #expect(try Data(contentsOf: docx) == originalBytes)
    }

    @Test func imagesInsideArchiveUseTheImageOptimiserWhenGiven() async throws {
        let tree = try TempTree("archive")
        defer { tree.remove() }
        try tree.text("pkg/[Content_Types].xml", "<Types/>")
        try tree.file("pkg/word/media/image1.png", bytes: 4096, random: true)
        let docx = tree.url("img.docx")
        try makeArchive(docx, from: ["[Content_Types].xml", "word/media/image1.png"], in: tree.url("pkg"))
        let output = tree.url("img-out.docx")

        try await ArchiveFileOptimiser(imageOptimiser: TinyImageShrinker())
            .optimise(input: docx, output: output, options: .standard)

        let image = try ProcessRunner.run(unzip, ["-p", output.path, "word/media/image1.png"])
        #expect(image.stdout.count == 10)
        #expect(try verifies(output))
    }

    @Test func epubKeepsStoredMimetypeFirst() async throws {
        let tree = try TempTree("archive")
        defer { tree.remove() }
        try tree.text("book/mimetype", "application/epub+zip")
        try tree.text("book/OEBPS/content.xml", repeatedXML(300))
        let epub = tree.url("book.epub")
        try makeArchive(epub, from: ["mimetype", "OEBPS/content.xml"], in: tree.url("book"))
        let output = tree.url("book-out.epub")

        try await ArchiveFileOptimiser().optimise(input: epub, output: output, options: .standard)

        #expect(try entryNames(output) == ["mimetype", "OEBPS/content.xml"])
        #expect(try verifies(output))
        let verbose = try ProcessRunner.run(unzip, ["-Z", "-v", output.path])
        let methodLine = String(decoding: verbose.stdout, as: UTF8.self)
            .split(separator: "\n")
            .first { $0.contains("compression method:") }
        #expect(methodLine.map { $0.contains("none") || $0.contains("stored") } == true)
    }

    @Test func parentFolderEntryIsSkipped() async throws {
        let tree = try TempTree("archive")
        defer { tree.remove() }
        // Same-length rename inside the archive: "abcdefgh.txt" becomes "../abcde.txt".
        try tree.text("src/abcdefgh.txt", "evil")
        let bad = tree.url("bad.zip")
        try makeArchive(bad, from: ["abcdefgh.txt"], in: tree.url("src"))
        let patched = patching(try Data(contentsOf: bad), "abcdefgh.txt", with: "../abcde.txt")
        try patched.write(to: bad)

        let reason = await skipReason {
            try await ArchiveFileOptimiser().optimise(input: bad, output: tree.url("bad-out.zip"), options: .standard)
        }
        #expect(reason == .unsupported)
    }

    @Test func encryptedArchiveIsSkipped() async throws {
        let tree = try TempTree("archive")
        defer { tree.remove() }
        try tree.text("src/note.txt", repeatedXML(300))
        let secret = tree.url("secret.zip")
        try makeArchive(secret, from: ["note.txt"], in: tree.url("src"), stored: false, password: "secret")

        let reason = await skipReason {
            try await ArchiveFileOptimiser().optimise(input: secret, output: tree.url("secret-out.zip"), options: .standard)
        }
        #expect(reason == .encrypted)
    }

    @Test func nonArchiveTypeIsUnsupported() async throws {
        let tree = try TempTree("archive")
        defer { tree.remove() }
        let text = try tree.text("notes.txt", "plain text")
        let reason = await skipReason {
            try await ArchiveFileOptimiser().optimise(input: text, output: tree.url("notes-out.txt"), options: .standard)
        }
        #expect(reason == .unsupported)
    }
}
