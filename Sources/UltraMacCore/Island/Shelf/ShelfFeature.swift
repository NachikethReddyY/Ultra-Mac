import Foundation

/// Stub. Replaced by the real feature.
@MainActor
final class ShelfFeature: IslandFeature {
    func isEnabled(in settings: IslandSettings) -> Bool { settings.showsShelf }
    func start(center: IslandCenter) {}
    func stop() {}
}
