import CoreGraphics
import Foundation

/// The special keys the island's HUD takes over.
enum HUDKey: Equatable, Sendable {
    case volumeUp, volumeDown, mute
    case brightnessUp, brightnessDown
    case keyboardLightUp, keyboardLightDown

    /// The thing this key changes.
    var target: HUDTarget {
        switch self {
        case .volumeUp, .volumeDown, .mute: .volume
        case .brightnessUp, .brightnessDown: .brightness
        case .keyboardLightUp, .keyboardLightDown: .keyboardLight
        }
    }

    /// +1 for keys that raise a level, -1 for keys that lower it, 0 for mute.
    var direction: Int {
        switch self {
        case .volumeUp, .brightnessUp, .keyboardLightUp: 1
        case .volumeDown, .brightnessDown, .keyboardLightDown: -1
        case .mute: 0
        }
    }
}

enum HUDTarget: Equatable, Sendable {
    case volume, brightness, keyboardLight
}

/// One decoded media-key event.
struct HUDKeyEvent: Equatable, Sendable {
    var key: HUDKey
    var isDown: Bool
    var isRepeat: Bool
}

/// Reads the special-key events (`NSSystemDefined`, subtype 8) macOS sends for
/// the volume, brightness and keyboard-light keys. Pure, so it can be tested.
enum HUDKeyDecoder {
    /// `NSEvent.EventSubtype.screenChanged`'s cousin: the subtype of media-key events.
    static let mediaKeySubtype: Int16 = 8

    // NX_KEYTYPE_* from IOKit's ev_keymap.h.
    static let soundUp = 0
    static let soundDown = 1
    static let brightnessUp = 2
    static let brightnessDown = 3
    static let mute = 7
    static let illuminationUp = 21
    static let illuminationDown = 22

    static func decode(subtype: Int16, data1: Int) -> HUDKeyEvent? {
        guard subtype == mediaKeySubtype else { return nil }
        let keyCode = (data1 & 0xFFFF_0000) >> 16
        let flags = data1 & 0x0000_FFFF
        let state = (flags & 0xFF00) >> 8
        let key: HUDKey
        switch keyCode {
        case soundUp: key = .volumeUp
        case soundDown: key = .volumeDown
        case mute: key = .mute
        case brightnessUp: key = .brightnessUp
        case brightnessDown: key = .brightnessDown
        case illuminationUp: key = .keyboardLightUp
        case illuminationDown: key = .keyboardLightDown
        default: return nil
        }
        // 0xA is key down, 0xB is key up.
        guard state == 0xA || state == 0xB else { return nil }
        return HUDKeyEvent(key: key, isDown: state == 0xA, isRepeat: flags & 0x1 != 0)
    }

    /// Option and Shift together mean quarter steps, as in macOS.
    static func isFineStep(_ flags: CGEventFlags) -> Bool {
        flags.contains(.maskAlternate) && flags.contains(.maskShift)
    }
}

/// Moves a 0...1 level one notch, snapping to the notch grid like macOS does.
enum HUDStepper {
    static let normalSteps: Float = 16
    static let fineSteps: Float = 64

    /// The level after pressing up (`direction` > 0) or down (< 0).
    static func next(level: Float, direction: Int, fine: Bool) -> Float {
        let steps = fine ? fineSteps : normalSteps
        let position = min(max(level, 0), 1) * steps
        let slack: Float = 0.001
        let target: Float
        if direction > 0 {
            target = (position + slack).rounded(.down) + 1
        } else if direction < 0 {
            target = (position - slack).rounded(.up) - 1
        } else {
            target = position
        }
        return min(max(target / steps, 0), 1)
    }
}
