import AppKit
import SwiftUI

/// The two kinds of countdown the dial sets, each with its own colour and
/// remembered length.
enum TimerMode: String, CaseIterable, Identifiable {
    case focus
    case rest

    var id: String { rawValue }
    var title: String { self == .focus ? "Focus" : "Break" }
    var tint: Color { self == .focus ? Color(red: 1.0, green: 0.62, blue: 0.18) : Color(red: 0.35, green: 0.85, blue: 0.62) }
    var defaultMinutes: Int { self == .focus ? 25 : 5 }
    var defaultsKey: String { "funmac.island.timers.\(rawValue)Minutes" }
}

/// Settings the timer tab keeps for itself.
enum TimerPreferences {
    static let mutedKey = "funmac.island.timers.muted"

    static var isMuted: Bool {
        get { UserDefaults.standard.bool(forKey: mutedKey) }
        set { UserDefaults.standard.set(newValue, forKey: mutedKey) }
    }

    static func minutes(for mode: TimerMode) -> Int {
        let stored = UserDefaults.standard.integer(forKey: mode.defaultsKey)
        return MinuteDialMath.range.contains(stored) ? stored : mode.defaultMinutes
    }

    static func setMinutes(_ minutes: Int, for mode: TimerMode) {
        UserDefaults.standard.set(minutes, forKey: mode.defaultsKey)
    }
}

/// The dial's numbers, kept apart from the view so they can be tested.
enum MinuteDialMath {
    static let range = 1...120
    /// Points between two minute ticks.
    static let spacing: CGFloat = 11.8

    /// The continuous value under the centre line while dragging.
    static func value(start: Int, translation: CGFloat) -> Double {
        let raw = Double(start) - Double(translation / spacing)
        return min(Double(range.upperBound), max(Double(range.lowerBound), raw))
    }

    /// The whole minute nearest a value, inside the range.
    static func snap(_ value: Double) -> Int {
        min(range.upperBound, max(range.lowerBound, Int(value.rounded())))
    }

    /// The minute drawn at `x` when `value` sits under the centre `center`.
    static func minute(atX x: CGFloat, center: CGFloat, value: Double) -> Int {
        snap(value + Double((x - center) / spacing))
    }
}

/// The open island's timer page: Focus or Break, a minute dial, and a large
/// countdown. The running-timers list sits behind the stopwatch button.
struct TimerDeckView: View {
    let store: TimerStore
    @State private var mode: TimerMode = .focus
    @State private var minutes = TimerPreferences.minutes(for: .focus)
    @State private var muted = TimerPreferences.isMuted
    @State private var showsList = false

    /// The timer this page shows and controls: the soonest one, or a paused one.
    private var primary: TimerItem? {
        store.engine.activityTimer() ?? store.timers.last
    }

    var body: some View {
        VStack(spacing: 6) {
            if showsList {
                listHeader
                RunningTimers(store: store)
            } else {
                modePicker
                MinuteDial(minutes: $minutes, tint: mode.tint)
                    .frame(height: 74)
                    .onChange(of: minutes) { _, new in TimerPreferences.setMinutes(new, for: mode) }
            }
            controls
        }
        .animation(.snappy(duration: 0.25), value: showsList)
    }

    // MARK: Pieces

    private var modePicker: some View {
        HStack(spacing: 8) {
            ForEach(TimerMode.allCases) { item in
                let selected = item == mode
                Button {
                    withAnimation(.snappy(duration: 0.3)) {
                        mode = item
                        minutes = TimerPreferences.minutes(for: item)
                    }
                } label: {
                    Text(item.title)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(selected ? item.tint : .white.opacity(0.75))
                        .padding(.horizontal, 14)
                        .frame(height: 26)
                        .background(Capsule().fill(selected ? item.tint.opacity(0.28) : .white.opacity(0.12)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var listHeader: some View {
        HStack {
            Text("Running").font(.system(size: 13, weight: .bold, design: .rounded))
            Spacer()
            Button("Pomodoro 25 · 5") { store.startPomodoro() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(TimerMode.rest.tint)
        }
        .frame(height: 26)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            primaryButton
            if let primary {
                circleButton("stop.fill", label: "Stop timer") { store.cancel(primary.id) }
            }
            circleButton(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", label: muted ? "Unmute" : "Mute") {
                muted.toggle()
                TimerPreferences.isMuted = muted
            }
            circleButton(showsList ? "dial.medium.fill" : "stopwatch.fill", label: showsList ? "Show dial" : "Show timers", badge: store.timers.count > 1 ? store.timers.count : nil) {
                showsList.toggle()
            }
            Spacer(minLength: 4)
            clock
        }
        .frame(height: 44)
    }

    @ViewBuilder
    private var primaryButton: some View {
        let tint = mode.tint
        let (title, action): (String, () -> Void) = {
            if let primary {
                return primary.isRunning ? ("Pause", { store.pause(primary.id) }) : ("Resume", { store.resume(primary.id) })
            }
            return ("Start Timer", { store.startCountdown(minutes: minutes, label: mode.title) })
        }()
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .frame(width: 128, height: 40)
                .background(Capsule().fill(tint.opacity(0.26)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .contentTransition(.interpolate)
    }

    private func circleButton(_ symbol: String, label: String, badge: Int? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 40, height: 40)
                .background(Circle().fill(.white.opacity(0.16)))
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        Text("\(badge)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(3)
                            .background(Circle().fill(mode.tint))
                            .offset(x: 2, y: -2)
                    }
                }
                .contentShape(Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    /// The selected length while idle; the live countdown while a timer runs.
    private var clock: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = primary?.remaining(at: context.date) ?? TimeInterval(minutes * 60)
            Text(TimerFormat.clock(seconds))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(mode.tint)
                .opacity(primary?.isRunning == false ? 0.6 : 1)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: seconds)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

/// A horizontal ruler of minutes. Drag it, or click a tick, to choose; labels
/// every five minutes, the chosen tick lit, fading towards the edges.
struct MinuteDial: View {
    @Binding var minutes: Int
    let tint: Color
    @State private var dragStart: Int?
    @State private var liveValue: Double?
    @State private var scrollStart: Int?
    @State private var scrollTranslation: CGFloat = 0
    @State private var scrollSettle: Task<Void, Never>?

    var body: some View {
        GeometryReader { proxy in
            let center = proxy.size.width / 2
            let value = liveValue ?? Double(minutes)
            ZStack(alignment: .top) {
                Canvas { context, size in
                    draw(in: &context, size: size, center: center, value: value)
                }
                Triangle()
                    .fill(tint)
                    .frame(width: 13, height: 10)
                    .offset(y: size(proxy).height - 10)
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.14),
                        .init(color: .black, location: 0.86),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .leading, endPoint: .trailing
                )
            }
            .contentShape(Rectangle())
            .background(ScrollCatcher { delta in scrolled(by: delta) })
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let start = dragStart ?? minutes
                        dragStart = start
                        let next = MinuteDialMath.value(start: start, translation: drag.translation.width)
                        liveValue = next
                        let snapped = MinuteDialMath.snap(next)
                        if snapped != minutes {
                            minutes = snapped
                            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                        }
                    }
                    .onEnded { drag in
                        if abs(drag.translation.width) < 3, let start = dragStart {
                            // A click: jump to the tick under the pointer.
                            minutes = MinuteDialMath.minute(atX: drag.location.x, center: center, value: Double(start))
                        }
                        dragStart = nil
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { liveValue = nil }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Minutes")
            .accessibilityValue("\(minutes)")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: minutes = min(MinuteDialMath.range.upperBound, minutes + 1)
                case .decrement: minutes = max(MinuteDialMath.range.lowerBound, minutes - 1)
                @unknown default: break
                }
            }
        }
        .animation(liveValue == nil ? .spring(response: 0.35, dampingFraction: 0.85) : nil, value: minutes)
    }

    private func size(_ proxy: GeometryProxy) -> CGSize { proxy.size }

    /// A two-finger swipe moves the ruler like a drag; momentum carries it on,
    /// and it settles on a whole minute once the fingers and momentum stop.
    private func scrolled(by delta: CGFloat) {
        let start = scrollStart ?? minutes
        scrollStart = start
        scrollTranslation += delta
        let next = MinuteDialMath.value(start: start, translation: scrollTranslation)
        liveValue = next
        let snapped = MinuteDialMath.snap(next)
        if snapped != minutes {
            minutes = snapped
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        scrollSettle?.cancel()
        scrollSettle = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            scrollStart = nil
            scrollTranslation = 0
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { liveValue = nil }
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, center: CGFloat, value: Double) {
        let spacing = MinuteDialMath.spacing
        let tickTop: CGFloat = 26
        let tickHeight = max(10, size.height - tickTop - 14)
        let reach = Int((size.width / 2) / spacing) + 2
        let selected = MinuteDialMath.snap(value)
        let low = max(MinuteDialMath.range.lowerBound, Int(value) - reach)
        let high = min(MinuteDialMath.range.upperBound, Int(value) + reach)
        guard low <= high else { return }
        for minute in low...high {
            let offset = Double(minute) - value
            let x = center + CGFloat(offset) * spacing
            let distance = abs(offset)
            // Ticks up to the chosen minute are lit, warming to white near it.
            let color: Color
            if minute == selected {
                color = .white
            } else if minute < selected {
                color = distance < 3 ? tint.mix(with: .white, by: 0.55 - distance * 0.15) : tint.opacity(max(0.35, 1 - distance / 40))
            } else {
                color = tint.opacity(max(0.18, 0.42 - distance / 60))
            }
            let rect = CGRect(x: x - 1.5, y: tickTop, width: 3, height: tickHeight)
            context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color))

            if minute % 5 == 0 {
                let near = distance < 2.5
                let label = Text("\(minute)")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(near ? Color.white : tint.opacity(minute < selected ? 0.85 : 0.45))
                context.draw(context.resolve(label), at: CGPoint(x: x, y: 10), anchor: .center)
            }
        }
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Hands horizontal scrolls over its area to `onScroll`, as a drag distance in
/// points: positive moves the ruler right. Trackpad swipes are used as they
/// are; a mouse wheel turns one minute per notch. Vertical swipes pass on, so
/// swiping up still closes the island.
private struct ScrollCatcher: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onScroll = onScroll
    }

    final class CatcherView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point) else { return event }
                if event.hasPreciseScrollingDeltas {
                    // Mostly sideways: ours. Mostly up or down: leave it to the island.
                    guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) || event.momentumPhase != [] else { return event }
                    guard event.scrollingDeltaX != 0 else { return nil }
                    self.onScroll?(event.scrollingDeltaX)
                } else {
                    let step = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.scrollingDeltaX
                    guard step != 0 else { return nil }
                    self.onScroll?(step > 0 ? -MinuteDialMath.spacing : MinuteDialMath.spacing)
                }
                return nil
            }
        }

        override func removeFromSuperview() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            super.removeFromSuperview()
        }
    }
}
