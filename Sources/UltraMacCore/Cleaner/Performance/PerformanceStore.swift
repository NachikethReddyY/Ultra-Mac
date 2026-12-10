import AppKit
import Foundation
import Observation

/// Live numbers for the Performance page. Sampling runs detached; results are assigned on the main actor.
@MainActor @Observable
public final class PerformanceStore {
    public private(set) var phase: CleanerService.Phase = .idle
    public private(set) var memory: MemorySnapshot?
    public private(set) var processes: [ProcessActivity] = []   // top 12
    public private(set) var startupItems: [StartupItem] = []
    public private(set) var tasks: [MaintenanceTask] = []
    public private(set) var uptimeDays: Double = 0

    private let home: URL
    private let startupRoots: [(URL, StartupScope)]
    private static let tableLimit = 12
    private static let busyPercent = 80.0

    /// Everything one full refresh reads, gathered off the main actor.
    private struct Gathered: Sendable {
        var activity: [ProcessActivity]
        var memory: MemorySnapshot?
        var startup: [StartupItem]
        var space: VolumeSpace?
        var uptime: Double
        var updates: Int?
    }

    public init(home: URL, startupRoots: [(URL, StartupScope)]? = nil) {
        self.home = home
        self.startupRoots = startupRoots ?? StartupItems.standardRoots(home: home)
    }

    /// One full refresh: two CPU samples 1 s apart, memory, startup items, facts, tasks.
    public func refresh(trashBytes: Int64, hasFullDiskAccess: Bool) {
        guard !phase.isRunning else { return }
        phase = .working("Checking processes…")
        let apps = Self.runningApps()
        let home = home
        let roots = startupRoots
        Task {
            let gathered = await Task.detached { await Self.gather(apps: apps, home: home, roots: roots) }.value
            memory = gathered.memory
            processes = ProcessSampler.top(gathered.activity, limit: Self.tableLimit)
            startupItems = gathered.startup
            uptimeDays = gathered.uptime
            tasks = MaintenanceAdvisor.tasks(Self.facts(gathered, trashBytes: trashBytes, hasFullDiskAccess: hasFullDiskAccess))
            phase = .finished(Date())
        }
    }

    /// Lighter refresh for the live table (CPU over 1 s + memory). Does not change `phase`.
    public func refreshProcesses() async {
        let apps = Self.runningApps()
        let activity = await Task.detached { await Self.cpuActivity(apps: apps) }.value
        processes = ProcessSampler.top(activity, limit: Self.tableLimit)
        if let snapshot = await Task.detached(operation: { MemoryStatus.snapshot() }).value {
            memory = snapshot
        }
    }

    /// Polite quit of a regular app. False when the pid is not a regular app.
    @discardableResult
    public func quit(pid: Int32) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else {
            return false
        }
        return app.terminate()
    }

    // MARK: - Helpers

    private static func runningApps() -> [Int32: (bundleID: String?, isRegular: Bool)] {
        var result: [Int32: (bundleID: String?, isRegular: Bool)] = [:]
        for app in NSWorkspace.shared.runningApplications {
            result[app.processIdentifier] = (app.bundleIdentifier, app.activationPolicy == .regular)
        }
        return result
    }

    /// Two process samples one second apart; CPU % is the change between them.
    private nonisolated static func cpuActivity(apps: [Int32: (bundleID: String?, isRegular: Bool)]) async -> [ProcessActivity] {
        let before = ProcessSampler.sample()
        let start = DispatchTime.now().uptimeNanoseconds
        try? await Task.sleep(for: .seconds(1))
        let after = ProcessSampler.sample()
        let elapsed = DispatchTime.now().uptimeNanoseconds &- start
        return ProcessSampler.activity(
            before: before,
            after: after,
            elapsedNanos: elapsed,
            timebase: ProcessSampler.timebase(),
            apps: apps
        )
    }

    private nonisolated static func gather(
        apps: [Int32: (bundleID: String?, isRegular: Bool)],
        home: URL,
        roots: [(URL, StartupScope)]
    ) async -> Gathered {
        Gathered(
            activity: await cpuActivity(apps: apps),
            memory: MemoryStatus.snapshot(),
            startup: StartupItems.list(roots: roots),
            space: VolumeSpace.read(for: home),
            uptime: MaintenanceFacts.uptimeDays(),
            updates: MaintenanceFacts.macOSUpdatesAvailable()
        )
    }

    private static func facts(_ gathered: Gathered, trashBytes: Int64, hasFullDiskAccess: Bool) -> MaintenanceFacts {
        var facts = MaintenanceFacts()
        facts.uptimeDays = gathered.uptime
        facts.freeBytes = gathered.space?.available ?? 0
        facts.totalBytes = gathered.space?.total ?? 0
        facts.trashBytes = trashBytes
        if let memory = gathered.memory {
            facts.pressure = memory.pressure
            facts.swapUsed = memory.swapUsed
        }
        facts.enabledStartupItems = gathered.startup.filter { !$0.isDisabled && $0.scope != .systemDaemon }.count
        facts.hasFullDiskAccess = hasFullDiskAccess
        facts.macOSUpdatesAvailable = gathered.updates
        facts.busyApps = gathered.activity
            .filter { $0.isRegularApp && $0.cpuPercent >= busyPercent && $0.id != ProcessInfo.processInfo.processIdentifier }
            .map(\.name)
        return facts
    }
}
