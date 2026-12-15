import Foundation

/// What a file looked like at one moment.
struct FileSignature: Hashable, Sendable {
    var size: Int64
    var modified: Date

    init?(path: String) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        modified = attributes[.modificationDate] as? Date ?? .distantPast
    }
}

/// The work of one queued job: wait for the file to settle, read it, apply the rule, run the pipeline.
/// Nothing here belongs to the main actor.
enum FileWorker {
    enum Result: Sendable {
        /// Gone, not a regular file, or too old to catch up on. Not worth reporting.
        case dropped
        case skipped(SkipReason, FileSignature?)
        case processed(SavingsRecord, output: String, FileSignature?)
    }

    /// A backlog file untouched for this long is taken as finished.
    static let settledAge: TimeInterval = 5

    static func run(_ job: OptimiserJob, rule: FolderRule, pipeline: ImagePipeline) async -> Result {
        let file = URL(fileURLWithPath: job.path)
        let folder = URL(fileURLWithPath: rule.folderPath)
        guard let first = FileSignature(path: job.path) else { return .dropped }
        if let cutoff = job.notBefore, first.modified < cutoff { return .dropped }
        if ImageKind(pathExtension: file.pathExtension) == .other, !file.lastPathComponent.hasPrefix("."),
           file.pathExtension != "icloud" {
            return .skipped(.notAnImage, first)
        }
        if !(job.isBacklog && Date().timeIntervalSince(first.modified) > settledAge) {
            switch await settle(path: job.path, arrival: job.arrival) {
            case .settled: break
            case .gone: return .dropped
            case .stillChanging: return .skipped(.notSettled, nil)
            }
        }
        guard let facts = FileFactsReader.facts(for: file, folder: folder) else { return .dropped }
        switch RuleMatcher.decide(facts: facts, rule: rule) {
        case .skip(let reason):
            return .skipped(reason, FileSignature(path: job.path))
        case .run(let automationID):
            guard let automation = rule.automations.first(where: { $0.id == automationID }) else { return .dropped }
            guard !ImageFileOptimiser.isAnimated(file) else {
                return .skipped(.animated, FileSignature(path: job.path))
            }
            let done = pipeline.run(file: file, facts: facts, folder: rule, automation: automation)
            return .processed(done.record, output: done.output.path, FileSignature(path: done.output.path))
        }
    }

    private enum Settling { case settled, gone, stillChanging }

    /// Polls the file until its size and date are stable. Gives up after about a minute.
    private static func settle(path: String, arrival: OptimiserJob.Arrival?) async -> Settling {
        var gate = SettleGate(quietPeriod: 1.0)
        if let arrival {
            _ = gate.observe(size: arrival.signature.size, modified: arrival.signature.modified, now: arrival.observed)
        }
        for _ in 0..<120 {
            guard let seen = FileSignature(path: path) else { return .gone }
            if gate.observe(size: seen.size, modified: seen.modified, now: Date()) { return .settled }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return .stillChanging
    }

    /// Every visible regular file under `folder`, not looking inside packages.
    static func regularFiles(in folder: URL) -> [String] {
        let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )
        var paths: [String] = []
        while let url = enumerator?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                paths.append(url.path)
            }
        }
        return paths
    }
}
