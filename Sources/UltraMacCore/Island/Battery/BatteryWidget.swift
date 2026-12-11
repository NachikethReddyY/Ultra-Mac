import IOKit.ps
import Observation
import SwiftUI

/// The battery as the Home widget shows it: the snapshot, plus what IOKit
/// says about time left. Built from one power-source description.
struct BatteryWidgetState: Equatable, Sendable {
    var percent: Int
    var onAC: Bool
    var isCharging: Bool
    /// IOKit reports full while the adapter is connected and charging has stopped.
    var isCharged: Bool
    /// Minutes until empty on battery, or until full while charging. Nil while macOS is still working it out.
    var minutes: Int?

    init(percent: Int, onAC: Bool, isCharging: Bool, isCharged: Bool = false, minutes: Int? = nil) {
        self.percent = percent
        self.onAC = onAC
        self.isCharging = isCharging
        self.isCharged = isCharged
        self.minutes = minutes
    }

    /// Nil for anything that is not the built-in battery.
    init?(description: [String: Any]) {
        guard let base = BatterySnapshot(description: description) else { return nil }
        percent = base.percent
        onAC = base.onAC
        isCharging = base.isCharging
        isCharged = (description[kIOPSIsChargedKey] as? Bool) ?? false
        let key = base.isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
        // IOKit uses -1 while it is still estimating.
        if !base.onAC || base.isCharging, let value = description[key] as? Int, value > 0 {
            minutes = value
        } else {
            minutes = nil
        }
    }
}

/// The words, colours and level for the battery card. Pure, for tests.
enum BatteryWidgetLogic {
    enum Level: Equatable, Sendable { case normal, low, critical }

    static func level(percent: Int) -> Level {
        if percent < 10 { return .critical }
        if percent < 20 { return .low }
        return .normal
    }

    /// Green while powered, yellow under 20%, red under 10%.
    static func tint(for state: BatteryWidgetState) -> Color {
        guard !state.onAC else { return IslandStyle.green }
        switch level(percent: state.percent) {
        case .normal: return IslandStyle.green
        case .low: return Color(red: 1.0, green: 0.82, blue: 0.22)
        case .critical: return Color(red: 1.0, green: 0.30, blue: 0.30)
        }
    }

    /// The first line under the bar.
    static func status(for state: BatteryWidgetState) -> String {
        if state.isCharging { return "Charging" }
        if state.onAC { return state.isCharged || state.percent >= 100 ? "Charged" : "Plugged in" }
        return "On battery"
    }

    /// The second line: time left or until full, when IOKit knows.
    static func detail(for state: BatteryWidgetState) -> String? {
        guard let minutes = state.minutes else { return nil }
        let time = duration(minutes: minutes)
        return state.isCharging ? "\(time) to full" : "\(time) left"
    }

    /// "45 min", "1 h 20 min", "2 h".
    static func duration(minutes: Int) -> String {
        let minutes = max(0, minutes)
        guard minutes >= 60 else { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// The part of the bar to fill, never an invisible sliver.
    static func fill(percent: Int) -> Double {
        let clamped = Double(min(100, max(0, percent))) / 100
        return percent > 0 ? max(0.06, clamped) : 0
    }
}

/// Watches the power sources for the widget, through IOKit's own notification
/// (no timer), and publishes the battery's state.
@MainActor
@Observable
final class BatteryWidgetModel {
    private(set) var state: BatteryWidgetState?
    @ObservationIgnored private var source: CFRunLoopSource?

    func start() {
        guard source == nil else { return }
        state = Self.read()
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let unmanaged = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let model = Unmanaged<BatteryWidgetModel>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { model.refresh() }
        }, context) else { return }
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
    }

    private func refresh() {
        let next = Self.read()
        if next != state { state = next }
    }

    private static func read() -> BatteryWidgetState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let state = BatteryWidgetState(description: description)
            else { continue }
            return state
        }
        return nil
    }
}

/// The Home battery card: a big percentage, a bar and a line on power.
@MainActor
enum BatteryWidget {
    static let id = "home.battery"
    private static var model: BatteryWidgetModel?
    private static var center: IslandCenter?

    static func register(in center: IslandCenter) {
        let model = self.model ?? BatteryWidgetModel()
        self.model = model
        self.center = center
        model.start()
        center.register(widget: IslandWidget(id: id, title: "Battery", symbol: "battery.100percent", order: 30) {
            BatteryWidgetView(model: model)
        })
    }

    /// Removes the card and stops watching the power sources.
    static func unregister() {
        center?.unregister(widget: id)
        model?.stop()
        model = nil
        center = nil
    }
}

private struct BatteryWidgetView: View {
    let model: BatteryWidgetModel

    var body: some View {
        if let state = model.state {
            card(state)
        } else {
            WidgetQuietState(symbol: "powerplug.fill", title: "No battery", detail: "Plugged in")
        }
    }

    private func card(_ state: BatteryWidgetState) -> some View {
        let tint = BatteryWidgetLogic.tint(for: state)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(state.percent)")
                    .font(IslandStyle.figure)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text("%")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(IslandStyle.secondary)
                Spacer(minLength: 0)
                if state.isCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(tint)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            bar(state, tint: tint)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 1) {
                Text(BatteryWidgetLogic.status(for: state))
                    .font(IslandStyle.title)
                    .foregroundStyle(tint)
                if let detail = BatteryWidgetLogic.detail(for: state) {
                    Text(detail)
                        .font(IslandStyle.caption)
                        .foregroundStyle(IslandStyle.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.snappy(duration: 0.3), value: state)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(state.percent) percent, \(BatteryWidgetLogic.status(for: state))")
    }

    private func bar(_ state: BatteryWidgetState, tint: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Capsule()
                    .fill(tint)
                    .frame(width: proxy.size.width * BatteryWidgetLogic.fill(percent: state.percent))
            }
        }
        .frame(height: 16)
    }
}
