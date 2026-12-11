import AppKit
import UltraMacCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let cursorHider: CursorHiding
    /// One hotkey service shared by the registry and the hub, so every claim
    /// sees the others and conflicts are caught.
    private let hotkeys: HotkeyService
    private let registry: ModuleRegistry
    private let hyperKeys: HyperKeyService
    /// The one clipboard history, shared by the clipboard and screenshot modules.
    private var clipboardStore: ClipboardStore?
    private var statusItemController: StatusItemController?
    private var dictation: DictationModule?
    private var statusTimer: Timer?
    private var statusMenu: StatusMenu?
    private var mainWindowController: MainWindowController?
    private var settingsWindowController: SettingsWindowController?

    init(cursorHider: CursorHiding) {
        self.cursorHider = cursorHider
        let hotkeys = HotkeyService()
        self.hotkeys = hotkeys
        self.registry = ModuleRegistry(defaults: .standard, context: AppActionContext(hotkeys: hotkeys))
        // Hyper bindings claim their chords in the same registry as Carbon hotkeys.
        // Not allowed until the Hyper Key module starts, so nothing is applied by default.
        self.hyperKeys = HyperKeyService(
            claim: { combo, owner in try hotkeys.reserve(combo, owner: owner) },
            release: { token in hotkeys.releaseReservation(token) },
            isAllowed: false
        )
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // Undo a Hyper remap left behind by a crash. Runs before any module starts,
        // so a module that starts below applies Hyper on top of the restored keys.
        hyperKeys.recoverMappingAtLaunch()

        // Register every catalog feature so the Library can install any of them.
        // Registering does not start a module; only installed and enabled ones run.
        clipboardStore = try? ClipboardModule.openDefaultStore()
        let modules = ModuleCatalog.all.map {
            $0.makeModule(cursorHider: cursorHider, hyperKey: hyperKeys, clipboard: clipboardStore)
        }
        for module in modules {
            registry.register(module)
        }
        let poke = modules.compactMap { $0 as? PokeModule }.first
        let hyper = modules.compactMap { $0 as? HyperKeyModule }.first
        let dictation = modules.compactMap { $0 as? DictationModule }.first
        self.dictation = dictation

        // Hyper + P toggles Presentation Mode. The tap dispatches it; the chord is
        // claimed in the registry so Carbon hotkeys cannot take it.
        do {
            _ = try hyperKeys.bind(keyCode: 35, owner: "Poke") { [weak poke] in
                guard let poke else { return }
                poke.setPresentation(!poke.isPresentationActive)
            }
        } catch {
            // The chord is in use; Hyper + P simply does nothing.
        }

        let hub = HubModel(registry: registry, shortcutDefaults: .standard, hotkeys: hotkeys)
        let model = LauncherModel(
            hub: hub,
            pokeModule: poke,
            launchAtLogin: LaunchAtLoginModel(controller: SystemLaunchAtLogin()),
            hyperKey: hyper?.model,
            dictation: dictation
        ) { [weak self] in
            self?.cursorHider.show()
            NSApp.terminate(nil)
        }

        let mainWindow = MainWindowController(model: model)
        mainWindowController = mainWindow
        let settingsWindow = SettingsWindowController(model: model)
        settingsWindowController = settingsWindow
        model.showWindow = { mainWindow.show($0) }
        model.showSettings = { settingsWindow.show($0) }
        // The island's Apps page and Home open the features window.
        IslandCenter.shared.showFeatures = { [weak model] in
            NSApp.activate()
            model?.showWindow(nil)
        }
        MainMenu.install(target: self)

        let statusMenu = StatusMenu(model: model)
        self.statusMenu = statusMenu
        let statusItem = StatusItemController(menu: statusMenu.makeMenu(), isVisible: model.showsInMenuBar) { [weak model] visible in
            model?.showsInMenuBar = visible
        }
        statusItemController = statusItem
        model.onMenuBarVisibilityChange = { [weak statusItem] visible in statusItem?.isVisible = visible }
        dictation?.controller.onPhaseChange = { [weak self] _ in self?.updateHyperIndicator() }
        updateHyperIndicator()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHyperIndicator() }
        }
    }

    /// Shows the Hyper Key state as a dot on the menu bar icon. A red dot
    /// while the microphone is recording takes priority.
    private func updateHyperIndicator() {
        if dictation?.controller.phase == .recording {
            statusItemController?.setIndicator(.systemRed, meaning: "recording")
            return
        }
        let status = HyperKeyStatus.from(
            keyChosen: hyperKeys.settings.key != nil,
            featureEnabled: hyperKeys.isAllowed,
            isActive: hyperKeys.isActive,
            needsAccessibility: hyperKeys.needsAccessibility,
            needsInputMonitoring: hyperKeys.needsInputMonitoring
        )
        switch status {
        case .off: statusItemController?.setIndicator(nil)
        case .needsPermission: statusItemController?.setIndicator(.systemOrange, meaning: "Hyper Key needs permission")
        case .active: statusItemController?.setIndicator(.systemGreen, meaning: "Hyper Key active")
        }
    }

    // MARK: Windows

    @objc func openMainWindow(_ sender: Any?) { mainWindowController?.show() }

    @objc func openSettings(_ sender: Any?) { settingsWindowController?.show() }

    @objc func openPermissions(_ sender: Any?) { settingsWindowController?.show(.permissions) }

    /// Opening the app again, from Finder, Spotlight or the Dock, shows the
    /// window. This is the way back in when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if mainWindowController?.isVisible != true { mainWindowController?.show() }
        return true
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        statusMenu?.dockMenu()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Picks up an Accessibility grant made in System Settings.
        hyperKeys.refreshPermission()
    }

    func applicationWillTerminate(_ notification: Notification) {
        dictation?.controller.shutdown()
        hyperKeys.shutdown()
        cursorHider.show()
    }
}
