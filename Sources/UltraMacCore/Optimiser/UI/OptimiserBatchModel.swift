import Foundation
import Observation

/// State for the "Optimise a Folder" sheet: choose, scan, estimate, run, restore.
/// Work runs off the main actor through `BatchRunner`; this model only publishes its results.
@MainActor @Observable
public final class OptimiserBatchModel {
    public enum Stage: Equatable { case choosing, scanning, ready, estimating, running, finished }

    public private(set) var folder: URL?
    public var options: BatchOptions {
        didSet {
            guard options != oldValue, folder != nil else { return }
            if stage == .ready, options.categories == oldValue.categories,
               options.includeHidden == oldValue.includeHidden, options.maxFileBytes == oldValue.maxFileBytes,
               options.skipAlreadyOptimised == oldValue.skipAlreadyOptimised {
                // Quality and backup changes invalidate estimates, without another directory walk.
                publish(scanSkips)
            } else if stage == .ready || stage == .scanning || stage == .finished {
                scan()
            }
        }
    }
    public private(set) var isRestoring = false
    public private(set) var isCancelling = false
    public var isBusy: Bool { stage == .scanning || stage == .estimating || stage == .running }
    public var activity: String {
        if isCancelling { return "Stopping…" }
        switch stage {
        case .scanning: return "Scanning folder…"
        case .estimating: return "Estimating savings…"
        case .running: return "Optimising files…"
        default: return ""
        }
    }
    public private(set) var stage: Stage
    /// Files the scan will work on.
    public private(set) var files: [BatchFile]
    /// Scan skips, followed by estimate or run results.
    public private(set) var results: [BatchItemResult]
    public private(set) var progress: BatchProgress?
    public private(set) var summary: BatchSummary
    /// Manifest of the last run that kept backups. Nil when none did.
    public private(set) var lastManifest: URL?
    public private(set) var lastRunSavings: Int64 = 0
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
        guard !isRestoring, stage != .running, stage != .estimating else { return }
        self.folder = folder
        scan()
    }

    public func scan() {
        guard let folder, !isRestoring, stage != .running, stage != .estimating else { return }
        task?.cancel()
        files = []
        scanSkips = []
        publish([])
        progress = nil
        stage = .scanning
        errorMessage = nil
        let runner = runner
        let options = options
        task = Task { [weak self] in
            do {
                let scan = Task.detached(priority: .userInitiated) {
                    try runner.scan(folder: folder, options: options)
                }
                let scanned = try await withTaskCancellationHandler {
                    try await scan.value
                } onCancel: { scan.cancel() }
                guard let self, !Task.isCancelled else { return }
                self.files = scanned.files
                self.scanSkips = scanned.skipped
                self.publish(self.scanSkips)
                self.stage = .ready
            } catch {
                guard let self, !Task.isCancelled else { return }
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
        guard !isRestoring, stage == .ready else { return }
        stage = .estimating
        progress = nil
        let runner = runner, files = files, options = options
        task = Task { [weak self] in
            let estimated = await runner.estimate(files, options: options) { value in
                Task { @MainActor in if self?.stage == .estimating { self?.progress = value } }
            }
            guard let self else { return }
            self.isCancelling = false
            self.progress = nil
            self.publish(self.scanSkips + estimated)
            self.stage = .ready
        }
    }

    public func run() {
        guard !isRestoring, stage == .ready, let folder else { return }
        stage = .running
        progress = nil
        let runner = runner, files = files, options = options
        task = Task { [weak self] in
            let report = await runner.run(files, options: options) { value in
                Task { @MainActor in if self?.stage == .running { self?.progress = value } }
            }
            guard let self else { return }
            self.isCancelling = false
            self.progress = nil
            self.publish(self.scanSkips + report.results)
            self.lastManifest = report.backupManifest
            self.lastRunSavings = report.summary.bytesSaved
            self.onRecords(report.results.compactMap { $0.savingsRecord(folderPath: folder.path, quality: options.quality) })
            self.stage = .finished
        }
    }

    /// Stops after the files in progress. Files not yet started are reported as cancelled.
    public func cancel() {
        guard isBusy else { return }
        task?.cancel()
        if stage == .scanning { stage = .choosing } else { isCancelling = true }
    }

    /// Puts the originals of the last run back. Files changed since then are kept as they are.
    public func restoreLastRun() async -> (restored: Int, skipped: [String]) {
        guard let lastManifest, !isBusy, !isRestoring else { return (0, []) }
        isRestoring = true
        defer { isRestoring = false }
        return await Task.detached(priority: .userInitiated) {
            BatchBackup.restore(manifest: lastManifest)
        }.value
    }

    private func publish(_ all: [BatchItemResult]) {
        results = all
        summary = .from(all)
    }
}
