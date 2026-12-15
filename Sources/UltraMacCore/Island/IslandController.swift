import AppKit
import OSLog
import SwiftUI

/// The borderless panel the island is drawn in. It is a fixed size and never
/// resizes; only the SwiftUI content inside animates.
final class IslandPanel: NSPanel {
    /// Only true while a tab that needs typing is open.
    var allowsKey = false

    init() {
        super.init(
            contentRect: CGRect(origin: .zero, size: IslandGeometry.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
}

private final class IslandHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the panel on the built-in notch screen and turns pointer, scroll and
/// drag input into opening and closing.
@MainActor
final class IslandController {
    private static let log = Logger(subsystem: "com.funmac.app", category: "Island")
    /// How long the pointer may be away before the open island closes.
    static let leaveDelay: TimeInterval = 0.35
    /// Scroll distance that counts as a swipe.
    static let swipeThreshold: CGFloat = 28

    private let center: IslandCenter
    private let settings: IslandSettingsStore
    private var model: IslandModel?
    private var panel: IslandPanel?
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private let haptics = IslandHaptics()
    private var hoverTimer: Timer?
    private var leaveTimer: Timer?
    private var pointerWasInsideOpen = false
    private var openedByDrag = false
    private var dragChangeCount = 0
    private var swipeAccumulator: CGFloat = 0
    private var isLocked = false

    init(center: IslandCenter, settings: IslandSettingsStore) {
        self.center = center
        self.settings = settings
    }

    var isOpen: Bool { model?.isOpen ?? false }

    func start() {
        center.openHandler = { [weak self] tab in self?.open(tab: tab) }
        center.closeHandler = { [weak self] in self?.close(reason: "a feature asked") }
        rebuild()
        installMonitors()
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        observers = [
            (NotificationCenter.default, NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.rebuild() } }),
            (distributed, distributed.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setLocked(true) }
            }),
            (distributed, distributed.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setLocked(false) }
            }),
            (workspace, workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.panel?.orderFrontRegardless() }
            }),
        ]
    }

    func stop() {
        haptics.cancel()
        center.openHandler = nil
        center.closeHandler = nil
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        hoverTimer?.invalidate()
        hoverTimer = nil
        leaveTimer?.invalidate()
        panel?.orderOut(nil)
        panel = nil
        model = nil
    }

    func toggle() {
        if isOpen { close(reason: "shortcut") } else { open(tab: nil) }
    }

    func open(tab: String?) {
        guard let model, !isLocked else { return }
        let wasOpen = model.isOpen
        // No tab given (hover, swipe, shortcut): the last tab used.
        model.open(tab: tab) {
            haptics.opened()
        }
        if !wasOpen {
            hoverTimer?.invalidate()
            hoverTimer = nil
            pointerWasInsideOpen = geometryContainsPointer()
        }
        updateKeyFocus()
        updateMousePassThrough(at: NSEvent.mouseLocation)
    }

    func close(reason: String) {
        haptics.cancel()
        guard let model else { return }
        if model.isOpen { Self.log.notice("Island closing: \(reason, privacy: .public)") }
        hoverTimer?.invalidate()
        hoverTimer = nil
        leaveTimer?.invalidate()
        openedByDrag = false
        model.close()
        updateKeyFocus()
        updateMousePassThrough(at: NSEvent.mouseLocation)
    }

    // MARK: - Screen

    /// v1 lives on the built-in screen only, and only when it has a notch.
    private func rebuild() {
        guard let screen = DisplayGeometry.builtInScreen() else {
            Self.log.info("No built-in screen; island hidden")
            tearDownPanel()
            return
        }
        let geometry = IslandGeometry.measure(screen)
        guard geometry.hasNotch else {
            Self.log.info("Built-in screen has no notch; island hidden")
            tearDownPanel()
            return
        }
        if let model {
            model.geometry = geometry
        } else {
            let model = IslandModel(center: center, settings: settings, geometry: geometry)
            self.model = model
        }
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.setFrame(geometry.panelFrame, display: true)
        applySettings()
        if !isLocked { panel.orderFrontRegardless() }
    }

    /// Settings the panel itself reads. Called again whenever they change.
    func applySettings() {
        if !settings.value.hapticOnOpen { haptics.cancel() }
        // Screenshots and screen recordings leave it out unless the user wants it shown.
        panel?.sharingType = settings.value.hiddenFromCapture ? .none : .readOnly
    }

    private func makePanel() -> IslandPanel {
        let panel = IslandPanel()
        if let model {
            let root = IslandRootView(model: model) { [weak self] in self?.clickedIsland() }
            panel.contentView = IslandHostingView(rootView: root)
        }
        return panel
    }

    private func tearDownPanel() {
        haptics.cancel()
        hoverTimer?.invalidate()
        hoverTimer = nil
        panel?.orderOut(nil)
        panel = nil
        model = nil
    }

    private func setLocked(_ locked: Bool) {
        isLocked = locked
        if locked {
            close(reason: "screen locked")
            panel?.orderOut(nil)
        } else {
            panel?.orderFrontRegardless()
        }
    }

    // MARK: - Input

    private func clickedIsland() {
        guard let model else { return }
        if model.isOpen { return }
        if settings.value.openOnClick { open(tab: center.current?.destination) }
    }

    private func installMonitors() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp, .scrollWheel]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event, local: false) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event, local: true) }
            return event
        }) {
            monitors.append(local)
        }
    }

    private func handle(_ event: NSEvent, local: Bool) {
        guard let model, !isLocked else { return }
        let point = NSEvent.mouseLocation
        switch event.type {
        case .mouseMoved:
            pointerMoved(to: point, model: model)
        case .leftMouseDown:
            dragChangeCount = NSPasteboard(name: .drag).changeCount
            // A click anywhere else closes the open island.
            if model.isOpen, !model.geometry.contains(point, presentation: .expanded), !local || event.window !== panel {
                close(reason: "clicked elsewhere")
            }
        case .leftMouseDragged:
            draggedTo(point, model: model)
        case .leftMouseUp:
            if openedByDrag {
                openedByDrag = false
                if !model.geometry.contains(point, presentation: .expanded) { scheduleClose() }
            }
        case .scrollWheel:
            scrolled(event, at: point, model: model)
        default:
            break
        }
    }

    private func pointerMoved(to point: CGPoint, model: IslandModel) {
        updateMousePassThrough(at: point)
        let inside = model.geometry.contains(point, presentation: model.presentation)
        if model.isOpen {
            if inside {
                pointerWasInsideOpen = true
                leaveTimer?.invalidate()
                leaveTimer = nil
            } else if pointerWasInsideOpen, !openedByDrag, leaveTimer == nil {
                scheduleClose()
            }
            return
        }
        // The side circles are for clicking and swiping, so resting on them does not open.
        if inside, settings.value.openOnHover, !model.geometry.sideContains(point, presentation: model.presentation) {
            guard hoverTimer == nil else { return }
            if settings.value.hapticOnOpen { haptics.entered() }
            hoverTimer = Timer.scheduledTimer(withTimeInterval: settings.value.hoverDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let model = self.model else { return }
                    self.hoverTimer = nil
                    let pointer = NSEvent.mouseLocation
                    guard self.settings.value.openOnHover, self.geometryContainsPointer(),
                          !model.geometry.sideContains(pointer, presentation: model.presentation) else {
                        self.haptics.leftBeforeOpening()
                        return
                    }
                    // Over a live activity: its page. Otherwise the last page used.
                    self.open(tab: self.center.current?.destination)
                }
            }
        } else {
            haptics.leftBeforeOpening()
            hoverTimer?.invalidate()
            hoverTimer = nil
        }
    }

    private func draggedTo(_ point: CGPoint, model: IslandModel) {
        if model.isOpen {
            updateMousePassThrough(at: point)
            return
        }
        guard settings.value.openOnDrag,
              NSPasteboard(name: .drag).changeCount != dragChangeCount,
              model.geometry.dragZone().contains(point) else { return }
        openedByDrag = true
        open(tab: IslandTabID.shelf)
    }

    private func scrolled(_ event: NSEvent, at point: CGPoint, model: IslandModel) {
        guard settings.value.openOnSwipe, event.hasPreciseScrollingDeltas else { return }
        let zone = model.isOpen ? model.geometry.islandRect(for: .expanded) : model.geometry.dragZone()
        guard zone.insetBy(dx: -8, dy: -8).contains(point) else {
            swipeAccumulator = 0
            return
        }
        if event.phase == .began { swipeAccumulator = 0 }
        // Positive means the fingers moved down, whatever the scroll direction setting.
        let fingersDown = event.isDirectionInvertedFromDevice ? event.scrollingDeltaY : -event.scrollingDeltaY
        swipeAccumulator += fingersDown
        if swipeAccumulator > Self.swipeThreshold, !model.isOpen {
            swipeAccumulator = 0
            open(tab: nil)
        } else if swipeAccumulator < -Self.swipeThreshold, model.isOpen {
            swipeAccumulator = 0
            close(reason: "swiped up")
        }
        if event.phase == .ended || event.phase == .cancelled { swipeAccumulator = 0 }
    }

    private func scheduleClose() {
        leaveTimer?.invalidate()
        leaveTimer = Timer.scheduledTimer(withTimeInterval: Self.leaveDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.leaveTimer = nil
                guard let model = self.model, model.isOpen, !model.isDropTargeted else { return }
                if !self.geometryContainsPointer() { self.close(reason: "pointer left") }
            }
        }
    }

    private func geometryContainsPointer() -> Bool {
        guard let model else { return false }
        return model.geometry.contains(NSEvent.mouseLocation, presentation: model.presentation)
    }

    /// The panel takes clicks only over the island's current shape; everywhere
    /// else they fall through to the app below.
    private func updateMousePassThrough(at point: CGPoint) {
        guard let model, let panel else { return }
        let inside = model.geometry.contains(point, presentation: model.presentation)
        let ignores = !(inside || (model.isOpen && openedByDrag))
        if panel.ignoresMouseEvents != ignores { panel.ignoresMouseEvents = ignores }
    }

    private func updateKeyFocus() {
        guard let model, let panel else { return }
        let wantsKey = model.isOpen && (model.activeTab?.needsKeyboard ?? false)
        panel.allowsKey = wantsKey
        if !wantsKey, panel.isKeyWindow { panel.resignKey() }
    }
}
