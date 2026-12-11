import SwiftUI

/// Fills the fixed panel; the island sits at the top centre and morphs between
/// closed, peek and open.
struct IslandRootView: View {
    let model: IslandModel
    let onTap: () -> Void
    @Namespace private var namespace

    var body: some View {
        let presentation = model.presentation
        let size = model.geometry.islandSize(for: presentation)
        VStack(spacing: 0) {
            island(presentation)
                .frame(width: size.width, height: size.height)
                .animation(model.isOpen ? IslandModel.openSpring : IslandModel.closeSpring, value: presentation)
            Spacer(minLength: 0)
        }
        .frame(width: IslandGeometry.panelSize.width, height: IslandGeometry.panelSize.height, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    private func shape(_ presentation: IslandPresentation) -> NotchShape {
        switch presentation {
        case .closed: NotchShape(topRadius: 6, bottomRadius: 10)
        case .peek: NotchShape(topRadius: 6, bottomRadius: 12)
        case .expanded: NotchShape(topRadius: 12, bottomRadius: 30)
        }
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
        .shadow(color: .black.opacity(presentation == .expanded ? 0.45 : 0), radius: 18, y: 8)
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

/// Dynamic Glass: solid black at the top, where it meets the camera housing,
/// fading into Liquid Glass lower down. Solid black when glass is off.
private struct IslandBackground: View {
    let shape: NotchShape
    let glass: Bool
    let notchHeight: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let solidUntil = min(1, (notchHeight + 6) / max(proxy.size.height, 1))
            ZStack {
                if glass, #available(macOS 26.0, *) {
                    Color.clear.glassEffect(.regular.tint(.black.opacity(0.35)), in: shape)
                    shape.fill(LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: solidUntil),
                            .init(color: .black.opacity(0.55), location: min(1, solidUntil + 0.35)),
                            .init(color: .black.opacity(0.4), location: 1),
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
                .padding(.leading, 8)
            Color.clear.frame(width: notchWidth)
            activity.trailing
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 8)
        }
        .frame(maxHeight: .infinity)
        .foregroundStyle(.white)
        .font(.system(size: 12, weight: .semibold))
        .lineLimit(1)
    }
}

/// The open island: tab buttons beside the notch, the selected tab below.
private struct ExpandedView: View {
    let model: IslandModel

    var body: some View {
        let notch = model.geometry.notchSize
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                tabBar
                    .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: notch.width)
                trailingHeader
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: notch.height)
            .padding(.horizontal, 14)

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
            .padding(.top, 8)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.white)
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(model.visibleTabs) { tab in
                let selected = tab.id == model.activeTab?.id
                Button {
                    model.select(tab.id)
                } label: {
                    Image(systemName: tab.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 22)
                        .background(Capsule().fill(.white.opacity(selected ? 0.18 : 0)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(selected ? .white : .white.opacity(0.6))
                .help(tab.title)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var trailingHeader: some View {
        Text(model.activeTab?.title ?? "")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white.opacity(0.7))
            .lineLimit(1)
    }
}
