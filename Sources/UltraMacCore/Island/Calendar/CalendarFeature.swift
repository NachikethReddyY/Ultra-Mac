import AppKit
import EventKit
import Observation
import OSLog
import SwiftUI

/// Calendar for the island: a week and day view in the open island, and a
/// countdown beside the notch before the next event starts.
@MainActor
final class CalendarFeature: IslandFeature {
    private var model: CalendarModel?

    func isEnabled(in settings: IslandSettings) -> Bool { settings.showsCalendar }

    func start(center: IslandCenter) {
        guard model == nil else { return }
        let model = CalendarModel(center: center)
        self.model = model
        model.start()
    }

    func stop() {
        model?.stop()
        model = nil
    }
}

/// Reads events with EventKit and keeps the tab and the live activity up to date.
@MainActor
@Observable
final class CalendarModel {
    enum Access: Equatable { case unknown, granted, denied }

    static let activityID = "calendar.next"

    private(set) var access: Access = .unknown
    private(set) var events: [CalendarEventInfo] = []
    private(set) var days: [Date] = []
    var selectedDay: Date

    @ObservationIgnored private let center: IslandCenter
    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var calendar = Calendar.current
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var changeTimer: Timer?
    @ObservationIgnored private var postedKey: String?
    @ObservationIgnored private var requested = false
    private static let log = Logger(subsystem: "com.funmac.app", category: "Island")

    init(center: IslandCenter) {
        self.center = center
        self.selectedDay = Calendar.current.startOfDay(for: Date())
    }

    func start() {
        center.register(IslandTab(id: IslandTabID.calendar, title: "Calendar", symbol: "calendar", order: 2, tint: IslandStyle.red) { [self] in
            CalendarTabView(model: self, onJoin: { [weak self] url in self?.join(url) })
        })
        center.register(widget: CalendarWidget.make(model: self, center: center))
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        })
        observers.append(nc.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dayChanged() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        })
        resolveAccess()
    }

    func stop() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers = []
        changeTimer?.invalidate()
        changeTimer = nil
        center.end(Self.activityID)
        center.unregister(tab: IslandTabID.calendar)
        center.unregister(widget: CalendarWidget.id)
        postedKey = nil
    }

    // MARK: Access

    /// Asks for calendar access the first time only; later starts just read the answer.
    private func resolveAccess() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            access = .granted
            reload()
        case .notDetermined:
            guard !requested else { return }
            requested = true
            Task { [weak self] in
                guard let self else { return }
                let granted: Bool
                do { granted = try await store.requestFullAccessToEvents() } catch {
                    Self.log.error("Calendar access request failed: \(error.localizedDescription, privacy: .public)")
                    granted = false
                }
                access = granted ? .granted : .denied
                if granted { reload() }
            }
        default:
            Self.log.notice("Calendar access is not granted; the tab will explain how to allow it")
            access = .denied
        }
    }

    func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: Events

    private func dayChanged() {
        calendar = .current
        selectedDay = calendar.startOfDay(for: Date())
        reload()
    }

    func reload() {
        guard access == .granted else { return }
        let today = calendar.startOfDay(for: Date())
        days = CalendarWeek.days(containing: today, calendar: calendar)
        if !days.contains(selectedDay) { selectedDay = today }
        guard let first = days.first, let end = calendar.date(byAdding: .day, value: 8, to: first) else { return }
        let predicate = store.predicateForEvents(withStart: first, end: end, calendars: nil)
        events = store.events(matching: predicate).map(Self.info(from:))
        refreshActivity()
    }

    private static func info(from event: EKEvent) -> CalendarEventInfo {
        let rgb: CalendarRGB
        if let color = event.calendar?.color?.usingColorSpace(.sRGB) {
            rgb = CalendarRGB(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
        } else {
            rgb = .fallback
        }
        let start = event.startDate ?? Date()
        let location = event.location?.trimmingCharacters(in: .whitespacesAndNewlines)
        return CalendarEventInfo(
            id: "\(event.eventIdentifier ?? event.title ?? "event")-\(Int(start.timeIntervalSince1970))",
            title: (event.title ?? "").isEmpty ? "Untitled" : event.title,
            start: start,
            end: event.endDate ?? start,
            isAllDay: event.isAllDay,
            color: rgb,
            location: (location?.isEmpty ?? true) ? nil : location,
            joinLink: MeetingLinkFinder.find(in: [event.url?.absoluteString, event.location, event.notes])
        )
    }

    func join(_ url: URL) {
        NSWorkspace.shared.open(url)
        center.close()
    }

    // MARK: Day selection and Calendar.app

    func select(day: Date) {
        selectedDay = calendar.startOfDay(for: day)
    }

    func jumpToToday() {
        select(day: Date())
    }

    /// Opens Calendar.app and closes the island.
    func openCalendarApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            NSWorkspace.shared.open(url)
        }
        center.close()
    }

    // MARK: Live activity

    /// Posts, updates or ends the countdown, then sleeps until the next change.
    private func refreshActivity() {
        changeTimer?.invalidate()
        changeTimer = nil
        let now = Date()
        let phase = CalendarActivityPlanner.phase(events: events, now: now)
        switch phase {
        case .none:
            if postedKey != nil { center.end(Self.activityID) }
            postedKey = nil
        case .upcoming(let event):
            let key = "up-\(event.id)"
            if postedKey != key {
                center.post(activity(for: event, expiresAt: event.start, now: false))
                postedKey = key
            }
        case .now(let event):
            let key = "now-\(event.id)"
            if postedKey != key {
                let expires = event.start.addingTimeInterval(CalendarActivityPlanner.nowDuration)
                center.post(activity(for: event, expiresAt: expires, now: true))
                postedKey = key
            }
        }
        if let next = CalendarActivityPlanner.nextChange(events: events, now: now) {
            changeTimer = Timer.scheduledTimer(withTimeInterval: max(0.2, next.timeIntervalSince(now) + 0.05), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshActivity() }
            }
        }
    }

    private func activity(for event: CalendarEventInfo, expiresAt: Date, now isNow: Bool) -> IslandActivity {
        let color = Color(red: event.color.red, green: event.color.green, blue: event.color.blue)
        let title = CalendarActivityPlanner.shortTitle(event.title)
        let start = event.start
        return IslandActivity(
            id: Self.activityID,
            kind: .timer,
            leading: HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title)
            },
            trailing: Group {
                if isNow {
                    Text("Now")
                } else {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(CalendarActivityPlanner.countdown(until: start, now: context.date))
                            .monospacedDigit()
                    }
                }
            },
            wide: true,
            expiresAt: expiresAt,
            tabID: IslandTabID.calendar
        )
    }
}
