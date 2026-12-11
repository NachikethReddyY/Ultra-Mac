import Foundation
import OSLog

/// What the HUD shows after a change.
struct HUDReading: Equatable, Sendable {
    var target: HUDTarget
    /// 0...1. Zero while muted.
    var level: Float
    var muted: Bool
}

/// Turns media keys into changes on the real backends and tells the HUD what to
/// show. It holds no UI and no CoreGraphics, so tests drive it with fakes.
@MainActor
final class SystemHUDController {
    private let volume: any HUDVolumeBackend
    private let display: any HUDLevelBackend
    private let keyboard: any HUDLevelBackend
    private let present: (HUDReading) -> Void
    private let playFeedback: () -> Void

    /// The volume and mute we last set or saw, so a change that matches it is
    /// ours (or old news) and does not pop the HUD a second time.
    private var lastVolume: (level: Float, muted: Bool)?

    private static let log = Logger(subsystem: "com.funmac.app", category: "Island")
    private static let tolerance: Float = 0.001

    init(
        volume: any HUDVolumeBackend,
        display: any HUDLevelBackend,
        keyboard: any HUDLevelBackend,
        present: @escaping (HUDReading) -> Void,
        playFeedback: @escaping () -> Void = {}
    ) {
        self.volume = volume
        self.display = display
        self.keyboard = keyboard
        self.present = present
        self.playFeedback = playFeedback
        resync()
    }

    // MARK: Keys

    /// Handles one decoded key. Swallows it only if the change was made here.
    func handle(_ event: HUDKeyEvent, fine: Bool) -> HUDTapResponse {
        guard canHandle(event.key) else { return .pass }
        // The key-up of a key we took is ours too, or macOS would see half a press.
        guard event.isDown else { return .swallow }

        let done: Bool
        switch event.key.target {
        case .volume: done = changeVolume(event.key, fine: fine)
        case .brightness: done = change(display, .brightness, event.key, fine: fine)
        case .keyboardLight: done = change(keyboard, .keyboardLight, event.key, fine: fine)
        }
        return done ? .swallow : .pass
    }

    /// Whether the backend behind `key` can do its job right now.
    func canHandle(_ key: HUDKey) -> Bool {
        switch key.target {
        case .volume: key == .mute ? volume.isAvailable && volume.canMute : volume.isAvailable
        case .brightness: display.isAvailable
        case .keyboardLight: keyboard.isAvailable
        }
    }

    private func changeVolume(_ key: HUDKey, fine: Bool) -> Bool {
        guard let current = volume.level() else { return false }
        let wasMuted = volume.isMuted() ?? false
        var level = current
        var muted = wasMuted

        if key == .mute {
            muted = !wasMuted
            guard volume.setMuted(muted) else { return false }
        } else {
            // Volume up on a muted Mac unmutes it; it only steps up from silence.
            if wasMuted, key.direction > 0 {
                guard volume.setMuted(false) else { return false }
                muted = false
            }
            if !wasMuted || (key.direction > 0 && current <= Self.tolerance) {
                level = HUDStepper.next(level: current, direction: key.direction, fine: fine)
                guard volume.setLevel(level) else { return false }
            }
            playFeedback()
        }
        lastVolume = (level, muted)
        present(HUDReading(target: .volume, level: muted ? 0 : level, muted: muted))
        return true
    }

    private func change(_ backend: any HUDLevelBackend, _ target: HUDTarget, _ key: HUDKey, fine: Bool) -> Bool {
        guard let current = backend.level() else { return false }
        let level = HUDStepper.next(level: current, direction: key.direction, fine: fine)
        guard backend.setLevel(level) else { return false }
        present(HUDReading(target: target, level: level, muted: false))
        return true
    }

    // MARK: Changes from elsewhere

    /// Records the current volume without showing anything: at start, and when
    /// the default output device changes.
    func resync() {
        if let level = volume.level() {
            lastVolume = (level, volume.isMuted() ?? false)
        } else {
            lastVolume = nil
        }
    }

    /// The volume or mute changed somewhere (the menu bar slider, another app).
    /// Shows it unless it is what we set ourselves.
    func volumeMayHaveChanged() {
        guard let level = volume.level() else { return }
        let muted = volume.isMuted() ?? false
        if let last = lastVolume, abs(last.level - level) <= Self.tolerance, last.muted == muted { return }
        let hadBaseline = lastVolume != nil
        lastVolume = (level, muted)
        guard hadBaseline else { return }
        present(HUDReading(target: .volume, level: muted ? 0 : level, muted: muted))
    }
}
