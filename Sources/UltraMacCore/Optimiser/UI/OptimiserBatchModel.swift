import Foundation
import Observation

/// State for the "Optimise a Folder" sheet: choose, scan, estimate, run, restore.
/// Work runs off the main actor through `BatchRunner`; this model only publishes its results.
@MainActor @Observable
public final class OptimiserBatchModel {
    public enum Stage: Equatable { case choosing, scanning, ready, estimating, running, finished }

    public var folder: URL?
    public var options: BatchOptions
    public private(set) var stage: Stage
    /// Files the scan will work on.
    public private(set) var files: [BatchFile]
    /// Scan skips, followed by estimate or run results.
    public private(set) var results: [BatchItemResult]
    public private(set) var progress: BatchProgress?
    public private(set) var summary: BatchSummary
    /// Manifest of the last run that kept backups. Nil when none did.
    public private(set) var lastManifest: URL?
    public private(set) var errorMessage: String?

    private let runner: BatchRunner
    private let onRecords: @MainActor ([SavingsRecord]) -> Void
    private var scanSkips: [BatchItemResult] = []
    private var task: Task<Void, Never>?

    public init(runner: BatchRunner, onRecords: @escaping @MainActor ([SavingsRecord]) -> Void = { _ in }) {
        self.runner = runner
        self.onRecords = onRecords
        options = .standard
        stage = .choosing
        files = []
        results = []
        progress = nil
        summary = BatchSummary()
        lastManifest = nil
        errorMessage = nil
    }

    /// Stores the folder, then scans it.
    public func choose(_ folder: URL) {
        self.folder = folder
        scan()
    }

    public func scan() {
        guard let folder else { return }
        cancel()
        stage = .scanning
        errorMessage = nil
        let runner = runner
        let options = options
        task = Task { [weak self] in
            do {
                let scanned = try await Task.detached(priority: .userInitiated) {
                    try runner.scan(folder: folder, options: options)
                }.value
                guard let self else { return }
                guard !Task.isCancelled else { self.stage = .choosing; return }
                self.files = scanned.files
                self.scanSkips = scanned.skipped
                self.publish(self.scanSkips)
                self.stage = .ready
            } catch {
                guard let self else { return }
                self.files = []
                self.scanSkips = []
                self.publish([])
                self.errorMessage = "Ultra Mac could not read this folder."
                self.stage = .choosing
            }
        }
    }

    /// Dry run. Nothing on disk changes.
    public func estimate() {
        guard stage == .ready else { return }
        stage = .estimating
        progress = nil
        let runner = runner, files = files, options = options
        task = Task { [weak self] in
            let estimated = await runner.estimate(files, options: options) { value in
                Task { @MainActor in self?.progress = value }
            }
            guard let self else { return }
            self.progress = nil
            self.publish(self.scanSkips + estimated)
            self.stage = .ready
        }
    }

    public func run() {
        guard stage == .ready, let folder else { return }
        stage = .running
        progress = nil
        let runner = runner, files = files, options = options
        task = Task { [weak self] in
            let report = await runner.run(files, options: options) { value in
                Task { @MainActor in self?.progress = value }
            }
            guard let self else { return }
            self.progress = nil
            self.publish(self.scanSkips + report.results)
            self.lastManifest = report.backupManifest
            self.onRecords(report.results.compactMap { $0.savingsRecord(folderPath: folder.path, quality: options.quality) })
            self.stage = .finished
        }
    }

    /// Stops after the files in progress. Files not yet started are reported as cancelled.
    public func cancel() {
        task?.cancel()
    }

    /// Puts the originals of the last run back. Files changed since then are kept as they are.
    public func restoreLastRun() -> (restored: Int, skipped: [String]) {
        guard let lastManifest else { return (0, []) }
        return BatchBackup.restore(manifest: lastManifest)
    }

    private func publish(_ all: [BatchItemResult]) {
        results = all
        summary = .from(all)
    }
}
