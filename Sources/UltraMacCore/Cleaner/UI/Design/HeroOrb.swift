import SwiftUI

/// The Cleaner's artwork: a glossy sphere drawn in SwiftUI from the area tint.
/// It tilts while a scan runs and toward the pointer on hover. Idle, it is still.
struct HeroOrb: View {
    let kind: CleanerHeroKind
    let size: CGFloat
    var isActive = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    /// Hover tilt in degrees (width: around Y, height: around X).
    @State private var pointer: CGSize = .zero

    private var tint: Color { kind.tint }
    private var moving: Bool { isActive && !reduceMotion }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isActive || reduceMotion)) { timeline in
            stack(at: timeline.date.timeIntervalSinceReferenceDate)
        }
        .frame(width: size, height: size)
        .onContinuousHover { phase in
            guard !reduceMotion else { return }
            let next: CGSize
            switch phase {
            case .active(let point):
                let dx = min(max((point.x - size / 2) / (size / 2), -1), 1)
                let dy = min(max((point.y - size / 2) / (size / 2), -1), 1)
                next = CGSize(width: dx * 10, height: -dy * 10)
            case .ended:
                next = .zero
            }
            withAnimation(.smooth(duration: 0.25)) { pointer = next }
        }
        .accessibilityHidden(true)
    }

    private func stack(at t: TimeInterval) -> some View {
        let tiltY = (moving ? 8 * sin(t * 2 * .pi / 6) : 0) + pointer.width
        let tiltX = (moving ? 4 * cos(t * 2 * .pi / 9) : 0) + pointer.height
        return ZStack {
            if !reduceTransparency {
                Circle()
                    .fill(tint.opacity(0.45))
                    .frame(width: size * 1.1, height: size * 1.1)
                    .blur(radius: size * 0.14)
                    .offset(y: size * 0.06)
            }
            sphere(at: t)
            Circle()
                .fill(RadialGradient(colors: [.clear, .black.opacity(0.25)], center: .center,
                                     startRadius: size * 0.3, endRadius: size * 0.52))
                .frame(width: size, height: size)
            rim
            Ellipse()
                .fill(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0)],
                                     startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.56, height: size * 0.3)
                .offset(x: -size * 0.1, y: -size * 0.25)
                .blur(radius: reduceTransparency ? 0 : size * 0.02)
            Image(systemName: kind.symbol)
                .font(.system(size: size * 0.4, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.25), radius: size * 0.03, y: size * 0.02)
                .symbolEffect(.breathe, isActive: moving)
        }
        .rotation3DEffect(.degrees(tiltX), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
        .rotation3DEffect(.degrees(tiltY), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
    }

    /// The sphere body: a 3 by 3 mesh whose middle point drifts while the orb is active.
    private func sphere(at t: TimeInterval) -> some View {
        let cx = moving ? 0.5 + 0.08 * sin(t * 2 * .pi / 8) : 0.5
        let cy = moving ? 0.5 + 0.08 * cos(t * 2 * .pi / 11) : 0.5
        let points: [SIMD2<Float>] = [
            [0, 0], [0.5, 0], [1, 0],
            [0, 0.5], [Float(cx), Float(cy)], [1, 0.5],
            [0, 1], [0.5, 1], [1, 1],
        ]
        let colors: [Color] = [
            tint.mix(with: .white, by: 0.55), tint.mix(with: .white, by: 0.35), tint,
            tint.mix(with: .white, by: 0.25), tint, tint.mix(with: .black, by: 0.2),
            tint, tint.mix(with: .black, by: 0.25), tint.mix(with: .black, by: 0.45),
        ]
        return MeshGradient(width: 3, height: 3, points: points, colors: colors)
            .frame(width: size, height: size)
            .clipShape(Circle())
    }

    @ViewBuilder private var rim: some View {
        let lineWidth = max(1, size * 0.02)
        if contrast == .increased {
            Circle().strokeBorder(Color.primary.opacity(0.6), lineWidth: lineWidth)
                .frame(width: size, height: size)
        } else {
            Circle()
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.8), .white.opacity(0.05), .white.opacity(0.3)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing),
                              lineWidth: lineWidth)
                .frame(width: size, height: size)
        }
    }
}

#Preview("Orbs 64 pt") {
    HStack(spacing: 20) {
        ForEach(CleanerHeroKind.allCases, id: \.self) { kind in
            HeroOrb(kind: kind, size: 64)
        }
    }
    .padding(40)
}

#Preview("Orbs 168 pt") {
    HStack(spacing: 24) {
        ForEach(CleanerHeroKind.allCases, id: \.self) { kind in
            HeroOrb(kind: kind, size: 168, isActive: kind == .checkup)
        }
    }
    .padding(40)
}
