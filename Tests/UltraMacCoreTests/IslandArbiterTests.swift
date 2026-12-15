import Foundation
import SwiftUI
import Testing
@testable import UltraMacCore

/// A clock the test moves by hand.
private final class ManualClock: @unchecked Sendable {
    var now: Date

    init(now: Date) {
        self.now = now
    }
}

@MainActor
private func makeActivity(_ id: String, _ kind: IslandActivityKind, expiresAt: Date? = nil) -> IslandActivity {
    IslandActivity(id: id, kind: kind, leading: EmptyView(), trailing: EmptyView(), expiresAt: expiresAt)
}

@MainActor
private func makeTab(_ id: String, title: String = "Tab", order: Int) -> IslandTab {
    IslandTab(id: id, title: title, symbol: "star", order: order) { Text(title) }
}

@MainActor
struct IslandArbiterTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test func testKindPriorityFollowsDeclarationOrder() {
        #expect(IslandActivityKind.allCases == [.hud, .live, .media, .timer, .progress, .notice])
        #expect(IslandActivityKind.hud < .media)
        #expect(IslandActivityKind.notice > .media)
    }

    @Test func testLowerKindWinsWhenPostedAfterTheHigherKind() {
        let clock = ManualClock(now: t0)
        let center = IslandCenter(clock: { clock.now })
        center.post(makeActivity("music", .media))
        clock.now = t0.addingTimeInterval(1)
        center.post(makeActivity("volume", .hud))
        #expect(IslandArbiter.choose(from: center.activities.values, now: clock.now)?.id == "volume")
    }

    @Test func testLowerKindWinsWhenPostedBeforeTheHigherKind() {
        let clock = ManualClock(now: t0)
        let center = IslandCenter(clock: { clock.now })
        center.post(makeActivity("volume", .hud))
        clock.now = t0.addingTimeInterval(1)
        center.post(makeActivity("music", .media))
        #expect(IslandArbiter.choose(from: center.activities.values, now: clock.now)?.id == "volume")
    }

    @Test func testNewestWinsAmongEqualKinds() {
        let clock = ManualClock(now: t0)
        let center = IslandCenter(clock: { clock.now })
        center.post(makeActivity("older", .media))
        clock.now = t0.addingTimeInterval(1)
        center.post(makeActivity("newer", .media))
        #expect(IslandArbiter.choose(from: center.activities.values, now: clock.now)?.id == "newer")
    }

    @Test func testRepostingMakesAnActivityTheNewest() {
        let clock = ManualClock(now: t0)
        let center = IslandCenter(clock: { clock.now })
        center.post(makeActivity("a", .progress))
        clock.now = t0.addingTimeInterval(1)
        center.post(makeActivity("b", .progress))
        clock.now = t0.addingTimeInterval(2)
        center.post(makeActivity("a", .progress))
        #expect(IslandArbiter.choose(from: center.activities.values, now: clock.now)?.id == "a")
    }

    @Test func testIDBreaksTiesWhenTimestampsMatch() {
        let clock = ManualClock(now: t0)
        let center = IslandCenter(clock: { clock.now })
        center.post(makeActivity("b", .media))
        center.post(makeActivity("a", .media))
        #expect(IslandArbiter.choose(from: center.activities.values, now: t0)?.id == "a")
    }

    @Test func testExpiredActivitiesAreSkipped() {
        let clock = ManualClock(now: t0)
        let center = IslandCenter(clock: { clock.now })
        center.post(makeActivity("gone", .hud, expiresAt: t0.addingTimeInterval(5)))
        center.post(makeActivity("stays", .notice))
        let later = t0.addingTimeInterval(10)
        #expect(IslandArbiter.choose(from: center.activities.values, now: later)?.id == "stays")
    }

    @Test func testActivityIsExpiredExactlyAtItsExpiryTime() {
        let expiry = t0.addingTimeInterval(5)
        let activities = [
            makeActivity("hud", .hud, expiresAt: expiry),
            makeActivity("notice", .notice),
        ]
        #expect(IslandArbiter.choose(from: activities, now: expiry.addingTimeInterval(-1))?.id == "hud")
        #expect(IslandArbiter.choose(from: activities, now: expiry)?.id == "notice")
    }

    @Test func testAllExpiredReturnsNil() {
        let activities = [
            makeActivity("a", .hud, expiresAt: t0.addingTimeInterval(1)),
            makeActivity("b", .media, expiresAt: t0.addingTimeInterval(2)),
        ]
        #expect(IslandArbiter.choose(from: activities, now: t0.addingTimeInterval(3)) == nil)
    }

    @Test func testEmptyCollectionReturnsNil() {
        let activities: [IslandActivity] = []
        #expect(IslandArbiter.choose(from: activities, now: t0) == nil)
    }
}

@MainActor
struct IslandCenterTests {
    private let t0 = Date(timeIntervalSinceReferenceDate: 2_000_000)

    @Test func testNotRunningByDefault() {
        #expect(!IslandCenter().isRunning)
    }

    @Test func testPostWithTheSameIDReplaces() {
        let center = IslandCenter(clock: { self.t0 })
        center.post(makeActivity("x", .hud))
        center.post(makeActivity("x", .notice))
        #expect(center.activities.count == 1)
        #expect(center.activities["x"]?.kind == .notice)
        #expect(center.current?.kind == .notice)
    }

    @Test func testPostWithDifferentIDsKeepsBoth() {
        let center = IslandCenter(clock: { self.t0 })
        center.post(makeActivity("x", .hud))
        center.post(makeActivity("y", .media))
        #expect(center.activities.count == 2)
    }

    @Test func testEndRemovesTheActivity() {
        let center = IslandCenter(clock: { self.t0 })
        center.post(makeActivity("x", .hud))
        center.end("x")
        #expect(center.activities["x"] == nil)
        #expect(center.current == nil)
    }

    @Test func testEndingAnUnknownIDIsHarmless() {
        let center = IslandCenter(clock: { self.t0 })
        center.post(makeActivity("x", .hud))
        center.end("missing")
        #expect(center.activities.count == 1)
    }

    @Test func testCurrentIgnoresActivitiesThatHaveExpired() {
        let clock = ManualClock(now: t0)
        let center = IslandCenter(clock: { clock.now })
        center.post(makeActivity("hud", .hud, expiresAt: t0.addingTimeInterval(5)))
        clock.now = t0.addingTimeInterval(6)
        #expect(center.current == nil)
    }

    @Test func testRegisterSortsTabsByOrder() {
        let center = IslandCenter()
        center.register(makeTab("b", order: 2))
        center.register(makeTab("c", order: 3))
        center.register(makeTab("a", order: 1))
        #expect(center.tabs.map(\.id) == ["a", "b", "c"])
    }

    @Test func testRegisterBreaksOrderTiesByID() {
        let center = IslandCenter()
        center.register(makeTab("z", order: 1))
        center.register(makeTab("m", order: 1))
        #expect(center.tabs.map(\.id) == ["m", "z"])
    }

    @Test func testRegisterReplacesATabWithTheSameID() {
        let center = IslandCenter()
        center.register(makeTab("a", title: "Old", order: 1))
        center.register(makeTab("b", order: 2))
        center.register(makeTab("a", title: "New", order: 5))
        #expect(center.tabs.count == 2)
        #expect(center.tabs.map(\.id) == ["b", "a"])
        #expect(center.tabs.last?.title == "New")
    }

    @Test func testUnregisterRemovesTheTab() {
        let center = IslandCenter()
        center.register(makeTab("a", order: 1))
        center.register(makeTab("b", order: 2))
        center.unregister(tab: "a")
        #expect(center.tabs.map(\.id) == ["b"])
        center.unregister(tab: "missing")
        #expect(center.tabs.map(\.id) == ["b"])
    }

    @Test func testOpenAndCloseReachTheHandlers() {
        let center = IslandCenter()
        var opened: [String?] = []
        var closed = 0
        center.openHandler = { opened.append($0) }
        center.closeHandler = { closed += 1 }
        center.open(tab: IslandTabID.shelf)
        center.open()
        center.close()
        #expect(opened == [IslandTabID.shelf, nil])
        #expect(closed == 1)
    }
}

@MainActor
struct IslandCompanionTests {
    @Test func testMediaKeepsTheWingsAndATimerBecomesTheCompanion() {
        let center = IslandCenter()
        center.post(makeActivity("timer", .timer))
        center.post(makeActivity("music", .media))
        #expect(center.current?.id == "music")
        #expect(center.companion?.id == "timer")
    }

    @Test func testOneActivityHasNoCompanion() {
        let center = IslandCenter()
        center.post(makeActivity("music", .media))
        #expect(center.companion == nil)
    }

    @Test func aTemporaryNoticeGetsItsOwnDestinationThenReturnsToMusic() {
        let now = Date()
        let music = makeActivity("music", .media)
        let notice = makeActivity("shot", .notice, expiresAt: now.addingTimeInterval(3))
        let items = [music, notice]
        #expect(IslandArbiter.choose(from: items, now: now)?.destination == IslandTabID.home)
        #expect(IslandArbiter.companion(from: items, now: now)?.id == "music")
        #expect(IslandArbiter.choose(from: items, now: now.addingTimeInterval(3))?.id == "music")
        #expect(IslandArbiter.choose(from: items + [makeActivity("mic", .live)], now: now)?.id == "mic")
    }

    @Test func testNoticesNeverBecomeTheCompanion() {
        let center = IslandCenter()
        center.post(makeActivity("music", .media))
        center.post(makeActivity("shot", .notice))
        #expect(center.companion == nil)
    }

    @Test func testTheSideStackHoldsTheRunnerUpNormally() {
        let center = IslandCenter()
        center.post(makeActivity("music", .media))
        center.post(makeActivity("timer", .timer))
        #expect(center.sideStack.map(\.id) == ["timer"])
        #expect(center.hudStack.isEmpty)
    }

    @Test func testAHUDStacksTheDisplacedActivitiesOnTheSide() {
        let center = IslandCenter()
        center.post(makeActivity("music", .media))
        center.post(makeActivity("timer", .timer))
        center.post(makeActivity("volume", .hud))
        #expect(center.current?.id == "volume")
        // Both displaced activities stay visible, most important first,
        // instead of vanishing while the HUD is up.
        #expect(center.hudStack.map(\.id) == ["music", "timer"])
        #expect(center.sideStack.map(\.id) == ["music", "timer"])
    }

    @Test func testTheHUDStackSkipsNoticesAndCapsAtTwo() {
        let center = IslandCenter()
        center.post(makeActivity("volume", .hud))
        center.post(makeActivity("music", .media))
        center.post(makeActivity("timer", .timer))
        center.post(makeActivity("work", .progress))
        center.post(makeActivity("shot", .notice))
        #expect(center.sideStack.map(\.id) == ["music", "timer"])
    }
}

@MainActor
struct IslandPriorityTests {
    @Test func testTheUsersOrderDecidesTheWings() {
        let center = IslandCenter()
        center.post(makeActivity("music", .media))
        center.post(makeActivity("timer", .timer))
        center.order = [.timer, .media, .progress]
        #expect(center.current?.id == "timer")
        #expect(center.companion?.id == "music")
    }

    @Test func testPromotingTheCompanionSwapsThem() {
        let center = IslandCenter()
        center.post(makeActivity("music", .media))
        center.post(makeActivity("timer", .timer))
        center.promote("timer")
        #expect(center.current?.id == "timer")
        #expect(center.companion?.id == "music")
    }

    @Test func testAPromotedActivityStillYieldsToTheHUD() {
        let center = IslandCenter()
        center.post(makeActivity("timer", .timer))
        center.promote("timer")
        center.post(makeActivity("volume", .hud))
        #expect(center.current?.id == "volume")
    }

    @Test func testPromotionEndsWithTheActivity() {
        let center = IslandCenter()
        center.post(makeActivity("music", .media))
        center.post(makeActivity("timer", .timer))
        center.promote("timer")
        center.end("timer")
        #expect(center.promotedID == nil)
    }

    @Test func testSettingsOrderFillsInMissingKinds() {
        var settings = IslandSettings()
        settings.wingsOrder = ["timer", "nonsense"]
        #expect(settings.activityOrder == [.timer, .media, .progress])
    }
}

@MainActor
struct IslandNavigationLayoutTests {
    private func tab(_ id: String, _ order: Int) -> IslandTab {
        IslandTab(id: id, title: id, symbol: "circle", order: order) { EmptyView() }
    }

    @Test func testThePillStartsInTheFixedOrder() {
        let ids = [IslandTabID.clipboard, "timers", IslandTabID.calendar, IslandTabID.nowPlaying, IslandTabID.shelf, IslandTabID.home, "extra"]
        let tabs = ids.enumerated().map { tab($1, $0) } + [tab(IslandTabID.apps, 1000)]
        let pinned = IslandNavigationLayout.pinned(tabs, chosen: nil).map(\.id)
        #expect(pinned == IslandNavigationLayout.defaultOrder)
    }

    @Test func testPinningKeepsTheUsersOrderAndCapacity() {
        let tabs = (0..<8).map { tab("t\($0)", $0) }
        var chosen = IslandNavigationLayout.toggle("t1", in: tabs, chosen: ["t0", "t1", "t2"])
        #expect(chosen == ["t0", "t2"])
        chosen = IslandNavigationLayout.toggle("t6", in: tabs, chosen: chosen)
        #expect(chosen == ["t0", "t2", "t6"])
        for id in ["t3", "t4", "t5", "t7"] { chosen = IslandNavigationLayout.toggle(id, in: tabs, chosen: chosen) }
        #expect(chosen.count == IslandNavigationLayout.capacity)
    }
}
