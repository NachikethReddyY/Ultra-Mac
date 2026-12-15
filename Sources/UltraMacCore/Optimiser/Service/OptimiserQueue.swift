import Foundation

/// One file waiting to be looked at.
public struct OptimiserJob: Hashable, Sendable {
    // Start the quiet period at arrival, so queued files settle in parallel.
    var arrival: Arrival?
    struct Arrival: Hashable, Sendable {
        let signature: FileSignature
        let observed: Date
    }
    public var path: String
    public var ruleID: UUID
    /// Not a file that just arrived: an explicit "Process existing", or catching up.
    public var isBacklog: Bool
    /// Beyond the folder's flood guard: runs one at a time, with a pause before each.
    public var isOverflow: Bool
    /// Files last changed before this are left alone. Used when catching up.
    public var notBefore: Date?

    public init(path: String, ruleID: UUID, isBacklog: Bool = false, isOverflow: Bool = false, notBefore: Date? = nil) {
        self.path = path
        self.ruleID = ruleID
        self.isBacklog = isBacklog
        self.isOverflow = isOverflow
        self.notBefore = notBefore
    }
}

/// Why the Mac asks for less background work.
public enum PowerConstraint: Sendable, Equatable {
    case lowPowerMode
    case heat

    public static func current() -> PowerConstraint? {
        let info = ProcessInfo.processInfo
        if info.isLowPowerModeEnabled { return .lowPowerMode }
        if info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue { return .heat }
        return nil
    }
}

/// Holds files until there is room to work on them, and never drops one.
///
/// At most `maxConcurrent` jobs run at once, each in its own detached utility task. A path is queued
/// only once. While the Mac is in Low Power Mode or hot, one job runs at a time and backlog jobs wait.
public actor OptimiserQueue {
    public typealias Work = @Sendable (OptimiserJob) async -> Void

    public static var defaultMaxConcurrent: Int {
        min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))
    }

    private let maxConcurrent: Int
    private let overflowDelay: Duration
    private let constraint: @Sendable () -> PowerConstraint?
    private let work: Work

    private var waiting: [OptimiserJob] = []
    private var overflow: [OptimiserJob] = []
    /// Paths that are waiting or running.
    private var known: Set<String> = []
    private var running = 0
    private var isOverflowRunning = false
    private var isPaused = false

    public init(
        maxConcurrent: Int = OptimiserQueue.defaultMaxConcurrent,
        overflowDelay: Duration = .milliseconds(100),
        constraint: @escaping @Sendable () -> PowerConstraint? = { PowerConstraint.current() },
        work: @escaping Work
    ) {
        self.maxConcurrent = max(1, maxConcurrent)
        self.overflowDelay = overflowDelay
        self.constraint = constraint
        self.work = work
    }

    /// Jobs waiting or running.
    public var count: Int { known.count }

    public func enqueue(_ jobs: [OptimiserJob]) {
        for job in jobs where known.insert(job.path).inserted {
            if job.isOverflow { overflow.append(job) } else { waiting.append(job) }
        }
        pump()
    }

    /// While paused, nothing new starts. Jobs already running finish.
    public func setPaused(_ paused: Bool) {
        isPaused = paused
        pump()
    }

    /// Call when the power or heat state changes.
    public func reevaluate() {
        pump()
    }

    /// Forgets waiting jobs, for one rule or all. Running jobs finish.
    public func removeWaiting(ruleID: UUID? = nil) {
        let matches: (OptimiserJob) -> Bool = { ruleID == nil || $0.ruleID == ruleID }
        for job in waiting + overflow where matches(job) { known.remove(job.path) }
        waiting.removeAll(where: matches)
        overflow.removeAll(where: matches)
    }

    private func pump() {
        guard !isPaused else { return }
        let isConstrained = constraint() != nil
        let limit = isConstrained ? 1 : maxConcurrent
        let mayRun: (OptimiserJob) -> Bool = { !(isConstrained && $0.isBacklog) }
        while running < limit {
            if let index = waiting.firstIndex(where: mayRun) {
                start(waiting.remove(at: index), after: nil)
            } else if !isOverflowRunning, let index = overflow.firstIndex(where: mayRun) {
                isOverflowRunning = true
                start(overflow.remove(at: index), after: isConstrained ? max(.seconds(2), overflowDelay) : overflowDelay)
            } else {
                return
            }
        }
    }

    private func start(_ job: OptimiserJob, after delay: Duration?) {
        running += 1
        let work = work
        Task.detached(priority: .utility) {
            if let delay { try? await Task.sleep(for: delay) }
            await work(job)
            await self.finished(job)
        }
    }

    private func finished(_ job: OptimiserJob) {
        running -= 1
        if job.isOverflow { isOverflowRunning = false }
        known.remove(job.path)
        pump()
    }
}
