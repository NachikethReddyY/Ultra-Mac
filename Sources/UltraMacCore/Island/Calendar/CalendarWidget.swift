import AppKit
import SwiftUI

/// Rules for the Home calendar widget, kept apart from the view for tests.
enum CalendarWidgetLogic {
    /// The event to show: the first timed event of today that has not ended
    /// (one under way counts), earliest start first. Nil when nothing is left.
    static func next(in events: [CalendarEventInfo], now: Date, calendar: Calendar) -> CalendarEventInfo? {
        let startOfToday = calendar.startOfDay(for: now)
        guard let endOfToday = calendar.date(byAdding: .day, value: 1, to: startOfToday) else { return nil }
        return events
            .filter { event in
                !event.isAllDay && event.start < endOfToday && max(event.end, event.start) > now
            }
            .min { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    /// "Now" once it has started, otherwise "in 12 min", "in 1 h 5 min", "in 2 h".
    static func countdown(until start: Date, now: Date) -> String {
        guard start > now else { return "Now" }
        let minutes = max(1, Int((start.timeIntervalSince(now) / 60).rounded(.up)))
        guard minutes >= 60 else { return "in \(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "in \(hours) h" : "in \(hours) h \(rest) min"
    }
}

/// The Home card for the next event today.
enum CalendarWidget {
    static let id = "home.calendar"

    @MainActor
    static func make(model: CalendarModel, center: IslandCenter) -> IslandWidget {
        IslandWidget(id: id, title: "Next event", symbol: "calendar", order: 10, size: .wide, tabID: IslandTabID.calendar) {
            CalendarWidgetView(model: model, center: center)
        }
    }
}

private struct CalendarWidgetView: View {
    let model: CalendarModel
    let center: IslandCenter

    var body: some View {
        Group {
            switch model.access {
            case .granted:
                // Re-read each minute: the countdown moves and events end.
                TimelineView(.everyMinute) { context in
                    if let event = CalendarWidgetLogic.next(in: model.events, now: context.date, calendar: .current) {
                        EventCard(event: event, now: context.date, center: center)
                    } else {
                        WidgetQuietState(symbol: "checkmark.circle", title: "Nothing left today", detail: "Your calendar is clear", axis: .horizontal)
                    }
                }
            case .denied:
                WidgetQuietState(symbol: "calendar.badge.exclamationmark", title: "Calendar is off", detail: "Allow access to see events", axis: .horizontal)
            case .unknown:
                WidgetQuietState(symbol: "calendar", title: "Calendar", detail: "Waiting for access", axis: .horizontal)
            }
        }
        .opensTab(IslandTabID.calendar, in: center)
    }
}

private struct EventCard: View {
    let event: CalendarEventInfo
    let now: Date
    let center: IslandCenter

    private var calendarColor: Color {
        Color(red: event.color.red, green: event.color.green, blue: event.color.blue)
    }

    /// The calendar's colour, lifted so it reads on the dark card.
    private var tint: Color {
        NowPlayingTint.vivid(.init(red: event.color.red, green: event.color.green, blue: event.color.blue)).color
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Capsule().fill(calendarColor).frame(width: 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(CalendarWidgetLogic.countdown(until: event.start, now: now))
                    .font(IslandStyle.title)
                    .foregroundStyle(tint)
                Text(event.title)
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    Text(timeRange)
                        .font(IslandStyle.caption)
                        .foregroundStyle(IslandStyle.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let link = event.joinLink {
                        WidgetCapsuleButton(title: "Join", tint: IslandStyle.blue) {
                            NSWorkspace.shared.open(link.url)
                            center.close()
                        }
                        .accessibilityLabel("Join \(link.provider.rawValue) call")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var timeRange: String {
        let style = Date.FormatStyle.dateTime.hour().minute()
        let start = event.start.formatted(style)
        guard event.end > event.start else { return start }
        return "\(start) – \(event.end.formatted(style))"
    }
}
