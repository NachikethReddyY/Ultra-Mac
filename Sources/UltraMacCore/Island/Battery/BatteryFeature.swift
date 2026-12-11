import AppKit
import IOBluetooth
import IOKit.ps
import OSLog
import SwiftUI

/// Battery and headphone notices for the island: a short note beside the notch
/// when the charger is plugged in or out, when the battery runs low, and when
/// Bluetooth headphones or AirPods connect.
@MainActor
final class BatteryFeature: IslandFeature {
    private var monitor: PowerMonitor?
    private var bluetooth: BluetoothWatcher?

    func isEnabled(in settings: IslandSettings) -> Bool { settings.showsBattery }

    func start(center: IslandCenter) {
        guard monitor == nil else { return }
        BatteryWidget.register(in: center)
        let monitor = PowerMonitor(center: center)
        self.monitor = monitor
        monitor.start()
        let bluetooth = BluetoothWatcher(center: center)
        self.bluetooth = bluetooth
        bluetooth.start()
    }

    func stop() {
        BatteryWidget.unregister()
        monitor?.stop()
        monitor = nil
        bluetooth?.stop()
        bluetooth = nil
    }
}

private let batteryLog = Logger(subsystem: "com.funmac.app", category: "Island")

// MARK: - Power

/// Watches the internal battery through IOKit power-source notifications.
@MainActor
private final class PowerMonitor {
    static let activityID = "battery"
    static let noticeSeconds: TimeInterval = 3

    private let center: IslandCenter
    private var source: CFRunLoopSource?
    private var last: BatterySnapshot?

    init(center: IslandCenter) { self.center = center }

    func start() {
        last = Self.readBattery()
        guard last != nil else {
            batteryLog.notice("No internal battery found; battery notices are off")
            return
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let unmanaged = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }, context) else {
            batteryLog.error("Could not watch power sources")
            return
        }
        let source = unmanaged.takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.source = source
    }

    func stop() {
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        source = nil
        center.end(Self.activityID)
    }

    private func refresh() {
        guard let now = Self.readBattery() else { return }
        let events = BatteryTransitions.events(from: last, to: now)
        last = now
        // Show the most important one if several arrive together.
        guard let event = events.last else { return }
        center.post(Self.activity(for: event, snapshot: now))
    }

    private static func readBattery() -> BatterySnapshot? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let snapshot = BatterySnapshot(description: description)
            else { continue }
            return snapshot
        }
        return nil
    }

    private static func activity(for event: BatteryEvent, snapshot: BatterySnapshot) -> IslandActivity {
        let percent = snapshot.percent
        let charging = snapshot.onAC
        let tint: Color
        let symbol: String
        switch event {
        case .pluggedIn:
            tint = .green
            symbol = "bolt.fill"
        case .unplugged:
            tint = .white
            symbol = "battery.100percent"
        case .low(let threshold):
            tint = threshold <= 10 ? .red : .orange
            symbol = BatteryGlyph.symbol(percent: percent, charging: false)
        }
        let valueTint: Color = charging ? .green : tint
        return .transient(id: activityID, kind: .notice, seconds: noticeSeconds) {
            Image(systemName: symbol).foregroundStyle(tint)
        } trailing: {
            HStack(spacing: 4) {
                Text("\(percent)%").monospacedDigit()
                Image(systemName: BatteryGlyph.symbol(percent: percent, charging: charging))
                    .font(.system(size: 11))
            }
            .foregroundStyle(valueTint)
        }
    }
}

// MARK: - Bluetooth

/// Says "<name> connected" when a Bluetooth audio device connects.
@MainActor
private final class BluetoothWatcher: NSObject {
    static let activityID = "bluetooth"

    private let center: IslandCenter
    private var notification: IOBluetoothUserNotification?
    private var startedAt = Date.distantFuture
    private var lastShown: [String: Date] = [:]

    init(center: IslandCenter) {
        self.center = center
        super.init()
    }

    func start() {
        startedAt = Date()
        notification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(deviceConnected(_:device:))
        )
        if notification == nil { batteryLog.notice("Bluetooth connect notifications are unavailable") }
    }

    func stop() {
        notification?.unregister()
        notification = nil
        center.end(Self.activityID)
    }

    @objc private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        // Already-connected devices can be reported right after registering.
        guard Date().timeIntervalSince(startedAt) > 1.5 else { return }
        guard BluetoothAudio.isAudio(majorClass: UInt32(device.deviceClassMajor)) else { return }
        let key = device.addressString ?? device.name ?? "device"
        if let shown = lastShown[key], Date().timeIntervalSince(shown) < 5 { return }
        lastShown[key] = Date()

        let name = device.name
        let symbol = BluetoothAudio.symbol(forName: name ?? "")
        let title = BluetoothAudio.title(forName: name)
        center.post(.transient(id: Self.activityID, kind: .notice, seconds: 3, wide: true) {
            Image(systemName: symbol)
        } trailing: {
            Text(title)
        })
    }
}
