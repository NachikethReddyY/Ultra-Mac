import Foundation
import os
import Testing
@testable import UltraMacCore

/// Counts how many fake optimisations run at once.
private actor ConcurrencyProbe {
    private var current = 0
    private(set) var peak = 0

    func enter() {
        current += 1
        peak = max(peak, current)
    }

    func leave() { current -= 1 }
}

/// A stand-in optimiser. It only writes files of a chosen size, so the runner's rules can be tested.
private struct FakeOptimiser: FileOptimiser {
    enum Behaviour: Sendable {
        case halve
        case grow
        case skip
        case fail
        case sleepThenHalve(Duration)
    }

    let id: String
    let categories: Set<FileCategory>
    let behaviour: Behaviour
    var probe: ConcurrencyProbe?
    var isAvailable: Bool { true }

    func optimise(input: URL, output: URL, options: BatchOptions) async throws {
        await probe?.enter()
        do {
            try await work(input: input, output: output)
        } catch {
            await probe?.leave()
            throw error
        }
        await probe?.leave()
    }

    private func work(input: URL, output: URL) async throws {
        let size = (try FileManager.default.attributesOfItem(atPath: input.path)[.size] as? NSNumber)?.intValue ?? 0
        switch behaviour {
        case .halve:
            try Data(count: size / 2).write(to: output)
        case .grow:
            try Data(count: size + 100).write(to: output)
        case .skip:
            throw BatchSkip(.alreadyEfficient)
        case .fail:
            throw CocoaError(.fileWriteUnknown)
        case .sleepThenHalve(let duration):
            try await Task.sleep(for: duration)
            try Data(count: size / 2).write(to: output)
        }
    }
}

@Suite struct BatchRunnerTests {
    private let halving = FakeOptimiser(id: "test-halve", categories: [.image], behaviour: .halve)
    private let growing = FakeOptimiser(id: "test-grow", categories: [.pdf], behaviour: .grow)
    private let skipping = FakeOptimiser(id: "test-skip", categories: [.archive], behaviour: .skip)
    private let failing = FakeOptimiser(id: "test-fail", categories: [.officeDocument], behaviour: .fail)

    /// Writes a file of `bytes` in `<root>/work` and returns it as a batch file. Sizes are large enough
    /// to clear the default savings minimums when halved.
    private func make(_ tree: TempTree, _ name: String, bytes: Int, category: FileCategory) throws -> BatchFile {
        let url = try tree.file("work/\(name)", bytes: bytes)
        let signature = try #require(BatchFileSignature(url: url))
        return BatchFile(url: url, relativePath: name, category: category, bytes: signature.size, modified: signature.modified)
    }

    private func leftovers(in folder: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(".ultramac-batch-") }
    }

    /// Name, size and modification date of every file under `folder`, for "nothing changed" checks.
    private func snapshot(of folder: URL) -> [String: String] {
        var out: [String: String] = [:]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names {
            let attributes = (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)) ?? [:]
            let size = (attributes[.size] as? NSNumber)?.intValue ?? -1
            let date = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
            out[name] = "\(size)-\(date)"
        }
        return out
    }

    @MainActor @Test func changingTypesInvalidatesTheScanAndProtectsDeselectedFiles() async throws {
        let tree = try TempTree("batch-selection")
        defer { tree.remove() }
        let image = try make(tree, "photo.png", bytes: 8192, category: .image)
        let runner = BatchRunner(optimisers: [halving], backupRoot: tree.url("backups"))
        let model = OptimiserBatchModel(runner: runner)
        model.choose(image.url.deletingLastPathComponent())
        while model.stage == .scanning { try await Task.sleep(for: .milliseconds(5)) }
        try #require(model.files.count == 1)
        model.options.categories.remove(.image)
        #expect(model.files.isEmpty)
        while model.stage == .scanning { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.stage == .ready)
        #expect(model.results.first?.outcome == .skipped(.categoryOff))
        let report = await runner.run([image], options: model.options) { _ in }
        #expect(report.results.first?.outcome == .skipped(.categoryOff))
        #expect(try Data(contentsOf: image.url).count == 8192)
    }

    @Test func skipsFilesEditedBetweenScanAndRun() async throws {
        let tree = try TempTree("batch-stale")
        defer { tree.remove() }
        let image = try make(tree, "photo.png", bytes: 8192, category: .image)
        try Data(count: 5000).write(to: image.url)
        let runner = BatchRunner(optimisers: [halving], backupRoot: tree.url("backups"))
        let report = await runner.run([image], options: .standard) { _ in }
        #expect(report.results.first?.outcome == .skipped(.changedDuringRun))
    }

    @Test func runReplacesOnlyFilesThatGetSmaller() async throws {
        let tree = try TempTree("runner-replace")
        defer { tree.remove() }
        let work = try tree.dir("work")
        let photo = try make(tree, "photo.png", bytes: 8192, category: .image)
        let grow = try make(tree, "grow.pdf", bytes: 8192, category: .pdf)
        let zip = try make(tree, "bundle.zip", bytes: 8192, category: .archive)
        let doc = try make(tree, "broken.docx", bytes: 8192, category: .officeDocument)
        let runner = BatchRunner(optimisers: [halving, growing, skipping, failing], backupRoot: tree.url("backups"))

        let report = await runner.run([photo, grow, zip, doc], options: .standard) { _ in }

        let byName = Dictionary(uniqueKeysWithValues: report.results.map { ($0.relativePath, $0) })
        #expect(byName["photo.png"]?.outcome == .replaced(bytesAfter: 4096))
        #expect(byName["grow.pdf"]?.outcome == .skipped(.notSmaller))
        #expect(byName["bundle.zip"]?.outcome == .skipped(.alreadyEfficient))
        if case .failed = byName["broken.docx"]?.outcome {} else { Issue.record("broken.docx should fail") }
        #expect(report.summary.changed == 1)
        #expect(report.summary.failed == 1)
        #expect(try Data(contentsOf: grow.url).count == 8192)
        #expect(try Data(contentsOf: zip.url).count == 8192)
        #expect(leftovers(in: work).isEmpty)
    }

    @Test func resultsKeepInputOrder() async throws {
        let tree = try TempTree("runner-order")
        defer { tree.remove() }
        let slow = FakeOptimiser(id: "test-slow", categories: [.image], behaviour: .sleepThenHalve(.milliseconds(30)))
        let files = [
            try make(tree, "c.png", bytes: 8192, category: .image),
            try make(tree, "a.png", bytes: 8192, category: .image),
            try make(tree, "b.png", bytes: 8192, category: .image),
        ]
        let runner = BatchRunner(optimisers: [slow], backupRoot: tree.url("backups"))

        let report = await runner.run(files, options: .standard) { _ in }

        #expect(report.results.map(\.relativePath) == ["c.png", "a.png", "b.png"])
    }

    @Test func videoRunsOneAtATime() async throws {
        let tree = try TempTree("runner-serial")
        defer { tree.remove() }
        let probe = ConcurrencyProbe()
        let video = FakeOptimiser(id: "test-video", categories: [.video],
                                  behaviour: .sleepThenHalve(.milliseconds(20)), probe: probe)
        let files = try (1...4).map { try make(tree, "clip\($0).mov", bytes: 8192, category: .video) }
        let runner = BatchRunner(optimisers: [video], backupRoot: tree.url("backups"))

        _ = await runner.run(files, options: .standard) { _ in }

        #expect(await probe.peak == 1)
    }

    @Test func estimateChangesNothingOnDisk() async throws {
        let tree = try TempTree("runner-estimate")
        defer { tree.remove() }
        let work = try tree.dir("work")
        let photo = try make(tree, "photo.png", bytes: 8192, category: .image)
        let grow = try make(tree, "grow.pdf", bytes: 8192, category: .pdf)
        let before = snapshot(of: work)
        let runner = BatchRunner(optimisers: [halving, growing], backupRoot: tree.url("backups"))

        let results = await runner.estimate([photo, grow], options: .standard) { _ in }

        #expect(results.first?.outcome == .estimated(bytesAfter: 4096))
        #expect(results.last?.outcome == .skipped(.notSmaller))
        #expect(snapshot(of: work) == before)
        #expect(leftovers(in: work).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: tree.url("backups").path))
    }

    @Test func backupOnWritesManifestAndBackupOffWritesNone() async throws {
        let tree = try TempTree("runner-backup")
        defer { tree.remove() }
        let photo = try make(tree, "photo.png", bytes: 8192, category: .image)
        let runner = BatchRunner(optimisers: [halving], backupRoot: tree.url("backups"))

        let withBackup = await runner.run([photo], options: BatchOptions(backup: .backupFolder)) { _ in }
        let manifest = try #require(withBackup.backupManifest)
        let entries = try BatchBackup.load(manifest: manifest)
        #expect(entries.count == 1)
        #expect(entries.first?.originalPath == photo.url.path)
        #expect(FileManager.default.fileExists(atPath: entries.first?.backupPath ?? ""))

        let tree2 = try TempTree("runner-nobackup")
        defer { tree2.remove() }
        let photo2 = try make(tree2, "photo.png", bytes: 8192, category: .image)
        let runner2 = BatchRunner(optimisers: [halving], backupRoot: tree2.url("backups"))
        let withoutBackup = await runner2.run([photo2], options: BatchOptions(backup: .none)) { _ in }
        #expect(withoutBackup.backupManifest == nil)
        #expect(withoutBackup.results.first?.outcome == .replaced(bytesAfter: 4096))
    }

    @Test func cancellationSkipsUnstartedFilesAndLeavesNoTempFiles() async throws {
        let tree = try TempTree("runner-cancel")
        defer { tree.remove() }
        let work = try tree.dir("work")
        let sleepy = FakeOptimiser(id: "test-sleepy", categories: [.image], behaviour: .sleepThenHalve(.milliseconds(50)))
        let files = try (1...20).map { try make(tree, "p\($0).png", bytes: 8192, category: .image) }
        let runner = BatchRunner(optimisers: [sleepy], backupRoot: tree.url("backups"))

        let task = Task { await runner.run(files, options: .standard) { _ in } }
        try await Task.sleep(for: .milliseconds(120))
        task.cancel()
        let report = await task.value

        #expect(report.results.count == 20)
        #expect(report.results.contains { $0.outcome == .skipped(.cancelled) })
        #expect(leftovers(in: work).isEmpty)
    }

    @Test func progressEndsAtTotal() async throws {
        let tree = try TempTree("runner-progress")
        defer { tree.remove() }
        let files = [
            try make(tree, "a.png", bytes: 8192, category: .image),
            try make(tree, "b.png", bytes: 8192, category: .image),
            try make(tree, "c.pdf", bytes: 8192, category: .pdf),
        ]
        let seen = OSAllocatedUnfairLock<[BatchProgress]>(initialState: [])
        let runner = BatchRunner(optimisers: [halving, growing], backupRoot: tree.url("backups"))

        _ = await runner.run(files, options: .standard) { value in
            seen.withLock { $0.append(value) }
        }

        let last = try #require(seen.withLock { $0.last })
        #expect(last.total == 3)
        #expect(last.done == 3)
        #expect(last.currentPath == nil)
    }

    @Test func savingsRecordMapsReplacedResultsOnly() {
        let replaced = BatchItemResult(
            path: "/Users/example/work/out/photo.jpg", relativePath: "sub/photo.png", category: .image,
            bytesBefore: 4000, outcome: .replaced(bytesAfter: 2000), optimiserID: "batch-image", durationSeconds: 1.5
        )
        let record = replaced.savingsRecord(folderPath: "/Users/example/work", quality: .smaller)

        #expect(record?.fileName == "photo.jpg")
        #expect(record?.folderPath == "/Users/example/work")
        #expect(record?.automationName == "Folder batch")
        #expect(record?.steps == [.optimise(.smaller)])
        #expect(record?.inputKind == .png)
        #expect(record?.outputKind == .jpeg)
        #expect(record?.bytesBefore == 4000)
        #expect(record?.bytesAfter == 2000)
        #expect(record?.engineID == "batch-image")
        #expect(record?.outcome == .replaced)
        #expect(record?.durationSeconds == 1.5)

        let estimated = BatchItemResult(path: "/a.png", relativePath: "a.png", category: .image,
                                        bytesBefore: 4000, outcome: .estimated(bytesAfter: 2000))
        let skipped = BatchItemResult(path: "/b.png", relativePath: "b.png", category: .image,
                                      bytesBefore: 4000, outcome: .skipped(.notSmaller))
        #expect(estimated.savingsRecord(folderPath: "/", quality: .nearLossless) == nil)
        #expect(skipped.savingsRecord(folderPath: "/", quality: .nearLossless) == nil)
    }

    @Test func scanListsSupportedFilesAndReasonsForTheRest() throws {
        let tree = try TempTree("runner-scan")
        defer { tree.remove() }
        let folder = try tree.dir("work")
        try tree.file("work/photo.png", bytes: 8192)
        try tree.text("work/notes.txt", "hello")
        let runner = BatchRunner(optimisers: [halving], backupRoot: tree.url("backups"))

        let scanned = try runner.scan(folder: folder, options: .standard)

        #expect(scanned.files.map(\.relativePath) == ["photo.png"])
        #expect(scanned.skipped.map(\.relativePath) == ["notes.txt"])
        #expect(scanned.skipped.first?.outcome == .skipped(.unsupported))
    }
}
