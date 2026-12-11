import SwiftUI

/// Fills the fixed panel; the island sits at the top centre and morphs between
/// closed, peek and open. While open, a separate pill of tab buttons hangs below.
struct IslandRootView: View {
    let model: IslandModel
    let onTap: () -> Void

    var body: some View {
        let presentation = model.presentation
        let size = model.geometry.islandSize(for: presentation)
        VStack(spacing: IslandGeometry.navigationGap) {
            island(presentation)
                .frame(width: size.width, height: size.height)
            if presentation == .expanded, !model.visibleTabs.isEmpty {
                IslandNavigation(model: model)
                    .frame(height: IslandGeometry.navigationHeight)
                    .transition(.offset(y: -24).combined(with: .opacity).combined(with: .scale(scale: 0.9, anchor: .top)))
            }
            Spacer(minLength: 0)
        }
        .animation(model.isOpen ? IslandModel.openSpring : IslandModel.closeSpring, value: presentation)
        .frame(width: IslandGeometry.panelSize.width, height: IslandGeometry.panelSize.height, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private func shape(_ presentation: IslandPresentation) -> NotchShape {
        let corners = IslandGeometry.corners(for: presentation)
        return NotchShape(topRadius: corners.top, bottomRadius: corners.bottom)
    }

    @ViewBuilder
    private func island(_ presentation: IslandPresentation) -> some View {
        let shape = shape(presentation)
        ZStack(alignment: .top) {
            IslandBackground(shape: shape, glass: presentation == .expanded && model.usesGlass, notchHeight: model.geometry.notchSize.height)
            content(presentation)
                .padding(.horizontal, shape.topRadius)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(presentation == .expanded ? 0.35 : 0), radius: 18, y: 8)
        .contentShape(shape)
        .onTapGesture { onTap() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Dynamic Island")
    }

    @ViewBuilder
    private func content(_ presentation: IslandPresentation) -> some View {
        switch presentation {
        case .closed:
            Color.clear
        case .peek:
            if let activity = model.center.current {
                PeekView(activity: activity, notchWidth: model.geometry.notchSize.width)
                    .id(activity.id)
            }
        case .expanded:
            ExpandedView(model: model)
        }
    }
}

/// Dynamic Glass, after Siri's panel: solid black where the island meets the
/// camera, easing into light, frosted glass at the bottom. Solid black when
/// glass is off or the Mac is saving power.
private struct IslandBackground: View {
    let shape: NotchShape
    let glass: Bool
    let notchHeight: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let solid = min(1, (notchHeight + 4) / max(proxy.size.height, 1))
            ZStack {
                if glass, #available(macOS 26.0, *) {
                    Color.clear.glassEffect(.regular.tint(.white.opacity(0.06)), in: shape)
                    shape.fill(LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: solid),
                            .init(color: .black.opacity(0.88), location: min(1, solid + 0.18)),
                            .init(color: .black.opacity(0.62), location: min(1, solid + 0.45)),
                            .init(color: .black.opacity(0.32), location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    ))
                } else if glass {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: solid),
                            .init(color: .black.opacity(0.7), location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    ))
                } else {
                    shape.fill(.black)
                }
            }
        }
    }
}

/// A live activity on both sides of the notch.
private struct PeekView: View {
    let activity: IslandActivity
    let notchWidth: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            activity.leading
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 6)
            Color.clear.frame(width: notchWidth)
            activity.trailing
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 6)
        }
        .frame(maxHeight: .infinity)
        .foregroundStyle(.white)
        .font(.system(size: 12, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// The open island: the selected tab under the notch. Tabs are chosen from the
/// navigation pill below.
private struct ExpandedView: View {
    let model: IslandModel

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: model.geometry.notchSize.height)
            Group {
                if let tab = model.activeTab {
                    tab.content()
                        .id(tab.id)
                        .transition(.opacity)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "sparkles").font(.title2)
                        Text("Nothing here yet").font(.callout)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.white)
    }
}

/// Glass buttons for the tabs: a pill of the others, and the open tab in its
/// own circle beside it. Icons glide between the two when the tab changes.
private struct IslandNavigation: View {
    let model: IslandModel
    @Namespace private var icons

    var body: some View {
        let active = model.activeTab
        let others = model.visibleTabs.filter { $0.id != active?.id }
        HStack(spacing: 10) {
            if !others.isEmpty {
                HStack(spacing: 2) {
                    ForEach(others) { tab in
                        button(for: tab, selected: false)
                    }
                }
                .padding(.horizontal, 6)
                .frame(height: IslandGeometry.navigationHeight)
                .background { GlassCapsule() }
            }
            if let active {
                button(for: active, selected: true)
                    .frame(width: IslandGeometry.navigationHeight, height: IslandGeometry.navigationHeight)
                    .background { GlassCapsule(lit: true) }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private func button(for tab: IslandTab, selected: Bool) -> some View {
        Button {
            model.select(tab.id)
        } label: {
            Image(systemName: tab.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(selected ? 1 : 0.72))
                .matchedGeometryEffect(id: tab.id, in: icons)
                .frame(width: 34, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tab.title)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The pill's glass: Liquid Glass on macOS 26, a dark material before.
private struct GlassCapsule: View {
    var lit = false

    var body: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular.tint(.black.opacity(lit ? 0.15 : 0.35)), in: Capsule())
        } else {
            Capsule().fill(.ultraThinMaterial)
                .overlay(Capsule().fill(.black.opacity(lit ? 0.2 : 0.4)))
        }
    }
}
