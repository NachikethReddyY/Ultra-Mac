import Foundation

/// Stub. Replaced by the real feature.
@MainActor
final class SystemHUDFeature: IslandFeature {
    func isEnabled(in settings: IslandSettings) -> Bool { settings.replacesSystemHUD }
    func start(center: IslandCenter) {}
    func stop() {}
}
