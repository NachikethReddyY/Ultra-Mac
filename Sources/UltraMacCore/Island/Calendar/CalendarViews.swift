import AppKit
import SwiftUI

/// The calendar page. Today / Tomorrow chips left of the camera, "open Calendar"
/// and "back to today" right of it. Below: the chosen day as one large figure
/// over a week strip on the left, that day's events on the right.
struct CalendarTabView: View {
    let model: CalendarModel
    let onJoin: (URL) -> Void

    var body: some View {
        IslandPage {
            if model.access == .granted {
                DayChips(model: model)
            } else {
                Text("Calendar").font(IslandStyle.title)
            }
        } trailing: {
            if model.access == .granted {
                HStack(spacing: 8) {
                    IslandCircleButton("arrow.uturn.backward", label: "Back to today", size: 28) {
                        withAnimation(.snappy(duration: 0.3)) { model.jumpToToday() }
                    }
                    .opacity(Calendar.current.isDateInToday(model.selectedDay) ? 0.4 : 1)
                    IslandCircleButton("calendar", label: "Open Calendar", size: 28) {
                        model.openCalendarApp()
                    }
                }
            }
        } content: {
            switch model.access {
            case .granted:
                HStack(alignment: .top, spacing: 22) {
                    DayFigure(model: model)
                        .frame(width: 200)
                    DayEvents(model: model, onJoin: onJoin)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 6)
            case .denied:
                VStack(spacing: 8) {
                    IslandEmptyState(symbol: "calendar.badge.exclamationmark", title: "Calendar access is off", detail: "Allow it to see your events here.")
                    IslandCapsuleButton("Open Privacy Settings", tint: IslandStyle.blue, width: 210) {
                        model.openPrivacySettings()
                    }
                }
            case .unknown:
                IslandEmptyState(symbol: "calendar", title: "Waiting for calendar access…")
            }
        }
    }
}

// MARK: - Header

/// Today and Tomorrow; when another day is picked, its weekday takes Tomorrow's place.
private struct DayChips: View {
    let model: CalendarModel

    private enum Chip: Hashable { case today, tomorrow, other }

    private var calendar: Calendar { .current }

    private var current: Chip {
        if calendar.isDateInToday(model.selectedDay) { return .today }
        if calendar.isDateInTomorrow(model.selectedDay) { return .tomorrow }
        return .other
    }

    private var items: [Chip] {
        if current == .other { return [.today, .other] }
        let tomorrowShown = model.days.contains { calendar.isDateInTomorrow($0) }
        return tomorrowShown ? [.today, .tomorrow] : [.today]
    }

    var body: some View {
        IslandChips(
            items,
            selection: Binding(
                get: { current },
                set: { chip in
                    switch chip {
                    case .today: model.jumpToToday()
                    case .tomorrow:
                        if let day = model.days.first(where: { calendar.isDateInTomorrow($0) }) { model.select(day: day) }
                    case .other: break
                    }
                }
            ),
            title: { chip in
                switch chip {
                case .today: "Today"
                case .tomorrow: "Tomorrow"
                case .other: model.selectedDay.formatted(.dateTime.weekday(.wide))
                }
            },
            tint: { _ in IslandStyle.blue }
        )
    }
}

// MARK: - Left column

/// The selected day as one large number, with the week as seven small circles.
private struct DayFigure: View {
    let model: CalendarModel

    var body: some View {
        let day = model.selectedDay
        VStack(alignment: .leading, spacing: 0) {
            Text("\(day.formatted(.dateTime.weekday(.wide))) · \(day.formatted(.dateTime.month(.wide)))")
                .font(IslandStyle.caption)
                .foregroundStyle(IslandStyle.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(day.formatted(.dateTime.day()))
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.snappy, value: day)
                .lineLimit(1)
            Spacer(minLength: 6)
            WeekStrip(model: model)
        }
    }
}

private struct WeekStrip: View {
    let model: CalendarModel

    var body: some View {
        let calendar = Calendar.current
        HStack(spacing: 4) {
            ForEach(model.days, id: \.self) { day in
                DayCell(
                    day: day,
                    selected: calendar.isDate(day, inSameDayAs: model.selectedDay),
                    today: calendar.isDateInToday(day),
                    hasEvents: !CalendarWeek.events(on: day, from: model.events, calendar: calendar).isEmpty
                ) {
                    withAnimation(.snappy(duration: 0.3)) { model.select(day: day) }
                }
            }
        }
    }
}

private struct DayCell: View {
    let day: Date
    let selected: Bool
    let today: Bool
    let hasEvents: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(day.formatted(.dateTime.weekday(.narrow)))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(IslandStyle.secondary)
                Text(day.formatted(.dateTime.day()))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(selected ? Color.white : Color.white.opacity(0.85))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(selected ? IslandStyle.blue : Color.clear))
                    .overlay(
                        Circle().strokeBorder(today ? (selected ? Color.white.opacity(0.9) : IslandStyle.blue) : Color.clear, lineWidth: 1.5)
                    )
                Circle()
                    .fill(Color.white.opacity(hasEvents ? 0.5 : 0))
                    .frame(width: 3, height: 3)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month()))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Right column

private struct DayEvents: View {
    let model: CalendarModel
    let onJoin: (URL) -> Void

    var body: some View {
        let calendar = Calendar.current
        let events = CalendarWeek.events(on: model.selectedDay, from: model.events, calendar: calendar)
        let isToday = calendar.isDateInToday(model.selectedDay)
        if events.isEmpty {
            IslandEmptyState(symbol: "calendar", title: "Nothing scheduled")
        } else {
            TimelineView(.periodic(from: .now, by: 15)) { context in
                let now = context.date
                let nextID = isToday ? CalendarActivityPlanner.nextEvent(in: events, after: now)?.id : nil
                let rows = VStack(spacing: 4) {
                    ForEach(events) { event in
                        EventRow(
                            event: event,
                            now: now,
                            isToday: isToday,
                            isNext: event.id == nextID,
                            onJoin: onJoin
                        )
                    }
                }
                // Scroll only when the rows do not fit.
                ViewThatFits(in: .vertical) {
                    rows.frame(maxHeight: .infinity, alignment: .top)
                    ScrollView { rows }.scrollIndicators(.hidden)
                }
            }
        }
    }
}

private struct EventRow: View {
    let event: CalendarEventInfo
    let now: Date
    let isToday: Bool
    let isNext: Bool
    let onJoin: (URL) -> Void

    private var color: Color { Color(red: event.color.red, green: event.color.green, blue: event.color.blue) }
    private var isLive: Bool { isToday && !event.isAllDay && event.start <= now && now < event.end }
    private var isOver: Bool { isToday && !event.isAllDay && event.end <= now }

    private var detail: String {
        var parts: [String] = []
        if event.isAllDay {
            parts.append("All day")
        } else {
            let start = event.start.formatted(date: .omitted, time: .shortened)
            let end = event.end.formatted(date: .omitted, time: .shortened)
            parts.append(event.end > event.start ? "\(start) – \(end)" : start)
        }
        if let location = event.location { parts.append(location) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            Capsule().fill(color).frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(IslandStyle.body).lineLimit(1)
                Text(detail)
                    .font(IslandStyle.caption)
                    .foregroundStyle(IslandStyle.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if isNext {
                tag(CalendarPageText.relative(until: event.start, now: now), tint: IslandStyle.blue)
            } else if isLive {
                tag("Now", tint: IslandStyle.green)
            }
            if let link = event.joinLink, !isOver {
                Button { onJoin(link.url) } label: {
                    Text("Join")
                        .font(IslandStyle.title)
                        .foregroundStyle(IslandStyle.green)
                        .padding(.horizontal, 14)
                        .frame(height: 26)
                        .background(Capsule().fill(IslandStyle.green.opacity(0.26)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Join \(link.provider.rawValue)")
                .accessibilityLabel("Join \(link.provider.rawValue) meeting, \(event.title)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isNext ? IslandStyle.fill : Color.clear))
        .opacity(isOver ? 0.5 : 1)
        .accessibilityElement(children: .combine)
    }

    private func tag(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(IslandStyle.caption.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(Capsule().fill(tint.opacity(0.26)))
            .lineLimit(1)
            .fixedSize()
    }
}
