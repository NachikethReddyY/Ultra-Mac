import CoreGraphics
import Testing
@testable import UltraMacCore

struct IslandGeometryTests {
    /// The built-in display of a 14-inch MacBook Pro, in points.
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    /// The menu-bar areas either side of the camera housing.
    private let leftArea = CGRect(x: 0, y: 948, width: 662, height: 34)
    private let rightArea = CGRect(x: 850, y: 948, width: 662, height: 34)

    private func measureFourteenInch(safeAreaTop: CGFloat = 33.5) -> IslandGeometry {
        IslandGeometry.measure(
            screenFrame: screen,
            safeAreaTop: safeAreaTop,
            leftAuxiliary: leftArea,
            rightAuxiliary: rightArea,
            menuBarHeight: 37
        )
    }

    // MARK: measure

    @Test func testFourteenInchNotchIsMeasuredFromTheAuxiliaryAreas() {
        let geometry = measureFourteenInch()
        #expect(geometry.hasNotch)
        #expect(geometry.notchSize.width == screen.width - leftArea.width - rightArea.width)
        #expect(geometry.notchSize == CGSize(width: 188, height: 34))
        #expect(geometry.screenFrame == screen)
    }

    @Test func testNotchHeightRoundsUpToWholePoints() {
        #expect(measureFourteenInch(safeAreaTop: 33.5).notchSize.height == 34)
        #expect(measureFourteenInch(safeAreaTop: 32).notchSize.height == 32)
    }

    @Test func testNotchWidthRoundsToWholePoints() {
        let wideLeft = CGRect(x: 0, y: 948, width: 662.4, height: 34)
        let geometry = IslandGeometry.measure(
            screenFrame: screen,
            safeAreaTop: 33.5,
            leftAuxiliary: wideLeft,
            rightAuxiliary: rightArea,
            menuBarHeight: 37
        )
        // 1512 - 662.4 - 662 = 187.6, which rounds to 188.
        #expect(geometry.notchSize.width == 188)
    }

    @Test func testNoSafeAreaFallsBackToAPill() {
        let geometry = IslandGeometry.measure(
            screenFrame: screen,
            safeAreaTop: 0,
            leftAuxiliary: leftArea,
            rightAuxiliary: rightArea,
            menuBarHeight: 37
        )
        #expect(!geometry.hasNotch)
        #expect(geometry.notchSize.width == 190)
        #expect(geometry.notchSize.height == 37)
    }

    @Test func testPillHeightIsAtLeastTwentyFourPoints() {
        let short = IslandGeometry.measure(
            screenFrame: screen,
            safeAreaTop: 0,
            leftAuxiliary: nil,
            rightAuxiliary: nil,
            menuBarHeight: 10
        )
        #expect(!short.hasNotch)
        #expect(short.notchSize.width == 190)
        #expect(short.notchSize.height == 24)
    }

    @Test func testMissingAuxiliaryAreaFallsBackToAPill() {
        let geometry = IslandGeometry.measure(
            screenFrame: screen,
            safeAreaTop: 33.5,
            leftAuxiliary: nil,
            rightAuxiliary: rightArea,
            menuBarHeight: 37
        )
        #expect(!geometry.hasNotch)
        #expect(geometry.notchSize.width == 190)
    }

    @Test func testAuxiliaryAreasWiderThanTheScreenFallBackToAPill() {
        let geometry = IslandGeometry.measure(
            screenFrame: screen,
            safeAreaTop: 33.5,
            leftAuxiliary: CGRect(x: 0, y: 948, width: 800, height: 34),
            rightAuxiliary: CGRect(x: 800, y: 948, width: 800, height: 34),
            menuBarHeight: 37
        )
        #expect(!geometry.hasNotch)
        #expect(geometry.notchSize.width == 190)
    }

    // MARK: panel frame

    @Test func testPanelFrameIsFlushWithTheTopOfTheScreen() {
        let panel = measureFourteenInch().panelFrame
        #expect(panel.maxY == screen.maxY)
        #expect(panel.size == IslandGeometry.panelSize)
    }

    @Test func testPanelFrameIsCentredOnTheScreen() {
        // An offset screen with an even width, so the centre is a whole point.
        let offset = CGRect(x: 100, y: 50, width: 1512, height: 982)
        let geometry = IslandGeometry(screenFrame: offset, notchSize: CGSize(width: 188, height: 34), hasNotch: true)
        let panel = geometry.panelFrame
        #expect(panel.midX == offset.midX)
        #expect(panel.maxY == offset.maxY)
    }

    // MARK: island size

    @Test func testIslandSizeForEachPresentation() {
        let geometry = measureFourteenInch()
        #expect(geometry.bodySize(for: .closed) == CGSize(width: 188, height: 34))
        #expect(geometry.bodySize(for: .peek(wide: false)) == CGSize(width: 188 + IslandGeometry.wingWidth * 2, height: 34))
        #expect(geometry.bodySize(for: .peek(wide: true)) == CGSize(width: 188 + IslandGeometry.wingWidth * 2 + 50, height: 34))
        #expect(geometry.bodySize(for: .expanded) == CGSize(width: 600, height: 230))
        // The ears sit outside the body, one on each side.
        for presentation in [IslandPresentation.closed, .peek(wide: false), .expanded] {
            let ears = IslandGeometry.corners(for: presentation).top * 2
            #expect(geometry.islandSize(for: presentation).width == geometry.bodySize(for: presentation).width + ears)
        }
    }

    @Test func testPeekWingsAddTheWingWidthOnEachSide() {
        let geometry = measureFourteenInch()
        let narrow = geometry.bodySize(for: .peek(wide: false)).width
        #expect(narrow == geometry.notchSize.width + IslandGeometry.wingWidth * 2)
    }

    @Test func testExpandedWidthGrowsPastAVeryWideNotch() {
        let geometry = IslandGeometry(screenFrame: screen, notchSize: CGSize(width: 600, height: 34), hasNotch: true)
        #expect(geometry.bodySize(for: .expanded).width == 720)
        #expect(geometry.bodySize(for: .expanded).height == 230)
    }

    @Test func testPillGeometryUsesThePillWidthForPeek() {
        let geometry = IslandGeometry.measure(
            screenFrame: screen,
            safeAreaTop: 0,
            leftAuxiliary: nil,
            rightAuxiliary: nil,
            menuBarHeight: 24
        )
        #expect(geometry.bodySize(for: .closed).width == 190)
        #expect(geometry.bodySize(for: .peek(wide: false)).width == 190 + IslandGeometry.wingWidth * 2)
    }

    // MARK: island rect

    @Test func testIslandRectIsTopCentredOnTheNotch() {
        let rect = measureFourteenInch().islandRect(for: .closed)
        #expect(rect.midX == screen.midX)
        #expect(rect.maxY == screen.maxY)
        #expect(rect.size == CGSize(width: 188 + IslandGeometry.corners(for: .closed).top * 2, height: 34))
    }

    // MARK: contains

    @Test func testContainsIsTrueJustAboveTheScreenTopEdge() {
        let geometry = measureFourteenInch()
        let point = CGPoint(x: screen.midX, y: screen.maxY + 1)
        #expect(geometry.contains(point, presentation: .closed))
    }

    @Test func testContainsAcceptsHitSlopAroundTheIsland() {
        let geometry = measureFourteenInch()
        let rect = geometry.islandRect(for: .closed)
        let slop = IslandGeometry.hitSlop
        // Inside the slop on the left and below the island.
        #expect(geometry.contains(CGPoint(x: rect.minX - slop / 2, y: rect.midY), presentation: .closed))
        #expect(geometry.contains(CGPoint(x: rect.midX, y: rect.minY - slop / 2), presentation: .closed))
        // Beyond the slop.
        #expect(!geometry.contains(CGPoint(x: rect.minX - slop - 2, y: rect.midY), presentation: .closed))
        #expect(!geometry.contains(CGPoint(x: rect.midX, y: rect.minY - slop - 2), presentation: .closed))
    }

    @Test func testContainsIsFalseFarFromTheIsland() {
        let geometry = measureFourteenInch()
        #expect(!geometry.contains(CGPoint(x: 10, y: 10), presentation: .closed))
        #expect(!geometry.contains(CGPoint(x: 10, y: 10), presentation: .expanded))
    }

    @Test func testContainsUsesTheSizeOfThePresentation() {
        let geometry = measureFourteenInch()
        // Inside the expanded island, well outside the closed notch.
        let point = CGPoint(x: screen.midX + 200, y: screen.maxY - 100)
        #expect(!geometry.contains(point, presentation: .closed))
        #expect(geometry.contains(point, presentation: .expanded))
    }

    @Test func testSideStackWidthCountsCirclesAndOverlap() {
        let notch = CGSize(width: 188, height: 34)
        let diameter = IslandGeometry.sideDiameter(notch: notch)
        let step = diameter - IslandGeometry.sideOverlap
        #expect(IslandGeometry.sideStackWidth(count: 0, notch: notch) == 0)
        #expect(IslandGeometry.sideStackWidth(count: 1, notch: notch) == diameter)
        #expect(IslandGeometry.sideStackWidth(count: 2, notch: notch) == diameter + step)
        // Spaced out on hover: full circles side by side.
        #expect(IslandGeometry.sideStackExpandedWidth(count: 1, notch: notch) == diameter)
        #expect(IslandGeometry.sideStackExpandedWidth(count: 2, notch: notch) == diameter * 2 + IslandGeometry.sideGap)
    }

    @Test func testContainsReachesTheSideRowLeftOfTheIsland() {
        let geometry = measureFourteenInch()
        let presentation = IslandPresentation.peek(wide: false, side: 2, tall: true)
        let rect = geometry.islandRect(for: presentation)
        let diameter = IslandGeometry.sideDiameter(notch: geometry.notchSize)
        let width = IslandGeometry.sideStackWidth(count: 2, notch: geometry.notchSize)
        // Centre of the leftmost circle: left of the island, on the notch row.
        let leftmost = CGPoint(
            x: rect.minX - IslandGeometry.sideGap - width + diameter / 2,
            y: rect.maxY - geometry.notchSize.height / 2
        )
        #expect(geometry.contains(leftmost, presentation: presentation))
        #expect(geometry.sideContains(leftmost, presentation: presentation))
        // The hit area reaches the spaced-out row too, left of the collapsed one.
        let spacedLeftmost = CGPoint(
            x: rect.minX - IslandGeometry.sideGap
                - IslandGeometry.sideStackExpandedWidth(count: 2, notch: geometry.notchSize) + diameter / 2,
            y: leftmost.y
        )
        #expect(geometry.contains(spacedLeftmost, presentation: presentation))
        #expect(geometry.sideContains(spacedLeftmost, presentation: presentation))
        // Below the row (beside the detail bar) is no longer over the circles.
        let below = CGPoint(x: leftmost.x, y: rect.minY + diameter / 2)
        #expect(!geometry.sideContains(below, presentation: presentation))
        // Without side circles the same point is outside both.
        let bare = IslandPresentation.peek(wide: false, side: 0, tall: true)
        #expect(!geometry.contains(leftmost, presentation: bare))
        #expect(!geometry.sideContains(leftmost, presentation: bare))
    }

    // MARK: drag zone

    @Test func testDragZoneIsTheExpandedWidthAndCentred() {
        let geometry = measureFourteenInch()
        let zone = geometry.dragZone()
        #expect(zone.width == geometry.islandSize(for: .expanded).width)
        #expect(zone.midX == screen.midX)
    }
}
