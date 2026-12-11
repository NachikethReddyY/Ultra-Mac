import Foundation
import Observation

/// Where running timers are kept between launches.
@MainActor
protocol TimerPersistence {
    func load() -> [TimerItem]
    func save(_ timers: [TimerItem])
}

@MainActor
struct UserDefaultsTimerPersistence: TimerPersistence {
    static let key = "funmac.island.timers"
    var defaults: UserDefaults = .standard

    func load() -> [TimerItem] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([TimerItem].self, from: data)) ?? []
    }

    func save(_ timers: [TimerItem]) {
        if timers.isEmpty {
            defaults.removeObject(forKey: Self.key)
        } else if let data = try? JSONEncoder().encode(timers) {
            defaults.set(data, forKey: Self.key)
        }
    }
}

/// Holds the timers the user has started. The clock is injected so tests
/// can move time; the feature calls `tick()` when `nextDeadline` arrives.
@MainActor
@Observable
final class TimerStore {
    /// Timers that ended while Ultra Mac was closed are only announced if they
    /// ended this recently.
    static let staleAfter: TimeInterval = 60

    private(set) var engine: TimerEngine
    /// Called with timers that finished or moved to a new phase.
    @ObservationIgnored var onEvents: (([TimerEvent]) -> Void)?
    /// Called after any change, so the feature can refresh the activity and its wake-up.
    @ObservationIgnored var onChange: (() -> Void)?

    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private let persistence: TimerPersistence

    var timers: [TimerItem] { engine.timers }

    init(clock: @escaping () -> Date = Date.init, persistence: TimerPersistence = UserDefaultsTimerPersistence()) {
        self.clock = clock
        self.persistence = persistence
        self.engine = TimerEngine(timers: persistence.load())
    }

    /// Picks up saved timers: drops long-finished ones and announces the rest.
    func restore() {
        engine.discardFinished(before: clock().addingTimeInterval(-Self.staleAfter))
        tick()
    }

    func startCountdown(minutes: Int, label: String? = nil) {
        engine.startCountdown(seconds: TimeInterval(minutes * 60), now: clock(), label: label)
        changed()
    }

    func startPomodoro() {
        engine.startPomodoro(now: clock())
        changed()
    }

    func pause(_ id: UUID) { engine.pause(id, now: clock()); changed() }
    func resume(_ id: UUID) { engine.resume(id, now: clock()); changed() }
    func cancel(_ id: UUID) { engine.cancel(id); changed() }
    func setRemaining(_ id: UUID, minutes: Int) {
        engine.setRemaining(id, seconds: TimeInterval(minutes * 60), now: clock())
        changed()
    }

    /// Finishes anything that is due.
    func tick() {
        let events = engine.tick(now: clock())
        if !events.isEmpty { onEvents?(events) }
        changed()
    }

    var nextDeadline: Date? { engine.nextDeadline }

    private func changed() {
        persistence.save(engine.timers)
        onChange?()
    }
}
