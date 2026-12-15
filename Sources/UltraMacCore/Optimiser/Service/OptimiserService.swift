import AppKit
import CoreServices
import Foundation
import Observation

/// The background part of the optimiser. Owns one watcher per enabled folder, queues each new file,
/// and keeps the results. All file work happens off the main thread in `OptimiserQueue`'s jobs.
/// The UI reads `recent`, `notice` and `status`; it never touches the file system itself.
@MainActor
@Observable
public final class OptimiserService {
    /// Shared by the module (which starts and stops it) and the dashboard (which reads it).
    public static let shared = OptimiserService()

    /// Newest first. As long as the ledger's own history.
    public private(set) var recent: [SavingsRecord] = []
    /// A one-line message for the dashboard, such as a flood-guard notice. `nil` when there is nothing to show.
    public private(set) var notice: String?
    public private(set) var isRunning = false
    /// How many files were left alone, by reason, since the history was last cleared.
    public private(set) var skipCounts: [SkipReason: Int] = [:]
    public private(set) var powerConstraint: PowerConstraint?
    private var outstanding: [String: OptimiserJob] = [:]
    /// Files from the watched folders that wait or are being worked on.
    public var pendingCount: Int { outstanding.count }
    private var watchedFolderCount = 0

    public let settings: OptimiserSettings
    /// The "Optimise a Folder" sheet's state. One instance for the app's life, so its last run survives the sheet closing.
    @ObservationIgnored public private(set) lazy var batch = OptimiserBatchModel(
        runner: BatchRunner(optimisers: BatchOptimisers.standard()),
        onRecords: { [weak self] records in self?.recordBatch(records) }
    )
    @ObservationIgnored private let ledger: LedgerStore
    @ObservationIgnored private let queue: OptimiserQueue
    @ObservationIgnored private let readConstraint: @Sendable () -> PowerConstraint?
    @ObservationIgnored private var watchers: [UUID: FolderWatcher] = [:]
    /// Arrival times of new files per rule, for the flood guard.
    @ObservationIgnored private var burstArrivals: [UUID: [Date]] = [:]
    /// What handled files looked like afterwards, so events about our own results, or about attributes
    /// only, do not process them again.
    @ObservationIgnored private var handled: [String: FileSignature] = [:]
    /// The newest event id each watcher has delivered.
    @ObservationIgnored private var latestEventIDs: [UUID: UInt64] = [:]
    /// Folder scans still listing files, per rule.
    @ObservationIgnored private var scans: [UUID: Int] = [:]
    @ObservationIgnored private var floodRuleID: UUID?
    @ObservationIgnored private var saveTimer: Task<Void, Never>?
    /// Keeps messages to the queue in the order they were sent.
    @ObservationIgnored private var lastSend: Task<Void, Never>?
    private let burstWindow: TimeInterval = 10
    private static let catchUpWindow: TimeInterval = 7 * 24 * 60 * 60

    public init(
        settings: OptimiserSettings = OptimiserSettings(),
        ledger: LedgerStore = LedgerStore(),
        router: EngineRouter = EngineRouter(engines: [PNGQuantEngine(), AppleImageEngine()]),
        overflowDelay: Duration = .milliseconds(100),
        constraint: @escaping @Sendable () -> PowerConstraint? = { PowerConstraint.current() }
    ) {
        self.settings = settings
        self.ledger = ledger
        self.readConstraint = constraint
        let relay = Relay()
        let pipeline = ImagePipeline(router: router)
        self.queue = OptimiserQueue(overflowDelay: overflowDelay, constraint: constraint) { job in
            guard let rule = await relay.service?.settings.rule(id: job.ruleID) else {
                await relay.service?.finish(job, with: .dropped)
                return
            }
            let result = await FileWorker.run(job, rule: rule, pipeline: pipeline)
            await relay.service?.finish(job, with: result)
        }
        relay.service = self
        skipCounts = settings.skipCounts
        powerConstraint = constraint()
        settings.onChange = { [weak self] in self?.settingsChanged() }
        observeSystem()
        Task { await self.loadRecent() }
    }

    // MARK: Lifecycle

    public func start() {
        isRunning = true
        settingsChanged()
        saveTimer?.cancel()
        saveTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                self?.persistEventIDs()
            }
        }
    }

    public func stop() {
        isRunning = false
        saveTimer?.cancel()
        saveTimer = nil
        // Saved before the waiting jobs are forgotten: rules with unfinished files keep their older id,
        // so those files are found again next time.
        persistEventIDs()
        latestEventIDs.removeAll()
        stopWatchers { _ in true }
        dropJobs(ruleID: nil)
        let ledger = ledger
        Task { await ledger.flush() }
    }

    public func setPaused(_ paused: Bool) {
        settings.setPaused(paused)
    }

    // MARK: Status

    /// One line saying what the optimiser is doing now.
    public var status: String {
        Self.statusLine(
            isPaused: settings.isPaused,
            constraint: powerConstraint,
            files: outstanding.count,
            allBacklog: outstanding.values.allSatisfy(\.isBacklog),
            folders: watchedFolderCount
        )
    }

    static func statusLine(isPaused: Bool, constraint: PowerConstraint?, files: Int, allBacklog: Bool, folders: Int) -> String {
        if isPaused { return "Paused" }
        if files > 0 {
            if allBacklog {
                switch constraint {
                case .lowPowerMode: return "Paused while Low Power Mode is on"
                case .heat: return "Paused while this Mac is hot"
                case nil: break
                }
            }
            return files == 1 ? "Working on 1 file…" : "Working on \(files) files…"
        }
        switch folders {
        case 0: return "Not watching any folders"
        case 1: return "Watching 1 folder"
        default: return "Watching \(folders) folders"
        }
    }

    // MARK: Watching

    private func settingsChanged() {
        let paused = settings.isPaused
        send { await $0.setPaused(paused) }
        reconcileWatchers()
    }

    /// Starts or stops watchers so they match the enabled rules and the pause switch.
    private func reconcileWatchers() {
        guard isRunning else { return }
        // A folder the user switched off or removed is forgotten: its waiting files and its place.
        // (Files queued by "Process existing" on a folder that was already off are kept.)
        var ids = settings.eventIDs
        let known = Set(ids.keys).union(watchers.keys).union(outstanding.values.map(\.ruleID))
        for id in known {
            let rule = settings.rule(id: id)
            if let rule, rule.isEnabled || (watchers[id] == nil && ids[id] == nil) { continue }
            ids[id] = nil
            latestEventIDs[id] = nil
            dropJobs(ruleID: id)
        }
        settings.eventIDs = ids

        // Pausing keeps each folder's place, so resuming catches up.
        if settings.isPaused { persistEventIDs() }
        let wanted = settings.isPaused ? [] : settings.rules.filter(\.isEnabled)
        let wantedIDs = Set(wanted.map(\.id))
        stopWatchers { !wantedIDs.contains($0) }
        for rule in wanted where watchers[rule.id] == nil {
            let ruleID = rule.id
            var ids = settings.eventIDs
            let current = FSEventsGetCurrentEventId()
            let resume = FolderWatcher.resumeID(stored: ids[ruleID], current: current)
            if resume == nil {
                // Remember where this folder's watch began, in case the app quits before the first save.
                ids[ruleID] = current
                settings.eventIDs = ids
            }
            let watcher = FolderWatcher(folder: rule.folderPath, since: resume) { [weak self] events in
                Task { @MainActor in self?.handle(events, ruleID: ruleID) }
            }
            watcher.start()
            watchers[ruleID] = watcher
        }
        watchedFolderCount = watchers.count
    }

    private func stopWatchers(where shouldStop: (UUID) -> Bool) {
        for (id, watcher) in watchers where shouldStop(id) {
            watcher.stop()
            watchers[id] = nil
        }
        watchedFolderCount = watchers.count
    }

    /// Saves where each folder's watch has got to. A rule with unfinished files keeps its older id.
    private func persistEventIDs() {
        let busy = Set(outstanding.values.map(\.ruleID)).union(scans.filter { $0.value > 0 }.keys)
        var ids = settings.eventIDs
        for (ruleID, eventID) in latestEventIDs where !busy.contains(ruleID) {
            ids[ruleID] = eventID
        }
        settings.eventIDs = ids
    }

    private func handle(_ events: FolderEvents, ruleID: UUID) {
        guard isRunning, watchers[ruleID] != nil, !settings.isPaused,
              let rule = settings.rule(id: ruleID), rule.isEnabled
        else { return }
        let now = Date()
        if !events.history.isEmpty {
            let cutoff = Self.catchUpCutoff(for: rule, now: now)
            enqueue(events.history.filter(isWorthQueueing).map {
                OptimiserJob(path: $0, ruleID: ruleID, isBacklog: true, notBefore: cutoff)
            })
        }

        var arrivals = (burstArrivals[ruleID] ?? []).filter { now.timeIntervalSince($0) < burstWindow }
        var jobs: [OptimiserJob] = []
        var seen: Set<String> = []
        for path in events.files where seen.insert(path).inserted && isWorthQueueing(path) {
            let image = ImageKind(pathExtension: (path as NSString).pathExtension) != .other
            if image { arrivals.append(now) }
            jobs.append(OptimiserJob(path: path, ruleID: ruleID, isOverflow: image && arrivals.count > rule.maxFilesPerBurst))
        }
        burstArrivals[ruleID] = arrivals
        enqueue(jobs)
        if jobs.contains(where: \.isOverflow) {
            floodRuleID = ruleID
            updateFloodNotice()
        }

        for folder in events.rescan {
            scan(URL(fileURLWithPath: folder), rule: rule, notBefore: Self.catchUpCutoff(for: rule, now: now))
        }
        if events.latestEventID > 0, events.latestEventID != UInt64(kFSEventStreamEventIdSinceNow) {
            latestEventIDs[ruleID] = events.latestEventID
        }
    }

    /// Catching up reaches back a week at most, and never to before the folder was added.
    static func catchUpCutoff(for rule: FolderRule, now: Date) -> Date {
        max(rule.createdAt ?? .distantPast, now.addingTimeInterval(-catchUpWindow))
    }

    /// Leaves out this app's temp files, Finder's housekeeping, files already queued, and files that
    /// have not changed since they were handled.
    private func isWorthQueueing(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        if name.hasPrefix(".ultramac-") || name.hasPrefix(".UltraMac-pending-") || name == ".DS_Store" || outstanding[path] != nil { return false }
        if let before = handled[path], before == FileSignature(path: path) { return false }
        return true
    }

    // MARK: Files

    /// Processes every file already in a folder. Used by the explicit "Process existing" action.
    public func processExisting(ruleID: UUID) {
        guard let rule = settings.rule(id: ruleID) else { return }
        let paused = settings.isPaused
        send { await $0.setPaused(paused) }
        scan(URL(fileURLWithPath: rule.folderPath), rule: rule, notBefore: nil)
    }

    /// Lists a folder off the main thread and queues its files as backlog. With no `notBefore` this is
    /// the user's own request, so it is announced.
    private func scan(_ folder: URL, rule: FolderRule, notBefore: Date?) {
        let ruleID = rule.id
        scans[ruleID, default: 0] += 1
        Task {
            let paths = await Task.detached(priority: .utility) { FileWorker.regularFiles(in: folder) }.value
            scans[ruleID, default: 1] -= 1
            guard settings.rule(id: ruleID) != nil else { return }
            if notBefore == nil {
                notice = "Processing \(paths.count) existing \(paths.count == 1 ? "file" : "files") in \(folder.lastPathComponent)."
                for path in paths { handled[path] = nil }
            }
            enqueue(paths.filter(isWorthQueueing).map {
                OptimiserJob(path: $0, ruleID: ruleID, isBacklog: true, notBefore: notBefore)
            })
        }
    }

    private func enqueue(_ jobs: [OptimiserJob]) {
        let fresh = jobs.filter { outstanding[$0.path] == nil }
        guard !fresh.isEmpty else { return }
        for job in fresh { outstanding[job.path] = job }
        send { queue in
            // This sendable closure runs off the main actor. Only new arrivals need a baseline.
            let observed = fresh.map { job in
                var job = job
                if !job.isBacklog, let signature = FileSignature(path: job.path) {
                    job.arrival = .init(signature: signature, observed: Date())
                }
                return job
            }
            await queue.enqueue(observed)
        }
    }

    /// Forgets waiting jobs. Running ones still report back.
    private func dropJobs(ruleID: UUID?) {
        send { await $0.removeWaiting(ruleID: ruleID) }
        outstanding = outstanding.filter { ruleID != nil && $0.value.ruleID != ruleID }
        updateFloodNotice()
    }

    private func finish(_ job: OptimiserJob, with result: FileWorker.Result) {
        outstanding[job.path] = nil
        switch result {
        case .dropped:
            break
        case .skipped(let reason, let signature):
            // Seeing our own result again is not a file "left alone".
            let isOwnResult = reason == .alreadyOptimised && handled[job.path] == signature
            handled[job.path] = signature
            if !isOwnResult {
                skipCounts[reason, default: 0] += 1
                settings.skipCounts = skipCounts
            }
        case .processed(let record, let output, let signature):
            handled[output] = signature
            recent.insert(record, at: 0)
            if recent.count > LedgerStore.maxRecords { recent.removeLast(recent.count - LedgerStore.maxRecords) }
            let ledger = ledger
            Task { await ledger.append(record) }
        }
        if handled.count > 10_000 { handled.removeAll() }
        if job.isOverflow { updateFloodNotice() }
    }

    private func updateFloodNotice() {
        guard let ruleID = floodRuleID else { return }
        let left = outstanding.values.filter { $0.isOverflow && $0.ruleID == ruleID }.count
        guard left > 0, let rule = settings.rule(id: ruleID) else {
            floodRuleID = nil
            notice = nil
            return
        }
        notice = "Many new files in \(URL(fileURLWithPath: rule.folderPath).lastPathComponent). Working through \(left) more."
    }

    private func send(_ message: @escaping @Sendable (OptimiserQueue) async -> Void) {
        let previous = lastSend
        let queue = queue
        lastSend = Task {
            await previous?.value
            await message(queue)
        }
    }

    // MARK: System

    private func observeSystem() {
        let center = NotificationCenter.default
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            _ = center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor in self?.powerStateChanged() }
            }
        }
        _ = center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveBeforeQuitting() }
        }
    }

    private func powerStateChanged() {
        powerConstraint = readConstraint()
        send { await $0.reevaluate() }
    }

    private func saveBeforeQuitting() {
        guard isRunning else { return }
        persistEventIDs()
        // The app exits when this returns, so wait (briefly) for the ledger's last batch.
        let done = DispatchSemaphore(value: 0)
        let ledger = ledger
        Task.detached {
            await ledger.flush()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 1)
    }

    // MARK: History

    private func loadRecent() async {
        let all = await ledger.all()
        let present = Set(recent.map(\.id))
        recent += all.reversed().filter { !present.contains($0.id) }
    }

    /// Clears the ledger and the skip counts after the user confirms. Files already optimised are not changed back.
    public func clearHistory() {
        recent = []
        skipCounts = [:]
        settings.skipCounts = [:]
        let ledger = ledger
        Task { await ledger.clear() }
    }

    /// Adds folder-batch results to the history and the ledger.
    public func recordBatch(_ records: [SavingsRecord]) {
        guard !records.isEmpty else { return }
        recent.insert(contentsOf: records.reversed(), at: 0)
        if recent.count > LedgerStore.maxRecords { recent.removeLast(recent.count - LedgerStore.maxRecords) }
        let ledger = ledger
        Task { for record in records { await ledger.append(record) } }
    }

    /// Lets the queue's jobs reach the service, which does not exist yet when the queue is made.
    @MainActor
    private final class Relay {
        weak var service: OptimiserService?
        nonisolated init() {}
    }
}
