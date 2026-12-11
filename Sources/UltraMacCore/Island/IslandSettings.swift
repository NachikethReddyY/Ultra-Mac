import Foundation
import Observation

/// What the user has chosen for the island. Stored as JSON in UserDefaults.
public struct IslandSettings: Codable, Equatable, Sendable {
    // Ways to open it.
    public var openOnHover = true
    /// Seconds the pointer must rest on the notch before it opens.
    public var hoverDelay: Double = 0.15
    public var openOnClick = true
    /// Two-finger swipe down on the notch opens it, swipe up closes it.
    public var openOnSwipe = true
    /// Dragging a file to the notch opens the shelf.
    public var openOnDrag = true

    /// Black at the camera, fading into glass. Off draws solid black.
    public var dynamicGlass = true
    /// Leaves the island out of screenshots and screen recordings.
    public var hiddenFromCapture = true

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
        read(.openOnSwipe, &openOnSwipe)
        read(.openOnDrag, &openOnDrag)
        read(.dynamicGlass, &dynamicGlass)
        read(.hiddenFromCapture, &hiddenFromCapture)
        read(.showsNowPlaying, &showsNowPlaying)
        read(.replacesSystemHUD, &replacesSystemHUD)
        read(.showsShelf, &showsShelf)
        read(.showsCalendar, &showsCalendar)
        read(.showsTimers, &showsTimers)
        read(.showsBattery, &showsBattery)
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
