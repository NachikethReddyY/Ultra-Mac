import AppKit
import Observation
import SwiftUI

/// Shared state for the menu bar menu, the main window and the Settings
/// window. Every feature change goes through `HubModel`, which owns install,
/// enable, run and shortcut state.
@MainActor
@Observable
public final class LauncherModel {
    private static let menuBarKey = "funmac.showsInMenuBar"

    /// Sidebar selection of the main window.
    public var sidebarSelection: SidebarItem?
    /// Search text on the All Features page.
    public var featuresQuery = ""
    /// The page showing inside the Dictation feature.
    public var dictationSection = DictationSection.overview

    /// Whether the icon is in the menu bar. The app can be opened from Finder
    /// when it is not.
    public var showsInMenuBar: Bool {
        didSet {
            guard showsInMenuBar != oldValue else { return }
            defaults.set(showsInMenuBar, forKey: Self.menuBarKey)
            onMenuBarVisibilityChange(showsInMenuBar)
        }
    }

    public let hub: HubModel
    /// Backs the "Open at login" setting.
    public let launchAtLogin: LaunchAtLoginModel
    /// Hyper Key's view model, if the build has it.
    public let hyperKey: HyperKeyModel?
    /// The dictation module, if the build has it. It has its own pages.
    public let dictation: DictationModule?

    /// Opens the main window, at a page when one is given. Set by the app.
    @ObservationIgnored public var showWindow: @MainActor (SidebarItem?) -> Void = { _ in }
    /// Opens the Settings window at a pane. Set by the app.
    @ObservationIgnored public var showSettings: @MainActor (SettingsPane) -> Void = { _ in }
    @ObservationIgnored public var onMenuBarVisibilityChange: @MainActor (Bool) -> Void = { _ in }

    private let pokeModule: PokeModule?
    private let onQuit: @MainActor () -> Void
    private let defaults: UserDefaults

    public init(
        hub: HubModel,
        pokeModule: PokeModule? = nil,
        launchAtLogin: LaunchAtLoginModel,
        hyperKey: HyperKeyModel? = nil,
        dictation: DictationModule? = nil,
        defaults: UserDefaults = .standard,
        onQuit: @escaping @MainActor () -> Void = { NSApp.terminate(nil) }
    ) {
        self.hub = hub
        self.pokeModule = pokeModule
        self.launchAtLogin = launchAtLogin
        self.hyperKey = hyperKey
        self.dictation = dictation
        self.defaults = defaults
        self.showsInMenuBar = defaults.object(forKey: Self.menuBarKey) as? Bool ?? true
        self.onQuit = onQuit
    }

    /// The shared Poke module, only while Poke is installed and enabled.
    var poke: PokeModule? {
        guard let pokeModule, isEnabled(pokeModule.id) else { return nil }
        return pokeModule
    }

    func row(_ id: String) -> HubModel.InstalledRow? {
        hub.installedRows.first { $0.id == id }
    }

    func isEnabled(_ id: String) -> Bool {
        row(id)?.isEnabled ?? false
    }

    /// The page to show, whatever was last selected.
    var currentPage: SidebarItem {
        SidebarItem.resolved(sidebarSelection, installedIDs: hub.installedRows.map(\.id))
    }

    /// Opens the main window at one of Dictation's pages.
    func openDictation(_ section: DictationSection) {
        dictationSection = section
        showWindow(.module(DictationModule.moduleID))
    }

    /// The title of the page the main window is showing.
    public var pageTitle: String {
        switch currentPage {
        case .features: "All Features"
        case .module(let id): row(id)?.name ?? "Ultra Mac"
        case .cleaner(let page): page.title
        }
    }

    func quit() { onQuit() }

    func isEnabledBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { self.isEnabled(id) },
            set: { self.hub.setEnabled(id, $0) }
        )
    }

    func settingsView(for id: String) -> AnyView? {
        hub.settingsView(moduleID: id)
    }
}

/// The pages inside the Dictation feature.
public enum DictationSection: String, CaseIterable, Hashable, Sendable {
    case overview
    case history
    case dictionary
    case styles
    case cleanup
    case settings

    var title: String {
        switch self {
        case .overview: "Overview"
        case .history: "History"
        case .dictionary: "Dictionary"
        case .styles: "Styles"
        case .cleanup: "Cleanup"
        case .settings: "Settings"
        }
    }
}

/// Sidebar selection in the main window.
public enum SidebarItem: Hashable {
    /// The catalog of features, with Install and Open.
    case features
    /// One installed feature's page.
    case module(String)
    /// One page of the Cleaner, which has its own sidebar section.
    case cleaner(CleanerPage)

    /// The item to show for `selection`. A missing selection, or a feature
    /// that is no longer installed, falls back to All Features. The Cleaner
    /// opens on Checkup, and its pages need the Cleaner installed.
    public static func resolved(_ selection: SidebarItem?, installedIDs: [String]) -> SidebarItem {
        guard let selection else { return .features }
        switch selection {
        case .features:
            return .features
        case .module(let id):
            guard installedIDs.contains(id) else { return .features }
            return id == cleanerID ? .cleaner(.checkup) : selection
        case .cleaner:
            return installedIDs.contains(cleanerID) ? selection : .features
        }
    }

    /// Same as `CleanerModule.moduleID`. Repeated here because that constant is main-actor isolated.
    private static let cleanerID = "cleaner"
}
