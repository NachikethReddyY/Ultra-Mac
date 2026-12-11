import Foundation
import SwiftUI
import Observation
import OSLog

/// Shared hub state over `ModuleRegistry`, `ShortcutStore`, and `HotkeyServing`.
///
/// The registry is not observable, so every change goes through here and
/// refreshes `libraryRows` / `installedRows` after each command. All hotkey
/// tokens registered by the hub are tracked in `hotkeyBindings`, keyed by
/// module, and released when a shortcut changes, a module is disabled, or a
/// module is removed.
@MainActor
@Observable
public final class HubModel {
    /// One row in the Library: a catalog feature and whether it is installed.
    public struct LibraryRow: Identifiable, Equatable {
        public let id: String
        public let name: String
        public let symbol: String
        public let summary: String
        public let isInstalled: Bool

        public init(id: String, name: String, symbol: String, summary: String, isInstalled: Bool) {
            self.id = id
            self.name = name
            self.symbol = symbol
            self.summary = summary
            self.isInstalled = isInstalled
        }
    }

    /// One row in Installed: an installed feature and its actions.
    public struct InstalledRow: Identifiable, Equatable {
        public let id: String
        public let name: String
        public let symbol: String
        public let summary: String
        public let isEnabled: Bool
        public let actions: [ActionRow]

        public init(
            id: String, name: String, symbol: String, summary: String, isEnabled: Bool, actions: [ActionRow]
        ) {
            self.id = id
            self.name = name
            self.symbol = symbol
            self.summary = summary
            self.isEnabled = isEnabled
            self.actions = actions
        }
    }

    /// One runnable action with its effective shortcut and hotkey state.
    public struct ActionRow: Identifiable, Equatable {
        public let id: String
        public let title: String
        public let symbol: String
        /// Another way to run it, shown under the title.
        public let hint: String?
        /// Override if set, otherwise the action's default; `nil` = unbound.
        public let effectiveShortcut: KeyCombo?
        /// Whether the hub currently holds a registered hotkey for this action.
        public let isBound: Bool
        /// Owner named by `HotkeyError.conflict(owner:)` when registration
        /// was refused; `nil` when there is no conflict.
        public let conflictOwner: String?
        /// Whether Run works now: the module is enabled, or the action runs when disabled.
        public let isRunnable: Bool

        public init(
            id: String,
            title: String,
            symbol: String,
            hint: String? = nil,
            effectiveShortcut: KeyCombo?,
            isBound: Bool,
            conflictOwner: String?,
            isRunnable: Bool = true
        ) {
            self.id = id
            self.title = title
            self.symbol = symbol
            self.hint = hint
            self.effectiveShortcut = effectiveShortcut
            self.isBound = isBound
            self.conflictOwner = conflictOwner
            self.isRunnable = isRunnable
        }
    }

    // MARK: Published state

    /// Every catalog feature, with install state. `ModuleCatalog.all`.
    public private(set) var libraryRows: [LibraryRow] = []

    /// Every installed feature. `ModuleRegistry.installedIDs`.
    public private(set) var installedRows: [InstalledRow] = []

    // MARK: Dependencies

    private let registry: ModuleRegistry
    private let hotkeys: HotkeyServing
    private let shortcutDefaults: UserDefaults?
    private var shortcutStore: ShortcutStore
    private var hotkeyBindings = HotkeyBindings()
    /// `moduleID\u{1F}actionID` -> conflicting owner name.
    private var conflictOwners: [String: String] = [:]

    public init(
        registry: ModuleRegistry,
        shortcutStore: ShortcutStore = ShortcutStore(),
        hotkeys: HotkeyServing,
        shortcutDefaults: UserDefaults? = nil
    ) {
        self.registry = registry
        self.shortcutStore = shortcutStore
        self.hotkeys = hotkeys
        self.shortcutDefaults = shortcutDefaults
        registry.actionContext.shortcuts.resolve = { [weak self] moduleID, actionID in
            self?.actionShortcut(moduleID: moduleID, actionID: actionID)
        }
        syncAllHotkeys()
        reload()
    }

    /// The effective shortcut for one action, and whether the hub holds its
    /// hotkey right now. Answers for a disabled module too (nothing is held).
    public func actionShortcut(moduleID: String, actionID: String) -> ActionShortcut? {
        guard let module = module(withID: moduleID),
              let action = module.actions.first(where: { $0.id == actionID }) else { return nil }
        return ActionShortcut(
            combo: shortcutStore.effectiveShortcut(actionID: actionID, default: action.defaultShortcut),
            isBound: hotkeyBindings.isBound(moduleID: moduleID, key: actionID)
        )
    }

    /// Convenience: load shortcut overrides from `shortcutDefaults`
    /// (`ShortcutStore.defaultsKey`) and persist changes back to it.
    public convenience init(registry: ModuleRegistry, shortcutDefaults: UserDefaults, hotkeys: HotkeyServing) {
        self.init(
            registry: registry,
            shortcutStore: ShortcutStore(defaults: shortcutDefaults),
            hotkeys: hotkeys,
            shortcutDefaults: shortcutDefaults
        )
    }

    // MARK: Commands

    /// Adds `id` to the installed list. Does not start the module.
    public func install(id: String) {
        registry.install(id)
        reload()
    }

    /// Unlabeled alias for `install(id:)`.
    public func install(_ id: String) { install(id: id) }

    /// Releases every hotkey token the module owns, then stops it and removes
    /// it from the installed/enabled lists. Settings are kept.
    public func remove(id: String) {
        releaseAll(moduleID: id)
        registry.remove(id)
        reload()
    }

    /// Unlabeled alias for `remove(id:)`.
    public func remove(_ id: String) { remove(id: id) }

    /// Removes the feature (as `remove`) and erases its settings: every
    /// `funmac.<id>.` key, and the shortcut overrides of its actions.
    public func deleteData(id: String) {
        let actionIDs = module(withID: id)?.actions.map(\.id) ?? []
        remove(id: id)
        for actionID in actionIDs {
            shortcutStore.clearOverride(actionID: actionID)
        }
        persistShortcuts()
        registry.deleteData(id)
        reload()
    }

    /// The module's own settings view, if it has one.
    public func settingsView(moduleID: String) -> AnyView? {
        module(withID: moduleID)?.settingsView
    }

    /// Enables or disables an installed module. Enabling syncs hotkeys;
    /// disabling releases every token the module owns.
    public func setEnabled(_ id: String, _ on: Bool) {
        registry.setEnabled(id, on)
        if on {
            syncModuleHotkeys(moduleID: id)
        } else {
            releaseAll(moduleID: id)
        }
        reload()
    }

    /// Labeled alias for `setEnabled(_:_:)`.
    public func setEnabled(id: String, on: Bool) { setEnabled(id, on) }

    /// Runs the action with the module's `ActionContext`.
    ///
    /// Requires the module to be installed; requires it to be enabled unless
    /// the action is marked `runsWhenDisabled`.
    public func run(actionID: String, in moduleID: String) {
        defer { reload() }
        guard let module = module(withID: moduleID),
              registry.isInstalled(moduleID),
              let action = module.actions.first(where: { $0.id == actionID }) else { return }
        guard registry.isEnabled(moduleID) || action.runsWhenDisabled else { return }
        action.run(registry.actionContext)
    }

    /// Sets or clears (`nil`) the shortcut override for an action.
    ///
    /// Re-registration order: claim the new combo first, then release the old
    /// token. If claiming throws `HotkeyError.conflict`, the old registration
    /// stays in place, the override is not applied, and the conflicting owner
    /// is reported in `ActionRow.conflictOwner`.
    public func setShortcut(moduleID: String, actionID: String, combo: KeyCombo?) {
        applyShortcutChange(moduleID: moduleID, actionID: actionID) { store in
            store.setOverride(actionID: actionID, combo: combo)
        }
    }

    /// Removes any override; the action falls back to its default shortcut.
    public func resetShortcut(moduleID: String, actionID: String) {
        applyShortcutChange(moduleID: moduleID, actionID: actionID) { store in
            store.clearOverride(actionID: actionID)
        }
    }

    // MARK: Shortcuts

    private func applyShortcutChange(
        moduleID: String,
        actionID: String,
        mutateStore: (inout ShortcutStore) -> Void
    ) {
        defer { reload() }
        guard let module = module(withID: moduleID),
              registry.isInstalled(moduleID),
              let action = module.actions.first(where: { $0.id == actionID }) else { return }

        let previousStore = shortcutStore
        let key = conflictKey(moduleID: moduleID, actionID: actionID)

        mutateStore(&shortcutStore)
        persistShortcuts()

        let effective = shortcutStore.effectiveShortcut(actionID: actionID, default: action.defaultShortcut)
        let currentlyBound = hotkeyBindings.token(moduleID: moduleID, key: actionID)?.combo

        // Nothing about registration changed.
        guard currentlyBound != effective else {
            conflictOwners[key] = nil
            return
        }

        // Only enabled modules hold hub hotkeys; otherwise just persist.
        guard registry.isEnabled(moduleID) else { return }

        // Unbinding: release the old token, claim nothing.
        guard let newCombo = effective else {
            if let old = hotkeyBindings.remove(moduleID: moduleID, key: actionID) {
                hotkeys.unregister(old)
            }
            conflictOwners[key] = nil
            return
        }

        // Claim the new combo first; keep the old registration on failure.
        let token: HotkeyToken
        do {
            token = try hotkeys.register(newCombo, owner: module.name, handler: handler(for: module, actionID: actionID))
        } catch HotkeyError.conflict(let owner) {
            // Keep the old registration in place and don't apply the change.
            shortcutStore = previousStore
            persistShortcuts()
            conflictOwners[key] = owner
            return
        } catch {
            // Registration refused by the system; keep the old registration.
            shortcutStore = previousStore
            persistShortcuts()
            return
        }

        if let old = hotkeyBindings.remove(moduleID: moduleID, key: actionID) {
            hotkeys.unregister(old)
        }
        hotkeyBindings.add(token, moduleID: moduleID, key: actionID)
        conflictOwners[key] = nil
    }

    // MARK: Hotkey sync

    private func syncAllHotkeys() {
        for module in registry.all where registry.isEnabled(module.id) && registry.isInstalled(module.id) {
            syncModuleHotkeys(moduleID: module.id)
        }
    }

    private func syncModuleHotkeys(moduleID: String) {
        guard let module = module(withID: moduleID),
              registry.isEnabled(moduleID), registry.isInstalled(moduleID) else {
            releaseAll(moduleID: moduleID)
            return
        }
        for action in module.actions {
            syncActionHotkey(moduleID: moduleID, actionID: action.id)
        }
    }

    /// Re-registers one action's hotkey to match its effective shortcut.
    private func syncActionHotkey(moduleID: String, actionID: String) {
        guard let module = module(withID: moduleID),
              registry.isEnabled(moduleID),
              let action = module.actions.first(where: { $0.id == actionID }) else { return }

        let key = conflictKey(moduleID: moduleID, actionID: actionID)
        let effective = shortcutStore.effectiveShortcut(actionID: actionID, default: action.defaultShortcut)
        let old = hotkeyBindings.token(moduleID: moduleID, key: actionID)
        guard old?.combo != effective else { return }

        // Unbinding: release the old token, claim nothing.
        guard let combo = effective else {
            if let old {
                hotkeys.unregister(old)
                hotkeyBindings.remove(moduleID: moduleID, key: actionID)
            }
            conflictOwners[key] = nil
            return
        }

        // Claim the new combo first; keep the old registration on failure.
        do {
            let token = try hotkeys.register(combo, owner: module.name, handler: handler(for: module, actionID: actionID))
            if let old {
                hotkeys.unregister(old)
                hotkeyBindings.remove(moduleID: moduleID, key: actionID)
            }
            hotkeyBindings.add(token, moduleID: moduleID, key: actionID)
            conflictOwners[key] = nil
        } catch HotkeyError.conflict(let owner) {
            Self.hotkeyLog.error("\(moduleID, privacy: .public).\(actionID, privacy: .public): shortcut already taken by \(owner, privacy: .public)")
            conflictOwners[key] = owner
        } catch {
            // Not a conflict the settings can show, so say it here rather than fail silently.
            Self.hotkeyLog.error("\(moduleID, privacy: .public).\(actionID, privacy: .public): couldn't register shortcut: \(String(describing: error), privacy: .public)")
            conflictOwners[key] = nil
        }
    }

    private static let hotkeyLog = Logger(subsystem: "com.funmac.app", category: "Hotkeys")

    /// Unregisters every token owned by `moduleID`.
    private func releaseAll(moduleID: String) {
        for token in hotkeyBindings.removeAll(moduleID: moduleID) {
            hotkeys.unregister(token)
        }
        let prefix = moduleID + "\u{1F}"
        conflictOwners = conflictOwners.filter { !$0.key.hasPrefix(prefix) }
    }

    private func handler(for module: any FunModule, actionID: String) -> () -> Void {
        { [weak self, weak module] in
            guard let self, let module else { return }
            self.run(actionID: actionID, in: module.id)
        }
    }

    // MARK: Reload

    private func reload() {
        let modules = registry.all
        libraryRows = ModuleCatalog.all.map { entry in
            LibraryRow(
                id: entry.id,
                name: entry.name,
                symbol: entry.symbol,
                summary: entry.summary,
                isInstalled: registry.isInstalled(entry.id)
            )
        }
        installedRows = modules.filter { registry.isInstalled($0.id) }.map { module in
            InstalledRow(
                id: module.id,
                name: module.name,
                symbol: module.symbol,
                summary: module.summary,
                isEnabled: registry.isEnabled(module.id),
                actions: module.actions.map { action in
                    ActionRow(
                        id: action.id,
                        title: action.title,
                        symbol: action.symbol,
                        hint: action.hint,
                        effectiveShortcut: shortcutStore.effectiveShortcut(
                            actionID: action.id, default: action.defaultShortcut
                        ),
                        isBound: hotkeyBindings.isBound(moduleID: module.id, key: action.id),
                        conflictOwner: conflictOwners[conflictKey(moduleID: module.id, actionID: action.id)],
                        isRunnable: registry.isEnabled(module.id) || action.runsWhenDisabled
                    )
                }
            )
        }
    }

    // MARK: Helpers

    private func module(withID id: String) -> (any FunModule)? {
        registry.all.first { $0.id == id }
    }

    private func conflictKey(moduleID: String, actionID: String) -> String {
        moduleID + "\u{1F}" + actionID
    }

    private func persistShortcuts() {
        guard let shortcutDefaults else { return }
        shortcutStore.save(to: shortcutDefaults)
    }
}
