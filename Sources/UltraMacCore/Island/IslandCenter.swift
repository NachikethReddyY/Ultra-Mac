import Foundation
import Observation
import SwiftUI

/// What kind of thing a live activity is. Order is priority: earlier wins.
public enum IslandActivityKind: Int, Comparable, CaseIterable, Sendable {
    /// Volume, brightness and keyboard-light changes.
    case hud
    /// Something that needs the user now: a call, dictation recording.
    case live
    /// Music or video playing. Ahead of timers: what you are watching keeps
    /// the wings, and a running timer moves to the companion circle.
    case media
    /// A running timer or an event about to start.
    case timer
    /// Work in progress: optimising, cleaning, downloading.
    case progress
    /// A short notice: a screenshot was taken, space was freed, battery low.
    case notice

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One thing shown next to the notch while the island is closed.
///
/// Post it with `IslandCenter.shared.post(_:)`; post again with the same `id`
/// to update it, and `end(_:)` it when it is over.
@MainActor
public struct IslandActivity: Identifiable {
    public let id: String
    public var kind: IslandActivityKind
    /// Left of the notch. Keep it to an icon or artwork.
    public var leading: AnyView
    /// Right of the notch. An icon, a short value or a level bar.
    public var trailing: AnyView
    /// Gives the wings more room for text.
    public var wide: Bool
    /// When set, the activity disappears on its own at this time.
    public var expiresAt: Date?
    /// The tab that opens when the activity is clicked.
    public var tabID: String?
    /// Set by the centre on every post, so the newest of equal kinds wins.
    public internal(set) var updatedAt: Date = .distantPast

    public init(
        id: String,
        kind: IslandActivityKind,
        leading: some View,
        trailing: some View,
        wide: Bool = false,
        expiresAt: Date? = nil,
        tabID: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.leading = AnyView(leading)
        self.trailing = AnyView(trailing)
        self.wide = wide
        self.expiresAt = expiresAt
        self.tabID = tabID
    }

    /// A convenience for activities that last a moment, such as a HUD.
    public static func transient(
        id: String,
        kind: IslandActivityKind,
        seconds: TimeInterval,
        tabID: String? = nil,
        wide: Bool = false,
        @ViewBuilder leading: () -> some View,
        @ViewBuilder trailing: () -> some View
    ) -> IslandActivity {
        IslandActivity(
            id: id, kind: kind, leading: leading(), trailing: trailing(), wide: wide,
            expiresAt: Date().addingTimeInterval(seconds), tabID: tabID
        )
    }
}

/// A page in the open island.
@MainActor
public struct IslandTab: Identifiable {
    public let id: String
    public var title: String
    public var symbol: String
    /// Lower comes first.
    public var order: Int
    /// The island lets the panel take keyboard focus only while a tab that
    /// needs typing is showing, so full-screen apps keep focus otherwise.
    public var needsKeyboard: Bool
    public var content: () -> AnyView

    public init(id: String, title: String, symbol: String, order: Int, needsKeyboard: Bool = false, @ViewBuilder content: @escaping () -> some View) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.order = order
        self.needsKeyboard = needsKeyboard
        self.content = { AnyView(content()) }
    }
}

/// A card on the island's Home page. Features register widgets the same way
/// they register tabs; the user picks which ones Home shows.
@MainActor
public struct IslandWidget: Identifiable {
    public enum Size: Sendable { case small, wide }

    public let id: String
    public var title: String
    public var symbol: String
    /// Lower comes first.
    public var order: Int
    public var size: Size
    /// Whether Home shows it before the user has chosen.
    public var shownByDefault: Bool
    /// The tab a click on the card's title opens, if any.
    public var tabID: String?
    public var content: () -> AnyView

    public init(
        id: String, title: String, symbol: String, order: Int, size: Size = .small,
        shownByDefault: Bool = true, tabID: String? = nil,
        @ViewBuilder content: @escaping () -> some View
    ) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.order = order
        self.size = size
        self.shownByDefault = shownByDefault
        self.tabID = tabID
        self.content = { AnyView(content()) }
    }
}

/// Well-known tab ids, so features can open each other's tabs.
public enum IslandTabID {
    public static let home = "home"
    public static let nowPlaying = "nowPlaying"
    public static let shelf = "shelf"
    public static let calendar = "calendar"
    public static let clipboard = "clipboard"
}

/// Orders the activities the closed island could show. Pure, for tests.
public enum IslandArbiter {
    /// Live activities, most important first: by kind, then newest.
    @MainActor
    public static func rank(_ activities: some Collection<IslandActivity>, now: Date) -> [IslandActivity] {
        activities
            .filter { ($0.expiresAt ?? .distantFuture) > now }
            .sorted { lhs, rhs in
                if lhs.kind != rhs.kind { return lhs.kind < rhs.kind }
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                return lhs.id < rhs.id
            }
    }

    /// The activity in the wings.
    @MainActor
    public static func choose(from activities: some Collection<IslandActivity>, now: Date) -> IslandActivity? {
        rank(activities, now: now).first
    }

    /// The runner-up, shown as a small circle beside the island. Short
    /// notices never take it; they wait their turn in the wings.
    @MainActor
    public static func companion(from activities: some Collection<IslandActivity>, now: Date) -> IslandActivity? {
        let ranked = rank(activities, now: now)
        guard ranked.count > 1 else { return nil }
        return ranked.dropFirst().first { $0.kind != .notice }
    }
}

/// The surface modules publish to. Any module can post live activities and
/// register tabs, whether or not the island is running; when it is off,
/// nothing is drawn.
@MainActor
@Observable
public final class IslandCenter {
    public static let shared = IslandCenter()

    public private(set) var activities: [String: IslandActivity] = [:]
    public private(set) var tabs: [IslandTab] = []
    public private(set) var widgets: [IslandWidget] = []
    /// True while the Dynamic Island feature is on. Providers can skip work when false.
    public internal(set) var isRunning = false
    /// Installed by the island controller.
    @ObservationIgnored var openHandler: ((String?) -> Void)?
    @ObservationIgnored var closeHandler: (() -> Void)?
    @ObservationIgnored private var expiryTimer: Timer?
    @ObservationIgnored private let clock: () -> Date

    public init(clock: @escaping () -> Date = Date.init) {
        self.clock = clock
    }

    public func post(_ activity: IslandActivity) {
        var activity = activity
        activity.updatedAt = clock()
        activities[activity.id] = activity
        scheduleExpiry()
    }

    public func end(_ id: String) {
        activities[id] = nil
        scheduleExpiry()
    }

    public func register(_ tab: IslandTab) {
        tabs.removeAll { $0.id == tab.id }
        tabs.append(tab)
        tabs.sort { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    public func unregister(tab id: String) {
        tabs.removeAll { $0.id == id }
    }

    public func register(widget: IslandWidget) {
        widgets.removeAll { $0.id == widget.id }
        widgets.append(widget)
        widgets.sort { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    public func unregister(widget id: String) {
        widgets.removeAll { $0.id == id }
    }

    /// Opens the island, on `tab` if given.
    public func open(tab: String? = nil) { openHandler?(tab) }
    public func close() { closeHandler?() }

    /// The activity to show now.
    public var current: IslandActivity? {
        IslandArbiter.choose(from: activities.values, now: clock())
    }

    /// A second activity running at the same time, shown as a circle beside the island.
    public var companion: IslandActivity? {
        IslandArbiter.companion(from: activities.values, now: clock())
    }

    /// Removes expired activities and wakes again at the next expiry.
    private func scheduleExpiry() {
        expiryTimer?.invalidate()
        expiryTimer = nil
        let now = clock()
        let expired = activities.values.filter { ($0.expiresAt ?? .distantFuture) <= now }.map(\.id)
        for id in expired { activities[id] = nil }
        guard let next = activities.values.compactMap(\.expiresAt).min() else { return }
        expiryTimer = Timer.scheduledTimer(withTimeInterval: max(0.05, next.timeIntervalSince(now)), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleExpiry() }
        }
    }
}
