import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation
import ObjectiveC
import OSLog

private let log = Logger(subsystem: "com.funmac.app", category: "Island")

/// Something with a 0...1 level the HUD can change.
@MainActor
protocol HUDLevelBackend: AnyObject {
    /// Whether this Mac can do it right now. When false, the keys go to macOS.
    var isAvailable: Bool { get }
    func level() -> Float?
    @discardableResult func setLevel(_ level: Float) -> Bool
}

/// Output volume, which can also be muted.
@MainActor
protocol HUDVolumeBackend: HUDLevelBackend {
    /// Whether the device can be muted at all.
    var canMute: Bool { get }
    func isMuted() -> Bool?
    @discardableResult func setMuted(_ muted: Bool) -> Bool
}

// MARK: - Volume (CoreAudio)

/// The default output device's volume and mute, through CoreAudio.
@MainActor
final class CoreAudioVolume: HUDVolumeBackend {
    /// 'vmvc', `kAudioHardwareServiceDeviceProperty_VirtualMainVolume`: the
    /// volume macOS itself shows, which works on devices with split channels.
    private static let virtualMainVolume: AudioObjectPropertySelector = 0x766D_7663

    init() {}

    var isAvailable: Bool {
        guard let device = Self.defaultOutputDevice() else { return false }
        return !volumeTargets(on: device).isEmpty
    }

    func level() -> Float? {
        guard let device = Self.defaultOutputDevice() else { return nil }
        let values = volumeTargets(on: device).compactMap { Self.read(Float32.self, device: device, address: $0) }
        guard !values.isEmpty else { return nil }
        return min(max(values.reduce(0, +) / Float(values.count), 0), 1)
    }

    func setLevel(_ level: Float) -> Bool {
        guard let device = Self.defaultOutputDevice() else { return false }
        let targets = volumeTargets(on: device)
        guard !targets.isEmpty else { return false }
        let value = min(max(level, 0), 1)
        var wrote = false
        for address in targets where Self.write(value, device: device, address: address) { wrote = true }
        return wrote
    }

    func isMuted() -> Bool? {
        guard let device = Self.defaultOutputDevice() else { return nil }
        let values = muteTargets(on: device).compactMap { Self.read(UInt32.self, device: device, address: $0) }
        guard !values.isEmpty else { return nil }
        return values.allSatisfy { $0 != 0 }
    }

    func setMuted(_ muted: Bool) -> Bool {
        guard let device = Self.defaultOutputDevice() else { return false }
        var wrote = false
        for address in muteTargets(on: device) where Self.write(UInt32(muted ? 1 : 0), device: device, address: address) {
            wrote = true
        }
        return wrote
    }

    var canMute: Bool {
        guard let device = Self.defaultOutputDevice() else { return false }
        return !muteTargets(on: device).isEmpty
    }

    // MARK: Properties

    /// The settable volume properties: the virtual main volume if there is one,
    /// else the main element, else the individual channels.
    private func volumeTargets(on device: AudioObjectID) -> [AudioObjectPropertyAddress] {
        let candidates: [[AudioObjectPropertyAddress]] = [
            [Self.address(Self.virtualMainVolume, element: kAudioObjectPropertyElementMain)],
            [Self.address(kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain)],
            [Self.address(kAudioDevicePropertyVolumeScalar, element: 1), Self.address(kAudioDevicePropertyVolumeScalar, element: 2)],
        ]
        for group in candidates where group.allSatisfy({ Self.isSettable(device: device, address: $0) }) { return group }
        return []
    }

    private func muteTargets(on device: AudioObjectID) -> [AudioObjectPropertyAddress] {
        let candidates: [[AudioObjectPropertyAddress]] = [
            [Self.address(kAudioDevicePropertyMute, element: kAudioObjectPropertyElementMain)],
            [Self.address(kAudioDevicePropertyMute, element: 1), Self.address(kAudioDevicePropertyMute, element: 2)],
        ]
        for group in candidates where group.allSatisfy({ Self.isSettable(device: device, address: $0) }) { return group }
        return []
    }

    // MARK: CoreAudio plumbing

    nonisolated static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput,
        element: AudioObjectPropertyElement
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    nonisolated static func defaultOutputDevice() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    private nonisolated static func isSettable(device: AudioObjectID, address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    private nonisolated static func read<T: BitwiseCopyable>(_: T.Type, device: AudioObjectID, address: AudioObjectPropertyAddress) -> T? {
        var address = address
        var size = UInt32(MemoryLayout<T>.size)
        let pointer = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { pointer.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, pointer) == noErr else { return nil }
        return pointer.pointee
    }

    private nonisolated static func write<T: BitwiseCopyable>(_ value: T, device: AudioObjectID, address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        var value = value
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }
}

// MARK: - Display brightness (DisplayServices, private)

/// The built-in display's brightness, through the private DisplayServices
/// framework. When the framework or the symbols are missing, or there is no
/// built-in display, it reports unavailable and the keys go to macOS.
@MainActor
final class DisplayServicesBrightness: HUDLevelBackend {
    private typealias GetFunction = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFunction = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private let getBrightness: GetFunction?
    private let setBrightness: SetFunction?

    init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        if let handle, let get = dlsym(handle, "DisplayServicesGetBrightness"), let set = dlsym(handle, "DisplayServicesSetBrightness") {
            getBrightness = unsafeBitCast(get, to: GetFunction.self)
            setBrightness = unsafeBitCast(set, to: SetFunction.self)
        } else {
            getBrightness = nil
            setBrightness = nil
            log.notice("HUD: DisplayServices unavailable; brightness keys stay with macOS")
        }
    }

    var isAvailable: Bool { level() != nil }

    func level() -> Float? {
        guard let getBrightness, let display = Self.builtInDisplay() else { return nil }
        var value: Float = 0
        guard getBrightness(display, &value) == 0, value.isFinite, (0...1).contains(value) else { return nil }
        return value
    }

    func setLevel(_ level: Float) -> Bool {
        guard let setBrightness, let display = Self.builtInDisplay() else { return false }
        return setBrightness(display, min(max(level, 0), 1)) == 0
    }

    private static func builtInDisplay() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }
}

// MARK: - Keyboard backlight (CoreBrightness, private)

/// The keyboard backlight, through CoreBrightness's `KeyboardBrightnessClient`.
/// Fragile by nature: if the class or either selector is missing, or the value
/// read back is not a sane level, it reports unavailable.
@MainActor
final class KeyboardBacklight: HUDLevelBackend {
    private typealias GetFunction = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias SetFunction = @convention(c) (AnyObject, Selector, Float, UInt64) -> Void

    private static let keyboardID: UInt64 = 1
    private static let getSelector = NSSelectorFromString("brightnessForKeyboard:")
    private static let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

    private let client: AnyObject?
    private let getBrightness: GetFunction?
    private let setBrightness: SetFunction?

    init() {
        _ = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
        guard let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else {
            client = nil; getBrightness = nil; setBrightness = nil
            log.notice("HUD: KeyboardBrightnessClient unavailable; keyboard light keys stay with macOS")
            return
        }
        let instance = type.init()
        guard instance.responds(to: Self.getSelector), instance.responds(to: Self.setSelector),
              let getMethod = class_getInstanceMethod(type, Self.getSelector),
              let setMethod = class_getInstanceMethod(type, Self.setSelector)
        else {
            client = nil; getBrightness = nil; setBrightness = nil
            log.notice("HUD: KeyboardBrightnessClient selectors missing; keyboard light keys stay with macOS")
            return
        }
        client = instance
        getBrightness = unsafeBitCast(method_getImplementation(getMethod), to: GetFunction.self)
        setBrightness = unsafeBitCast(method_getImplementation(setMethod), to: SetFunction.self)
    }

    var isAvailable: Bool { level() != nil }

    func level() -> Float? {
        guard let client, let getBrightness else { return nil }
        let value = getBrightness(client, Self.getSelector, Self.keyboardID)
        return value.isFinite && (0...1).contains(value) ? value : nil
    }

    func setLevel(_ level: Float) -> Bool {
        guard let client, let setBrightness else { return false }
        setBrightness(client, Self.setSelector, min(max(level, 0), 1), Self.keyboardID)
        return true
    }
}
