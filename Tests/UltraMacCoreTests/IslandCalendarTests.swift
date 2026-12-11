import Foundation
import Testing
@testable import UltraMacCore

private var gmt: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.firstWeekday = 2  // Monday
    return calendar
}

private let noon = Date(timeIntervalSince1970: 1_800_000_000)  // a fixed instant

private func event(_ id: String, start: TimeInterval, length: TimeInterval = 1800, allDay: Bool = false) -> CalendarEventInfo {
    CalendarEventInfo(
        id: id, title: id, start: noon.addingTimeInterval(start), end: noon.addingTimeInterval(start + length),
        isAllDay: allDay, color: .fallback, location: nil, joinLink: nil
    )
}

struct MeetingLinkTests {
    @Test func findsZoom() {
        let link = MeetingLinkFinder.find(in: [nil, "Join: https://us02web.zoom.us/j/123456789?pwd=abc."])
        #expect(link?.provider == .zoom)
        #expect(link?.url.absoluteString == "https://us02web.zoom.us/j/123456789?pwd=abc")
    }

    @Test func findsMeetAndTeams() {
        #expect(MeetingLinkFinder.find(in: ["https://meet.google.com/abc-defg-hij"])?.provider == .meet)
        #expect(MeetingLinkFinder.find(in: ["<https://teams.microsoft.com/l/meetup-join/19%3ameeting_x/0?context=y>"])?.provider == .teams)
        #expect(MeetingLinkFinder.find(in: ["zoommtg://zoom.us/join?confno=123"])?.provider == .zoom)
    }

    @Test func checksFieldsInOrder() {
        let link = MeetingLinkFinder.find(in: ["https://meet.google.com/aaa-bbbb-ccc", "https://zoom.us/j/1", "https://zoom.us/j/2"])
        #expect(link?.provider == .meet)
        let second = MeetingLinkFinder.find(in: ["https://example.com/page", "Room 4 https://zoom.us/j/1"])
        #expect(second?.provider == .zoom)
    }

    @Test func ignoresOtherLinksAndLookalikes() {
        #expect(MeetingLinkFinder.find(in: ["https://example.com/zoom.us/j/1", "https://notzoom.us/j/1", "just a room"]) == nil)
        #expect(MeetingLinkFinder.find(in: ["https://zoom.us", "https://meet.google.com/"]) == nil)
        #expect(MeetingLinkFinder.find(in: []) == nil)
    }
}

struct CalendarWeekTests {
    @Test func weekStartsOnFirstWeekday() {
        // 2027-01-15 is a Friday.
        let friday = gmt.date(from: DateComponents(year: 2027, month: 1, day: 15, hour: 13))!
        let days = CalendarWeek.days(containing: friday, calendar: gmt)
        #expect(days.count == 7)
        #expect(gmt.component(.weekday, from: days[0]) == 2)
        #expect(gmt.component(.day, from: days[0]) == 11)
        #expect(days.contains(gmt.startOfDay(for: friday)))
    }

    @Test func eventsOnADayAreSorted() {
        let day = gmt.startOfDay(for: noon)
        func e(_ id: String, _ hour: Int, allDay: Bool = false, hours: Int = 1) -> CalendarEventInfo {
            let start = gmt.date(byAdding: .hour, value: hour, to: day)!
            return CalendarEventInfo(id: id, title: id, start: start, end: start.addingTimeInterval(TimeInterval(hours * 3600)),
                                     isAllDay: allDay, color: .fallback, location: nil, joinLink: nil)
        }
        let next = gmt.date(byAdding: .day, value: 1, to: day)!
        let list = [e("late", 15), e("early", 9), e("allday", 0, allDay: true, hours: 24), e("tomorrow", 30), e("overnight", 22, hours: 5)]
        #expect(CalendarWeek.events(on: day, from: list, calendar: gmt).map(\.id) == ["allday", "early", "late", "overnight"])
        #expect(CalendarWeek.events(on: next, from: list, calendar: gmt).map(\.id) == ["overnight", "tomorrow"])
    }
}

struct CalendarActivityTests {
    @Test func picksNextTimedEvent() {
        let events = [
            event("allday", start: 60, allDay: true),
            event("past", start: -600),
            event("later", start: 3600),
            event("soon", start: 300),
        ]
        #expect(CalendarActivityPlanner.nextEvent(in: events, after: noon)?.id == "soon")
        #expect(CalendarActivityPlanner.nextEvent(in: [event("allday", start: 60, allDay: true)], after: noon) == nil)
    }

    @Test func countdownLabels() {
        func label(_ seconds: TimeInterval) -> String {
            CalendarActivityPlanner.countdown(until: noon.addingTimeInterval(seconds), now: noon)
        }
        #expect(label(600) == "in 10m")
        #expect(label(240) == "in 4m")
        #expect(label(181) == "in 4m")
        #expect(label(60) == "in 1m")
        #expect(label(45) == "in 45s")
        #expect(label(0) == "Now")
        #expect(label(-5) == "Now")
    }

    @Test func phaseFollowsTheClock() {
        let events = [event("meeting", start: 0)]
        func phase(_ offset: TimeInterval) -> CalendarActivityPhase {
            CalendarActivityPlanner.phase(events: events, now: noon.addingTimeInterval(offset))
        }
        #expect(phase(-601) == .none)
        #expect(phase(-600).event?.id == "meeting")
        if case .upcoming = phase(-30) {} else { Issue.record("expected upcoming") }
        if case .now = phase(0) {} else { Issue.record("expected now") }
        if case .now = phase(59) {} else { Issue.record("expected now") }
        #expect(phase(60) == .none)
    }

    @Test func allDayEventsNeverCountDown() {
        #expect(CalendarActivityPlanner.phase(events: [event("trip", start: 120, allDay: true)], now: noon) == .none)
    }

    @Test func nextChangeIsTheNearestBoundary() {
        let events = [event("meeting", start: 3600)]
        // Far away: wake when the countdown should appear.
        #expect(CalendarActivityPlanner.nextChange(events: events, now: noon) == noon.addingTimeInterval(3000))
        // Counting down: wake at the start.
        #expect(CalendarActivityPlanner.nextChange(events: events, now: noon.addingTimeInterval(3200)) == noon.addingTimeInterval(3600))
        // "Now": wake when it should go.
        #expect(CalendarActivityPlanner.nextChange(events: events, now: noon.addingTimeInterval(3630)) == noon.addingTimeInterval(3660))
        #expect(CalendarActivityPlanner.nextChange(events: events, now: noon.addingTimeInterval(3700)) == nil)
    }

    @Test func shortTitles() {
        #expect(CalendarActivityPlanner.shortTitle("Standup") == "Standup")
        #expect(CalendarActivityPlanner.shortTitle("Quarterly planning review") == "Quarterly pla…")
        #expect(CalendarActivityPlanner.shortTitle("  ") == "Event")
    }
}

struct CalendarPageTextTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func relativeCountdownReadsInMinutesThenHours() {
        #expect(CalendarPageText.relative(until: now.addingTimeInterval(20), now: now) == "in 1 min")
        #expect(CalendarPageText.relative(until: now.addingTimeInterval(12 * 60), now: now) == "in 12 min")
        #expect(CalendarPageText.relative(until: now.addingTimeInterval(59 * 60 + 1), now: now) == "in 1 h")
        #expect(CalendarPageText.relative(until: now.addingTimeInterval(125 * 60), now: now) == "in 2 h 5 min")
        #expect(CalendarPageText.relative(until: now.addingTimeInterval(3 * 3600), now: now) == "in 3 h")
        #expect(CalendarPageText.relative(until: now, now: now) == "now")
    }
}
