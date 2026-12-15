import Darwin
import Foundation
import Testing
@testable import UltraMacCore

@Suite struct BatchReplacerTests {
    private let options = BatchOptions(categories: [.image], minimumSavingsPercent: 2, minimumSavingsBytes: 1024)

    private func batchFile(_ url: URL, relative: String, category: FileCategory = .image) throws -> BatchFile {
        let signature = try #require(BatchFileSignature(url: url))
        return BatchFile(url: url, relativePath: relative, category: category, bytes: signature.size, modified: signature.modified)
    }

    private func text(_ url: URL) throws -> Data { try Data(contentsOf: url) }

    @Test func smallerResultReplacesOriginalKeepsXattrDateAndMarker() async throws {
        let tree = try TempTree("replace")
        defer { tree.remove() }
        let original = try tree.file("a.png", bytes: 100_000, fill: 0x41, modified: Date(timeIntervalSince1970: 1_600_000_000))
        let name = "com.ultramac.test"
        let value = Array("kept".utf8)
        #expect(setxattr(original.path, name, value, value.count, 0, 0) == 0)
        let file = try batchFile(original, relative: "a.png")
        let before = try #require(BatchFileSignature(url: original))
        let result = try tree.file(".ultramac-r.png", bytes: 10_000)

        let outcome = await BatchReplacer(backup: nil).commit(result: result, file: file, before: before, options: options)

        #expect(outcome.outcome == .replaced(bytesAfter: 10_000))
        #expect(outcome.finalURL == original)
        #expect(!FileManager.default.fileExists(atPath: result.path))
        #expect(try text(original).count == 10_000)
        #expect(XattrCopy.value(of: name, at: original) == Data(value))
        let modified = try #require(BatchFileSignature(url: original)?.modified)
        #expect(abs(modified.timeIntervalSince1970 - 1_600_000_000) <= 1)
        #expect(FileFactsReader.hasMarker(original))
    }

    @Test func largerResultIsRemovedAndOriginalUntouched() async throws {
        let tree = try TempTree("larger")
        defer { tree.remove() }
        let original = try tree.file("a.png", bytes: 10_000, fill: 0x42)
        let file = try batchFile(original, relative: "a.png")
        let before = try #require(BatchFileSignature(url: original))
        let result = try tree.file(".ultramac-r.png", bytes: 20_000)

        let outcome = await BatchReplacer(backup: nil).commit(result: result, file: file, before: before, options: options)

        #expect(outcome.outcome == .skipped(.notSmaller))
        #expect(!FileManager.default.fileExists(atPath: result.path))
        #expect(try text(original) == Data(repeating: 0x42, count: 10_000))
    }

    @Test func originalChangedDuringRunIsLeftAlone() async throws {
        let tree = try TempTree("changed")
        defer { tree.remove() }
        let original = try tree.file("a.png", bytes: 100_000, fill: 0x41)
        let file = try batchFile(original, relative: "a.png")
        let before = try #require(BatchFileSignature(url: original))
        try tree.file("a.png", bytes: 50_000, fill: 0x43)
        let result = try tree.file(".ultramac-r.png", bytes: 10_000)

        let outcome = await BatchReplacer(backup: nil).commit(result: result, file: file, before: before, options: options)

        #expect(outcome.outcome == .skipped(.changedDuringRun))
        #expect(!FileManager.default.fileExists(atPath: result.path))
        #expect(try text(original) == Data(repeating: 0x43, count: 50_000))
    }

    @Test func backupKeepsOriginalBytesAndRecordsOneEntry() async throws {
        let tree = try TempTree("backup")
        defer { tree.remove() }
        let original = try tree.file("sub/a.png", bytes: 100_000, fill: 0x44)
        let file = try batchFile(original, relative: "sub/a.png")
        let before = try #require(BatchFileSignature(url: original))
        let result = try tree.file(".ultramac-r.png", bytes: 10_000)
        let backup = BatchBackup(root: try tree.dir("backups"))

        let outcome = await BatchReplacer(backup: backup).commit(result: result, file: file, before: before, options: options)

        #expect(outcome.outcome == .replaced(bytesAfter: 10_000))
        let backupPath = try #require(outcome.backupPath)
        #expect(try text(URL(fileURLWithPath: backupPath)) == Data(repeating: 0x44, count: 100_000))
        let entries = await backup.entries()
        #expect(entries.count == 1)
        #expect(FileManager.default.fileExists(atPath: backup.manifestURL.path))
    }

    @Test func restoreBringsBackOriginalAfterReplace() async throws {
        let tree = try TempTree("restore")
        defer { tree.remove() }
        let original = try tree.file("a.png", bytes: 100_000, fill: 0x45)
        let file = try batchFile(original, relative: "a.png")
        let before = try #require(BatchFileSignature(url: original))
        let result = try tree.file(".ultramac-r.png", bytes: 10_000)
        let backup = BatchBackup(root: try tree.dir("backups"))

        _ = await BatchReplacer(backup: backup).commit(result: result, file: file, before: before, options: options)
        let restored = BatchBackup.restore(manifest: backup.manifestURL)

        #expect(restored.restored == 1)
        #expect(restored.skipped.isEmpty)
        #expect(try text(original) == Data(repeating: 0x45, count: 100_000))
    }

    @Test func restoreProtectsSameSizeEditsEvenWithTheMarkerAndOriginalDate() async throws {
        let tree = try TempTree("edited-in-place")
        defer { tree.remove() }
        let original = try tree.file("a.png", bytes: 100_000)
        let file = try batchFile(original, relative: "a.png")
        let before = try #require(BatchFileSignature(url: original))
        let result = try tree.file(".ultramac-r.png", bytes: 10_000, fill: 0x10)
        let backup = BatchBackup(root: try tree.dir("backups"))
        _ = await BatchReplacer(backup: backup).commit(result: result, file: file, before: before, options: options)
        let writer = try FileHandle(forWritingTo: original)
        try writer.write(contentsOf: Data([0x42]))
        try writer.close()
        try FileManager.default.setAttributes([.modificationDate: before.modified], ofItemAtPath: original.path)
        try #require(FileFactsReader.hasMarker(original))
        let restored = BatchBackup.restore(manifest: backup.manifestURL)
        #expect(restored.restored == 0)
        #expect(restored.skipped == [original.path])
        #expect(try text(original).first == 0x42)
    }

    @Test func restoreSkipsFileWhoseMarkerWasRemoved() async throws {
        let tree = try TempTree("edited")
        defer { tree.remove() }
        let original = try tree.file("a.png", bytes: 100_000, fill: 0x46)
        let file = try batchFile(original, relative: "a.png")
        let before = try #require(BatchFileSignature(url: original))
        let result = try tree.file(".ultramac-r.png", bytes: 10_000)
        let backup = BatchBackup(root: try tree.dir("backups"))
        _ = await BatchReplacer(backup: backup).commit(result: result, file: file, before: before, options: options)

        #expect(removexattr(original.path, FileFactsReader.optimisedMarker, 0) == 0)
        try tree.file("a.png", bytes: 5_000, fill: 0x47)
        let restored = BatchBackup.restore(manifest: backup.manifestURL)

        #expect(restored.restored == 0)
        #expect(restored.skipped == [original.path])
        #expect(try text(original) == Data(repeating: 0x47, count: 5_000))
    }

    @Test func formatChangeMovesResultAndUpdatesManifest() async throws {
        let tree = try TempTree("format")
        defer { tree.remove() }
        let original = try tree.file("a.wav", bytes: 100_000, fill: 0x48)
        let file = try batchFile(original, relative: "a.wav", category: .audio)
        let before = try #require(BatchFileSignature(url: original))
        let result = try tree.file(".ultramac-r.m4a", bytes: 10_000)
        let backup = BatchBackup(root: try tree.dir("backups"))

        let outcome = await BatchReplacer(backup: backup).commit(result: result, file: file, before: before, options: options)

        let final = tree.url("a.m4a")
        #expect(outcome.outcome == .replaced(bytesAfter: 10_000))
        #expect(outcome.finalURL.path == final.path)
        #expect(!FileManager.default.fileExists(atPath: original.path))
        #expect(FileManager.default.fileExists(atPath: final.path))
        let entries = try BatchBackup.load(manifest: backup.manifestURL)
        #expect(entries.first?.finalPath == final.path)
        #expect(entries.first?.originalPath == original.path)
    }
}
