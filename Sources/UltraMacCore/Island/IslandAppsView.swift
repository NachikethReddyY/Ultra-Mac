import SwiftUI

/// Which pages sit in the navigation pill. Pure, for tests.
enum IslandNavigationLayout {
    /// How many pages the pill holds before the rest live only in Apps.
    static let capacity = 6

    /// The pill before the user changes it. The order is fixed: icons never
    /// move when a page opens.
    static let defaultOrder = [
        IslandTabID.home, IslandTabID.shelf, IslandTabID.nowPlaying,
        IslandTabID.calendar, "timers", IslandTabID.clipboard,
    ]

    /// Pages that are not apps of their own and never sit in the pill.
    static let builtIn: Set<String> = [IslandTabID.apps, IslandTabID.customise]

    /// The pill's pages in their fixed order: the user's choice, or the first
    /// few pages before they have chosen.
    @MainActor
    static func pinned(_ tabs: [IslandTab], chosen: [String]?) -> [IslandTab] {
        let apps = tabs.filter { !builtIn.contains($0.id) }
        let ids = chosen ?? defaultOrder
        return Array(ids.compactMap { id in apps.first { $0.id == id } }.prefix(capacity))
    }

    /// Pins or unpins a page; pinning adds it at the end, up to the capacity.
    @MainActor
    static func toggle(_ id: String, in tabs: [IslandTab], chosen: [String]?) -> [String] {
        var ids = pinned(tabs, chosen: chosen).map(\.id)
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
        } else if ids.count < capacity {
            ids.append(id)
        }
        return ids
    }
}

/// Every page as a grid of app icons; the pill's grid button opens it.
struct IslandAppsView: View {
    let center: IslandCenter

    var body: some View {
        IslandPage {
            Text("Apps").font(IslandStyle.title)
        } trailing: {
            HStack(spacing: 8) {
                IslandCircleButton("paintbrush.fill", label: "Customise the island", size: 28) {
                    center.open(tab: IslandTabID.customise)
                }
                IslandCircleButton("gearshape.fill", label: "Ultra Mac features", size: 28) {
                    center.close()
                    center.showFeatures?()
                }
            }
        } content: {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(center.tabs.filter { !IslandNavigationLayout.builtIn.contains($0.id) }) { tab in
                        AppTile(title: tab.title, symbol: tab.symbol, tint: tab.tint) {
                            center.open(tab: tab.id)
                        }
                    }
                    AppTile(title: "Customise", symbol: "paintbrush.fill", tint: IslandStyle.purple) {
                        center.open(tab: IslandTabID.customise)
                    }
                    AppTile(title: "Ultra Mac", symbol: "gearshape.fill", tint: .gray) {
                        center.close()
                        center.showFeatures?()
                    }
                }
                .padding(.horizontal, 2)
                .frame(maxHeight: .infinity)
            }
            .scrollIndicators(.hidden)
        }
    }
}

private struct AppTile: View {
    let title: String
    let symbol: String
    let tint: Color
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(LinearGradient(colors: [tint, tint.opacity(0.65)], startPoint: .top, endPoint: .bottom))
                    )
                    .scaleEffect(hovering ? 1.06 : 1)
                Text(title)
                    .font(IslandStyle.caption)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                    .frame(width: 76)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.2), value: hovering)
        .accessibilityLabel(title)
    }
}

/// The island's look and behaviour, edited in the island itself.
struct IslandCustomiseView: View {
    let center: IslandCenter
    @Bindable var settings: IslandSettingsStore

    var body: some View {
        IslandPage {
            Text("Customise").font(IslandStyle.title)
        } trailing: {
            IslandCircleButton("square.grid.2x2.fill", label: "Back to Apps", size: 28) {
                center.open(tab: IslandTabID.apps)
            }
        } content: {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    lookCard
                    navigationCard
                    priorityCard
                    openCard
                }
                .frame(maxHeight: .infinity)
            }
            .scrollIndicators(.hidden)
        }
    }

    // MARK: Cards

    private var lookCard: some View {
        CustomiseCard(title: "Look", symbol: "paintpalette.fill", width: 168) {
            ToggleRow(title: "Dynamic Glass", isOn: $settings.value.dynamicGlass)
            HStack(spacing: 7) {
                ForEach(IslandTint.allCases) { tint in
                    let selected = settings.value.glassTint == tint
                    Button {
                        withAnimation(.snappy) { settings.value.glassTint = tint }
                    } label: {
                        Circle()
                            .fill(tint == .graphite ? Color(white: 0.3) : Color(red: tint.red * 2, green: tint.green * 2, blue: tint.blue * 2))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(.white, lineWidth: selected ? 2 : 0))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(tint.title) tint")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .opacity(settings.value.dynamicGlass ? 1 : 0.4)
            .disabled(!settings.value.dynamicGlass)
            ToggleRow(title: "Show in screenshots", isOn: Binding(
                get: { !settings.value.hiddenFromCapture },
                set: { settings.value.hiddenFromCapture = !$0 }
            ))
        }
    }

    private var navigationCard: some View {
        let pinned = IslandNavigationLayout.pinned(center.tabs, chosen: settings.value.pinnedTabs).map(\.id)
        return CustomiseCard(title: "Pill", symbol: "capsule.fill", width: 176) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 5), spacing: 6) {
                ForEach(center.tabs.filter { !IslandNavigationLayout.builtIn.contains($0.id) }) { tab in
                    let isPinned = pinned.contains(tab.id)
                    Button {
                        withAnimation(.snappy) {
                            settings.value.pinnedTabs = IslandNavigationLayout.toggle(tab.id, in: center.tabs, chosen: settings.value.pinnedTabs)
                        }
                    } label: {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isPinned ? .white : .white.opacity(0.4))
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(isPinned ? tab.tint.opacity(0.7) : IslandStyle.fill))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(tab.title)
                    .accessibilityLabel(tab.title)
                    .accessibilityValue(isPinned ? "In the pill" : "Only in Apps")
                }
            }
            Text("Up to \(IslandNavigationLayout.capacity) pages; the rest are in Apps.")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(IslandStyle.secondary)
        }
    }

    private var priorityCard: some View {
        let order = settings.value.activityOrder
        return CustomiseCard(title: "Beside the notch", symbol: "arrow.up.arrow.down", width: 212) {
            ForEach(Array(order.enumerated()), id: \.element) { index, kind in
                HStack(spacing: 6) {
                    Text("\(index + 1)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(IslandStyle.secondary)
                        .frame(width: 12)
                    Image(systemName: kind.symbol).font(.system(size: 11, weight: .semibold)).frame(width: 16)
                    Text(kind.title).font(IslandStyle.caption).lineLimit(1)
                    Spacer(minLength: 0)
                    if index > 0 {
                        Button {
                            withAnimation(.snappy) {
                                var keys = order.map(\.key)
                                keys.swapAt(index, index - 1)
                                settings.value.wingsOrder = keys
                            }
                        } label: {
                            Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold))
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(IslandStyle.fill))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Move \(kind.title) up")
                    }
                }
                .frame(height: 22)
            }
        }
    }

    private var openCard: some View {
        CustomiseCard(title: "Open with", symbol: "hand.point.up.left.fill", width: 150) {
            ToggleRow(title: "Hover", isOn: $settings.value.openOnHover)
            ToggleRow(title: "Click", isOn: $settings.value.openOnClick)
            ToggleRow(title: "Swipe down", isOn: $settings.value.openOnSwipe)
            ToggleRow(title: "Drag a file", isOn: $settings.value.openOnDrag)
            ToggleRow(title: "Haptics", isOn: $settings.value.hapticOnOpen)
        }
    }
}

private struct CustomiseCard<Content: View>: View {
    let title: String
    let symbol: String
    let width: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(IslandStyle.caption)
                .foregroundStyle(IslandStyle.secondary)
            content
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(IslandStyle.fill))
    }
}

/// A row with a small capsule switch, drawn in the island's style.
private struct ToggleRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { isOn.toggle() }
        } label: {
            HStack {
                Text(title).font(IslandStyle.caption).lineLimit(1)
                Spacer(minLength: 4)
                Capsule()
                    .fill(isOn ? IslandStyle.green : Color.white.opacity(0.22))
                    .frame(width: 30, height: 18)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 14, height: 14).padding(2)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
    }
}
