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

    /// The kinds the user may put in their own order. HUDs and live
    /// activities always come first, followed by time-limited notices.
    public static let orderable: [IslandActivityKind] = [.media, .timer, .progress]

    /// A stable name for settings.
    public var key: String {
        switch self {
        case .hud: "hud"
        case .live: "live"
        case .media: "media"
        case .timer: "timer"
        case .progress: "progress"
        case .notice: "notice"
        }
    }

    public init?(key: String) {
        guard let kind = Self.allCases.first(where: { $0.key == key }) else { return nil }
        self = kind
    }

    public var title: String {
        switch self {
        case .hud: "Volume and brightness"
        case .live: "Calls and dictation"
        case .media: "Music and video"
        case .timer: "Timers and events"
        case .progress: "Progress"
        case .notice: "Notices"
        }
    }

    public var symbol: String {
        switch self {
        case .hud: "speaker.wave.2.fill"
        case .live: "mic.fill"
        case .media: "play.fill"
        case .timer: "timer"
        case .progress: "circle.dashed"
        case .notice: "bell.fill"
        }
    }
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
    /// A row under the notch, such as a level bar. Set with `detail(_:)`.
    public var detail: AnyView?
    /// When set, the activity disappears on its own at this time.
    public var expiresAt: Date?
    /// The tab that opens when the activity is clicked.
    public var tabID: String?
    /// A notice with no page of its own must not reopen a stale player.
    var destination: String? { tabID ?? (kind == .notice ? IslandTabID.home : nil) }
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

    /// The same activity with a row under the notch; the island grows taller to show it.
    public func detail(_ view: some View) -> IslandActivity {
        var copy = self
        copy.detail = AnyView(view)
        return copy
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
    /// The colour of its icon in the Apps grid.
    public var tint: Color
    public var content: () -> AnyView

    public init(id: String, title: String, symbol: String, order: Int, needsKeyboard: Bool = false, tint: Color = IslandStyle.blue, @ViewBuilder content: @escaping () -> some View) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.order = order
        self.needsKeyboard = needsKeyboard
        self.tint = tint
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
    /// Every page, as a grid of app icons.
    public static let apps = "island.apps"
    /// The island's look and behaviour, edited in the island.
    public static let customise = "island.customise"
}

/// Orders the activities the closed island could show. Pure, for tests.
public enum IslandArbiter {
    /// Live activities, most important first: by kind, then newest.
    @MainActor
    ///
    /// `order` is the user's order for the orderable kinds. `promoted` is an
    /// activity the user swiped into the wings; it yields to HUDs, live activities and temporary notices.
    public static func rank(
        _ activities: some Collection<IslandActivity>, now: Date,
        order: [IslandActivityKind] = IslandActivityKind.orderable, promoted: String? = nil
    ) -> [IslandActivity] {
        func weight(_ activity: IslandActivity) -> Int {
            switch activity.kind {
            case .hud: return 0
            case .live: return 1
            case .notice: return activity.expiresAt == nil ? 100 : 2
            default:
                if activity.id == promoted { return 3 }
                return 4 + (order.firstIndex(of: activity.kind) ?? (10 + activity.kind.rawValue))
            }
        }
        return activities
            .filter { ($0.expiresAt ?? .distantFuture) > now }
            .sorted { lhs, rhs in
                let left = weight(lhs), right = weight(rhs)
                if left != right { return left < right }
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                return lhs.id < rhs.id
            }
    }

    /// The activity in the wings.
    @MainActor
    public static func choose(
        from activities: some Collection<IslandActivity>, now: Date,
        order: [IslandActivityKind] = IslandActivityKind.orderable, promoted: String? = nil
    ) -> IslandActivity? {
        rank(activities, now: now, order: order, promoted: promoted).first
    }

    /// The runner-up, shown as a small circle beside the island. Short
    /// notices never take it; they wait their turn in the wings.
    @MainActor
    public static func companion(
        from activities: some Collection<IslandActivity>, now: Date,
        order: [IslandActivityKind] = IslandActivityKind.orderable, promoted: String? = nil
    ) -> IslandActivity? {
        let ranked = rank(activities, now: now, order: order, promoted: promoted)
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
        if promotedID == id { promotedID = nil }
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
        IslandArbiter.choose(from: activities.values, now: clock(), order: order, promoted: promotedID)
    }

    /// A second activity running at the same time, shown as a circle beside the island.
    public var companion: IslandActivity? {
        IslandArbiter.companion(from: activities.values, now: clock(), order: order, promoted: promotedID)
    }

    /// Activities pushed aside while a HUD is up: the ones that would fill
    /// the wings and the companion circle, most important first. They stack
    /// as circles on the side instead of disappearing for the HUD's moment.
    public var hudStack: [IslandActivity] {
        guard current?.kind == .hud else { return [] }
        return Array(
            IslandArbiter.rank(activities.values, now: clock(), order: order, promoted: promotedID)
                .filter { $0.kind != .hud && $0.kind != .notice }
                .prefix(2)
        )
    }

    /// Circles stacked left of a peeking island: the runner-up normally, or
    /// both displaced activities while a HUD is showing.
    public var sideStack: [IslandActivity] {
        if current?.kind == .hud { return hudStack }
        return companion.map { [$0] } ?? []
    }

    /// The user's order for the orderable kinds; the island module keeps it
    /// in step with settings.
    public var order: [IslandActivityKind] = IslandActivityKind.orderable
    /// An activity the user swiped from the companion circle into the wings.
    public private(set) var promotedID: String?

    /// Puts an activity in the wings ahead of the user's order until it ends.
    public func promote(_ id: String) {
        promotedID = id
    }

    /// Opens Ultra Mac's own window on its features. Installed by the app.
    @ObservationIgnored public var showFeatures: (@MainActor () -> Void)?

    /// Removes expired activities and wakes again at the next expiry.
    private func scheduleExpiry() {
        expiryTimer?.invalidate()
        expiryTimer = nil
        let now = clock()
        let expired = activities.values.filter { ($0.expiresAt ?? .distantFuture) <= now }.map(\.id)
        for id in expired { activities[id] = nil }
        if let promotedID, expired.contains(promotedID) { self.promotedID = nil }
        guard let next = activities.values.compactMap(\.expiresAt).min() else { return }
        expiryTimer = Timer.scheduledTimer(withTimeInterval: max(0.05, next.timeIntervalSince(now)), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleExpiry() }
        }
    }
}
