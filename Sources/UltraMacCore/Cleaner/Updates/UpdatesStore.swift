import Foundation
import Observation

/// Holds the latest update results for the Applications page. Results are kept for six hours per app.
@MainActor @Observable
public final class UpdatesStore {
    public private(set) var phase: CleanerService.Phase = .idle
    public private(set) var results: [String: AppUpdate] = [:]

    /// `.available` only, sorted by app name.
    public var available: [AppUpdate] {
        results.values
            .filter { update in
                if case .available = update.status { return true }
                return false
            }
            .sorted { $0.app.name.localizedCaseInsensitiveCompare($1.app.name) == .orderedAscending }
    }

    private static let cacheSeconds: TimeInterval = 6 * 3600
    private let checker: UpdateChecker
    private var checkedAt: [String: Date] = [:]
    private var task: Task<Void, Never>?

    public init(checker: UpdateChecker = UpdateChecker()) {
        self.checker = checker
    }

    /// `online == false` marks every app unknown("Online update checks are off.") without any request.
    /// `force` ignores the six-hour cache.
    public func check(apps: [InstalledApp], online: Bool, force: Bool = false) {
        task?.cancel()
        task = nil
        let ids = Set(apps.map(\.id))
        results = results.filter { ids.contains($0.key) }
        let now = Date()
        guard online else {
            for app in apps {
                checkedAt[app.id] = nil
                results[app.id] = AppUpdate(app: app, currentVersion: app.version,
                                            status: .unknown(reason: "Online update checks are off."))
            }
            phase = .finished(now)
            return
        }
        let stale = apps.filter { app in
            force || checkedAt[app.id].map { now.timeIntervalSince($0) >= Self.cacheSeconds } ?? true
        }
        guard !stale.isEmpty else {
            phase = .finished(now)
            return
        }
        phase = .working("Checking for updates…")
        let checker = checker
        task = Task {
            let fresh = await checker.check(stale)
            guard !Task.isCancelled else { return }
            self.apply(fresh, apps: apps)
        }
    }

    public func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    private func apply(_ fresh: [String: AppUpdate], apps: [InstalledApp]) {
        let ids = Set(apps.map(\.id))
        let now = Date()
        results = results.filter { ids.contains($0.key) }.merging(fresh) { _, new in new }
        for id in fresh.keys { checkedAt[id] = now }
        phase = .finished(now)
        task = nil
    }
}
