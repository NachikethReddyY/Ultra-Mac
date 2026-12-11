import Foundation

/// Stub. Replaced by the real feature.
@MainActor
final class TimersFeature: IslandFeature {
    func isEnabled(in settings: IslandSettings) -> Bool { settings.showsTimers }
    func start(center: IslandCenter) {}
    func stop() {}
}
