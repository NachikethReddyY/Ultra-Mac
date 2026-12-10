import AppKit
import SwiftUI
import UltraMacCore

/// While a window is open Ultra Mac is a normal app, with a Dock icon and its
/// menus. With none open it lives in the menu bar only.
@MainActor
enum AppPresence {
    private static var open: Set<ObjectIdentifier> = []

    static func show(_ window: NSWindow) {
        open.insert(ObjectIdentifier(window))
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    static func closed(_ window: NSWindow) {
        open.remove(ObjectIdentifier(window))
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}

/// Owns the main window: a sidebar of features and the selected page.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private let model: LauncherModel
    private var window: NSWindow?

    init(model: LauncherModel) {
        self.model = model
        super.init()
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func show(_ page: SidebarItem? = nil) {
        if let page { model.sidebarSelection = page }
        let window = window ?? makeWindow()
        self.window = window
        AppPresence.show(window)
    }

    private func makeWindow() -> NSWindow {
        let host = NSHostingController(rootView: MainView(model: model))
        // Lets SwiftUI put the page's title, search field and buttons in the
        // window's own title bar and toolbar.
        host.sceneBridgingOptions = [.title, .toolbars]
        // The window has its own size and minimum. Without this the hosting view
        // measures the page's ideal size on every layout, which makes switching
        // pages slow once a page is tall.
        host.sizingOptions = []
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 940, height: 640))
        window.contentMinSize = NSSize(width: 760, height: 480)
        window.center()
        window.setFrameAutosaveName("UltraMacMain")
        // SwiftUI sets the title as pages change, but not for the first one.
        window.title = model.pageTitle
        window.delegate = self
        return window
    }

    func windowWillClose(_ notification: Notification) {
        if let window { AppPresence.closed(window) }
    }
}

/// The Settings window, opened with ⌘,: one toolbar button per pane, the
/// window titled after the pane, and the last pane remembered.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private final class Tabs: NSTabViewController {
        static let key = "funmac.settings.pane"

        override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
            super.tabView(tabView, didSelect: tabViewItem)
            if let pane = tabViewItem?.identifier as? String {
                UserDefaults.standard.set(pane, forKey: Self.key)
                view.window?.title = tabViewItem?.label ?? "Settings"
            }
        }
    }

    private let model: LauncherModel
    private var window: NSWindow?
    private var tabs: Tabs?

    init(model: LauncherModel) {
        self.model = model
        super.init()
    }

    /// Opens at `pane`, or at the pane last used when nil.
    func show(_ pane: SettingsPane? = nil) {
        let window = window ?? makeWindow()
        self.window = window
        let wanted = pane ?? UserDefaults.standard.string(forKey: Tabs.key).flatMap(SettingsPane.init)
        if let wanted, let index = SettingsPane.allCases.firstIndex(of: wanted) {
            tabs?.selectedTabViewItemIndex = index
        }
        AppPresence.show(window)
    }

    private func makeWindow() -> NSWindow {
        let tabs = Tabs()
        tabs.tabStyle = .toolbar
        // Read before adding tabs, which selects the first and saves it.
        let last = UserDefaults.standard.string(forKey: Tabs.key)
        for pane in SettingsPane.allCases {
            let host = NSHostingController(rootView: SettingsPaneView(pane: pane, model: model))
            host.sizingOptions = [.preferredContentSize]
            host.title = pane.title
            let item = NSTabViewItem(viewController: host)
            item.identifier = pane.rawValue
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
            tabs.addTabViewItem(item)
        }
        if let index = SettingsPane.allCases.firstIndex(where: { $0.rawValue == last }) {
            tabs.selectedTabViewItemIndex = index
        }
        self.tabs = tabs
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.title = SettingsPane.allCases[tabs.selectedTabViewItemIndex].title
        window.center()
        window.delegate = self
        return window
    }

    func windowWillClose(_ notification: Notification) {
        if let window { AppPresence.closed(window) }
    }
}
