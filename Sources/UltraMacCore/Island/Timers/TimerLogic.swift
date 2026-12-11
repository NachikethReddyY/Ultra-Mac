import Foundation

/// The Pomodoro cycle: work, break, repeated, then one long break.
enum PomodoroPhase: Equatable, Sendable {
    case work(round: Int)
    case shortBreak(round: Int)
    case longBreak

    static let rounds = 4
    static let workMinutes = 25
    static let breakMinutes = 5
    static let longBreakMinutes = 15

    /// Every phase in order: work 1, break 1, … work 4, long break.
    static let sequence: [PomodoroPhase] = {
        var phases: [PomodoroPhase] = []
        for round in 1...rounds {
            phases.append(.work(round: round))
            if round < rounds { phases.append(.shortBreak(round: round)) }
        }
        phases.append(.longBreak)
        return phases
    }()

    var duration: TimeInterval {
        switch self {
        case .work: TimeInterval(Self.workMinutes * 60)
        case .shortBreak: TimeInterval(Self.breakMinutes * 60)
        case .longBreak: TimeInterval(Self.longBreakMinutes * 60)
        }
    }

    /// What the timer row says while this phase runs.
    var title: String {
        switch self {
        case .work(let round): "Focus \(round)/\(Self.rounds)"
        case .shortBreak: "Break"
        case .longBreak: "Long break"
        }
    }

    /// What the island says when the phase *before* this one ends.
    var startMessage: String {
        switch self {
        case .work: "Back to work"
        case .shortBreak: "Break time"
        case .longBreak: "Long break"
        }
    }
}

/// One running or paused timer. Plain values, saved as they are.
struct TimerItem: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case countdown, pomodoro }

    var id: UUID
    var kind: Kind
    /// Where in `PomodoroPhase.sequence` a Pomodoro timer is. Unused for countdowns.
    var phaseIndex: Int = 0
    /// Length of the current countdown or phase, for the progress ring.
    var length: TimeInterval
    /// When it finishes, while running.
    var endsAt: Date?
    /// How much is left, while paused.
    var pausedRemaining: TimeInterval?
    /// "Focus" or "Break" for countdowns started from those modes.
    var label: String?

    var isRunning: Bool { endsAt != nil }

    var phase: PomodoroPhase? {
        guard kind == .pomodoro, PomodoroPhase.sequence.indices.contains(phaseIndex) else { return nil }
        return PomodoroPhase.sequence[phaseIndex]
    }

    var title: String {
        if let phase { return "Pomodoro · \(phase.title)" }
        if let label { return "\(label) · \(TimerFormat.durationName(length))" }
        return TimerFormat.durationName(length)
    }

    func remaining(at now: Date) -> TimeInterval {
        if let endsAt { return max(0, endsAt.timeIntervalSince(now)) }
        return max(0, pausedRemaining ?? length)
    }

    /// 0 at the start, 1 when finished.
    func progress(at now: Date) -> Double {
        guard length > 0 else { return 1 }
        return min(1, max(0, 1 - remaining(at: now) / length))
    }
}

/// Something the engine wants the app to announce.
struct TimerEvent: Equatable, Sendable {
    var timerID: UUID
    /// "Time's up", "Break time" and so on.
    var message: String
    /// True when the timer is gone afterwards.
    var isFinal: Bool
}

/// The timer rules, with no clock and no side effects of its own.
struct TimerEngine: Equatable, Sendable {
    private(set) var timers: [TimerItem] = []

    init(timers: [TimerItem] = []) { self.timers = timers }

    @discardableResult
    mutating func startCountdown(seconds: TimeInterval, now: Date, id: UUID = UUID(), label: String? = nil) -> UUID {
        let length = max(1, seconds)
        timers.append(TimerItem(id: id, kind: .countdown, length: length, endsAt: now.addingTimeInterval(length), label: label))
        return id
    }

    @discardableResult
    mutating func startPomodoro(now: Date, id: UUID = UUID()) -> UUID {
        let length = PomodoroPhase.sequence[0].duration
        timers.append(TimerItem(id: id, kind: .pomodoro, phaseIndex: 0, length: length, endsAt: now.addingTimeInterval(length)))
        return id
    }

    mutating func pause(_ id: UUID, now: Date) {
        update(id) { timer in
            guard let endsAt = timer.endsAt else { return }
            timer.pausedRemaining = max(0, endsAt.timeIntervalSince(now))
            timer.endsAt = nil
        }
    }

    mutating func resume(_ id: UUID, now: Date) {
        update(id) { timer in
            guard timer.endsAt == nil else { return }
            timer.endsAt = now.addingTimeInterval(timer.pausedRemaining ?? timer.length)
            timer.pausedRemaining = nil
        }
    }

    mutating func cancel(_ id: UUID) {
        timers.removeAll { $0.id == id }
    }

    /// Sets how much is left, running or paused. The length grows with it, so
    /// the progress ring stays honest when time is added.
    mutating func setRemaining(_ id: UUID, seconds: TimeInterval, now: Date) {
        let left = max(1, seconds)
        update(id) { timer in
            let before = timer.remaining(at: now)
            timer.length = max(1, timer.length + (left - before))
            if timer.endsAt != nil {
                timer.endsAt = now.addingTimeInterval(left)
            } else {
                timer.pausedRemaining = left
            }
        }
    }

    /// Finishes every timer whose time has come. Pomodoro timers move on to
    /// their next phase and keep running.
    mutating func tick(now: Date) -> [TimerEvent] {
        var events: [TimerEvent] = []
        var kept: [TimerItem] = []
        for var timer in timers {
            guard let endsAt = timer.endsAt, endsAt <= now else { kept.append(timer); continue }
            switch timer.kind {
            case .countdown:
                events.append(TimerEvent(timerID: timer.id, message: "Time\u{2019}s up", isFinal: true))
            case .pomodoro:
                let next = timer.phaseIndex + 1
                if PomodoroPhase.sequence.indices.contains(next) {
                    let phase = PomodoroPhase.sequence[next]
                    timer.phaseIndex = next
                    timer.length = phase.duration
                    timer.endsAt = now.addingTimeInterval(phase.duration)
                    kept.append(timer)
                    events.append(TimerEvent(timerID: timer.id, message: phase.startMessage, isFinal: false))
                } else {
                    events.append(TimerEvent(timerID: timer.id, message: "Pomodoro done", isFinal: true))
                }
            }
        }
        timers = kept
        return events
    }

    /// Forgets timers that finished long ago, such as ones from before the Mac was off.
    mutating func discardFinished(before cutoff: Date) {
        timers.removeAll { ($0.endsAt ?? .distantFuture) < cutoff }
    }

    /// The soonest moment something needs to happen.
    var nextDeadline: Date? { timers.compactMap(\.endsAt).min() }

    /// The running timer to show beside the notch: the one finishing first.
    func activityTimer() -> TimerItem? {
        timers.filter(\.isRunning).min { ($0.endsAt ?? .distantFuture, $0.id.uuidString) < ($1.endsAt ?? .distantFuture, $1.id.uuidString) }
    }

    private mutating func update(_ id: UUID, _ change: (inout TimerItem) -> Void) {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        change(&timers[index])
    }
}

enum TimerFormat {
    /// "04:05", or "1:02:03" past an hour. Rounds up, so it reads 00:01 until it ends.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    /// "5 min", "1 h 30 min", "45 sec".
    static func durationName(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        if total < 60 { return "\(total) sec" }
        let h = total / 3600, m = (total % 3600) / 60
        if h > 0 { return m == 0 ? "\(h) h" : "\(h) h \(m) min" }
        return "\(m) min"
    }
}

/// The + and − buttons for a custom timer: fine steps for short times, coarse for long ones.
enum TimerStepper {
    static let range = 1...180

    static func step(_ minutes: Int, up: Bool) -> Int {
        let next: Int
        if up {
            let size = minutes < 10 ? 1 : (minutes < 60 ? 5 : 15)
            next = (minutes / size) * size + size
        } else {
            let size = minutes <= 10 ? 1 : (minutes <= 60 ? 5 : 15)
            let rounded = ((minutes - 1) / size) * size
            next = rounded
        }
        return min(range.upperBound, max(range.lowerBound, next))
    }
}
