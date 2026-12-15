import Foundation
import os

/// What a batch run produced. `backupManifest` is nil when backups were off or nothing was replaced.
public struct BatchRunReport: Hashable, Sendable {
    public let results: [BatchItemResult]
    public let summary: BatchSummary
    public let backupManifest: URL?

    public init(results: [BatchItemResult], summary: BatchSummary, backupManifest: URL?) {
        self.results = results
        self.summary = summary
        self.backupManifest = backupManifest
    }
}

/// Scans a folder, estimates or runs the optimisers over the files, and reports progress.
/// Video and audio run one at a time; every other category runs in a small bounded pool.
public struct BatchRunner: Sendable {
    private let optimisers: [any FileOptimiser]
    private let backupRoot: URL

    public init(optimisers: [any FileOptimiser], backupRoot: URL = BatchBackup.defaultRoot) {
        self.optimisers = optimisers
        self.backupRoot = backupRoot
    }

    public func scan(folder: URL, options: BatchOptions) throws -> (files: [BatchFile], skipped: [BatchItemResult]) {
        try BatchScanner.scan(folder: folder, options: options, optimisers: optimisers)
    }

    /// Dry run. Nothing on disk changes.
    public func estimate(_ files: [BatchFile], options: BatchOptions,
                         progress: @escaping @Sendable (BatchProgress) -> Void) async -> [BatchItemResult] {
        let box = ProgressBox(total: files.count, send: progress)
        let results = await process(files, box) { file in
            await self.estimateOne(file, options: options)
        }
        box.finish()
        return results
    }

    public func run(_ files: [BatchFile], options: BatchOptions,
                    progress: @escaping @Sendable (BatchProgress) -> Void) async -> BatchRunReport {
        let backup = options.backup == .backupFolder ? BatchBackup(root: backupRoot) : nil
        let replacer = BatchReplacer(backup: backup)
        let box = ProgressBox(total: files.count, send: progress)
        let results = await process(files, box) { file in
            await self.optimiseOne(file, options: options, replacer: replacer)
        }
        box.finish()
        var manifest: URL?
        if let backup, !(await backup.entries().isEmpty) {
            manifest = backup.manifestURL
        }
        return BatchRunReport(results: results, summary: .from(results), backupManifest: manifest)
    }

    // MARK: - Per file

    private func optimiser(for category: FileCategory) -> (any FileOptimiser)? {
        optimisers.first { $0.isAvailable && $0.categories.contains(category) }
    }

    private func estimateOne(_ file: BatchFile, options: BatchOptions) async -> BatchItemResult {
        guard options.categories.contains(file.category) else { return Self.result(file, .skipped(.categoryOff)) }
        guard let optimiser = optimiser(for: file.category) else {
            return Self.result(file, .skipped(.unsupported))
        }
        do {
            let after = try await optimiser.estimate(input: file.url, options: options)
            let outcome: BatchOutcome = options.isWorthReplacing(before: file.bytes, after: after)
                ? .estimated(bytesAfter: after)
                : .skipped(.notSmaller)
            return Self.result(file, outcome, optimiserID: optimiser.id)
        } catch let skip as BatchSkip {
            return Self.result(file, .skipped(skip.reason), optimiserID: optimiser.id)
        } catch {
            let outcome: BatchOutcome = Task.isCancelled ? .skipped(.cancelled) : .failed(error.localizedDescription)
            return Self.result(file, outcome, optimiserID: optimiser.id)
        }
    }

    private func optimiseOne(_ file: BatchFile, options: BatchOptions, replacer: BatchReplacer) async -> BatchItemResult {
        guard options.categories.contains(file.category) else { return Self.result(file, .skipped(.categoryOff)) }
        guard let optimiser = optimiser(for: file.category) else {
            return Self.result(file, .skipped(.unsupported))
        }
        guard let before = BatchFileSignature(url: file.url), before.size == file.bytes, before.modified == file.modified,
              let info = BatchScanner.lstatInfo(file.url), info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else {
            return Self.result(file, .skipped(.changedDuringRun))
        }
        let output = scratchURL(for: file, optimiser: optimiser, options: options)
        do {
            try await optimiser.optimise(input: file.url, output: output, options: options)
        } catch let skip as BatchSkip {
            Self.discard(output)
            return Self.result(file, .skipped(skip.reason), optimiserID: optimiser.id)
        } catch {
            Self.discard(output)
            let outcome: BatchOutcome = Task.isCancelled ? .skipped(.cancelled) : .failed(error.localizedDescription)
            return Self.result(file, outcome, optimiserID: optimiser.id)
        }
        guard !Task.isCancelled else {
            Self.discard(output)
            return Self.result(file, .skipped(.cancelled), optimiserID: optimiser.id)
        }
        let committed = await replacer.commit(result: output, file: file, before: before, options: options)
        Self.discard(output)
        return Self.result(file, committed.outcome, path: committed.finalURL.path,
                           optimiserID: optimiser.id, backupPath: committed.backupPath)
    }

    /// A hidden file beside the original, so a rename stays on the same volume.
    private func scratchURL(for file: BatchFile, optimiser: any FileOptimiser, options: BatchOptions) -> URL {
        let ext = optimiser.outputExtension(for: file.url, options: options)
        let stem = ".ultramac-batch-\(UUID().uuidString)"
        let name = ext.isEmpty ? stem : "\(stem).\(ext)"
        return file.url.deletingLastPathComponent().appendingPathComponent(name)
    }

    private static func discard(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private static func result(_ file: BatchFile, _ outcome: BatchOutcome, path: String? = nil,
                               optimiserID: String = "none", backupPath: String? = nil,
                               duration: Double = 0) -> BatchItemResult {
        BatchItemResult(path: path ?? file.url.path, relativePath: file.relativePath, category: file.category,
                        bytesBefore: file.bytes, outcome: outcome, optimiserID: optimiserID,
                        backupPath: backupPath, durationSeconds: duration)
    }

    // MARK: - Lanes

    /// Runs `work` over every file and returns the results in input order. Video and audio go in one
    /// serial lane, everything else in a bounded concurrent lane; both lanes run at once.
    private func process(_ files: [BatchFile], _ box: ProgressBox,
                         work: @escaping @Sendable (BatchFile) async -> BatchItemResult) async -> [BatchItemResult] {
        let serial = files.indices.filter { files[$0].category == .video || files[$0].category == .audio }
        let concurrent = files.indices.filter { !(files[$0].category == .video || files[$0].category == .audio) }
        let limit = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount / 2))

        async let serialDone = runSerially(serial, files, box, work)
        async let concurrentDone = runConcurrently(concurrent, limit: limit, files, box, work)
        var slots = [BatchItemResult?](repeating: nil, count: files.count)
        for (index, result) in await serialDone + concurrentDone {
            slots[index] = result
        }
        return slots.enumerated().map { index, slot in
            slot ?? Self.result(files[index], .skipped(.cancelled))
        }
    }

    private func runSerially(_ indices: [Int], _ files: [BatchFile], _ box: ProgressBox,
                             _ work: @escaping @Sendable (BatchFile) async -> BatchItemResult) async -> [(Int, BatchItemResult)] {
        var done: [(Int, BatchItemResult)] = []
        for index in indices {
            if Task.isCancelled { break }
            done.append((index, await self.step(files[index], box, work)))
        }
        return done
    }

    private func runConcurrently(_ indices: [Int], limit: Int, _ files: [BatchFile], _ box: ProgressBox,
                                 _ work: @escaping @Sendable (BatchFile) async -> BatchItemResult) async -> [(Int, BatchItemResult)] {
        await withTaskGroup(of: (Int, BatchItemResult).self) { group in
            var done: [(Int, BatchItemResult)] = []
            var pending = indices.makeIterator()
            for _ in 0..<limit {
                guard let index = pending.next() else { break }
                group.addTask { (index, await self.step(files[index], box, work)) }
            }
            while let finished = await group.next() {
                done.append(finished)
                if !Task.isCancelled, let index = pending.next() {
                    group.addTask { (index, await self.step(files[index], box, work)) }
                }
            }
            return done
        }
    }

    /// One file in a lane. A file that has not started when the run is cancelled is skipped as cancelled.
    private func step(_ file: BatchFile, _ box: ProgressBox,
                      _ work: @escaping @Sendable (BatchFile) async -> BatchItemResult) async -> BatchItemResult {
        guard !Task.isCancelled else {
            let result = Self.result(file, .skipped(.cancelled))
            box.finished(result)
            return result
        }
        box.started(file.url.path)
        let started = ContinuousClock.now
        let result = await work(file).timed(since: started)
        box.finished(result)
        return result
    }
}

private extension BatchItemResult {
    /// The same result with its duration set from `started`.
    func timed(since started: ContinuousClock.Instant) -> BatchItemResult {
        let elapsed = started.duration(to: ContinuousClock.now).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        return BatchItemResult(path: path, relativePath: relativePath, category: category, bytesBefore: bytesBefore,
                               outcome: outcome, optimiserID: optimiserID, backupPath: backupPath,
                               durationSeconds: seconds)
    }
}

/// Progress for one run. Sends at most every 100 ms, plus the final value from `finish()`.
private final class ProgressBox: Sendable {
    private struct State {
        var progress: BatchProgress
        var lastSent: ContinuousClock.Instant?
    }

    private let state: OSAllocatedUnfairLock<State>
    private let send: @Sendable (BatchProgress) -> Void

    init(total: Int, send: @escaping @Sendable (BatchProgress) -> Void) {
        state = OSAllocatedUnfairLock(initialState: State(progress: BatchProgress(total: total), lastSent: nil))
        self.send = send
    }

    func started(_ path: String) {
        update(force: false) { $0.currentPath = path }
    }

    func finished(_ result: BatchItemResult) {
        update(force: false) { progress in
            progress.done += 1
            progress.bytesSaved += result.bytesSaved
        }
    }

    func finish() {
        update(force: true) { progress in
            progress.done = progress.total
            progress.currentPath = nil
        }
    }

    private func update(force: Bool, _ change: @Sendable (inout BatchProgress) -> Void) {
        let snapshot: BatchProgress? = state.withLock { value in
            change(&value.progress)
            let now = ContinuousClock.now
            let quietEnough = value.lastSent.map { now - $0 >= .milliseconds(100) } ?? true
            guard force || quietEnough else { return nil }
            value.lastSent = now
            return value.progress
        }
        if let snapshot { send(snapshot) }
    }
}

public extension BatchItemResult {
    /// A ledger line for a replaced file, so the Savings dashboard counts it. nil otherwise.
    func savingsRecord(folderPath: String, quality: Quality) -> SavingsRecord? {
        guard case .replaced(let after) = outcome else { return nil }
        return SavingsRecord(
            fileName: (path as NSString).lastPathComponent,
            folderPath: folderPath,
            automationName: "Folder batch",
            steps: [.optimise(quality)],
            inputKind: ImageKind(pathExtension: (relativePath as NSString).pathExtension),
            outputKind: ImageKind(pathExtension: (path as NSString).pathExtension),
            bytesBefore: bytesBefore,
            bytesAfter: after,
            engineID: optimiserID,
            outcome: .replaced,
            durationSeconds: durationSeconds
        )
    }
}
