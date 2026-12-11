import AppKit
import Carbon
import Foundation
import SwiftUI

/// Ultra Mac's clipboard history: records copies, and opens a searchable popup
/// to paste them back. Enabled by default.
@MainActor
public final class ClipboardModule: FunModule {
    public static let moduleID = "clipboard"
    public static let openActionID = "clipboard.open"

    public let id = ClipboardModule.moduleID
    public let name = "Clipboard History"
    public let symbol = "doc.on.clipboard"
    public let summary = "Remembers copied text, rich text, images and files. Search and paste them back."
    public let category: ModuleCategory = .fun
    public let enabledByDefault = true

    /// Cmd+Shift+V. The hub registers it and lets the user rebind it.
    public var actions: [FunAction] {
        [
            FunAction(
                id: Self.openActionID,
                title: "Open Clipboard History",
                symbol: symbol,
                defaultShortcut: KeyCombo(keyCode: 9, modifiers: UInt32(cmdKey | shiftKey))
            ) { [weak self] _ in
                self?.openPopup()
            },
        ]
    }

    /// Set when the default store could not be opened on start.
    public private(set) var lastError: String?

    private var store: ClipboardStore?
    private let pasteboard: PasteboardReading?
    private var watcher: PasteboardWatcher?
    private var paster: ClipboardPaster?
    private let popup = ClipboardPopupController()
    private var islandModel: ClipboardIslandModel?

    /// - Parameters:
    ///   - store: the history to use. Nil opens the default store on start.
    ///   - pasteboard: the pasteboard to watch. Nil uses the system pasteboard.
    public init(store: ClipboardStore? = nil, pasteboard: PasteboardReading? = nil) {
        self.store = store
        self.pasteboard = pasteboard
    }

    public var isWatching: Bool { watcher?.isRunning ?? false }

    public var settingsView: AnyView? {
        AnyView(ClipboardSettingsView(store: store))
    }

    public func start(context: ActionContext) {
        if store == nil {
            do {
                store = try Self.openDefaultStore()
                lastError = nil
            } catch {
                lastError = error.localizedDescription
                return
            }
        }
        guard let store else { return }
        watcher?.stop()
        paster = ClipboardPaster(imageStore: store.images)
        let watcher = PasteboardWatcher(
            pasteboard: pasteboard ?? SystemPasteboard(),
            policy: { store.policy },
            imageStore: store.images,
            handler: { item in _ = try? store.add(item) }
        )
        watcher.start()
        self.watcher = watcher
        if let paster {
            let model = ClipboardIslandModel(store: store, paster: paster)
            islandModel = model
            IslandCenter.shared.register(ClipboardIslandModel.tab(model: model))
            IslandCenter.shared.register(widget: ClipboardWidget.make(model: model))
        }
    }

    public func stop() {
        watcher?.stop()
        watcher = nil
        popup.close()
        IslandCenter.shared.unregister(tab: IslandTabID.clipboard)
        IslandCenter.shared.unregister(widget: ClipboardWidget.id)
        islandModel = nil
    }

    private func openPopup() {
        guard let store, let paster else { return }
        popup.show(store: store, paster: paster)
    }

    /// `Application Support/FunMac/Clipboard`, created on first use.
    public static func openDefaultStore() throws -> ClipboardStore {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return try ClipboardStore(directory: support.appendingPathComponent("FunMac/Clipboard", isDirectory: true))
    }
}
