import Foundation

/// A calendar colour as plain numbers, so events stay `Sendable` and testable.
struct CalendarRGB: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    static let fallback = CalendarRGB(red: 0.35, green: 0.6, blue: 1)
}

/// One calendar event, copied out of EventKit.
struct CalendarEventInfo: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var color: CalendarRGB
    var location: String?
    var joinLink: MeetingLink?
}

// MARK: - Meeting links

/// A video-call link found in an event.
struct MeetingLink: Equatable, Sendable {
    enum Provider: String, Sendable { case zoom = "Zoom", meet = "Meet", teams = "Teams" }
    var provider: Provider
    var url: URL
}

/// Finds Zoom, Google Meet and Microsoft Teams links in event text.
enum MeetingLinkFinder {
    /// The first call link in `candidates`, checked in order (url, location, notes).
    /// Within one text, the first link that belongs to a known provider wins.
    static func find(in candidates: [String?]) -> MeetingLink? {
        for text in candidates.compactMap({ $0 }) {
            for url in urls(in: text) {
                if let provider = provider(for: url) { return MeetingLink(provider: provider, url: url) }
            }
        }
        return nil
    }

    static func provider(for url: URL) -> MeetingLink.Provider? {
        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host?.lowercased() ?? ""
        func isHost(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        if scheme == "zoommtg" || scheme == "zoomus" { return .zoom }
        guard scheme == "https" || scheme == "http" else { return nil }
        let hasPath = url.path.count > 1
        if isHost("zoom.us") || isHost("zoomgov.com") { return hasPath ? .zoom : nil }
        if host == "meet.google.com" { return hasPath ? .meet : nil }
        if host == "teams.microsoft.com" || host == "teams.live.com" { return hasPath ? .teams : nil }
        return nil
    }

    private static let pattern = try? NSRegularExpression(pattern: #"(?:https?|zoommtg|zoomus)://[^\s<>"'\)\]]+"#, options: [.caseInsensitive])

    private static func urls(in text: String) -> [URL] {
        guard let pattern else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return pattern.matches(in: text, range: range).compactMap { match in
            guard let r = Range(match.range, in: text) else { return nil }
            var string = String(text[r])
            while let last = string.last, ".,;:!?".contains(last) { string.removeLast() }
            return URL(string: string)
        }
    }
}

// MARK: - Week and day

enum CalendarWeek {
    /// The seven days (each at the start of its day) of the week containing `date`.
    static func days(containing date: Date, calendar: Calendar) -> [Date] {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day)
        let offset = (weekday - calendar.firstWeekday + 7) % 7
        guard let first = calendar.date(byAdding: .day, value: -offset, to: day) else { return [day] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    /// Events that touch `day`, all-day ones first, then by start time.
    static func events(on day: Date, from events: [CalendarEventInfo], calendar: Calendar) -> [CalendarEventInfo] {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return [] }
        return events
            .filter { event in
                if event.end > event.start { return event.start < end && event.end > start }
                return event.start >= start && event.start < end
            }
            .sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                return lhs.id < rhs.id
            }
    }
}

// MARK: - The live activity

/// What the closed island shows for the calendar right now.
enum CalendarActivityPhase: Equatable, Sendable {
    case none
    /// An event starts within the lead time.
    case upcoming(CalendarEventInfo)
    /// An event started less than a minute ago.
    case now(CalendarEventInfo)

    var event: CalendarEventInfo? {
        switch self {
        case .none: nil
        case .upcoming(let e), .now(let e): e
        }
    }
}

enum CalendarActivityPlanner {
    /// How long before an event the countdown appears.
    static let leadTime: TimeInterval = 10 * 60
    /// How long "Now" stays up after an event starts.
    static let nowDuration: TimeInterval = 60

    /// The first non-all-day event that starts after `now`.
    static func nextEvent(in events: [CalendarEventInfo], after now: Date) -> CalendarEventInfo? {
        events
            .filter { !$0.isAllDay && $0.start > now }
            .min { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    static func phase(events: [CalendarEventInfo], now: Date) -> CalendarActivityPhase {
        let timed = events.filter { !$0.isAllDay }
        if let started = timed
            .filter({ $0.start <= now && now < $0.start.addingTimeInterval(nowDuration) })
            .max(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
            return .now(started)
        }
        if let next = nextEvent(in: timed, after: now), next.start.timeIntervalSince(now) <= leadTime {
            return .upcoming(next)
        }
        return .none
    }

    /// The next moment the phase can change, so the feature knows when to look again.
    static func nextChange(events: [CalendarEventInfo], now: Date) -> Date? {
        var candidates: [Date] = []
        for event in events where !event.isAllDay {
            let nowEnds = event.start.addingTimeInterval(nowDuration)
            if now < event.start {
                candidates.append(event.start)
                let appears = event.start.addingTimeInterval(-leadTime)
                if appears > now { candidates.append(appears) }
            } else if now < nowEnds {
                candidates.append(nowEnds)
            }
        }
        return candidates.min()
    }

    /// "in 4m" while at least a minute away, "in 45s" in the last minute, "Now" once it starts.
    static func countdown(until start: Date, now: Date) -> String {
        let remaining = start.timeIntervalSince(now)
        if remaining <= 0 { return "Now" }
        if remaining < 60 { return "in \(Int(remaining.rounded(.up)))s" }
        let minutes = Int((remaining / 60).rounded(.up))
        return "in \(minutes)m"
    }

    /// A title short enough for the wing beside the notch.
    static func shortTitle(_ title: String, limit: Int = 14) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Event" }
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

// MARK: - Page text

enum CalendarPageText {
    /// "in 12 min", "in 2 h 5 min", "in 3 h"; "now" once it has started.
    static func relative(until start: Date, now: Date) -> String {
        let remaining = start.timeIntervalSince(now)
        if remaining <= 0 { return "now" }
        let minutes = max(1, Int((remaining / 60).rounded(.up)))
        if minutes < 60 { return "in \(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "in \(hours) h" : "in \(hours) h \(rest) min"
    }
}
