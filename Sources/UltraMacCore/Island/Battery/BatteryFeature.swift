import Foundation

/// Stub. Replaced by the real feature.
@MainActor
final class BatteryFeature: IslandFeature {
    func isEnabled(in settings: IslandSettings) -> Bool { settings.showsBattery }
    func start(center: IslandCenter) {}
    func stop() {}
}
