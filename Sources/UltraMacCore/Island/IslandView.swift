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
                .overlay(alignment: .leading) { companion(presentation) }
            if presentation == .expanded, !model.visibleTabs.isEmpty {
                IslandNavigation(model: model)
                    .frame(height: IslandGeometry.navigationHeight)
                    .transition(.asymmetric(
                        insertion: .offset(y: -30).combined(with: .opacity).combined(with: .scale(scale: 0.6, anchor: .top))
                            .animation(.spring(response: 0.4, dampingFraction: 0.78).delay(0.1)),
                        removal: .offset(y: -20).combined(with: .opacity).animation(.easeIn(duration: 0.12))
                    ))
            }
            Spacer(minLength: 0)
        }
        .animation(model.isOpen ? IslandModel.openSpring : IslandModel.closeSpring, value: presentation)
        .frame(width: IslandGeometry.panelSize.width, height: IslandGeometry.panelSize.height, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    /// A second live activity as its own black circle left of the island,
    /// like the iPhone's split island. Clicking it opens that activity's tab.
    @ViewBuilder
    private func companion(_ presentation: IslandPresentation) -> some View {
        if case .peek(_, true) = presentation, let activity = model.center.companion {
            let size = model.geometry.notchSize.height
            Button {
                model.center.open(tab: activity.tabID)
            } label: {
                activity.leading
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: size - 10, height: size - 10)
                    .frame(width: size, height: size)
                    .background(Circle().fill(.black))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .offset(x: -(size + IslandGeometry.companionGap))
            .id(activity.id)
            .transition(.scale(scale: 0.2, anchor: .trailing).combined(with: .opacity))
            .accessibilityLabel("Second activity")
        }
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
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.9, anchor: .top))
                        .animation(.easeOut(duration: 0.22).delay(0.12)),
                    removal: .opacity.animation(.easeIn(duration: 0.08))
                ))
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
/// camera, easing into light frosted glass at the bottom.
///
/// The layers never change, only their opacity, and each is filled with the
/// same animating shape, so the island grows out of the notch in one piece
/// instead of a full-size panel fading in. Liquid Glass is not used here: it
/// draws at its final size straight away and ignores the morph.
private struct IslandBackground: View {
    let shape: NotchShape
    let glass: Bool
    let notchHeight: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let solid = min(1, (notchHeight + 4) / max(proxy.size.height, 1))
            ZStack {
                shape.fill(.regularMaterial)
                    .environment(\.colorScheme, .light)
                    .opacity(glass ? 1 : 0)
                shape.fill(LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: solid),
                        .init(color: .black.opacity(0.86), location: min(1, solid + 0.2)),
                        .init(color: .black.opacity(0.6), location: min(1, solid + 0.5)),
                        .init(color: .black.opacity(0.38), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                ))
                shape.fill(.black).opacity(glass ? 0 : 1)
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
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.white)
        .environment(\.islandNotchSize, model.geometry.notchSize)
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
