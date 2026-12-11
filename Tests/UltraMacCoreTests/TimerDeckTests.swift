import CoreGraphics
import Foundation
import Testing
@testable import UltraMacCore

struct TimerDeckTests {
    @Test func testDraggingLeftRaisesTheMinutes() {
        let value = MinuteDialMath.value(start: 25, translation: -MinuteDialMath.spacing * 3)
        #expect(MinuteDialMath.snap(value) == 28)
    }

    @Test func testDraggingRightLowersTheMinutes() {
        let value = MinuteDialMath.value(start: 25, translation: MinuteDialMath.spacing * 5)
        #expect(MinuteDialMath.snap(value) == 20)
    }

    @Test func testTheDialStopsAtItsEnds() {
        #expect(MinuteDialMath.snap(MinuteDialMath.value(start: 2, translation: 1000)) == 1)
        #expect(MinuteDialMath.snap(MinuteDialMath.value(start: 118, translation: -1000)) == 120)
    }

    @Test func testClickingATickJumpsToIt() {
        let center: CGFloat = 300
        let x = center + MinuteDialMath.spacing * 5
        #expect(MinuteDialMath.minute(atX: x, center: center, value: 25) == 30)
        #expect(MinuteDialMath.minute(atX: center - 2, center: center, value: 25) == 25)
    }

    @Test func testLabelledCountdownNamesItsMode() {
        var engine = TimerEngine()
        engine.startCountdown(seconds: 25 * 60, now: Date(timeIntervalSince1970: 0), label: "Focus")
        #expect(engine.timers.first?.title == "Focus · 25 min")
    }

    @Test func testTimersSavedBeforeLabelsStillDecode() throws {
        let json = #"{"id":"6F0C1A5E-1B2C-4D3E-8F9A-0B1C2D3E4F50","kind":"countdown","phaseIndex":0,"length":300}"#
        let item = try JSONDecoder().decode(TimerItem.self, from: Data(json.utf8))
        #expect(item.label == nil)
        #expect(item.title == "5 min")
    }

    @Test func testAddingTimeToARunningTimerMovesItsEnd() {
        var engine = TimerEngine()
        let start = Date(timeIntervalSince1970: 0)
        let id = engine.startCountdown(seconds: 10 * 60, now: start)
        let later = start.addingTimeInterval(4 * 60)
        engine.setRemaining(id, seconds: 15 * 60, now: later)
        let timer = engine.timers[0]
        #expect(timer.remaining(at: later) == 15 * 60)
        #expect(timer.length == 19 * 60)
    }

    @Test func testChangingAPausedTimerKeepsItPaused() {
        var engine = TimerEngine()
        let start = Date(timeIntervalSince1970: 0)
        let id = engine.startCountdown(seconds: 10 * 60, now: start)
        engine.pause(id, now: start.addingTimeInterval(60))
        engine.setRemaining(id, seconds: 3 * 60, now: start.addingTimeInterval(120))
        #expect(engine.timers[0].isRunning == false)
        #expect(engine.timers[0].remaining(at: start.addingTimeInterval(500)) == 3 * 60)
    }
}
