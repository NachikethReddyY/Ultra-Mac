import Foundation
import Testing
@testable import UltraMacCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

struct TimerEngineTests {
    @Test func countdownFinishes() {
        var engine = TimerEngine()
        let id = engine.startCountdown(seconds: 60, now: t0)
        #expect(engine.tick(now: t0.addingTimeInterval(59)).isEmpty)
        #expect(engine.timers.count == 1)
        let events = engine.tick(now: t0.addingTimeInterval(60))
        #expect(events == [TimerEvent(timerID: id, message: "Time\u{2019}s up", isFinal: true)])
        #expect(engine.timers.isEmpty)
    }

    @Test func severalTimersRunTogether() {
        var engine = TimerEngine()
        engine.startCountdown(seconds: 300, now: t0)
        let short = engine.startCountdown(seconds: 60, now: t0)
        #expect(engine.activityTimer()?.id == short)
        #expect(engine.nextDeadline == t0.addingTimeInterval(60))
        _ = engine.tick(now: t0.addingTimeInterval(61))
        #expect(engine.timers.count == 1)
    }

    @Test func pauseKeepsTheRemainingTime() {
        var engine = TimerEngine()
        let id = engine.startCountdown(seconds: 100, now: t0)
        engine.pause(id, now: t0.addingTimeInterval(30))
        #expect(engine.timers[0].remaining(at: t0.addingTimeInterval(500)) == 70)
        #expect(engine.tick(now: t0.addingTimeInterval(500)).isEmpty)
        #expect(engine.nextDeadline == nil)
        #expect(engine.activityTimer() == nil)
        engine.resume(id, now: t0.addingTimeInterval(500))
        #expect(engine.timers[0].endsAt == t0.addingTimeInterval(570))
    }

    @Test func cancelRemoves() {
        var engine = TimerEngine()
        let id = engine.startCountdown(seconds: 100, now: t0)
        engine.cancel(id)
        #expect(engine.timers.isEmpty)
    }

    @Test func progress() {
        var engine = TimerEngine()
        engine.startCountdown(seconds: 100, now: t0)
        #expect(engine.timers[0].progress(at: t0) == 0)
        #expect(engine.timers[0].progress(at: t0.addingTimeInterval(25)) == 0.25)
        #expect(engine.timers[0].progress(at: t0.addingTimeInterval(200)) == 1)
    }

    @Test func pomodoroSequence() {
        #expect(PomodoroPhase.sequence.count == 8)
        #expect(PomodoroPhase.sequence.first == .work(round: 1))
        #expect(PomodoroPhase.sequence.last == .longBreak)
        #expect(PomodoroPhase.sequence.map(\.duration) == [1500, 300, 1500, 300, 1500, 300, 1500, 900])
    }

    @Test func pomodoroRunsEveryPhaseThenEnds() {
        var engine = TimerEngine()
        let id = engine.startPomodoro(now: t0)
        var now = t0
        var messages: [String] = []
        var finalSeen = false
        for _ in PomodoroPhase.sequence {
            now = engine.timers.first?.endsAt ?? now
            for event in engine.tick(now: now) {
                messages.append(event.message)
                finalSeen = finalSeen || event.isFinal
                #expect(event.timerID == id)
            }
        }
        #expect(messages == ["Break time", "Back to work", "Break time", "Back to work", "Break time", "Back to work", "Long break", "Pomodoro done"])
        #expect(finalSeen)
        #expect(engine.timers.isEmpty)
        // 4 × 25 min work + 3 × 5 min break + 15 min long break.
        #expect(now.timeIntervalSince(t0) == TimeInterval((4 * 25 + 3 * 5 + 15) * 60))
    }

    @Test func discardsOldFinishedTimersOnly() {
        var engine = TimerEngine()
        engine.startCountdown(seconds: 10, now: t0)             // ended long ago
        engine.startCountdown(seconds: 1000, now: t0)           // still running
        let paused = engine.startCountdown(seconds: 10, now: t0)
        engine.pause(paused, now: t0)
        engine.discardFinished(before: t0.addingTimeInterval(500))
        #expect(engine.timers.count == 2)
    }

    @Test func survivesEncodingLikeARelaunch() throws {
        var engine = TimerEngine()
        engine.startCountdown(seconds: 300, now: t0)
        let paused = engine.startPomodoro(now: t0)
        engine.pause(paused, now: t0.addingTimeInterval(10))
        let data = try JSONEncoder().encode(engine.timers)
        let restored = TimerEngine(timers: try JSONDecoder().decode([TimerItem].self, from: data))
        #expect(restored == engine)
    }
}

struct TimerFormatTests {
    @Test func clockText() {
        #expect(TimerFormat.clock(0) == "00:00")
        #expect(TimerFormat.clock(65) == "01:05")
        #expect(TimerFormat.clock(0.2) == "00:01")
        #expect(TimerFormat.clock(1500) == "25:00")
        #expect(TimerFormat.clock(3723) == "1:02:03")
        #expect(TimerFormat.clock(-4) == "00:00")
    }

    @Test func durationNames() {
        #expect(TimerFormat.durationName(300) == "5 min")
        #expect(TimerFormat.durationName(45) == "45 sec")
        #expect(TimerFormat.durationName(3600) == "1 h")
        #expect(TimerFormat.durationName(5400) == "1 h 30 min")
    }

    @Test func stepper() {
        #expect(TimerStepper.step(1, up: false) == 1)
        #expect(TimerStepper.step(5, up: true) == 6)
        #expect(TimerStepper.step(9, up: true) == 10)
        #expect(TimerStepper.step(10, up: true) == 15)
        #expect(TimerStepper.step(15, up: false) == 10)
        #expect(TimerStepper.step(10, up: false) == 9)
        #expect(TimerStepper.step(60, up: true) == 75)
        #expect(TimerStepper.step(75, up: false) == 60)
        #expect(TimerStepper.step(180, up: true) == 180)
    }
}

@MainActor
private final class MemoryPersistence: TimerPersistence {
    var saved: [TimerItem]
    init(_ saved: [TimerItem] = []) { self.saved = saved }
    func load() -> [TimerItem] { saved }
    func save(_ timers: [TimerItem]) { saved = timers }
}

@MainActor
struct TimerStoreTests {
    @Test func startsPersistsAndRestores() {
        var now = t0
        let disk = MemoryPersistence()
        let store = TimerStore(clock: { now }, persistence: disk)
        store.startCountdown(minutes: 5)
        #expect(disk.saved.count == 1)

        now = t0.addingTimeInterval(120)
        let relaunched = TimerStore(clock: { now }, persistence: disk)
        relaunched.restore()
        #expect(relaunched.timers.count == 1)
        #expect(relaunched.timers[0].remaining(at: now) == 180)
    }

    @Test func announcesTimersThatJustEndedButNotOldOnes() {
        var now = t0
        let disk = MemoryPersistence()
        let store = TimerStore(clock: { now }, persistence: disk)
        store.startCountdown(minutes: 1)
        store.startCountdown(minutes: 3)

        now = t0.addingTimeInterval(60 + 30)  // the 1-minute timer ended 30 s ago
        let relaunched = TimerStore(clock: { now }, persistence: disk)
        var announced: [TimerEvent] = []
        relaunched.onEvents = { announced += $0 }
        relaunched.restore()
        #expect(announced.count == 1)
        #expect(relaunched.timers.count == 1)

        now = t0.addingTimeInterval(10_000)  // everything ended hours ago
        let later = TimerStore(clock: { now }, persistence: disk)
        var lateEvents: [TimerEvent] = []
        later.onEvents = { lateEvents += $0 }
        later.restore()
        #expect(lateEvents.isEmpty)
        #expect(later.timers.isEmpty)
        #expect(disk.saved.isEmpty)
    }

    @Test func tickReportsFinishedTimers() {
        var now = t0
        let store = TimerStore(clock: { now }, persistence: MemoryPersistence())
        var events: [TimerEvent] = []
        store.onEvents = { events += $0 }
        store.startCountdown(minutes: 1)
        #expect(store.nextDeadline == t0.addingTimeInterval(60))
        now = t0.addingTimeInterval(60)
        store.tick()
        #expect(events.count == 1)
        #expect(store.timers.isEmpty)
    }
}
