import AppKit
import SwiftUI

/// A native checkbox that can show "mixed", for a group where only some items are chosen.
/// A click on off or mixed asks for all (`true`); a click on all asks for none (`false`).
/// VoiceOver reads the mixed state itself.
struct TriStateCheckbox: NSViewRepresentable {
    let state: GroupSelection
    let label: String
    let onChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(state: state, onChange: onChange)
    }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(checkboxWithTitle: "", target: context.coordinator,
                              action: #selector(Coordinator.toggled(_:)))
        button.allowsMixedState = true
        update(button, context: context)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.state = state
        context.coordinator.onChange = onChange
        update(button, context: context)
    }

    private func update(_ button: NSButton, context: Context) {
        button.state = Self.nsState(state)
        button.setAccessibilityLabel(label)
    }

    private static func nsState(_ selection: GroupSelection) -> NSControl.StateValue {
        switch selection {
        case .none: .off
        case .some: .mixed
        case .all: .on
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var state: GroupSelection
        var onChange: (Bool) -> Void

        init(state: GroupSelection, onChange: @escaping (Bool) -> Void) {
            self.state = state
            self.onChange = onChange
        }

        @objc func toggled(_ sender: NSButton) {
            let wantsAll = state != .all
            sender.state = wantsAll ? .on : .off
            onChange(wantsAll)
        }
    }
}
