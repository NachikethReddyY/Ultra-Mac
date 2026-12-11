import SwiftUI

/// The volume as one bar. Purgeable and hidden space are labelled as such, never folded into "Scanned".
struct DiskCapacityBar: View {
    let breakdown: DiskBreakdown

    private static let titles: [DiskBreakdown.Kind: String] = [
        .scanned: "Scanned", .hidden: "Hidden", .purgeable: "Purgeable", .free: "Free",
    ]
    private static let helps: [DiskBreakdown.Kind: String] = [
        .hidden: "Used space the scan could not see: macOS itself, local snapshots, other users and folders that need Full Disk Access.",
        .purgeable: "macOS frees this by itself when space is needed, mostly local snapshots and caches.",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Look.Space.small) {
            HStack {
                Text("Disk Capacity").font(.headline)
                Spacer()
                Text("\(CleanerFormat.bytes(breakdown.total)) total")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(breakdown.segments, id: \.kind) { segment in
                        segmentView(segment.kind)
                            .frame(width: proxy.size.width * fraction(segment.bytes))
                    }
                }
            }
            .frame(height: 12)
            .clipShape(Capsule())
            HStack(spacing: 20) {
                ForEach(breakdown.segments, id: \.kind) { segment in
                    HStack(spacing: 6) {
                        segmentView(segment.kind)
                            .frame(width: 10, height: 10)
                            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                        Text(Self.titles[segment.kind] ?? "")
                            .foregroundStyle(.primary)
                        Text(CleanerFormat.bytes(segment.bytes))
                            .foregroundStyle(.secondary)
                    }
                    .help(Self.helps[segment.kind] ?? "")
                }
            }
            .font(.subheadline)
            .monospacedDigit()
            .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Disk capacity")
        .accessibilityValue(breakdown.segments.map { "\(Self.titles[$0.kind] ?? "") \(CleanerFormat.bytes($0.bytes))" }
            .joined(separator: ", "))
    }

    @ViewBuilder
    private func segmentView(_ kind: DiskBreakdown.Kind) -> some View {
        switch kind {
        case .scanned: Rectangle().fill(Color.accentColor)
        case .hidden:
            Rectangle().fill(Color.secondary.opacity(0.3)).overlay {
                Canvas { context, size in DiskMapCanvas.stripe(&context, in: CGRect(origin: .zero, size: size)) }
            }
        case .purgeable: Rectangle().fill(.tertiary)
        case .free: Rectangle().fill(.quinary)
        }
    }

    private func fraction(_ bytes: Int64) -> CGFloat {
        guard breakdown.total > 0 else { return 0 }
        return CGFloat(Double(max(0, bytes)) / Double(breakdown.total))
    }
}
