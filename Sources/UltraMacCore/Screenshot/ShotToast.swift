import AppKit
import SwiftUI

/// A small message near the bottom of the screen under the pointer: "Reading
/// text…", "Copied 4 lines", or what went wrong. It never takes focus and fades
/// on its own, so feedback does not get in the way the way an alert does.
@MainActor
final class ShotToast {
    enum Style {
        case working
        case success
        case failure

        var symbol: String {
            switch self {
            case .working: "text.viewfinder"
            case .success: "checkmark.circle.fill"
            case .failure: "exclamationmark.triangle.fill"
            }
        }
    }

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    /// Shows `message`. Working messages stay until replaced; the others hide after `duration`.
    func show(_ message: String, style: Style, duration: Duration = .seconds(2.2)) {
        hideTask?.cancel()
        let panel = panel ?? makePanel()
        self.panel = panel
        let host = NSHostingView(rootView: ToastView(message: message, style: style))
        let size = host.fittingSize
        panel.contentView = host
        let screen = Self.screenUnderPointer()
        let visible = screen?.visibleFrame ?? .zero
        panel.setFrame(
            CGRect(x: visible.midX - size.width / 2, y: visible.minY + 12 - 22, width: size.width, height: size.height),
            display: true
        )
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        guard style != .working else { return }
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        hideTask = nil
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        // Keep the toast out of the next screenshot.
        panel.sharingType = .none
        return panel
    }

    private static func screenUnderPointer() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    }
}

/// The same smoked Liquid Glass pill as the dictation recorder: white text, a
/// check or warning on the left, and the recorder's pulsing dots while working.
private struct ToastView: View {
    let message: String
    let style: ShotToast.Style

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 7) {
            leading
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)
                .frame(maxWidth: 420, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 11)
        .padding(.trailing, 14)
        .frame(minHeight: 34)
        .modifier(LiquidGlass(shape: Capsule()))
        .environment(\.colorScheme, .dark)
        // Room for the glass's shadow inside the panel.
        .padding(22)
    }

    @ViewBuilder
    private var leading: some View {
        switch style {
        case .working:
            TimelineView(.animation(minimumInterval: 0.08, paused: reduceMotion)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                HStack(spacing: 2.5) {
                    ForEach(0..<3, id: \.self) { index in
                        Circle()
                            .fill(.white)
                            .frame(width: 4, height: 4)
                            .opacity(reduceMotion ? 0.7 : 0.3 + 0.7 * max(0, sin(time * 7 - Double(index) * 0.9)))
                    }
                }
            }
        case .success:
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
        case .failure:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.orange)
        }
    }
}
