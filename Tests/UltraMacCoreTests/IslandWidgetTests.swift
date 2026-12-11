import Foundation
import IOKit.ps
import Testing
@testable import UltraMacCore

struct IslandWidgetLogicTests {
    // MARK: Calendar

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func event(_ id: String, from start: Date, minutes: Int = 30, allDay: Bool = false) -> CalendarEventInfo {
        CalendarEventInfo(
            id: id, title: id, start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)),
            isAllDay: allDay, color: .fallback, location: nil, joinLink: nil
        )
    }

    @Test func nextEventIsTheEarliestOneNotYetEnded() {
        let events = [event("late", from: at(15)), event("soon", from: at(11)), event("past", from: at(8))]
        #expect(CalendarWidgetLogic.next(in: events, now: at(10), calendar: calendar)?.id == "soon")
    }

    @Test func anEventUnderWayCounts() {
        let events = [event("now", from: at(9, 45), minutes: 60), event("later", from: at(13))]
        #expect(CalendarWidgetLogic.next(in: events, now: at(10), calendar: calendar)?.id == "now")
    }

    @Test func allDayAndTomorrowAreSkipped() {
        let events = [event("holiday", from: at(0), minutes: 24 * 60, allDay: true), event("tomorrow", from: at(9, day: 11))]
        #expect(CalendarWidgetLogic.next(in: events, now: at(10), calendar: calendar) == nil)
    }

    @Test func nothingLeftWhenEverythingEnded() {
        #expect(CalendarWidgetLogic.next(in: [event("done", from: at(8))], now: at(12), calendar: calendar) == nil)
    }

    @Test func countdownWording() {
        let now = at(10)
        #expect(CalendarWidgetLogic.countdown(until: now.addingTimeInterval(-5), now: now) == "Now")
        #expect(CalendarWidgetLogic.countdown(until: now.addingTimeInterval(20), now: now) == "in 1 min")
        #expect(CalendarWidgetLogic.countdown(until: now.addingTimeInterval(12 * 60), now: now) == "in 12 min")
        #expect(CalendarWidgetLogic.countdown(until: now.addingTimeInterval(65 * 60), now: now) == "in 1 h 5 min")
        #expect(CalendarWidgetLogic.countdown(until: now.addingTimeInterval(120 * 60), now: now) == "in 2 h")
    }

    // MARK: Battery

    @Test func batteryLevels() {
        #expect(BatteryWidgetLogic.level(percent: 100) == .normal)
        #expect(BatteryWidgetLogic.level(percent: 20) == .normal)
        #expect(BatteryWidgetLogic.level(percent: 19) == .low)
        #expect(BatteryWidgetLogic.level(percent: 10) == .low)
        #expect(BatteryWidgetLogic.level(percent: 9) == .critical)
        #expect(BatteryWidgetLogic.level(percent: 0) == .critical)
    }

    @Test func batteryStatusWords() {
        #expect(BatteryWidgetLogic.status(for: .init(percent: 50, onAC: false, isCharging: false)) == "On battery")
        #expect(BatteryWidgetLogic.status(for: .init(percent: 50, onAC: true, isCharging: true)) == "Charging")
        #expect(BatteryWidgetLogic.status(for: .init(percent: 100, onAC: true, isCharging: false, isCharged: true)) == "Charged")
        #expect(BatteryWidgetLogic.status(for: .init(percent: 80, onAC: true, isCharging: false)) == "Plugged in")
    }

    @Test func batteryTimeWords() {
        #expect(BatteryWidgetLogic.duration(minutes: 45) == "45 min")
        #expect(BatteryWidgetLogic.duration(minutes: 80) == "1 h 20 min")
        #expect(BatteryWidgetLogic.duration(minutes: 120) == "2 h")
        #expect(BatteryWidgetLogic.detail(for: .init(percent: 50, onAC: false, isCharging: false, minutes: 80)) == "1 h 20 min left")
        #expect(BatteryWidgetLogic.detail(for: .init(percent: 50, onAC: true, isCharging: true, minutes: 30)) == "30 min to full")
        #expect(BatteryWidgetLogic.detail(for: .init(percent: 50, onAC: false, isCharging: false)) == nil)
    }

    @Test func batteryBarNeverVanishes() {
        #expect(BatteryWidgetLogic.fill(percent: 0) == 0)
        #expect(BatteryWidgetLogic.fill(percent: 1) == 0.06)
        #expect(BatteryWidgetLogic.fill(percent: 50) == 0.5)
        #expect(BatteryWidgetLogic.fill(percent: 100) == 1)
    }

    private func description(percent: Int, source: String, charging: Bool, extra: [String: Any] = [:]) -> [String: Any] {
        var description: [String: Any] = [
            kIOPSTypeKey: kIOPSInternalBatteryType,
            kIOPSCurrentCapacityKey: percent,
            kIOPSMaxCapacityKey: 100,
            kIOPSPowerSourceStateKey: source,
            kIOPSIsChargingKey: charging,
        ]
        for (key, value) in extra { description[key] = value }
        return description
    }

    @Test func batteryStateReadsTimeToEmptyOnBattery() {
        let state = BatteryWidgetState(description: description(
            percent: 64, source: kIOPSBatteryPowerValue, charging: false,
            extra: [kIOPSTimeToEmptyKey: 190, kIOPSTimeToFullChargeKey: -1]
        ))
        #expect(state == BatteryWidgetState(percent: 64, onAC: false, isCharging: false, minutes: 190))
    }

    @Test func batteryStateReadsTimeToFullWhileCharging() {
        let state = BatteryWidgetState(description: description(
            percent: 40, source: kIOPSACPowerValue, charging: true,
            extra: [kIOPSTimeToFullChargeKey: 75, kIOPSTimeToEmptyKey: -1]
        ))
        #expect(state?.minutes == 75)
        #expect(state?.isCharging == true)
    }

    @Test func batteryStateIgnoresEstimatingAndNonBatterySources() {
        let estimating = BatteryWidgetState(description: description(
            percent: 64, source: kIOPSBatteryPowerValue, charging: false, extra: [kIOPSTimeToEmptyKey: -1]
        ))
        #expect(estimating?.minutes == nil)
        #expect(BatteryWidgetState(description: [kIOPSTypeKey: kIOPSUPSType]) == nil)
    }

    // MARK: Timer

    private func timer(kind: TimerItem.Kind = .countdown, phase: Int = 0, label: String? = nil) -> TimerItem {
        TimerItem(id: UUID(), kind: kind, phaseIndex: phase, length: 300, endsAt: nil, pausedRemaining: 120, label: label)
    }

    @Test func breaksAreGreenAndFocusIsOrange() {
        #expect(TimerWidgetLogic.isBreak(timer(label: "Break")))
        #expect(!TimerWidgetLogic.isBreak(timer(label: "Focus")))
        #expect(!TimerWidgetLogic.isBreak(timer()))
        #expect(!TimerWidgetLogic.isBreak(timer(kind: .pomodoro, phase: 0)))
        #expect(TimerWidgetLogic.isBreak(timer(kind: .pomodoro, phase: 1)))
        #expect(TimerWidgetLogic.isBreak(timer(kind: .pomodoro, phase: PomodoroPhase.sequence.count - 1)))
    }

    @Test func timerCaptions() {
        #expect(TimerWidgetLogic.caption(for: timer(kind: .pomodoro, phase: 0)) == "Focus")
        #expect(TimerWidgetLogic.caption(for: timer(kind: .pomodoro, phase: 1)) == "Break")
        #expect(TimerWidgetLogic.caption(for: timer(kind: .pomodoro, phase: PomodoroPhase.sequence.count - 1)) == "Long break")
        #expect(TimerWidgetLogic.caption(for: timer(label: "Focus")) == "Focus")
        #expect(TimerWidgetLogic.caption(for: timer()) == "Timer")
    }

    @Test func quickStartsAreFiveAndTwentyFive() {
        #expect(TimerWidgetLogic.quickStarts.map(\.minutes) == [5, 25])
        #expect(TimerWidgetLogic.quickStarts.map(\.mode) == [.rest, .focus])
    }

    // MARK: Shelf

    @Test func shelfWords() {
        #expect(ShelfWidgetLogic.noun(count: 1) == "item")
        #expect(ShelfWidgetLogic.noun(count: 0) == "items")
        #expect(ShelfWidgetLogic.noun(count: 7) == "items")
    }

    @Test func shelfStackIsTheFirstThree() {
        let items = (0..<5).map { ShelfItem(id: UUID(), source: .stored(fileName: "\($0).txt"), name: "\($0)", addedAt: Date()) }
        #expect(ShelfWidgetLogic.stack(items).map(\.name) == ["0", "1", "2"])
        #expect(ShelfWidgetLogic.stack(Array(items.prefix(2))).count == 2)
    }

    // MARK: Clipboard

    private func clip(_ payload: ClipboardPayload, used: TimeInterval, pinned: Bool = false) -> ClipboardItem {
        ClipboardItem(
            payload: payload, sourceAppBundleID: nil, sourceAppName: nil,
            createdAt: Date(timeIntervalSince1970: used), lastUsedAt: Date(timeIntervalSince1970: used), pinned: pinned
        )
    }

    @Test func clipboardCardShowsTheNewestEvenWhenAPinnedItemComesFirst() {
        let pinned = clip(.text("old but pinned"), used: 10, pinned: true)
        let fresh = clip(.text("fresh"), used: 500)
        #expect(ClipboardWidgetLogic.latest([pinned, fresh])?.id == fresh.id)
        #expect(ClipboardWidgetLogic.latest([]) == nil)
    }

    @Test func clipboardPreviewText() {
        #expect(ClipboardWidgetLogic.previewText(for: clip(.text("  hello\nworld \n"), used: 1)) == "hello\nworld")
        #expect(ClipboardWidgetLogic.previewText(for: clip(.image(fileName: "a.png", width: 1, height: 1), used: 1)) == nil)
        let files = clip(.files([URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/b.txt")]), used: 1)
        #expect(ClipboardWidgetLogic.previewText(for: files) == "a.txt\nb.txt")
        let long = String(repeating: "x", count: 1000)
        #expect(ClipboardWidgetLogic.previewText(for: clip(.text(long), used: 1))?.count == 160)
    }
}

@MainActor
private struct NoTimerPersistence: TimerPersistence {
    func load() -> [TimerItem] { [] }
    func save(_ timers: [TimerItem]) {}
}

@MainActor
struct IslandWidgetRegistrationTests {
    @Test func homeCardsHaveTheirOrderSizeAndDefaults() {
        let center = IslandCenter()
        center.register(widget: NowPlayingWidget.make(service: NowPlayingService(), center: center))
        center.register(widget: CalendarWidget.make(model: CalendarModel(center: center), center: center))
        center.register(widget: TimerWidget.make(store: TimerStore(persistence: NoTimerPersistence()), center: center))
        BatteryWidget.register(in: center)
        defer { BatteryWidget.unregister() }

        #expect(center.widgets.map(\.id) == [NowPlayingWidget.id, CalendarWidget.id, TimerWidget.id, BatteryWidget.id])
        #expect(center.widgets.map(\.order) == [0, 10, 20, 30])
        #expect(center.widgets.map(\.size) == [.wide, .wide, .small, .small])
        #expect(center.widgets.allSatisfy { $0.shownByDefault })
        #expect(center.widgets.compactMap(\.tabID) == [IslandTabID.nowPlaying, IslandTabID.calendar, TimersFeature.tabID])

        BatteryWidget.unregister()
        #expect(!center.widgets.contains { $0.id == BatteryWidget.id })
    }
}
