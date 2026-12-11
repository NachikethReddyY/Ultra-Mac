import AppKit
import OSLog
import SwiftUI

/// Timers for the island: presets and a Pomodoro in the open island, and a
/// countdown beside the notch while one runs.
@MainActor
final class TimersFeature: IslandFeature {
    static let tabID = "timers"
    static let activityID = "timer"
    static let doneActivityID = "timer.done"

    private var center: IslandCenter?
    private var store: TimerStore?
    private var wakeTimer: Timer?
    private var shownTimerID: UUID?
    private static let log = Logger(subsystem: "com.funmac.app", category: "Island")

    func isEnabled(in settings: IslandSettings) -> Bool { settings.showsTimers }

    func start(center: IslandCenter) {
        guard store == nil else { return }
        let store = TimerStore()
        self.center = center
        self.store = store
        store.onChange = { [weak self] in self?.refresh() }
        store.onEvents = { [weak self] events in self?.announce(events) }
        center.register(IslandTab(id: Self.tabID, title: "Timers", symbol: "timer", order: 3) {
            TimersTabView(store: store)
        })
        store.restore()
        refresh()
    }

    func stop() {
        wakeTimer?.invalidate()
        wakeTimer = nil
        center?.end(Self.activityID)
        center?.end(Self.doneActivityID)
        center?.unregister(tab: Self.tabID)
        store?.onChange = nil
        store?.onEvents = nil
        store = nil
        center = nil
        shownTimerID = nil
    }

    /// Updates the live activity and sleeps until the next timer is due.
    private func refresh() {
        guard let store, let center else { return }
        wakeTimer?.invalidate()
        wakeTimer = nil
        if let item = store.engine.activityTimer() {
            // Post again when the timer changes, or its phase does; the views tick themselves.
            let key = "\(item.id)-\(item.phaseIndex)-\(item.endsAt?.timeIntervalSince1970 ?? 0)"
            if postedKey != key {
                center.post(Self.activity(for: item))
                postedKey = key
            }
        } else if postedKey != nil {
            center.end(Self.activityID)
            postedKey = nil
        }
        if let deadline = store.nextDeadline {
            wakeTimer = Timer.scheduledTimer(withTimeInterval: max(0.1, deadline.timeIntervalSinceNow + 0.02), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.store?.tick() }
            }
        }
    }

    private var postedKey: String?

    /// Plays the sound, shows "Time's up" and opens the island on the timers tab.
    private func announce(_ events: [TimerEvent]) {
        guard let center, let event = events.last else { return }
        if let sound = NSSound(named: "Glass") {
            sound.play()
        } else {
            Self.log.notice("The Glass sound is missing; timer finished silently")
            NSSound.beep()
        }
        center.post(.transient(id: Self.doneActivityID, kind: .live, seconds: 6, tabID: Self.tabID, wide: true) {
            Image(systemName: "bell.fill").foregroundStyle(.orange)
        } trailing: {
            Text(event.message)
        })
        center.open(tab: Self.tabID)
    }

    private static func activity(for item: TimerItem) -> IslandActivity {
        let endsAt = item.endsAt ?? Date()
        let length = item.length
        let tint: Color = item.phase.map { if case .work = $0 { Color.orange } else { Color.green } } ?? .orange
        return IslandActivity(
            id: activityID,
            kind: .timer,
            leading: TimerRing(endsAt: endsAt, length: length, tint: tint, size: 16),
            trailing: TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(TimerFormat.clock(endsAt.timeIntervalSince(context.date)))
                    .monospacedDigit()
            },
            wide: true,
            tabID: tabID
        )
    }
}

/// A small ring that fills as a timer runs, with a timer glyph in the middle.
private struct TimerRing: View {
    let endsAt: Date
    let length: TimeInterval
    let tint: Color
    let size: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, endsAt.timeIntervalSince(context.date))
            let progress = length > 0 ? min(1, max(0, 1 - remaining / length)) : 1
            ZStack {
                Circle().stroke(.white.opacity(0.2), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: "timer")
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(tint)
            }
            .frame(width: size, height: size)
        }
    }
}

// MARK: - Tab

private struct TimersTabView: View {
    let store: TimerStore
    @State private var customMinutes = 15

    private static let presets = [1, 3, 5, 10, 15, 25]

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(Self.presets, id: \.self) { minutes in
                        chip("\(minutes) min") { store.startCountdown(minutes: minutes) }
                    }
                }
                chip("Pomodoro  25 · 5", symbol: "leaf.fill", tint: .green) { store.startPomodoro() }
                HStack(spacing: 8) {
                    stepButton("minus", up: false)
                    Text("\(customMinutes) min")
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .frame(minWidth: 56)
                    stepButton("plus", up: true)
                    Spacer(minLength: 0)
                    Button("Start") { store.startCountdown(minutes: customMinutes) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .tint(.orange)
                }
            }
            .frame(width: 230)

            RunningTimers(store: store)
                .frame(maxWidth: .infinity)
        }
    }

    private func chip(_ title: String, symbol: String? = nil, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.system(size: 12, weight: .semibold))
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(tint == .white ? 0.14 : 0.25)))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private func stepButton(_ symbol: String, up: Bool) -> some View {
        Button {
            customMinutes = TimerStepper.step(customMinutes, up: up)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(.white.opacity(0.14)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(up ? "More minutes" : "Fewer minutes")
    }
}

private struct RunningTimers: View {
    let store: TimerStore

    var body: some View {
        if store.timers.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "timer").font(.title2)
                Text("No timers running").font(.callout)
            }
            .foregroundStyle(.white.opacity(0.55))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(store.timers) { timer in
                        TimerRow(timer: timer, store: store)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}

private struct TimerRow: View {
    let timer: TimerItem
    let store: TimerStore

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(timer.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(TimerFormat.clock(timer.remaining(at: context.date)))
                        .font(.system(size: 20, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(timer.isRunning ? .white : .white.opacity(0.5))
                }
            }
            Spacer(minLength: 4)
            iconButton(timer.isRunning ? "pause.fill" : "play.fill", label: timer.isRunning ? "Pause" : "Resume") {
                if timer.isRunning { store.pause(timer.id) } else { store.resume(timer.id) }
            }
            iconButton("xmark", label: "Cancel") { store.cancel(timer.id) }
        }
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 24, height: 24)
                .background(Circle().fill(.white.opacity(0.14)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
