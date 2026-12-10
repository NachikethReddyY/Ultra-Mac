import AppKit
import ApplicationServices
import SwiftUI

@MainActor
final class EmojiPanelController: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 640, height: 440)
    private static let cornerRadius: CGFloat = Look.Radius.panel

    private var panel: KeyablePanel?
    private var keyMonitor: Any?
    private weak var hostingView: NSView?
    private var model: EmojiPanelModel?

    func show(
        engine: EmojiSearchEngine,
        frequency: EmojiFrequencyStore,
        suggester: (any EmojiSuggesting)?,
        suggestionsEnabled: @escaping () -> Bool,
        inserter: any TextInserting,
        makeGIFProvider: @escaping () -> (any GIFProviding)?,
        gifPaster: any GIFPasting,
        mode: PickerMode = .emoji
    ) {
        close()
        // The panel never activates Ultra Mac, so this app keeps the focus it
        // had and is where Return pastes.
        let front = NSWorkspace.shared.frontmostApplication
        let target = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            ? nil : front?.localizedName
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let gifs = GIFPanelModel(
            makeProvider: { [weak panel] in
                // A Keychain prompt takes the keyboard; take it back before the
                // panel decides it was dismissed.
                defer { panel?.makeKey() }
                return makeGIFProvider()
            },
            loader: GIFMediaLoader(allows: { KlipyGIFProvider.isMediaURL($0) }),
            paster: gifPaster,
            close: { [weak self] in self?.close() }
        )
        let model = EmojiPanelModel(
            engine: engine,
            frequency: frequency,
            suggester: suggester,
            suggestionsEnabled: suggestionsEnabled,
            insert: { [weak self] record in self?.paste(record, with: inserter) },
            copy: { [weak self] string in
                inserter.copy(string)
                self?.close()
            },
            close: { [weak self] in self?.close() },
            gifs: gifs
        )
        model.pasteTarget = target
        self.model = model

        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: panel.frame.size))
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.maskImage = Self.roundedMask(radius: Self.cornerRadius)
        let hosting = NSHostingView(rootView: EmojiPanelView(model: model))
        hosting.sizingOptions = []
        hosting.frame = background.bounds
        hosting.autoresizingMask = [.width, .height]
        background.addSubview(hosting)
        panel.contentView = background
        hostingView = hosting
        model.showActions = { [weak hosting, weak model] in
            guard let hosting, let model else { return }
            let menu: NSMenu
            switch model.mode {
            case .emoji:
                guard let selected = model.selected else { return }
                menu = emojiActionsMenu(for: selected, model: model)
            case .gifs:
                guard let gifs = model.gifs, let selected = gifs.selected else { return }
                menu = gifActionsMenu(for: selected, model: gifs)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: max(0, hosting.bounds.maxX - 260),
                                            y: hosting.isFlipped ? hosting.bounds.maxY - 56 : 56), in: hosting)
        }

        model.restoreCursor = { [weak hosting] in
            // After the click that asked for it has finished with the focus.
            Task { @MainActor in
                hosting.flatMap { Self.searchField(in: $0) }?.takeCursor(selectingAll: false)
            }
        }

        panel.setContentSize(Self.size)
        panel.centreOnPointerScreen(minimumSize: Self.size)
        installKeyMonitor(for: panel, model: model)
        panel.makeKeyAndOrderFront(nil)
        // Set once the panel is up: GIF mode may ask for the Keychain.
        model.mode = mode
        model.focusSearch()
    }

    func close() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        model?.cancel()
        model = nil
        hostingView = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
    }

    func windowWillClose(_ notification: Notification) { close() }

    /// Clicking or switching elsewhere dismisses the picker, which also stops
    /// a GIF from being pasted where the person went.
    func windowDidResignKey(_ notification: Notification) {
        Task { @MainActor [weak self] in
            guard let self, let panel, panel.isVisible, !panel.isKeyWindow else { return }
            close()
        }
    }

    /// A free-standing overlay: over any app, on every Space, including
    /// full-screen ones, without bringing Ultra Mac's windows forward.
    static func makeOverlayPanel() -> KeyablePanel {
        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Emoji & Symbols"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isReleasedWhenClosed = false
        // Ultra Mac is usually not the active app while this is open.
        panel.hidesOnDeactivate = false
        return panel
    }

    private func makePanel() -> KeyablePanel {
        let panel = Self.makeOverlayPanel()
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

    private func paste(_ record: EmojiRecord, with inserter: any TextInserting) {
        close()
        NSApp.deactivate()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            let outcome = await inserter.insert(
                record.character, expecting: nil, replacing: nil, method: .paste,
                smartSpacing: false, restoreClipboard: true
            )
            if case .refused = outcome {
                inserter.copy(record.character)
                if !AXIsProcessTrusted() { ClipboardPaster.systemRequestTrust() }
            }
        }
    }

    private func installKeyMonitor(for panel: NSPanel, model: EmojiPanelModel) {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak panel] event in
            nonisolated(unsafe) let pressed = event
            let used = MainActor.assumeIsolated {
                guard let panel, pressed.window === panel else { return false }
                return Self.handle(pressed, in: panel, model: model)
            }
            return used ? nil : event
        }
    }

    private static func handle(_ event: NSEvent, in panel: NSPanel, model: EmojiPanelModel) -> Bool {
        let editor = panel.firstResponder as? NSTextView
        if editor?.hasMarkedText() == true { return false }
        guard let command = EmojiKeyCommand(
            keyCode: event.keyCode,
            characters: event.charactersIgnoringModifiers,
            modifiers: event.modifierFlags
        ) else {
            if event.modifierFlags.isDisjoint(with: [.command, .control]), editor?.isFieldEditor != true {
                let field = panel.contentView.flatMap { searchField(in: $0) }
                field?.takeCursor(selectingAll: false)
            }
            return false
        }
        if command == .copy, let editor, editor.selectedRange().length > 0 { return false }
        model.perform(command)
        return true
    }

    private static func searchField(in view: NSView) -> PanelSearchField.Field? {
        if let field = view as? PanelSearchField.Field { return field }
        return view.subviews.lazy.compactMap { searchField(in: $0) }.first
    }
}
