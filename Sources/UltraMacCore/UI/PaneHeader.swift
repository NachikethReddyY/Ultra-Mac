import SwiftUI

/// The header that opens a feature's page, as in System Settings: the
/// feature's icon, its name, one line on what it does, and an optional
/// trailing control such as its on/off switch. Put it in the first section of
/// a grouped `Form`, so it sits in the same box as the rest of the page.
struct PaneHeader<Trailing: View>: View {
    let title: String
    let summary: String
    let symbol: String
    let tint: Color
    var status: PaneStatus?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: Look.Space.medium) {
            FeatureIcon(symbol: symbol, tint: tint, side: Look.Icon.header)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if !summary.isEmpty {
                    Text(summary)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let status {
                    Label(status.title, systemImage: status.symbol)
                        .font(.callout)
                        .foregroundStyle(status.color)
                        .symbolRenderingMode(.hierarchical)
                }
            }
            Spacer(minLength: Look.Space.medium)
            trailing()
        }
        .padding(.vertical, Look.Space.tight)
        .accessibilityElement(children: .contain)
    }
}

extension PaneHeader where Trailing == EmptyView {
    init(title: String, summary: String, symbol: String, tint: Color, status: PaneStatus? = nil) {
        self.init(title: title, summary: summary, symbol: symbol, tint: tint, status: status) { EmptyView() }
    }
}

/// A one-line status under a pane title: off, ready, or needing attention.
struct PaneStatus: Equatable {
    let title: String
    let symbol: String
    let color: Color

    static let off = PaneStatus(title: "Off", symbol: "circle", color: .secondary)
    static let on = PaneStatus(title: "On", symbol: "checkmark.circle.fill", color: Look.Status.ready)
    static let ready = PaneStatus(title: "Ready", symbol: "checkmark.circle.fill", color: Look.Status.ready)
    static func attention(_ title: String) -> PaneStatus {
        PaneStatus(title: title, symbol: "exclamationmark.circle.fill", color: Look.Status.attention)
    }
}

/// The color for a feature's icon, by its catalog category, so related
/// features look related in the sidebar, the feature list and page headers.
extension ModuleCategory {
    var tint: Color {
        switch self {
        case .voice: .blue
        case .keyboard: .purple
        case .pointer: .orange
        case .fun: .pink
        case .files: .teal
        }
    }
}

extension ModuleCatalog {
    /// The icon tint for a feature, by its category.
    static func tint(id: String) -> Color {
        (entry(id: id)?.category ?? .fun).tint
    }
}

#Preview("Pane header") {
    Form {
        Section {
            PaneHeader(title: "Clipboard History", summary: "Keeps what you copy. Press ⌘⇧V to open it.",
                       symbol: "doc.on.clipboard", tint: .teal, status: .on) {
                Toggle("Clipboard History", isOn: .constant(true)).labelsHidden()
            }
        }
    }
    .formStyle(.grouped)
    .frame(width: 600, height: 200)
}
