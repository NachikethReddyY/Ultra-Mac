import Foundation

/// Stub. Replaced by the real feature.
@MainActor
final class NowPlayingFeature: IslandFeature {
    func isEnabled(in settings: IslandSettings) -> Bool { settings.showsNowPlaying }
    func start(center: IslandCenter) {}
    func stop() {}
}
