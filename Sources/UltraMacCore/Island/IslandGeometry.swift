import AppKit

/// Where the notch is on a screen and how big the island may get. Pure values,
/// so the maths can be tested without a real display.
public struct IslandGeometry: Equatable, Sendable {
    /// The screen's frame in global (bottom-left origin) coordinates.
    public let screenFrame: CGRect
    /// The camera housing, or a menu-bar-high pill on a screen without one.
    public let notchSize: CGSize
    public let hasNotch: Bool

    /// Room for the fully opened island, plus space for the spring to overshoot.
    public static let panelSize = CGSize(width: 720, height: 300)
    /// The open island's size, below which the panel lets clicks through.
    public static let expandedSize = CGSize(width: 600, height: 230)
    /// How wide each side of a live activity grows next to the notch.
    public static let wingWidth: CGFloat = 48
    /// Fallback width of the pill on a screen without a notch.
    static let pillWidth: CGFloat = 190
    /// Gap between the island and the circles on its side.
    public static let sideGap: CGFloat = 4
    /// How much neighbouring side circles overlap, like stacked avatars.
    public static let sideOverlap: CGFloat = 8
    /// The row under the notch a tall peek adds, for a level bar or a line of text.
    public static let detailHeight: CGFloat = 30

    /// A little smaller than the notch is tall, so it has room around it.
    public static func sideDiameter(notch: CGSize) -> CGFloat {
        max(18, notch.height - 6)
    }

    /// How wide a row of `count` overlapping side circles is.
    public static func sideStackWidth(count: Int, notch: CGSize) -> CGFloat {
        guard count > 0 else { return 0 }
        let diameter = sideDiameter(notch: notch)
        return diameter + CGFloat(count - 1) * max(1, diameter - sideOverlap)
    }

    /// How wide the row gets when hovered circles space out to full size,
    /// side by side. Hit areas use this, the widest the row ever gets.
    public static func sideStackExpandedWidth(count: Int, notch: CGSize) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * sideDiameter(notch: notch) + CGFloat(count - 1) * sideGap
    }

    /// The separate pill of tab buttons under the open island.
    public static let navigationHeight: CGFloat = 40
    public static let navigationGap: CGFloat = 10
    /// Rounding the shape and hit area may disagree by.
    public static let hitSlop: CGFloat = 4

    public init(screenFrame: CGRect, notchSize: CGSize, hasNotch: Bool) {
        self.screenFrame = screenFrame
        self.notchSize = notchSize
        self.hasNotch = hasNotch
    }

    /// Measures the notch from the values `NSScreen` reports.
    ///
    /// The height is rounded up to whole points: the 14-inch reports 33.5pt,
    /// and without rounding a hairline of wallpaper shows above the island.
    public static func measure(
        screenFrame: CGRect,
        safeAreaTop: CGFloat,
        leftAuxiliary: CGRect?,
        rightAuxiliary: CGRect?,
        menuBarHeight: CGFloat
    ) -> IslandGeometry {
        if safeAreaTop > 0, let left = leftAuxiliary, let right = rightAuxiliary {
            let width = screenFrame.width - left.width - right.width
            if width > 0 {
                return IslandGeometry(
                    screenFrame: screenFrame,
                    notchSize: CGSize(width: width.rounded(), height: safeAreaTop.rounded(.up)),
                    hasNotch: true
                )
            }
        }
        let height = max(menuBarHeight.rounded(.up), 24)
        return IslandGeometry(screenFrame: screenFrame, notchSize: CGSize(width: pillWidth, height: height), hasNotch: false)
    }

    @MainActor
    public static func measure(_ screen: NSScreen) -> IslandGeometry {
        measure(
            screenFrame: screen.frame,
            safeAreaTop: screen.safeAreaInsets.top,
            leftAuxiliary: screen.auxiliaryTopLeftArea,
            rightAuxiliary: screen.auxiliaryTopRightArea,
            menuBarHeight: screen.frame.maxY - screen.visibleFrame.maxY
        )
    }

    /// The panel's frame: fixed size, centred on the notch, flush with the top edge.
    public var panelFrame: CGRect {
        let size = Self.panelSize
        return CGRect(
            x: (screenFrame.midX - size.width / 2).rounded(),
            y: screenFrame.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }

    /// Corner radii. `top` is the outward curve where the island meets the
    /// screen edge; it sits outside the body, like the ears of the real notch.
    public static func corners(for presentation: IslandPresentation) -> (top: CGFloat, bottom: CGFloat) {
        switch presentation {
        case .closed: (6, 10)
        case .peek(_, _, let tall): (8, tall ? 20 : 13)
        case .expanded: (22, 38)
        }
    }

    /// The island's body, without the ears.
    public func bodySize(for presentation: IslandPresentation) -> CGSize {
        switch presentation {
        case .closed:
            notchSize
        case .peek(let wide, _, let tall):
            CGSize(
                width: notchSize.width + Self.wingWidth * 2 + (wide ? 50 : 0),
                height: notchSize.height + (tall ? Self.detailHeight : 0)
            )
        case .expanded:
            CGSize(width: max(Self.expandedSize.width, notchSize.width + 120), height: Self.expandedSize.height)
        }
    }

    /// The island's size for a presentation: the body plus an ear on each side.
    public func islandSize(for presentation: IslandPresentation) -> CGSize {
        let body = bodySize(for: presentation)
        return CGSize(width: body.width + Self.corners(for: presentation).top * 2, height: body.height)
    }

    /// The island's rect in global coordinates, top-centred on the notch.
    public func islandRect(for presentation: IslandPresentation) -> CGRect {
        let size = islandSize(for: presentation)
        return CGRect(x: screenFrame.midX - size.width / 2, y: screenFrame.maxY - size.height, width: size.width, height: size.height)
    }

    /// Whether `point` (global coordinates) is over the island, with slop for rounding.
    public func contains(_ point: CGPoint, presentation: IslandPresentation) -> Bool {
        var rect = islandRect(for: presentation).insetBy(dx: -Self.hitSlop, dy: -Self.hitSlop)
        if case .peek(_, let side, _) = presentation, side > 0 {
            // The side circles sit left of the island, spaced out at their widest.
            let reach = Self.sideGap + Self.sideStackExpandedWidth(count: side, notch: notchSize)
            rect.origin.x -= reach
            rect.size.width += reach
        }
        if presentation == .expanded {
            // The navigation pill hangs below the open island.
            let reach = Self.navigationGap + Self.navigationHeight
            rect.origin.y -= reach
            rect.size.height += reach
        }
        // The top edge extends past the screen so the pointer jammed against it counts.
        rect.size.height += 20
        return rect.contains(point)
    }

    /// Whether `point` is over the circles in a row left of a peeking island.
    public func sideContains(_ point: CGPoint, presentation: IslandPresentation) -> Bool {
        guard case .peek(_, let side, _) = presentation, side > 0 else { return false }
        let island = islandRect(for: presentation)
        let diameter = Self.sideDiameter(notch: notchSize)
        let rect = CGRect(
            x: island.minX - Self.sideGap - Self.sideStackExpandedWidth(count: side, notch: notchSize),
            y: screenFrame.maxY - diameter - 6,
            width: Self.sideStackExpandedWidth(count: side, notch: notchSize) + Self.sideGap,
            height: diameter + 26
        )
        return rect.contains(point)
    }

    /// The zone that opens the island when a file is dragged into it.
    public func dragZone() -> CGRect {
        let size = islandSize(for: .expanded)
        return CGRect(x: screenFrame.midX - size.width / 2, y: screenFrame.maxY - 120, width: size.width, height: 140)
    }
}

/// How much of the island is showing.
public enum IslandPresentation: Equatable, Sendable {
    /// Just the notch.
    case closed
    /// A live activity on either side of the notch. `wide` gives text more
    /// room; `side` is how many circles stack on the left for the activities
    /// beside the main one; `tall` adds a row under the notch for the
    /// activity's detail.
    case peek(wide: Bool, side: Int = 0, tall: Bool = false)
    /// Opened with tabs.
    case expanded
}
