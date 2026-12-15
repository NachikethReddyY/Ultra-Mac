import Foundation
import Observation
import SwiftUI

/// Open/closed state and the selected tab. The controller drives it from
/// pointer and keyboard input; the view draws it.
@MainActor
@Observable
final class IslandModel {
    static let openSpring = Animation.spring(response: 0.42, dampingFraction: 0.8)
    static let closeSpring = Animation.spring(response: 0.45, dampingFraction: 1.0)

    let center: IslandCenter
    let settings: IslandSettingsStore
    var geometry: IslandGeometry
    private(set) var isOpen = false
    /// The tab the island opens on: the last one used, Home at first.
    var selectedTab: String? {
        didSet { if let selectedTab { defaults.set(selectedTab, forKey: Self.lastTabKey) } }
    }
    static let lastTabKey = "funmac.island.lastTab"
    @ObservationIgnored private let defaults: UserDefaults
    /// True while a file is dragged over the open island.
    var isDropTargeted = false

    init(center: IslandCenter, settings: IslandSettingsStore, geometry: IslandGeometry, defaults: UserDefaults = .standard) {
        self.center = center
        self.settings = settings
        self.geometry = geometry
        self.defaults = defaults
        selectedTab = defaults.string(forKey: Self.lastTabKey) ?? IslandTabID.home
    }

    var presentation: IslandPresentation {
        if isOpen { return .expanded }
        if let current = center.current {
            // While a HUD is up, the activities it displaced stack as
            // circles on the side rather than disappearing.
            return .peek(wide: current.wide, side: center.sideStack.count, tall: current.detail != nil)
        }
        return .closed
    }

    var visibleTabs: [IslandTab] { center.tabs }

    var activeTab: IslandTab? {
        let tabs = visibleTabs
        return tabs.first { $0.id == selectedTab } ?? tabs.first
    }

    func open(tab: String?, feedback: () -> Void) {
        if let tab { selectedTab = tab }
        guard !isOpen else { return }
        withAnimation(Self.openSpring) { isOpen = true }
        if settings.value.hapticOnOpen { feedback() }
    }

    func close() {
        guard isOpen else { return }
        withAnimation(Self.closeSpring) { isOpen = false }
    }

    func select(_ tab: String) {
        withAnimation(.snappy(duration: 0.25)) { selectedTab = tab }
    }

    /// Solid black is cheaper to draw; used when the user turns glass off or
    /// the Mac is saving power.
    var usesGlass: Bool {
        settings.value.dynamicGlass && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }
}
