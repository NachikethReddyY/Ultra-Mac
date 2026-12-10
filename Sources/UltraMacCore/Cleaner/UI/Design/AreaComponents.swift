import SwiftUI

/// The top band of an area page: the orb, a big number, its caption and an optional note.
struct AreaHeader<Trailing: View>: View {
    let kind: CleanerHeroKind
    let value: String
    let caption: String
    var note: String?
    let isScanning: Bool
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Look.Radius.panel, style: .continuous)
        HStack(alignment: .center, spacing: Look.Space.large + Look.Space.tight) {
            HeroOrb(kind: kind, size: CleanerStyle.headerOrb, isActive: isScanning)
            VStack(alignment: .leading, spacing: Look.Space.tight) {
                Text(value)
                    .font(.largeTitle.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: value)
                Text(caption)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                if let note {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 620, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Look.Space.large)
            trailing()
        }
        .padding(.horizontal, PageMetrics.margin)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .background { AreaBackdrop(tint: kind.tint).clipShape(shape) }
        .overlay {
            shape.strokeBorder(kind.tint.opacity(contrast == .increased ? 0.7 : 0.2),
                               lineWidth: contrast == .increased ? 1 : 0.5)
        }
        .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
    }
}

extension AreaHeader where Trailing == EmptyView {
    init(kind: CleanerHeroKind, value: String, caption: String, note: String? = nil, isScanning: Bool) {
        self.init(kind: kind, value: value, caption: caption, note: note, isScanning: isScanning,
                  trailing: { EmptyView() })
    }
}

/// One area on the Checkup grid. The whole card is a button that opens the area's page.
struct AreaCard: View {
    let result: AreaResult
    let isScanning: Bool
    let index: Int
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        Button(action: action) {
            AreaCardFace(result: result, isScanning: isScanning)
        }
        .buttonStyle(AreaCardButtonStyle(tint: result.area.tint))
        .accessibilityLabel("\(result.area.title), \(result.headline) \(result.unit), \(result.detail)")
        .accessibilityHint("Opens \(result.area.title)")
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduceMotion ? 0 : 12)
        .onAppear {
            guard !shown else { return }
            if reduceMotion {
                withAnimation(.easeOut(duration: 0.2)) { shown = true }
            } else {
                withAnimation(.spring(duration: 0.45, bounce: 0.2).delay(0.06 * Double(index))) {
                    shown = true
                }
            }
        }
    }
}

private struct AreaCardButtonStyle: ButtonStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        AreaCardSurface(tint: tint, isPressed: configuration.isPressed) {
            configuration.label
        }
    }
}

/// The card's background, shadow, hover lift and press scale. Glass on macOS 26,
/// material before that, and a solid card with a tint outline under Reduce Transparency.
private struct AreaCardSurface<Content: View>: View {
    let tint: Color
    let isPressed: Bool
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Look.Radius.panel, style: .continuous)
        content()
            .padding(Look.Space.large)
            .frame(maxWidth: .infinity, minHeight: CleanerStyle.cardHeight,
                   maxHeight: CleanerStyle.cardHeight, alignment: .leading)
            .background {
                ZStack {
                    AreaBackdrop(tint: tint).clipShape(shape)
                    cardFill(shape)
                }
            }
            .contentShape(shape)
            .shadow(color: .black.opacity(hovered ? 0.16 : 0.08),
                    radius: hovered ? 12 : 4, y: hovered ? 4 : 2)
            .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: hovered)
            .scaleEffect(isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: isPressed)
            .onHover { hovered = $0 }
    }

    @ViewBuilder
    private func cardFill(_ shape: RoundedRectangle) -> some View {
        if reduceTransparency {
            ZStack {
                shape.fill(Color(nsColor: .controlBackgroundColor))
                shape.strokeBorder(tint.opacity(0.5), lineWidth: 1)
            }
        } else if #available(macOS 26, *) {
            Color.clear.glassEffect(.regular.tint(tint.opacity(0.12)), in: shape)
        } else {
            shape.fill(.regularMaterial)
        }
    }
}

private struct AreaCardFace: View {
    let result: AreaResult
    let isScanning: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Look.Space.small) {
                HStack(spacing: Look.Space.small) {
                    Image(systemName: result.area.symbol)
                        .foregroundStyle(result.area.tint)
                    Text(result.area.title)
                        .font(.headline)
                }
                Spacer(minLength: Look.Space.small)
                HeroOrb(kind: CleanerHeroKind(result.area), size: CleanerStyle.cardOrb, isActive: isScanning)
                    .offset(x: 8, y: -8)
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: Look.Space.small) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(result.headline)
                        .font(.title.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                    Text(result.unit)
                        .font(.title3)
                    Text(result.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
                Text("Review")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, Look.Space.medium)
                    .padding(.vertical, 6)
                    .background(.quaternary, in: Capsule())
            }
        }
    }
}

/// The bar at the bottom of a page with a selection: a summary and its actions.
struct SelectionBar<Actions: View>: View {
    let summary: String
    @ViewBuilder let actions: () -> Actions

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: Look.Space.medium) {
                Text(summary)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer(minLength: Look.Space.medium)
                actions()
            }
            .controlSize(.large)
            .padding(.horizontal, PageMetrics.margin)
            .padding(.vertical, Look.Space.medium)
            .frame(minHeight: 52)
        }
        .background {
            if reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            } else {
                Rectangle().fill(.bar)
            }
        }
    }
}

/// Centered progress for a scan: the orb inside a ring, a message and a Stop button.
struct ScanningState: View {
    let kind: CleanerHeroKind
    let message: String
    let progress: Double?
    let onStop: () -> Void

    var body: some View {
        VStack(spacing: Look.Space.large * 1.5) {
            ZStack {
                ScanRing(progress: progress, tint: kind.tint)
                    .frame(width: CleanerStyle.heroOrb + 28, height: CleanerStyle.heroOrb + 28)
                HeroOrb(kind: kind, size: CleanerStyle.heroOrb, isActive: true)
            }
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .multilineTextAlignment(.center)
            Button("Stop", action: onStop)
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: 560)
        .padding(Look.Space.large * 1.5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview("Area header") {
    AreaHeader(kind: .cleanup, value: "6.9 GB", caption: "of junk found · 6.1 GB safe to remove",
               note: "Caches, logs and downloads.", isScanning: false)
        .padding(24)
        .frame(width: 880)
}

#Preview("Area cards") {
    let results = [
        AreaResult(area: .cleanup, hasFindings: true, headline: "6.9 GB", unit: "of junk",
                   detail: "6.1 GB safe to remove"),
        AreaResult(area: .protection, hasFindings: true, headline: "3", unit: "items worth a look",
                   detail: "In login programs, extensions and apps"),
        AreaResult(area: .applications, hasFindings: true, headline: "2", unit: "updates",
                   detail: "Safari, Notes and 1 more"),
    ]
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: Look.Space.large)], spacing: Look.Space.large) {
        ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
            AreaCard(result: result, isScanning: index == 0, index: index) {}
        }
    }
    .padding(24)
    .frame(width: 900)
}
