import Foundation

/// Every built-in island feature, in start order. Each lives in its own folder
/// under `Island/` and only talks to the island through `IslandCenter`.
@MainActor
enum IslandFeatures {
    static func make() -> [any IslandFeature] {
        [
            NowPlayingFeature(),
            SystemHUDFeature(),
            ShelfFeature(),
            CalendarFeature(),
            TimersFeature(),
            BatteryFeature(),
        ]
    }
}
