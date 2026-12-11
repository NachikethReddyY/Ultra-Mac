import Foundation
import Testing
@testable import UltraMacCore

/// Records the scratch output URL an optimiser was asked to write, for cleanup checks.
private actor OutputRecorder {
    private(set) var output: URL?
    func record(_ url: URL) { output = url }
}

/// Writes 10 bytes and nothing else.
private struct TenByteOptimiser: FileOptimiser {
    let id = "test-ten-bytes"
    let categories: Set<FileCategory> = [.other]
    let isAvailable = true
    let recorder: OutputRecorder

    func optimise(input: URL, output: URL, options: BatchOptions) async throws {
        await recorder.record(output)
        try Data(repeating: 0x42, count: 10).write(to: output)
    }
}

@Suite struct BatchModelTests {
    @Test func fileCategoryFromExtension() {
        #expect(FileCategory(pathExtension: "JPG") == .image)
        #expect(FileCategory(pathExtension: ".pdf") == .pdf)
        #expect(FileCategory(pathExtension: "docx") == .officeDocument)
        #expect(FileCategory(pathExtension: "zip") == .archive)
        #expect(FileCategory(pathExtension: "svg") == .svg)
        #expect(FileCategory(pathExtension: "json") == .json)
        #expect(FileCategory(pathExtension: "wav") == .audio)
        #expect(FileCategory(pathExtension: "txt") == .other)
    }

    @Test func isWorthReplacingRespectsBothMinimums() {
        let options = BatchOptions()
        #expect(!options.isWorthReplacing(before: 1000, after: 900))
        #expect(options.isWorthReplacing(before: 100_000, after: 97_000))
        #expect(!options.isWorthReplacing(before: 100_000, after: 99_000))
        #expect(!options.isWorthReplacing(before: 100, after: 100))
        #expect(!options.isWorthReplacing(before: 100, after: 200))
    }

    @Test func batchSummaryCountsOutcomes() {
        let results = [
            BatchItemResult(path: "/x/a.png", relativePath: "a.png", category: .image, bytesBefore: 1000,
                            outcome: .replaced(bytesAfter: 600)),
            BatchItemResult(path: "/x/b.pdf", relativePath: "b.pdf", category: .pdf, bytesBefore: 2000,
                            outcome: .estimated(bytesAfter: 1500)),
            BatchItemResult(path: "/x/c.mov", relativePath: "c.mov", category: .video, bytesBefore: 500,
                            outcome: .skipped(.encrypted)),
            BatchItemResult(path: "/x/d.zip", relativePath: "d.zip", category: .archive, bytesBefore: 300,
                            outcome: .failed("boom")),
        ]
        let summary = BatchSummary.from(results)
        #expect(summary.files == 4)
        #expect(summary.changed == 1)
        #expect(summary.estimated == 1)
        #expect(summary.skipped == 1)
        #expect(summary.failed == 1)
        #expect(summary.bytesBefore == 3000)
        #expect(summary.bytesSaved == 900)
        #expect(summary.savedByCategory[.image] == 400)
        #expect(summary.savedByCategory[.pdf] == 500)
        #expect(summary.savedByCategory[.video] == nil)
        #expect(summary.skippedByReason[.encrypted] == 1)
    }

    @Test func estimateByRunningReturnsOutputSizeAndCleansUp() async throws {
        let tree = try TempTree("estimate")
        defer { tree.remove() }
        let input = try tree.file("input.bin", bytes: 500)
        let recorder = OutputRecorder()

        let size = try await BatchEstimate.byRunning(TenByteOptimiser(recorder: recorder), input: input,
                                                     options: BatchOptions())
        #expect(size == 10)

        let output = try #require(await recorder.output)
        #expect(!FileManager.default.fileExists(atPath: output.deletingLastPathComponent().path))
        #expect(FileManager.default.fileExists(atPath: input.path))
    }
}
