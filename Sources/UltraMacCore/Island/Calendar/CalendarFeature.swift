import Foundation

/// Stub. Replaced by the real feature.
@MainActor
final class CalendarFeature: IslandFeature {
    func isEnabled(in settings: IslandSettings) -> Bool { settings.showsCalendar }
    func start(center: IslandCenter) {}
    func stop() {}
}
