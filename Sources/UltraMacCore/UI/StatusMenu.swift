import AppKit
import AVFoundation
import ApplicationServices

/// The menu behind the menu bar icon, rebuilt each time it opens. Also used
/// for the Dock menu while a window is open.
@MainActor
public final class StatusMenu: NSObject, NSMenuDelegate {
    private let model: LauncherModel

    public init(model: LauncherModel) {
        self.model = model
        super.init()
    }

    public func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        return menu
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.delegate === self else { return }
        menu.removeAllItems()
        for item in items(includingAppItems: true) { menu.addItem(item) }
    }

    /// The Dock menu: the features' commands without Open, Settings and Quit,
    /// which macOS already offers there.
    public func dockMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in items(includingAppItems: false) { menu.addItem(item) }
        return menu
    }

    func items(includingAppItems: Bool) -> [NSMenuItem] {
        model.launchAtLogin.refresh()
        var sections: [[NSMenuItem]] = [attention(), featureCommands()]
        var manage: [NSMenuItem] = []
        if let features = featureSwitches() { manage.append(features) }
        sections.append(manage)
        if includingAppItems {
            sections.append([
                ActionMenuItem("Open Ultra Mac", symbol: "macwindow") { [model] in model.showWindow(nil) },
                ActionMenuItem("Settings…", symbol: "gearshape", key: ",", modifiers: .command) { [model] in
                    model.showSettings(.general)
                },
                ActionMenuItem("Quit Ultra Mac", key: "q", modifiers: .command) { [model] in model.quit() },
            ])
        }
        var result: [NSMenuItem] = []
        for section in sections where !section.isEmpty {
            if !result.isEmpty { result.append(.separator()) }
            result += section
        }
        return result
    }

    // MARK: Needs attention

    /// What the colored dot on the icon means, in words.
    private func attention() -> [NSMenuItem] {
        guard let hyper = model.hyperKey, hyper.status == .needsPermission else { return [] }
        return [ActionMenuItem("Hyper Key Needs Permission…", symbol: "exclamationmark.triangle") { [model] in
            model.showSettings(.permissions)
        }]
    }

    // MARK: Dictation

    private func dictationItem(_ dictation: DictationModule, row: HubModel.InstalledRow) -> NSMenuItem {
        let controller = dictation.controller
        controller.refreshMicrophones()
        var items: [NSMenuItem] = []

        if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized || !AXIsProcessTrusted() {
            items.append(ActionMenuItem("Finish Setting Up Dictation…", symbol: "exclamationmark.triangle") { [model] in
                model.openDictation(.overview)
            })
        }

        let recording = controller.phase == .recording
        if controller.phase == .polishing && !controller.isEditing {
            items.append(ActionMenuItem("Skip Polishing", symbol: "forward.end") { controller.skipPolishing() })
        }
        if !controller.phase.isBusy || recording,
           let toggle = row.actions.first(where: { $0.id == DictationModule.toggleActionID }) {
            let item = actionItem(toggle, in: row, title: recording ? "Stop Dictation" : "Start Dictation",
                                  symbol: recording ? "stop.circle" : "mic")
            if !recording, let hint = toggle.hint { item.subtitle = hint }
            items.append(item)
        }
        if controller.phase.isBusy {
            items.append(ActionMenuItem("Cancel Dictation", symbol: "xmark.circle") { controller.cancel() })
        }
        for (id, title) in [
            (DictationModule.pasteLastActionID, "Paste Last Dictation"),
            (DictationModule.editActionID, "Edit Selection by Voice"),
        ] {
            if let action = row.actions.first(where: { $0.id == id }) {
                items.append(actionItem(action, in: row, title: title, symbol: action.symbol))
            }
        }
        items.append(recentItem(controller))
        items.append(microphoneItem(controller, row: row))
        items.append(.separator())
        items.append(ActionMenuItem("Open Dictation") { [model] in model.openDictation(.overview) })
        let item = submenu(row.name, symbol: row.symbol, items: items)
        if recording { item.subtitle = "Recording" }
        return item
    }

    private func recentItem(_ controller: DictationController) -> NSMenuItem {
        var items: [NSMenuItem] = controller.recentEntries(8).map { entry in
            let line = entry.text.replacingOccurrences(of: "\n", with: " ")
            let title = line.count > 48 ? String(line.prefix(48)) + "…" : line
            let item = ActionMenuItem(title) { controller.copy(entry.text) }
            item.toolTip = "Copy"
            return item
        }
        if items.isEmpty {
            let none = NSMenuItem(title: "No Recent Dictations", action: nil, keyEquivalent: "")
            none.isEnabled = false
            items = [none]
        } else {
            items.insert(.sectionHeader(title: "Choose to Copy"), at: 0)
        }
        items.append(.separator())
        items.append(ActionMenuItem("Show History") { [model] in model.openDictation(.history) })
        return submenu("Recent Dictations", symbol: "clock", items: items)
    }

    private func microphoneItem(_ controller: DictationController, row: HubModel.InstalledRow) -> NSMenuItem {
        let selected = controller.settings.value.microphoneID
        func choice(_ title: String, _ id: String, symbol: String? = nil) -> NSMenuItem {
            let item = ActionMenuItem(title, symbol: symbol) { controller.selectMicrophone(id) }
            item.state = selected == id ? .on : .off
            return item
        }
        var items = [
            choice("Automatic (Newest Connected)", MicrophoneSelection.automatic),
            choice("Same as macOS", MicrophoneSelection.systemDefault),
            .separator(),
        ]
        items += controller.microphones.devices.map { device in
            choice(device.kind == .virtual ? "\(device.name) (Virtual)" : device.name, device.id, symbol: device.kind.symbol)
        }
        if let next = row.actions.first(where: { $0.id == DictationModule.nextMicrophoneActionID }) {
            items.append(.separator())
            items.append(actionItem(next, in: row, title: "Next Microphone", symbol: nil))
        }
        let item = submenu("Microphone", symbol: "waveform", items: items)
        item.subtitle = controller.activeMicrophone?.name ?? "None Found"
        return item
    }


    // MARK: Features

    private func featureCommands() -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        for row in model.hub.installedRows where row.isEnabled {
            if let dictation = model.dictation, row.id == dictation.id {
                items.append(dictationItem(dictation, row: row))
            } else if row.id == ModuleCatalog.pokeID, let poke = model.poke {
                items.append(pokeItem(poke, row: row))
            } else if row.actions.count == 1, let action = row.actions.first {
                items.append(actionItem(action, in: row, title: action.title, symbol: row.symbol))
            } else if !row.actions.isEmpty {
                items.append(submenu(row.name, symbol: row.symbol, items: row.actions.map {
                    actionItem($0, in: row, title: $0.title, symbol: nil)
                }))
            }
        }
        return items
    }

    private func pokeItem(_ poke: PokeModule, row: HubModel.InstalledRow) -> NSMenuItem {
        func toggle(_ title: String, actionID: String?, on: Bool, set: @escaping () -> Void) -> NSMenuItem {
            let combo = row.actions.first { $0.id == actionID }?.effectiveShortcut
            let key = combo.flatMap(MenuKey.init)
            let item = ActionMenuItem(title, key: key?.equivalent ?? "", modifiers: key?.modifiers ?? [], handler: set)
            item.state = on ? .on : .off
            return item
        }
        var items = [
            toggle("Poke", actionID: PokeModule.toggleActionID, on: poke.isPokeRunning) {
                poke.setPokeRunning(!poke.isPokeRunning)
            },
            toggle("Presentation Mode", actionID: PokeModule.presentationActionID, on: poke.isPresentationActive) {
                poke.setPresentation(!poke.isPresentationActive)
            },
            toggle("Tap Sound", actionID: nil, on: poke.settings.soundEnabled) {
                poke.settings.soundEnabled.toggle()
            },
        ]
        if let message = poke.presentationError ?? poke.hotkeyError {
            let problem = NSMenuItem(title: "Problem", action: nil, keyEquivalent: "")
            problem.isEnabled = false
            problem.subtitle = message.replacingOccurrences(of: "\n", with: " ")
            items += [.separator(), problem]
        }
        return submenu(row.name, symbol: row.symbol, items: items)
    }

    private func featureSwitches() -> NSMenuItem? {
        let rows = model.hub.installedRows
        var items: [NSMenuItem] = rows.map { row in
            let item = ActionMenuItem(row.name, symbol: row.symbol) { [model] in model.hub.setEnabled(row.id, !row.isEnabled) }
            item.state = row.isEnabled ? .on : .off
            return item
        }
        if !items.isEmpty { items.append(.separator()) }
        items.append(ActionMenuItem("Manage Features…") { [model] in model.showWindow(.features) })
        return submenu("Features", symbol: "square.grid.2x2", items: items)
    }

    // MARK: Building

    private func actionItem(
        _ action: HubModel.ActionRow, in row: HubModel.InstalledRow, title: String, symbol: String?
    ) -> NSMenuItem {
        let key = action.effectiveShortcut.flatMap(MenuKey.init)
        let item = ActionMenuItem(title, symbol: symbol, key: key?.equivalent ?? "", modifiers: key?.modifiers ?? []) { [model] in
            model.hub.run(actionID: action.id, in: row.id)
        }
        item.isEnabled = action.isRunnable
        return item
    }

    private func submenu(_ title: String, symbol: String, items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        items.forEach(menu.addItem)
        item.submenu = menu
        return item
    }
}

/// A menu item that runs a closure.
@MainActor
final class ActionMenuItem: NSMenuItem {
    private var handler: () -> Void = {}

    convenience init(
        _ title: String, symbol: String? = nil, key: String = "",
        modifiers: NSEvent.ModifierFlags = [], handler: @escaping () -> Void
    ) {
        self.init(title: title, action: #selector(perform_), keyEquivalent: key)
        self.handler = handler
        keyEquivalentModifierMask = modifiers
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    @objc private func perform_() { handler() }

    func choose() { handler() }
}

/// A recorded shortcut as a menu item's key equivalent, so the menu shows it
/// the way every Mac menu does.
struct MenuKey: Equatable {
    let equivalent: String
    let modifiers: NSEvent.ModifierFlags

    init?(_ combo: KeyCombo) {
        guard let name = ShortcutCapture.keyName(for: UInt16(truncatingIfNeeded: combo.keyCode)) else { return nil }
        let special: [String: Int] = [
            "↩": 0x0D, "⇥": 0x09, "Space": 0x20, "⌫": 0x08,
            "←": NSLeftArrowFunctionKey, "→": NSRightArrowFunctionKey,
            "↑": NSUpArrowFunctionKey, "↓": NSDownArrowFunctionKey,
            "Home": NSHomeFunctionKey, "End": NSEndFunctionKey,
            "Page Up": NSPageUpFunctionKey, "Page Down": NSPageDownFunctionKey,
        ]
        if let code = special[name] {
            equivalent = String(UnicodeScalar(code).map(Character.init) ?? " ")
        } else if name.count > 1, name.hasPrefix("F"), let number = Int(name.dropFirst()),
                  let scalar = UnicodeScalar(NSF1FunctionKey + number - 1) {
            equivalent = String(Character(scalar))
        } else {
            equivalent = name.lowercased()
        }
        var flags: NSEvent.ModifierFlags = []
        if combo.modifiers & ShortcutCapture.controlBit != 0 { flags.insert(.control) }
        if combo.modifiers & ShortcutCapture.optionBit != 0 { flags.insert(.option) }
        if combo.modifiers & ShortcutCapture.shiftBit != 0 { flags.insert(.shift) }
        if combo.modifiers & ShortcutCapture.commandBit != 0 { flags.insert(.command) }
        modifiers = flags
    }
}
