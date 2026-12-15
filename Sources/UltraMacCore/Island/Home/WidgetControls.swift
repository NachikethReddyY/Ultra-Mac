import SwiftUI

// Small pieces the Home widgets share. A widget's content fills a card that
// Home has already padded and given a glass fill; these keep the controls
// inside it in one style (tinted capsules, glass circles from the page kit).

extension View {
    /// Opens `tab` when the card is clicked outside its own buttons.
    func opensTab(_ tab: String, in center: IslandCenter) -> some View {
        contentShape(Rectangle())
            .onTapGesture { center.open(tab: tab) }
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Open " + (center.tabs.first { $0.id == tab }?.title ?? "widget")) {
                center.open(tab: tab)
            }
    }
}

/// A small tinted capsule for a widget: "Join", "5 min".
struct WidgetCapsuleButton: View {
    let title: String
    let tint: Color
    var height: CGFloat = 28
    var fillsWidth = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .frame(height: height)
                .background(Capsule().fill(tint.opacity(0.26)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A quiet symbol and line, for a widget with nothing to show.
struct WidgetQuietState: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    var axis: Axis = .vertical

    var body: some View {
        let layout = axis == .vertical
            ? AnyLayout(VStackLayout(spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
            VStack(alignment: axis == .vertical ? .center : .leading, spacing: 2) {
                Text(title).font(IslandStyle.body)
                if let detail {
                    Text(detail).font(IslandStyle.caption).foregroundStyle(IslandStyle.secondary.opacity(0.8))
                }
            }
        }
        .foregroundStyle(.white.opacity(0.6))
        .multilineTextAlignment(axis == .vertical ? .center : .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: axis == .vertical ? .center : .leading)
    }
}
