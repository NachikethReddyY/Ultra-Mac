import Carbon
import Foundation
import SwiftUI

/// Voice dictation: hold a key, speak, and cleaned-up text is typed into
/// whatever app is in front.
@MainActor
public final class DictationModule: FunModule {
    public static let moduleID = "dictation"
    public static let toggleActionID = "dictation.toggle"
    public static let editActionID = "dictation.edit"
    public static let pasteLastActionID = "dictation.pasteLast"
    public static let nextMicrophoneActionID = "dictation.nextMicrophone"

    public let id = DictationModule.moduleID
    public let name = "Dictation"
    public let symbol = "mic.fill"
    public let summary = "Hold a key and talk. Local speech recognition and on-device cleanup type polished text into any app."
    public let category: ModuleCategory = .voice

    public let controller: DictationController
    private var island: DictationIsland?

    public init(controller: DictationController? = nil) {
        self.controller = controller ?? DictationController(
            settings: DictationSettingsStore(),
            services: .system()
        )
    }

    public var actions: [FunAction] {
        let modifiers = UInt32(controlKey | optionKey)
        return [
            // No default shortcut: pressing the dictation key twice does this.
            FunAction(id: Self.toggleActionID, title: "Start or Stop Dictation", symbol: symbol, hint: toggleHint) { [weak self] _ in
                self?.controller.toggle()
            },
            FunAction(
                id: Self.editActionID, title: "Edit Selection by Voice", symbol: "wand.and.stars",
                defaultShortcut: KeyCombo(keyCode: UInt32(kVK_ANSI_E), modifiers: modifiers)
            ) { [weak self] _ in self?.controller.toggleEdit() },
            FunAction(
                id: Self.pasteLastActionID, title: "Paste Last Dictation", symbol: "arrow.uturn.down",
                defaultShortcut: KeyCombo(keyCode: UInt32(kVK_ANSI_Z), modifiers: modifiers)
            ) { [weak self] _ in self?.controller.pasteLast() },
            FunAction(
                id: Self.nextMicrophoneActionID, title: "Next Microphone", symbol: "arrow.triangle.2.circlepath",
                defaultShortcut: KeyCombo(keyCode: UInt32(kVK_ANSI_M), modifiers: modifiers)
            ) { [weak self] _ in self?.controller.nextMicrophone() },
        ]
    }

    private var toggleHint: String? {
        let settings = controller.settings.value
        guard settings.doubleTapHandsFree,
              let binding = settings.enabledTriggers.first(where: { $0.layer != .editSelection }) else { return nil }
        return "Or press \(binding.input.shortTitle) twice"
    }

    public var settingsView: AnyView? {
        AnyView(DictationKeySection(store: controller.settings))
    }

    public func start(context: ActionContext) {
        controller.settings.reload()
        controller.start()
        if island == nil { island = DictationIsland(controller: controller) }
    }

    public func stop() {
        island?.stop()
        island = nil
        controller.stop()
    }
}
