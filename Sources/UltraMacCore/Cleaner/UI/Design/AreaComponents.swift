import SwiftUI

/// The header of an area page, in the style of a System Settings pane header:
/// the area's icon, the headline number, its caption and an optional note, in
/// the same grouped box as the sections below it.
struct AreaHeader<Trailing: View>: View {
    let kind: CleanerHeroKind
    let value: String
    let caption: String
    var note: String?
    let isScanning: Bool
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SectionCard {
            HStack(alignment: .center, spacing: Look.Space.medium) {
                HeroOrb(kind: kind, size: CleanerStyle.headerOrb, isActive: isScanning)
                VStack(alignment: .leading, spacing: 2) {
                    Text(value)
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(reduceMotion ? .identity : .numericText())
                        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: value)
                    Text(caption)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if let note {
                        Text(note)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: Look.Space.large)
                trailing()
            }
            .padding(PageMetrics.rowInset)
        }
    }
}

extension AreaHeader where Trailing == EmptyView {
    init(kind: CleanerHeroKind, value: String, caption: String, note: String? = nil, isScanning: Bool) {
        self.init(kind: kind, value: value, caption: caption, note: note, isScanning: isScanning,
                  trailing: { EmptyView() })
    }
}

/// One area on the Checkup grid: a grouped card that opens the area's page.
/// It looks like the rest of the window's grouped content; pressing it dims it,
/// as a button does, and a chevron says it leads somewhere.
struct AreaCard: View {
    let result: AreaResult
    let isScanning: Bool
    let index: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            AreaCardFace(result: result, isScanning: isScanning)
        }
        .buttonStyle(AreaCardButtonStyle())
        .accessibilityLabel("\(result.area.title), \(result.headline) \(result.unit), \(result.detail)")
        .accessibilityHint("Opens \(result.area.title)")
    }
}

private struct AreaCardButtonStyle: ButtonStyle {
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: PageMetrics.cardRadius, style: .continuous)
        configuration.label
            .padding(PageMetrics.rowInset)
            .frame(maxWidth: .infinity, minHeight: CleanerStyle.cardHeight, alignment: .topLeading)
            .background(.quinary, in: shape)
            .overlay {
                shape.strokeBorder(Color(nsColor: .separatorColor).opacity(contrast == .increased ? 1 : 0.6),
                                   lineWidth: contrast == .increased ? 1 : 0.5)
            }
            .overlay {
                if configuration.isPressed {
                    shape.fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(shape)
    }
}

private struct AreaCardFace: View {
    let result: AreaResult
    let isScanning: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Look.Space.medium) {
            HStack(alignment: .center, spacing: Look.Space.small) {
                HeroOrb(kind: CleanerHeroKind(result.area), size: CleanerStyle.cardOrb, isActive: isScanning)
                Text(result.area.title)
                    .font(.headline)
                Spacer(minLength: Look.Space.small)
                Image(systemName: "chevron.right")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: Look.Space.tight) {
                    Text(result.headline)
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                    Text(result.unit)
                        .font(.body)
                }
                Text(result.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .foregroundStyle(.primary)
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

/// Progress for a scan, centered in the page: the area's icon, a standard
/// progress bar (determinate when the scan knows how far it is), a message and
/// a Stop button.
struct ScanningState: View {
    let kind: CleanerHeroKind
    let message: String
    let progress: Double?
    /// Shows a Stop button when set.
    let onStop: (() -> Void)?

    var body: some View {
        VStack(spacing: Look.Space.large) {
            HeroOrb(kind: kind, size: CleanerStyle.heroOrb, isActive: true)
            Group {
                if let progress {
                    ProgressView(value: min(max(progress, 0), 1))
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
            .frame(maxWidth: 320)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .multilineTextAlignment(.center)
            if let onStop {
                Button("Stop", action: onStop)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .frame(maxWidth: 480)
        .padding(Look.Space.section)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview("Area header") {
    AreaHeader(kind: .cleanup, value: "6.9 GB", caption: "of junk found · 6.1 GB safe to remove",
               note: "Caches, logs and downloads.", isScanning: false)
        .padding(24)
        .frame(width: 760)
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
