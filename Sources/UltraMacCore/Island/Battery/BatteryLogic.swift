import Foundation
import IOKit.ps

/// The battery at one moment.
struct BatterySnapshot: Equatable, Sendable {
    /// 0...100.
    var percent: Int
    /// True when the power adapter is connected.
    var onAC: Bool
    var isCharging: Bool

    /// Reads one power source description from IOKit. Returns nil for anything
    /// that is not the built-in battery, or has no usable level.
    init?(description: [String: Any]) {
        guard (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
              let current = description[kIOPSCurrentCapacityKey] as? Int,
              let max = description[kIOPSMaxCapacityKey] as? Int, max > 0
        else { return nil }
        percent = Swift.min(100, Swift.max(0, Int((Double(current) / Double(max) * 100).rounded())))
        onAC = (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        isCharging = (description[kIOPSIsChargingKey] as? Bool) ?? false
    }

    init(percent: Int, onAC: Bool, isCharging: Bool) {
        self.percent = percent
        self.onAC = onAC
        self.isCharging = isCharging
    }
}

/// Something worth telling the user about the battery.
enum BatteryEvent: Equatable, Sendable {
    case pluggedIn
    case unplugged
    /// Fell to this percent (20 or 10) while on battery.
    case low(threshold: Int)
}

enum BatteryTransitions {
    static let thresholds = [20, 10]

    /// What changed between two snapshots. Each threshold fires once per
    /// downward crossing, because it needs the earlier level to be above it.
    static func events(from old: BatterySnapshot?, to new: BatterySnapshot) -> [BatteryEvent] {
        guard let old else { return [] }
        if old.onAC != new.onAC { return [new.onAC ? .pluggedIn : .unplugged] }
        guard !old.onAC, !new.onAC else { return [] }
        // If the level jumped past both, only the lower one matters.
        if let crossed = thresholds.last(where: { old.percent > $0 && new.percent <= $0 }) {
            return [.low(threshold: crossed)]
        }
        return []
    }
}

enum BatteryGlyph {
    /// An SF Symbol for the level, with a bolt while charging.
    static func symbol(percent: Int, charging: Bool) -> String {
        let level: Int
        switch percent {
        case ..<13: level = 0
        case ..<38: level = 25
        case ..<63: level = 50
        case ..<88: level = 75
        default: level = 100
        }
        return "battery.\(level)percent" + (charging && level == 100 ? ".bolt" : "")
    }
}

enum BluetoothAudio {
    /// Bluetooth "major device class" for audio and video devices.
    static let audioMajorClass: UInt32 = 0x04

    static func isAudio(majorClass: UInt32) -> Bool { majorClass == audioMajorClass }

    /// An SF Symbol that suits the device, guessed from its name.
    static func symbol(forName name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("speaker") || lower.contains("homepod") { return "hifispeaker" }
        return "headphones"
    }

    static func title(forName name: String?, limit: Int = 20) -> String {
        let clean = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = clean.isEmpty ? "Headphones" : clean
        let short = shown.count > limit ? String(shown.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…" : shown
        return "\(short) connected"
    }
}
