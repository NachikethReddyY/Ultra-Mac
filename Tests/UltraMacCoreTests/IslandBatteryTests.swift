import Foundation
import IOKit.ps
import Testing
@testable import UltraMacCore

private func snap(_ percent: Int, ac: Bool = false) -> BatterySnapshot {
    BatterySnapshot(percent: percent, onAC: ac, isCharging: ac)
}

struct BatteryTransitionTests {
    @Test func firstReadingSaysNothing() {
        #expect(BatteryTransitions.events(from: nil, to: snap(5)).isEmpty)
    }

    @Test func pluggingAndUnplugging() {
        #expect(BatteryTransitions.events(from: snap(50), to: snap(50, ac: true)) == [.pluggedIn])
        #expect(BatteryTransitions.events(from: snap(50, ac: true), to: snap(50)) == [.unplugged])
    }

    @Test func crossingTwentyAndTenFiresOnce() {
        #expect(BatteryTransitions.events(from: snap(21), to: snap(20)) == [.low(threshold: 20)])
        #expect(BatteryTransitions.events(from: snap(20), to: snap(19)).isEmpty)
        #expect(BatteryTransitions.events(from: snap(11), to: snap(10)) == [.low(threshold: 10)])
        #expect(BatteryTransitions.events(from: snap(10), to: snap(9)).isEmpty)
    }

    @Test func aBigDropReportsTheLowerThreshold() {
        #expect(BatteryTransitions.events(from: snap(25), to: snap(9)) == [.low(threshold: 10)])
    }

    @Test func noLowNoticeWhileChargingOrUnchanged() {
        #expect(BatteryTransitions.events(from: snap(21, ac: true), to: snap(19, ac: true)).isEmpty)
        #expect(BatteryTransitions.events(from: snap(50), to: snap(50)).isEmpty)
        // Unplugging at a low level is just an unplug notice.
        #expect(BatteryTransitions.events(from: snap(15, ac: true), to: snap(15)) == [.unplugged])
    }

    @Test func crossingAgainAfterChargingFiresAgain() {
        var events = BatteryTransitions.events(from: snap(21), to: snap(20))
        events += BatteryTransitions.events(from: snap(20), to: snap(60, ac: true))
        events += BatteryTransitions.events(from: snap(60, ac: true), to: snap(60))
        events += BatteryTransitions.events(from: snap(21), to: snap(20))
        #expect(events == [.low(threshold: 20), .pluggedIn, .unplugged, .low(threshold: 20)])
    }
}

struct BatterySnapshotTests {
    @Test func readsAnIOKitDescription() {
        let description: [String: Any] = [
            kIOPSTypeKey: kIOPSInternalBatteryType,
            kIOPSCurrentCapacityKey: 42,
            kIOPSMaxCapacityKey: 100,
            kIOPSPowerSourceStateKey: kIOPSACPowerValue,
            kIOPSIsChargingKey: true,
        ]
        let snapshot = BatterySnapshot(description: description)
        #expect(snapshot == BatterySnapshot(percent: 42, onAC: true, isCharging: true))
    }

    @Test func onBatteryAndScaledCapacity() {
        let description: [String: Any] = [
            kIOPSTypeKey: kIOPSInternalBatteryType,
            kIOPSCurrentCapacityKey: 3000,
            kIOPSMaxCapacityKey: 6000,
            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
        ]
        #expect(BatterySnapshot(description: description) == BatterySnapshot(percent: 50, onAC: false, isCharging: false))
    }

    @Test func ignoresOtherPowerSources() {
        #expect(BatterySnapshot(description: [kIOPSTypeKey: "UPS", kIOPSCurrentCapacityKey: 5, kIOPSMaxCapacityKey: 10]) == nil)
        #expect(BatterySnapshot(description: [:]) == nil)
    }

    @Test func glyphs() {
        #expect(BatteryGlyph.symbol(percent: 100, charging: false) == "battery.100percent")
        #expect(BatteryGlyph.symbol(percent: 100, charging: true) == "battery.100percent.bolt")
        #expect(BatteryGlyph.symbol(percent: 55, charging: true) == "battery.50percent")
        #expect(BatteryGlyph.symbol(percent: 10, charging: false) == "battery.0percent")
        #expect(BatteryGlyph.symbol(percent: 20, charging: false) == "battery.25percent")
    }
}

struct BluetoothAudioTests {
    @Test func audioClass() {
        #expect(BluetoothAudio.isAudio(majorClass: 0x04))
        #expect(!BluetoothAudio.isAudio(majorClass: 0x05))
    }

    @Test func symbolsAndTitles() {
        #expect(BluetoothAudio.symbol(forName: "Sam’s AirPods Pro") == "airpodspro")
        #expect(BluetoothAudio.symbol(forName: "AirPods Max") == "airpodsmax")
        #expect(BluetoothAudio.symbol(forName: "AirPods") == "airpods")
        #expect(BluetoothAudio.symbol(forName: "WH-1000XM5") == "headphones")
        #expect(BluetoothAudio.symbol(forName: "JBL Speaker") == "hifispeaker")
        #expect(BluetoothAudio.title(forName: "AirPods") == "AirPods connected")
        #expect(BluetoothAudio.title(forName: nil) == "Headphones connected")
        #expect(BluetoothAudio.title(forName: "A very long device name indeed") == "A very long device… connected")
    }
}
