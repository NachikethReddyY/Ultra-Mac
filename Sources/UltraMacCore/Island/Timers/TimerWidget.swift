import SwiftUI

/// Rules for the Home timer widget, kept apart from the view for tests.
enum TimerWidgetLogic {
    /// The one-tap starts shown while no timer exists: minutes and the mode they belong to.
    struct QuickStart: Equatable {
        var minutes: Int
        var mode: TimerMode
    }

    static let quickStarts = [QuickStart(minutes: 5, mode: .rest), QuickStart(minutes: 25, mode: .focus)]

    /// True for a break: a Pomodoro break phase, or a countdown started as "Break".
    static func isBreak(_ timer: TimerItem) -> Bool {
        if let phase = timer.phase {
            if case .work = phase { return false }
            return true
        }
        return timer.label == TimerMode.rest.title
    }

    static func tint(for timer: TimerItem) -> Color {
        isBreak(timer) ? IslandStyle.green : IslandStyle.orange
    }

    /// The word above the buttons: "Focus", "Break", "Long break".
    static func caption(for timer: TimerItem) -> String {
        if let phase = timer.phase {
            switch phase {
            case .work: return "Focus"
            case .shortBreak: return "Break"
            case .longBreak: return "Long break"
            }
        }
        return timer.label ?? "Timer"
    }

    /// The timer the card shows: the next to finish, or else a paused one.
    @MainActor
    static func primary(in store: TimerStore) -> TimerItem? {
        store.engine.activityTimer() ?? store.timers.last
    }
}

/// The Home timer card. Idle: two quick starts. Running or paused: a progress
/// ring with the time left, and a pause or resume button.
enum TimerWidget {
    static let id = "home.timer"

    @MainActor
    static func make(store: TimerStore, center: IslandCenter) -> IslandWidget {
        IslandWidget(id: id, title: "Timer", symbol: "timer", order: 20, tabID: TimersFeature.tabID) {
            TimerWidgetView(store: store, center: center)
        }
    }
}

private struct TimerWidgetView: View {
    let store: TimerStore
    let center: IslandCenter

    var body: some View {
        Group {
            if let timer = TimerWidgetLogic.primary(in: store) {
                running(timer)
            } else {
                idle
            }
        }
        .opensTab(TimersFeature.tabID, in: center)
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "timer").font(.system(size: 22, weight: .semibold))
                Text("Timer").font(IslandStyle.title).foregroundStyle(IslandStyle.secondary)
            }
            .foregroundStyle(IslandStyle.orange)
            Spacer(minLength: 0)
            ForEach(TimerWidgetLogic.quickStarts, id: \.minutes) { quick in
                WidgetCapsuleButton(title: "\(quick.minutes) min", tint: quick.mode.tint, fillsWidth: true) {
                    store.startCountdown(minutes: quick.minutes, label: quick.mode.title)
                }
            }
        }
    }

    private func running(_ timer: TimerItem) -> some View {
        let tint = TimerWidgetLogic.tint(for: timer)
        return VStack(spacing: 8) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                ZStack {
                    Circle().stroke(.white.opacity(0.16), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: timer.progress(at: context.date))
                        .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(TimerFormat.clock(timer.remaining(at: context.date)))
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .opacity(timer.isRunning ? 1 : 0.6)
                        .padding(.horizontal, 10)
                }
            }
            .frame(width: 78, height: 78)
            HStack {
                Text(TimerWidgetLogic.caption(for: timer))
                    .font(IslandStyle.title)
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Spacer(minLength: 4)
                IslandCircleButton(timer.isRunning ? "pause.fill" : "play.fill", label: timer.isRunning ? "Pause" : "Resume", size: 30, tint: tint) {
                    if timer.isRunning { store.pause(timer.id) } else { store.resume(timer.id) }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}
