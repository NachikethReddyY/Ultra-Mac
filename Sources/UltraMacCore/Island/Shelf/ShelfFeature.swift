import OSLog
import SwiftUI

private let log = Logger(subsystem: "com.funmac.app", category: "Island")

/// The shelf: drop files on the island to keep them close, drag them out when needed.
/// Registers the Shelf tab and shows the item count beside the notch while the shelf has items.
@MainActor
final class ShelfFeature: IslandFeature {
    static let activityID = "shelf"

    private let makeStore: () -> ShelfStore
    private var store: ShelfStore?
    private var actions: ShelfActions?
    private weak var center: IslandCenter?

    init(makeStore: @escaping () -> ShelfStore = { ShelfStore() }) {
        self.makeStore = makeStore
    }

    func isEnabled(in settings: IslandSettings) -> Bool { settings.showsShelf }

    func start(center: IslandCenter) {
        guard store == nil else { return }
        let store = makeStore()
        let actions = ShelfActions(store: store)
        self.store = store
        self.actions = actions
        self.center = center

        center.register(IslandTab(id: IslandTabID.shelf, title: "Shelf", symbol: "tray.full.fill", order: 1, tint: IslandStyle.indigo) {
            ShelfView(actions: actions)
        })
        center.register(widget: ShelfWidget.make(store: store, center: center))
        lastCount = store.items.count
        store.onChange = { [weak self] in self?.syncActivity() }
        log.notice("Shelf started with \(store.items.count) items")
    }

    func stop() {
        store?.onChange = nil
        center?.unregister(tab: IslandTabID.shelf)
        center?.unregister(widget: ShelfWidget.id)
        center?.end(Self.activityID)
        store = nil
        actions = nil
        center = nil
    }

    private var lastCount = 0

    /// A short notice beside the notch when something lands on the shelf, so
    /// the closed island stays as small as the notch the rest of the time.
    private func syncActivity() {
        guard let center, let store else { return }
        let count = store.items.count
        defer { lastCount = count }
        guard count > 0 else {
            center.end(Self.activityID)
            return
        }
        guard count > lastCount else { return }
        center.post(.transient(id: Self.activityID, kind: .notice, seconds: 3, tabID: IslandTabID.shelf) {
            Image(systemName: "tray.full.fill")
        } trailing: {
            Text("\(count)").monospacedDigit()
        })
    }
}
