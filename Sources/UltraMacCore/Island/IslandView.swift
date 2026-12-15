import SwiftUI

/// Fills the fixed panel; the island sits at the top centre and morphs between
/// closed, peek and open. While open, a separate pill of tab buttons hangs below.
struct IslandRootView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: IslandModel
    let onTap: () -> Void
    /// True while the pointer rests on the side circles: they space out so
    /// each one can be clicked on its own.
    @State private var sideHovering = false

    var body: some View {
        let presentation = model.presentation
        let size = model.geometry.islandSize(for: presentation)
        VStack(spacing: IslandGeometry.navigationGap) {
            island(presentation)
                .frame(width: size.width, height: size.height)
                .overlay(alignment: .topLeading) { companion(presentation) }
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
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    /// Other live activities as small black circles in a row just left of
    /// the island, overlapping like stacked avatars, most important nearest
    /// the island and on top. Normally one (the runner-up); while a HUD is
    /// up, the activities it displaced sit here instead of vanishing.
    /// Hovering the row spaces the circles out so each can be clicked;
    /// clicking opens that activity's page, and holding a circle and
    /// swiping it towards the island makes it the main activity.
    @ViewBuilder
    private func companion(_ presentation: IslandPresentation) -> some View {
        if case .peek(_, let side, _) = presentation, side > 0 {
            let notch = model.geometry.notchSize
            let diameter = IslandGeometry.sideDiameter(notch: notch)
            let width = sideHovering
                ? IslandGeometry.sideStackExpandedWidth(count: side, notch: notch)
                : IslandGeometry.sideStackWidth(count: side, notch: notch)
            HStack(spacing: sideHovering ? IslandGeometry.sideGap : -IslandGeometry.sideOverlap) {
                // Most important last: nearest the island, and drawn on top.
                ForEach(Array(model.center.sideStack.reversed())) { activity in
                    CompanionBubble(activity: activity, diameter: diameter) {
                        model.center.open(tab: activity.destination)
                    } promote: {
                        withAnimation(IslandModel.openSpring) { model.center.promote(activity.id) }
                    }
                    .id(activity.id)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            // Centred on the notch row, even when the island grows tall.
            .padding(.top, max(0, (notch.height - diameter) / 2))
            .offset(x: -(width + IslandGeometry.sideGap))
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(.snappy(duration: 0.25)) { sideHovering = hovering }
            }
            .transition(.scale(scale: 0.2, anchor: .trailing).combined(with: .opacity))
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
            IslandBackground(
                shape: shape,
                glass: presentation == .expanded && model.usesGlass && !reduceTransparency,
                tint: model.settings.value.glassTint,
                notchHeight: model.geometry.notchSize.height
            )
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
        .accessibilityValue(model.isOpen ? "Expanded" : (model.center.current?.kind.title ?? "Collapsed"))
        .accessibilityAction {
            if model.isOpen { model.center.close() }
            else { model.center.open(tab: model.center.current?.destination) }
        }
    }

    @ViewBuilder
    private func content(_ presentation: IslandPresentation) -> some View {
        switch presentation {
        case .closed:
            Color.clear
        case .peek:
            if let activity = model.center.current {
                PeekView(activity: activity, notch: model.geometry.notchSize)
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
    let tint: IslandTint
    let notchHeight: CGFloat

    var body: some View {
        let bottom = Color(red: tint.red, green: tint.green, blue: tint.blue)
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
                        .init(color: bottom.opacity(0.88), location: min(1, solid + 0.2)),
                        .init(color: bottom.opacity(0.62), location: min(1, solid + 0.5)),
                        .init(color: bottom.opacity(0.42), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                ))
                shape.fill(.black).opacity(glass ? 0 : 1)
            }
        }
    }
}

/// A live activity on both sides of the notch, and its detail row under the
/// notch when it has one.
private struct PeekView: View {
    let activity: IslandActivity
    let notch: CGSize

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                activity.leading
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 6)
                Color.clear.frame(width: notch.width)
                activity.trailing
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 6)
            }
            .frame(height: notch.height)
            if let detail = activity.detail {
                detail
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                    .frame(maxHeight: .infinity)
            }
        }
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

/// The navigation under the open island: a dark pill of pinned pages whose
/// icons never move (the open page gets a light behind its icon), and an Apps
/// button beside it for every page, Customise and Ultra Mac's own settings.
private struct IslandNavigation: View {
    let model: IslandModel
    @Namespace private var highlight

    var body: some View {
        let active = model.activeTab?.id
        let pinned = IslandNavigationLayout.pinned(model.visibleTabs, chosen: model.settings.value.pinnedTabs)
        let inApps = !pinned.contains { $0.id == active }
        HStack(spacing: 8) {
            if !pinned.isEmpty {
                HStack(spacing: 2) {
                    ForEach(pinned) { tab in
                        button(symbol: tab.symbol, title: tab.title, tint: tab.tint, selected: tab.id == active) {
                            model.select(tab.id)
                        }
                    }
                }
                .padding(.horizontal, 4)
                .frame(height: IslandGeometry.navigationHeight)
                .background { PillBackground(shape: Capsule()) }
            }
            button(symbol: "square.grid.2x2.fill", title: "Apps", tint: model.activeTab?.tint ?? IslandStyle.purple, selected: inApps) {
                model.select(IslandTabID.apps)
            }
            .frame(width: IslandGeometry.navigationHeight, height: IslandGeometry.navigationHeight)
            .background { PillBackground(shape: Circle()) }
        }
        .animation(.snappy(duration: 0.28), value: active)
    }

    /// The open page's icon sits on a capsule in that page's own colour.
    private func button(symbol: String, title: String, tint: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(selected ? 1 : 0.62))
                .frame(width: 36, height: 32)
                .background {
                    if selected {
                        Capsule().fill(tint.opacity(0.85))
                            .matchedGeometryEffect(id: "selected", in: highlight)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Near-black glass, so the pill reads on light and dark windows alike.
private struct PillBackground<S: InsettableShape>: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S

    var body: some View {
        ZStack {
            shape.fill(.ultraThinMaterial)
            shape.fill(.black.opacity(reduceTransparency ? 1 : 0.72))
            shape.strokeBorder(.white.opacity(0.08), lineWidth: 1)
        }
        .environment(\.colorScheme, .dark)
    }
}

/// The companion circle. A tap opens its page; a swipe towards the island
/// (to the right) swaps it into the wings.
private struct CompanionBubble: View {
    let activity: IslandActivity
    let diameter: CGFloat
    let open: () -> Void
    let promote: () -> Void
    @State private var drag: CGFloat = 0

    var body: some View {
        activity.leading
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: diameter - 10, height: diameter - 10)
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(.black))
            .contentShape(Circle())
            .scaleEffect(drag > 0 ? 1.08 : 1)
            .offset(x: min(drag, 24))
            .onTapGesture(perform: open)
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { drag = max(0, $0.translation.width) }
                    .onEnded { value in
                        if value.translation.width > 14 { promote() }
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { drag = 0 }
                    }
            )
            .animation(.snappy(duration: 0.15), value: drag > 0)
            .accessibilityElement()
            .accessibilityLabel(activity.kind.title)
            .accessibilityAction { open() }
            .accessibilityHint("Opens its page")
            .accessibilityAction(named: "Make main") { promote() }
            .accessibilityAddTraits(.isButton)
    }
}
