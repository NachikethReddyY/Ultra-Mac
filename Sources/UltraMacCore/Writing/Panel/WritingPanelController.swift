import AppKit
import SwiftUI

/// Shows the Spelling & Grammar panel over the app the text came from, without
/// activating Ultra Mac, and sends it the keyboard commands.
@MainActor
final class WritingPanelController: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 640, height: 440)
    static let cornerRadius: CGFloat = Look.Radius.panel

    private var panel: KeyablePanel?
    private var keyMonitor: Any?
    private var model: WritingPanelModel?

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Presents `model` and starts it. A panel already open is closed first.
    func show(_ model: WritingPanelModel) {
        close()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        self.model = model

        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: panel.frame.size))
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = Self.roundedMask(radius: Self.cornerRadius)
        let hosting = NSHostingView(rootView: WritingPanelView(model: model))
        hosting.sizingOptions = []
        hosting.frame = background.bounds
        hosting.autoresizingMask = [.width, .height]
        background.addSubview(hosting)
        panel.contentView = background

        panel.setContentSize(Self.size)
        panel.centreOnPointerScreen(minimumSize: Self.size)
        installKeyMonitor(for: panel, model: model)
        panel.makeKeyAndOrderFront(nil)
        model.start()
    }

    /// Cancels the model's work and drops it, with the text it holds.
    func close() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        model?.cancel()
        model = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    func windowWillClose(_ notification: Notification) { close() }

    /// Clicking or switching elsewhere dismisses the panel.
    func windowDidResignKey(_ notification: Notification) {
        Task { @MainActor [weak self] in
            guard let self, let panel, panel.isVisible, !panel.isKeyWindow else { return }
            close()
        }
    }

    private func makePanel() -> KeyablePanel {
        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Spelling & Grammar"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        // Ultra Mac is usually not the active app while this is open.
        panel.hidesOnDeactivate = false
        panel.delegate = self
        return panel
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    private func installKeyMonitor(for panel: NSPanel, model: WritingPanelModel) {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak panel, weak model] event in
            // Local monitors run on the main thread. `NSEvent` is not Sendable,
            // so only the answer crosses the isolation check.
            nonisolated(unsafe) let pressed = event
            let used = MainActor.assumeIsolated {
                guard let panel, let model, pressed.window === panel else { return false }
                return Self.handle(pressed, in: panel, model: model)
            }
            return used ? nil : event
        }
    }

    /// True when the key was used up.
    private static func handle(_ event: NSEvent, in panel: NSPanel, model: WritingPanelModel) -> Bool {
        guard let command = WritingKeyCommand(
            keyCode: event.keyCode,
            characters: event.charactersIgnoringModifiers,
            modifiers: event.modifierFlags,
            mode: model.mode
        ) else { return false }
        // Command+C copies selected text, if any is selected.
        if command == .copy, let editor = panel.firstResponder as? NSTextView, editor.selectedRange().length > 0 {
            return false
        }
        model.perform(command)
        return true
    }
}
