import AppKit
import CoreGraphics
import Foundation

/// What the tap should do with a media-key event.
enum HUDTapResponse: Equatable, Sendable {
    /// Drop it, so macOS never shows its own HUD.
    case swallow
    /// Let macOS handle it.
    case pass
}

/// Something that watches the media keys.
@MainActor
protocol HUDKeyTapping: AnyObject {
    /// Returns false when the tap could not be created, for example without Accessibility.
    func start(handler: @escaping (HUDKeyEvent, CGEventFlags) -> HUDTapResponse) -> Bool
    func stop()
}

/// A `CGEventTap` on `NSSystemDefined` events, which is how the volume,
/// brightness and keyboard-light keys arrive. It runs on the main run loop, so
/// the handler runs on the main thread.
@MainActor
final class CGHUDKeyTap: HUDKeyTapping {
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var handler: ((HUDKeyEvent, CGEventFlags) -> HUDTapResponse)?

    /// `NSSystemDefined`, which `CGEventType` has no named case for.
    nonisolated static let systemDefinedType = CGEventType(rawValue: 14)

    init() {}

    func start(handler: @escaping (HUDKeyEvent, CGEventFlags) -> HUDTapResponse) -> Bool {
        self.handler = handler
        if let tap {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        }
        guard let systemDefined = Self.systemDefinedType else { return false }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << systemDefined.rawValue,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let tapper = Unmanaged<CGHUDKeyTap>.fromOpaque(userInfo).takeUnretainedValue()
                // The source lives on the main run loop, so this is the main thread.
                switch CGHUDKeyTap.classify(type: type, event: event) {
                case .reenable:
                    MainActor.assumeIsolated { tapper.reenable() }
                case .ignore:
                    break
                case .key(let decoded, let flags):
                    let response = MainActor.assumeIsolated { tapper.respond(to: decoded, flags: flags) }
                    if response == .swallow { return nil }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            self.handler = nil
            return false
        }

        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    /// Removes the tap at once, so the keys go straight back to macOS.
    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        runLoopSource = nil
        handler = nil
    }

    private enum Incoming: Sendable {
        case reenable
        case ignore
        case key(HUDKeyEvent, CGEventFlags)
    }

    /// Reads what the tap was handed. Touches no state, so it is safe anywhere.
    private nonisolated static func classify(type: CGEventType, event: CGEvent) -> Incoming {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { return .reenable }
        guard type == systemDefinedType else { return .ignore }
        // Events Ultra Mac posts itself are never ours to take.
        if event.getIntegerValueField(.eventSourceUserData) == SyntheticEvent.marker { return .ignore }
        guard let nsEvent = NSEvent(cgEvent: event),
              let decoded = HUDKeyDecoder.decode(subtype: nsEvent.subtype.rawValue, data1: nsEvent.data1)
        else { return .ignore }
        return .key(decoded, event.flags)
    }

    private func reenable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    private func respond(to event: HUDKeyEvent, flags: CGEventFlags) -> HUDTapResponse {
        handler?(event, flags) ?? .pass
    }

    isolated deinit {
        // Never leave a tap swallowing keys after this object goes away.
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
    }
}
