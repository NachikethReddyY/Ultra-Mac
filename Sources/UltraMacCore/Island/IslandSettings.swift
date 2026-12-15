import Foundation
import Observation

/// What the user has chosen for the island. Stored as JSON in UserDefaults.
public struct IslandSettings: Codable, Equatable, Sendable {
    // Ways to open it.
    public var openOnHover = true
    /// Seconds the pointer must rest on the notch before it opens.
    public var hoverDelay: Double = 0.15
    public var openOnClick = true
    public var hapticOnOpen = true
    /// Two-finger swipe down on the notch opens it, swipe up closes it.
    public var openOnSwipe = true
    /// Dragging a file to the notch opens the shelf.
    public var openOnDrag = true

    /// Black at the camera, fading into glass. Off draws solid black.
    public var dynamicGlass = true
    /// Leaves the island out of screenshots and screen recordings.
    public var hiddenFromCapture = true
    /// The colour the glass fades into at the bottom.
    public var glassTint: IslandTint = .graphite
    /// Pages in the navigation pill, in pill order. Nil until the user picks.
    public var pinnedTabs: [String]?
    /// Which kind of live activity wins the wings, by `IslandActivityKind.key`.
    public var wingsOrder: [String] = IslandActivityKind.orderable.map(\.key)

    /// `wingsOrder` as kinds, with any missing orderable kind added at the end.
    public var activityOrder: [IslandActivityKind] {
        var kinds = wingsOrder.compactMap(IslandActivityKind.init(key:)).filter { IslandActivityKind.orderable.contains($0) }
        for kind in IslandActivityKind.orderable where !kinds.contains(kind) { kinds.append(kind) }
        return kinds
    }

    // Features.
    public var showsNowPlaying = true
    public var replacesSystemHUD = true
    public var showsShelf = true
    public var showsCalendar = true
    public var showsTimers = true
    public var showsBattery = true

    public init() {}

    // Decode missing keys as defaults, so new settings never wipe old ones.
    public init(from decoder: Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) {
            if let decoded = try? container.decode(T.self, forKey: key) { value = decoded }
        }
        read(.openOnHover, &openOnHover)
        read(.hoverDelay, &hoverDelay)
        read(.openOnClick, &openOnClick)
        read(.hapticOnOpen, &hapticOnOpen)
        read(.openOnSwipe, &openOnSwipe)
        read(.openOnDrag, &openOnDrag)
        read(.dynamicGlass, &dynamicGlass)
        read(.hiddenFromCapture, &hiddenFromCapture)
        read(.glassTint, &glassTint)
        read(.pinnedTabs, &pinnedTabs)
        read(.wingsOrder, &wingsOrder)
        read(.showsNowPlaying, &showsNowPlaying)
        read(.replacesSystemHUD, &replacesSystemHUD)
        read(.showsShelf, &showsShelf)
        read(.showsCalendar, &showsCalendar)
        read(.showsTimers, &showsTimers)
        read(.showsBattery, &showsBattery)
    }
}

/// Colours the glass can fade into.
public enum IslandTint: String, Codable, CaseIterable, Sendable, Identifiable {
    case graphite, midnight, forest, ember, rose

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
    /// The colour at the bottom of the open island, over the frosted glass.
    public var red: Double { components.0 }
    public var green: Double { components.1 }
    public var blue: Double { components.2 }

    private var components: (Double, Double, Double) {
        switch self {
        case .graphite: (0, 0, 0)
        case .midnight: (0.05, 0.09, 0.32)
        case .forest: (0.03, 0.22, 0.14)
        case .ember: (0.34, 0.13, 0.02)
        case .rose: (0.36, 0.05, 0.18)
        }
    }
}

@MainActor
@Observable
public final class IslandSettingsStore {
    public static let key = "funmac.island.settings"

    public var value: IslandSettings {
        didSet {
            guard value != oldValue else { return }
            if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Self.key) }
            onChange?(oldValue, value)
        }
    }

    @ObservationIgnored var onChange: ((IslandSettings, IslandSettings) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key), let decoded = try? JSONDecoder().decode(IslandSettings.self, from: data) {
            value = decoded
        } else {
            value = IslandSettings()
        }
    }
}

/// One part of the island (Now Playing, HUDs, shelf, calendar, timers).
/// The module starts and stops each feature as its setting is turned on and off.
@MainActor
public protocol IslandFeature: AnyObject {
    /// Whether the user has this feature turned on.
    func isEnabled(in settings: IslandSettings) -> Bool
    func start(center: IslandCenter)
    func stop()
}
