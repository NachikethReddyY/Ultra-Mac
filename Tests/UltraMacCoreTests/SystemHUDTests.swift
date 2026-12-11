import CoreGraphics
import Foundation
import Testing
@testable import UltraMacCore

// MARK: - Fakes

@MainActor
private final class FakeLevel: HUDLevelBackend {
    var available = true
    var value: Float = 0.5
    var failsToSet = false
    private(set) var writes: [Float] = []

    var isAvailable: Bool { available }
    func level() -> Float? { available ? value : nil }
    func setLevel(_ level: Float) -> Bool {
        guard available, !failsToSet else { return false }
        value = level
        writes.append(level)
        return true
    }
}

@MainActor
private final class FakeVolume: HUDVolumeBackend {
    var available = true
    var mutable = true
    var value: Float = 0.5
    var muted = false

    var isAvailable: Bool { available }
    var canMute: Bool { mutable }
    func level() -> Float? { available ? value : nil }
    func setLevel(_ level: Float) -> Bool { value = level; return true }
    func isMuted() -> Bool? { mutable ? muted : nil }
    func setMuted(_ muted: Bool) -> Bool { guard mutable else { return false }; self.muted = muted; return true }
}

@MainActor
private final class FakeTap: HUDKeyTapping {
    var canStart = true
    private(set) var started = false
    private(set) var stopCount = 0
    var handler: ((HUDKeyEvent, CGEventFlags) -> HUDTapResponse)?

    func start(handler: @escaping (HUDKeyEvent, CGEventFlags) -> HUDTapResponse) -> Bool {
        guard canStart else { return false }
        started = true
        self.handler = handler
        return true
    }

    func stop() { started = false; stopCount += 1; handler = nil }
}

@MainActor
private struct Rig {
    let volume = FakeVolume()
    let display = FakeLevel()
    let keyboard = FakeLevel()
    var readings: Readings
    var controller: SystemHUDController
    var feedbackCount: Counter

    final class Readings { var all: [HUDReading] = [] }
    final class Counter { var value = 0 }

    init() {
        let readings = Readings()
        let counter = Counter()
        let volume = self.volume
        self.readings = readings
        self.feedbackCount = counter
        controller = SystemHUDController(
            volume: volume, display: display, keyboard: keyboard,
            present: { readings.all.append($0) }, playFeedback: { counter.value += 1 }
        )
    }
}

private func down(_ key: HUDKey) -> HUDKeyEvent { HUDKeyEvent(key: key, isDown: true, isRepeat: false) }
private func up(_ key: HUDKey) -> HUDKeyEvent { HUDKeyEvent(key: key, isDown: false, isRepeat: false) }

/// Builds the `data1` word macOS sends for a media key.
private func data1(keyCode: Int, state: Int, repeats: Bool = false) -> Int {
    (keyCode << 16) | (state << 8) | (repeats ? 1 : 0)
}

// MARK: - Decoding

@Suite("System HUD key decoding")
struct HUDKeyDecodingTests {
    @Test("Each media key code decodes to its key")
    func keyCodes() {
        let expected: [(Int, HUDKey)] = [
            (0, .volumeUp), (1, .volumeDown), (2, .brightnessUp), (3, .brightnessDown),
            (7, .mute), (21, .keyboardLightUp), (22, .keyboardLightDown),
        ]
        for (code, key) in expected {
            #expect(HUDKeyDecoder.decode(subtype: 8, data1: data1(keyCode: code, state: 0xA))?.key == key)
        }
    }

    @Test("Down, up and repeat flags")
    func state() {
        let pressed = HUDKeyDecoder.decode(subtype: 8, data1: data1(keyCode: 0, state: 0xA))
        #expect(pressed == HUDKeyEvent(key: .volumeUp, isDown: true, isRepeat: false))
        let released = HUDKeyDecoder.decode(subtype: 8, data1: data1(keyCode: 0, state: 0xB))
        #expect(released == HUDKeyEvent(key: .volumeUp, isDown: false, isRepeat: false))
        let held = HUDKeyDecoder.decode(subtype: 8, data1: data1(keyCode: 1, state: 0xA, repeats: true))
        #expect(held == HUDKeyEvent(key: .volumeDown, isDown: true, isRepeat: true))
    }

    @Test("Other subtypes, unknown keys and odd states are ignored")
    func ignored() {
        #expect(HUDKeyDecoder.decode(subtype: 7, data1: data1(keyCode: 0, state: 0xA)) == nil)
        #expect(HUDKeyDecoder.decode(subtype: 8, data1: data1(keyCode: 16, state: 0xA)) == nil) // play/pause
        #expect(HUDKeyDecoder.decode(subtype: 8, data1: data1(keyCode: 0, state: 0x3)) == nil)
    }

    @Test("Option and Shift together mean quarter steps")
    func fineStep() {
        #expect(HUDKeyDecoder.isFineStep([.maskAlternate, .maskShift]))
        #expect(!HUDKeyDecoder.isFineStep(.maskAlternate))
        #expect(!HUDKeyDecoder.isFineStep(.maskShift))
        #expect(!HUDKeyDecoder.isFineStep([]))
    }
}

@Suite("System HUD stepping")
struct HUDStepperTests {
    @Test("Normal steps are sixteenths")
    func normal() {
        #expect(HUDStepper.next(level: 0.5, direction: 1, fine: false) == Float(9) / 16)
        #expect(HUDStepper.next(level: 0.5, direction: -1, fine: false) == Float(7) / 16)
    }

    @Test("Fine steps are sixty-fourths")
    func fine() {
        #expect(HUDStepper.next(level: 0.5, direction: 1, fine: true) == Float(33) / 64)
        #expect(HUDStepper.next(level: 0.5, direction: -1, fine: true) == Float(31) / 64)
    }

    @Test("Off-grid levels snap to the next notch")
    func snaps() {
        let level: Float = 0.53 // between 8/16 and 9/16
        #expect(HUDStepper.next(level: level, direction: 1, fine: false) == Float(9) / 16)
        #expect(HUDStepper.next(level: level, direction: -1, fine: false) == Float(8) / 16)
    }

    @Test("Levels stay within 0 and 1")
    func clamps() {
        #expect(HUDStepper.next(level: 1, direction: 1, fine: false) == 1)
        #expect(HUDStepper.next(level: 0, direction: -1, fine: false) == 0)
        #expect(HUDStepper.next(level: 0.99, direction: 1, fine: true) == 1)
    }

    @Test("Sixteen presses go from silence to full")
    func fullRange() {
        var level: Float = 0
        for _ in 0..<16 { level = HUDStepper.next(level: level, direction: 1, fine: false) }
        #expect(level == 1)
    }
}

// MARK: - Presentation

@Suite("System HUD symbols")
struct HUDSymbolTests {
    @Test("Volume symbols follow the level and mute")
    func volume() {
        func name(_ level: Float, muted: Bool = false) -> String {
            HUDSymbol.name(for: HUDReading(target: .volume, level: level, muted: muted))
        }
        #expect(name(0) == "speaker.fill")
        #expect(name(0.2) == "speaker.wave.1.fill")
        #expect(name(0.5) == "speaker.wave.2.fill")
        #expect(name(0.9) == "speaker.wave.3.fill")
        #expect(name(0.9, muted: true) == "speaker.slash.fill")
    }

    @Test("Brightness and keyboard light symbols")
    func others() {
        #expect(HUDSymbol.name(for: HUDReading(target: .brightness, level: 0.2, muted: false)) == "sun.min.fill")
        #expect(HUDSymbol.name(for: HUDReading(target: .brightness, level: 0.8, muted: false)) == "sun.max.fill")
        #expect(HUDSymbol.name(for: HUDReading(target: .keyboardLight, level: 0.2, muted: false)) == "light.min")
        #expect(HUDSymbol.name(for: HUDReading(target: .keyboardLight, level: 0.8, muted: false)) == "light.max")
    }

    @Test("The feedback preference reads like the system one")
    func feedbackPreference() {
        #expect(HUDVolumeFeedback.isOn(NSNumber(value: 1)))
        #expect(HUDVolumeFeedback.isOn(NSNumber(value: true)))
        #expect(!HUDVolumeFeedback.isOn(NSNumber(value: 0)))
        #expect(!HUDVolumeFeedback.isOn(nil))
    }
}

// MARK: - Controller

@MainActor
@Suite("System HUD controller")
struct SystemHUDControllerTests {
    @Test("Volume up steps, swallows the key and reports the level")
    func volumeUp() {
        let rig = Rig()
        #expect(rig.controller.handle(down(.volumeUp), fine: false) == .swallow)
        #expect(rig.volume.value == Float(9) / 16)
        #expect(rig.readings.all == [HUDReading(target: .volume, level: Float(9) / 16, muted: false)])
        #expect(rig.feedbackCount.value == 1)
    }

    @Test("Option+Shift takes quarter steps")
    func fineVolume() {
        let rig = Rig()
        _ = rig.controller.handle(down(.volumeDown), fine: true)
        #expect(rig.volume.value == Float(31) / 64)
    }

    @Test("Both the key down and the key up are swallowed")
    func upIsSwallowed() {
        let rig = Rig()
        #expect(rig.controller.handle(up(.volumeUp), fine: false) == .swallow)
        #expect(rig.readings.all.isEmpty)
        #expect(rig.volume.value == 0.5)
    }

    @Test("Mute toggles and shows an empty bar")
    func mute() {
        let rig = Rig()
        #expect(rig.controller.handle(down(.mute), fine: false) == .swallow)
        #expect(rig.volume.muted)
        #expect(rig.readings.all.last == HUDReading(target: .volume, level: 0, muted: true))
        _ = rig.controller.handle(down(.mute), fine: false)
        #expect(!rig.volume.muted)
        #expect(rig.readings.all.last == HUDReading(target: .volume, level: 0.5, muted: false))
    }

    @Test("Volume up on a muted Mac unmutes without changing the level")
    func upUnmutes() {
        let rig = Rig()
        rig.volume.muted = true
        _ = rig.controller.handle(down(.volumeUp), fine: false)
        #expect(!rig.volume.muted)
        #expect(rig.volume.value == 0.5)
    }

    @Test("Volume down on a muted Mac stays muted")
    func downStaysMuted() {
        let rig = Rig()
        rig.volume.muted = true
        #expect(rig.controller.handle(down(.volumeDown), fine: false) == .swallow)
        #expect(rig.volume.muted)
        #expect(rig.volume.value == 0.5)
        #expect(rig.readings.all.last?.muted == true)
    }

    @Test("Volume keys pass through when the device has no settable volume")
    func volumeUnavailable() {
        let rig = Rig()
        rig.volume.available = false
        #expect(rig.controller.handle(down(.volumeUp), fine: false) == .pass)
        #expect(rig.controller.handle(up(.volumeUp), fine: false) == .pass)
        #expect(rig.readings.all.isEmpty)
    }

    @Test("Mute passes through when the device cannot be muted")
    func muteUnavailable() {
        let rig = Rig()
        rig.volume.mutable = false
        #expect(rig.controller.handle(down(.mute), fine: false) == .pass)
        // Volume itself still works.
        #expect(rig.controller.handle(down(.volumeUp), fine: false) == .swallow)
    }

    @Test("Brightness steps the display and reports it")
    func brightness() {
        let rig = Rig()
        rig.display.value = 0.25
        #expect(rig.controller.handle(down(.brightnessUp), fine: false) == .swallow)
        #expect(rig.display.value == Float(5) / 16)
        #expect(rig.readings.all == [HUDReading(target: .brightness, level: Float(5) / 16, muted: false)])
    }

    @Test("Brightness keys pass through without a built-in display")
    func brightnessUnavailable() {
        let rig = Rig()
        rig.display.available = false
        #expect(rig.controller.handle(down(.brightnessDown), fine: false) == .pass)
        #expect(rig.controller.handle(up(.brightnessDown), fine: false) == .pass)
        #expect(rig.readings.all.isEmpty)
    }

    @Test("A write that fails passes the key through, so macOS still answers")
    func failedWrite() {
        let rig = Rig()
        rig.display.failsToSet = true
        #expect(rig.controller.handle(down(.brightnessUp), fine: false) == .pass)
        #expect(rig.readings.all.isEmpty)
    }

    @Test("Keyboard light keys work, and pass through when missing")
    func keyboardLight() {
        let rig = Rig()
        rig.keyboard.value = 0
        #expect(rig.controller.handle(down(.keyboardLightUp), fine: false) == .swallow)
        #expect(rig.keyboard.value == Float(1) / 16)
        #expect(rig.readings.all.last?.target == .keyboardLight)

        rig.keyboard.available = false
        #expect(rig.controller.handle(down(.keyboardLightUp), fine: false) == .pass)
    }

    @Test("Each backend is judged on its own")
    func independent() {
        let rig = Rig()
        rig.display.available = false
        #expect(rig.controller.handle(down(.brightnessUp), fine: false) == .pass)
        #expect(rig.controller.handle(down(.volumeUp), fine: false) == .swallow)
        #expect(rig.controller.handle(down(.keyboardLightUp), fine: false) == .swallow)
    }

    // MARK: Volume changed elsewhere

    @Test("A volume change from elsewhere shows the HUD")
    func externalChange() {
        let rig = Rig()
        rig.volume.value = 0.8
        rig.controller.volumeMayHaveChanged()
        #expect(rig.readings.all == [HUDReading(target: .volume, level: 0.8, muted: false)])
    }

    @Test("Our own change does not show the HUD a second time")
    func ownChangeIgnored() {
        let rig = Rig()
        _ = rig.controller.handle(down(.volumeUp), fine: false)
        rig.controller.volumeMayHaveChanged()
        #expect(rig.readings.all.count == 1)
    }

    @Test("A repeated notification for the same value is ignored")
    func repeatedNotification() {
        let rig = Rig()
        rig.volume.value = 0.8
        rig.controller.volumeMayHaveChanged()
        rig.controller.volumeMayHaveChanged()
        #expect(rig.readings.all.count == 1)
    }

    @Test("Muting from elsewhere shows an empty bar")
    func externalMute() {
        let rig = Rig()
        rig.volume.muted = true
        rig.controller.volumeMayHaveChanged()
        #expect(rig.readings.all == [HUDReading(target: .volume, level: 0, muted: true)])
    }

    @Test("Switching output device re-baselines without showing the HUD")
    func deviceChange() {
        let rig = Rig()
        rig.volume.value = 0.2 // the new device's volume
        rig.controller.resync()
        rig.controller.volumeMayHaveChanged()
        #expect(rig.readings.all.isEmpty)
        rig.volume.value = 0.3
        rig.controller.volumeMayHaveChanged()
        #expect(rig.readings.all.count == 1)
    }
}

// MARK: - Feature

@MainActor
@Suite("System HUD feature")
struct SystemHUDFeatureTests {
    private func backends() -> SystemHUDFeature.Backends { (FakeVolume(), FakeLevel(), FakeLevel()) }

    @Test("It follows the replace-system-HUD setting")
    func setting() {
        let feature = SystemHUDFeature(makeTap: { FakeTap() }, isTrusted: { true }, makeBackends: backends, requestTrust: {})
        var settings = IslandSettings()
        settings.replacesSystemHUD = false
        #expect(!feature.isEnabled(in: settings))
        settings.replacesSystemHUD = true
        #expect(feature.isEnabled(in: settings))
    }

    @Test("Without Accessibility no tap is created, so macOS keeps its HUD")
    func noAccessibility() {
        let tap = FakeTap()
        let feature = SystemHUDFeature(makeTap: { tap }, isTrusted: { false }, makeBackends: backends, requestTrust: {})
        feature.start(center: IslandCenter())
        #expect(!tap.started)
        feature.stop()
    }

    @Test("A tap that cannot be created leaves everything alone")
    func tapFails() {
        let tap = FakeTap()
        tap.canStart = false
        let feature = SystemHUDFeature(makeTap: { tap }, isTrusted: { true }, makeBackends: backends, requestTrust: {})
        feature.start(center: IslandCenter())
        #expect(!tap.started)
        feature.stop()
    }

    @Test("A handled key posts one replaceable HUD activity, and stop removes the tap")
    func endToEnd() {
        let tap = FakeTap()
        let center = IslandCenter()
        let feature = SystemHUDFeature(makeTap: { tap }, isTrusted: { true }, makeBackends: backends, requestTrust: {})
        feature.start(center: center)
        #expect(tap.started)

        #expect(tap.handler?(down(.volumeUp), []) == .swallow)
        #expect(tap.handler?(down(.volumeUp), []) == .swallow)
        #expect(center.activities.count == 1)
        let activity = center.activities["hud"]
        #expect(activity?.kind == .hud)
        // The level bar lives in the detail row under the notch now, so the
        // wings themselves stay narrow: glyph left, percentage right.
        #expect(activity?.wide == false)
        #expect(activity?.detail != nil)
        let remaining = activity?.expiresAt?.timeIntervalSinceNow ?? 0
        #expect(remaining > 1.0 && remaining <= 1.6)

        feature.stop()
        #expect(!tap.started)
        #expect(tap.stopCount == 1)
        #expect(center.activities["hud"] == nil)
    }

    @Test("Starting twice installs one tap")
    func startTwice() {
        var made = 0
        let feature = SystemHUDFeature(makeTap: { made += 1; return FakeTap() }, isTrusted: { true }, makeBackends: backends, requestTrust: {})
        let center = IslandCenter()
        feature.start(center: center)
        feature.start(center: center)
        #expect(made == 1)
        feature.stop()
    }
}
