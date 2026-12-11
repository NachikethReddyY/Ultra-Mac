import Foundation
import Observation
import SwiftUI

/// Which widgets Home shows. Pure, for tests.
struct HomeLayout: Equatable {
    /// The ids the user chose, or nil before they have chosen.
    var chosen: [String]?

    /// The widgets to show, in their own order.
    @MainActor
    func visible(_ widgets: [IslandWidget]) -> [IslandWidget] {
        guard let chosen else { return widgets.filter(\.shownByDefault) }
        return widgets.filter { chosen.contains($0.id) }
    }

    @MainActor
    func isShown(_ widget: IslandWidget, among widgets: [IslandWidget]) -> Bool {
        visible(widgets).contains { $0.id == widget.id }
    }

    /// Shows a hidden widget or hides a shown one. The first change records
    /// the defaults as the user's own choice.
    @MainActor
    mutating func toggle(_ widget: IslandWidget, among widgets: [IslandWidget]) {
        var ids = visible(widgets).map(\.id)
        if let index = ids.firstIndex(of: widget.id) {
            ids.remove(at: index)
        } else {
            ids.append(widget.id)
        }
        // Keep choices for widgets that are not registered right now.
        let unregistered = (chosen ?? []).filter { id in !widgets.contains { $0.id == id } }
        chosen = ids + unregistered
    }
}

/// Remembers the Home layout in UserDefaults.
@MainActor
@Observable
final class HomeLayoutStore {
    static let key = "funmac.island.home.widgets"

    var layout: HomeLayout {
        didSet { defaults.set(layout.chosen, forKey: Self.key) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        layout = HomeLayout(chosen: defaults.stringArray(forKey: Self.key))
    }
}

/// The island's Home page: the date and time beside the camera, and a row of
/// widgets that features provide. The edit button picks which ones show.
@MainActor
final class HomeFeature: IslandFeature {
    static let dateWidgetID = "home.date"
    private var center: IslandCenter?

    func isEnabled(in settings: IslandSettings) -> Bool { true }

    func start(center: IslandCenter) {
        self.center = center
        let store = HomeLayoutStore()
        center.register(IslandTab(id: IslandTabID.home, title: "Home", symbol: "house.fill", order: -10, tint: IslandStyle.blue) {
            HomeView(center: center, store: store)
        })
        center.register(widget: IslandWidget(id: Self.dateWidgetID, title: "Date", symbol: "calendar", order: 100) {
            DateWidget()
        })
    }

    func stop() {
        center?.unregister(tab: IslandTabID.home)
        center?.unregister(widget: Self.dateWidgetID)
        center = nil
    }
}

private struct HomeView: View {
    let center: IslandCenter
    let store: HomeLayoutStore
    @State private var editing = false

    private static let smallWidth: CGFloat = 126
    private static let spacing: CGFloat = 10

    var body: some View {
        IslandPage {
            TimelineView(.everyMinute) { context in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(context.date, format: .dateTime.hour().minute())
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(context.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                        .font(IslandStyle.caption)
                        .foregroundStyle(IslandStyle.secondary)
                }
            }
        } trailing: {
            HStack(spacing: 8) {
                IslandCircleButton(
                    editing ? "checkmark" : "rectangle.3.group.fill",
                    label: editing ? "Done" : "Choose widgets",
                    size: 28,
                    tint: editing ? IslandStyle.blue : nil
                ) {
                    withAnimation(.snappy(duration: 0.3)) { editing.toggle() }
                }
                IslandCircleButton("gearshape.fill", label: "Ultra Mac features", size: 28) {
                    center.close()
                    center.showFeatures?()
                }
            }
        } content: {
            let shown = editing ? center.widgets : store.layout.visible(center.widgets)
            if shown.isEmpty {
                IslandEmptyState(symbol: "square.grid.2x2", title: "No widgets", detail: "Use the button at the top right to add some.")
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: Self.spacing) {
                        ForEach(shown) { widget in
                            card(widget)
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func width(_ widget: IslandWidget) -> CGFloat {
        widget.size == .wide ? Self.smallWidth * 2 + Self.spacing : Self.smallWidth
    }

    private func card(_ widget: IslandWidget) -> some View {
        let isShown = store.layout.isShown(widget, among: center.widgets)
        return widget.content()
            .padding(12)
            .frame(width: width(widget))
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(IslandStyle.fill))
            .allowsHitTesting(!editing)
            .opacity(editing && !isShown ? 0.4 : 1)
            .overlay(alignment: .topTrailing) {
                if editing {
                    Image(systemName: isShown ? "minus.circle.fill" : "plus.circle.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, isShown ? Color.red : IslandStyle.green)
                        .offset(x: 4, y: -4)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture {
                guard editing else { return }
                withAnimation(.snappy(duration: 0.25)) { store.layout.toggle(widget, among: center.widgets) }
            }
            .accessibilityElement(children: editing ? .ignore : .contain)
            .accessibilityLabel(widget.title)
            .accessibilityHint(editing ? (isShown ? "Removes it from Home" : "Adds it to Home") : "")
            .accessibilityAddTraits(editing ? .isButton : [])
    }
}

/// Today's date as one large figure.
private struct DateWidget: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 2) {
                Text(context.date, format: .dateTime.weekday(.wide))
                    .font(IslandStyle.caption)
                    .foregroundStyle(IslandStyle.pink)
                Text(context.date, format: .dateTime.day())
                    .font(IslandStyle.figure)
                Spacer(minLength: 0)
                Text(context.date, format: .dateTime.month(.wide).year())
                    .font(IslandStyle.caption)
                    .foregroundStyle(IslandStyle.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}
