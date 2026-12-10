import SwiftUI

/// A progress ring for scans. Determinate when `progress` is set; otherwise a short
/// arc turns once every 1.2 s. Reduce Motion turns the arc into a spinner.
struct ScanRing: View {
    let progress: Double?
    let tint: Color
    var lineWidth: CGFloat = 6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.15), lineWidth: lineWidth)
            if let progress {
                let fraction = min(max(progress, 0), 1)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(AngularGradient(colors: [tint.opacity(0.4), tint], center: .center),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: fraction)
            } else if reduceMotion {
                ProgressView().controlSize(.small)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
                    let turn = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
                    Circle()
                        .trim(from: 0, to: 0.28)
                        .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(turn * 360 - 90))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scanning")
        .accessibilityValue(progressText)
    }

    private var progressText: String {
        guard let progress else { return "In progress" }
        return "\(Int(min(max(progress, 0), 1) * 100)) percent"
    }
}

/// The soft tinted wash behind an area. Opaque, so it needs no Reduce Transparency
/// branch. Only the Checkup hero animates it, and only while a scan runs.
struct AreaBackdrop: View {
    let tint: Color
    var isAnimated = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let opacities: [Double] = [0.28, 0.16, 0.06, 0.18, 0.10, 0.04, 0.08, 0.04, 0.0]

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isAnimated || reduceMotion)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let drifting = isAnimated && !reduceMotion
                let cx = drifting ? 0.5 + 0.06 * sin(t * 2 * .pi / 20) : 0.5
                let cy = drifting ? 0.5 + 0.06 * cos(t * 2 * .pi / 27) : 0.5
                MeshGradient(
                    width: 3, height: 3,
                    points: [
                        [0, 0], [0.5, 0], [1, 0],
                        [0, 0.5], [Float(cx), Float(cy)], [1, 0.5],
                        [0, 1], [0.5, 1], [1, 1],
                    ],
                    colors: Self.opacities.map { tint.opacity($0) }
                )
            }
        }
        .accessibilityHidden(true)
    }
}
