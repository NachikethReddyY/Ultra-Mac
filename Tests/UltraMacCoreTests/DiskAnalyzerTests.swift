import CoreGraphics
import Foundation
import Testing
@testable import UltraMacCore

/// Disk Analyzer model: sunburst geometry, disk breakdown, scan targets and path mapping.
/// Trees are hand-built; nothing touches the file system.
@Suite struct DiskAnalyzerTests {
    private static let twoPi = 2 * Double.pi

    private static func node(_ name: String, _ bytes: Int64, directory: Bool = true, package: Bool = false,
                             aggregate: Bool = false, children: [SpaceNode] = []) -> SpaceNode {
        SpaceNode(id: "/root/\(name)", name: name, url: URL(fileURLWithPath: "/root/\(name)"),
                  allocated: bytes, isDirectory: directory, isPackage: package, isRestricted: false,
                  isAggregate: aggregate, aggregateCount: aggregate ? 3 : 0, children: children)
    }

    private static func root(_ children: [SpaceNode]) -> SpaceNode {
        SpaceNode(id: "/root", name: "root", url: URL(fileURLWithPath: "/root"), allocated: children.reduce(0) { $0 + $1.allocated },
                  isDirectory: true, isPackage: false, isRestricted: false, isAggregate: false, aggregateCount: 0, children: children)
    }

    /// A point on the ring at `radius` from `center`, `angle` radians clockwise from 12 o'clock.
    private static func point(angle: Double, radius: Double, center: CGPoint) -> CGPoint {
        CGPoint(x: center.x + radius * sin(angle), y: center.y - radius * cos(angle))
    }

    // MARK: Sunburst arcs

    @Test func depthOneSpansAreProportionalAndFillTheCircle() throws {
        let tree = Self.root([Self.node("a", 600), Self.node("b", 300), Self.node("c", 100)])
        let arcs = SunburstLayout.arcs(for: tree, maxDepth: 1)
        #expect(arcs.count == 3)
        let a = try #require(arcs.first { $0.id == "/root/a" })
        let b = try #require(arcs.first { $0.id == "/root/b" })
        let c = try #require(arcs.first { $0.id == "/root/c" })
        #expect(abs(a.end - a.start - 0.6 * Self.twoPi) < 1e-9)
        #expect(abs(b.end - b.start - 0.3 * Self.twoPi) < 1e-9)
        #expect(abs(c.end - c.start - 0.1 * Self.twoPi) < 1e-9)
        #expect(abs(c.end - Self.twoPi) < 1e-9)
        #expect(a.start == 0 && a.end == b.start && b.end == c.start)
        #expect(arcs.allSatisfy { $0.depth == 1 })
    }

    @Test func childrenLieInsideTheParentSpan() throws {
        let a = Self.node("a", 600, children: [Self.node("a1", 400, directory: false), Self.node("a2", 200, directory: false)])
        let tree = Self.root([a, Self.node("b", 400)])
        let arcs = SunburstLayout.arcs(for: tree, maxDepth: 3)
        let parent = try #require(arcs.first { $0.id == "/root/a" })
        let a1 = try #require(arcs.first { $0.id == "/root/a1" })
        let a2 = try #require(arcs.first { $0.id == "/root/a2" })
        #expect(a1.depth == 2 && a2.depth == 2)
        #expect(a1.start >= parent.start && a2.end <= parent.end + 1e-9)
        #expect(abs((a1.end - a1.start) / (parent.end - parent.start) - 400.0 / 600.0) < 1e-9)
    }

    @Test func tinyChildrenAreDroppedWithTheirSubtree() {
        let tiny = Self.node("tiny", 1, children: [Self.node("inner", 1, directory: false)])
        let tree = Self.root([Self.node("big", 1_000_000_000), tiny])
        let ids = SunburstLayout.arcs(for: tree, maxDepth: 3).map(\.id)
        #expect(ids == ["/root/big"])
    }

    @Test func maxDepthIsRespected() {
        let deep = Self.node("d1", 100, children: [Self.node("d2", 100, children: [Self.node("d3", 100, directory: false)])])
        let tree = Self.root([deep])
        #expect(SunburstLayout.arcs(for: tree, maxDepth: 1).map(\.depth) == [1])
        #expect(SunburstLayout.arcs(for: tree, maxDepth: 2).map(\.depth).sorted() == [1, 2])
        #expect(SunburstLayout.arcs(for: tree, maxDepth: 3).map(\.depth).sorted() == [1, 2, 3])
    }

    @Test func packagesHaveNoChildArcs() {
        let app = Self.node("App.app", 500, package: true, children: [Self.node("Contents", 500, directory: false)])
        let tree = Self.root([app])
        let arcs = SunburstLayout.arcs(for: tree, maxDepth: 3)
        #expect(arcs.map(\.id) == ["/root/App.app"])
        #expect(arcs.first?.isDirectory == true)
    }

    @Test func colorIndexIsInheritedFromTheDepthOneAncestor() throws {
        let a = Self.node("a", 100, children: [Self.node("a1", 100, directory: false)])
        let b = Self.node("b", 300, children: [Self.node("b1", 200, children: [Self.node("b11", 200, directory: false)])])
        let tree = Self.root([a, b])
        let arcs = SunburstLayout.arcs(for: tree, maxDepth: 3)
        #expect(try #require(arcs.first { $0.id == "/root/a1" }).colorIndex == 0)
        #expect(try #require(arcs.first { $0.id == "/root/b1" }).colorIndex == 1)
        #expect(try #require(arcs.first { $0.id == "/root/b11" }).colorIndex == 1)
        #expect(try #require(arcs.first { $0.id == "/root/b" }).colorIndex == 1)
    }

    @Test func emptyRootHasNoArcs() {
        #expect(SunburstLayout.arcs(for: Self.root([])).isEmpty)
    }

    // MARK: Sunburst hit testing

    @Test func hitFindsTheArcUnderTwelveThreeAndNineOclock() throws {
        // Four children at 40/30/20/10 %: 0–0.8π, 0.8π–1.4π, 1.4π–1.8π, 1.8π–2π.
        let tree = Self.root([Self.node("a", 400), Self.node("b", 300), Self.node("c", 200), Self.node("d", 100)])
        let arcs = SunburstLayout.arcs(for: tree, maxDepth: 1)
        let center = CGPoint(x: 100, y: 100)
        func hit(_ angle: Double, radius: Double = 35) -> String? {
            SunburstLayout.hit(Self.point(angle: angle, radius: radius, center: center), center: center,
                               holeRadius: 20, ringWidth: 30, arcs: arcs)?.id
        }
        #expect(hit(0.0) == "/root/a")                  // 12 o'clock
        #expect(hit(Double.pi / 2) == "/root/a")        // 3 o'clock
        #expect(hit(1.5 * Double.pi) == "/root/c")      // 9 o'clock
        #expect(hit(1.9 * Double.pi) == "/root/d")
        #expect(hit(0.9 * Double.pi) == "/root/b")
    }

    @Test func hitUsesTheRingForTheDepth() throws {
        let a = Self.node("a", 1_000, children: [Self.node("a1", 500, directory: false), Self.node("a2", 500, directory: false)])
        let arcs = SunburstLayout.arcs(for: Self.root([a]), maxDepth: 2)
        let center = CGPoint(x: 0, y: 0)
        // Ring 1 spans radius 20–50, ring 2 spans 50–80.
        let inner = SunburstLayout.hit(Self.point(angle: 0.5, radius: 40, center: center), center: center,
                                       holeRadius: 20, ringWidth: 30, arcs: arcs)
        let outer = SunburstLayout.hit(Self.point(angle: 0.5, radius: 70, center: center), center: center,
                                       holeRadius: 20, ringWidth: 30, arcs: arcs)
        #expect(inner?.id == "/root/a")
        #expect(outer?.id == "/root/a1")
        #expect(SunburstLayout.hit(Self.point(angle: 0.5, radius: 120, center: center), center: center,
                                   holeRadius: 20, ringWidth: 30, arcs: arcs) == nil)
    }

    @Test func holeReturnsNilAndIsDetected() {
        let arcs = SunburstLayout.arcs(for: Self.root([Self.node("a", 100)]), maxDepth: 1)
        let center = CGPoint(x: 50, y: 50)
        #expect(SunburstLayout.hit(center, center: center, holeRadius: 20, ringWidth: 30, arcs: arcs) == nil)
        #expect(SunburstLayout.isInHole(CGPoint(x: 60, y: 50), center: center, holeRadius: 20))
        #expect(!SunburstLayout.isInHole(CGPoint(x: 80, y: 50), center: center, holeRadius: 20))
    }

    // MARK: Paths

    @Test func userFacingStripsTheDataVolumePrefix() {
        #expect(DiskPath.userFacing(URL(fileURLWithPath: "/System/Volumes/Data/Users/x")).path == "/Users/x")
        #expect(DiskPath.userFacing(URL(fileURLWithPath: "/System/Volumes/Data")).path == "/")
        #expect(DiskPath.userFacing(URL(fileURLWithPath: "/Users/x")).path == "/Users/x")
        #expect(DiskPath.userFacing(URL(fileURLWithPath: "/System/Volumes/DataX/foo")).path == "/System/Volumes/DataX/foo")
        #expect(DiskPath.userFacing(URL(fileURLWithPath: "/System/Volumes/Preboot/x")).path == "/System/Volumes/Preboot/x")
    }

    // MARK: Disk breakdown

    private static func segments(_ breakdown: DiskBreakdown) -> [DiskBreakdown.Kind: Int64] {
        Dictionary(uniqueKeysWithValues: breakdown.segments.map { ($0.kind, $0.bytes) })
    }

    @Test func breakdownSumsToTotalWithoutPurgeable() {
        let volume = VolumeSpace(total: 1_000, available: 300, availableForImportantUsage: 300)
        let breakdown = DiskBreakdown.make(volume: volume, scannedBytes: 400)
        let s = Self.segments(breakdown)
        #expect(breakdown.segments.map(\.kind) == DiskBreakdown.Kind.allCases)
        #expect(s[.scanned] == 400)
        #expect(s[.hidden] == 300)
        #expect(s[.purgeable] == 0)
        #expect(s[.free] == 300)
        #expect(breakdown.segments.reduce(0) { $0 + $1.bytes } == breakdown.total)
    }

    @Test func breakdownClampsScannedToUsedAndSumsToTotal() {
        let volume = VolumeSpace(total: 1_000, available: 300, availableForImportantUsage: 400)
        let breakdown = DiskBreakdown.make(volume: volume, scannedBytes: 900)
        let s = Self.segments(breakdown)
        #expect(s[.scanned] == 700)
        #expect(s[.hidden] == 0)
        #expect(s[.purgeable] == 100)
        #expect(s[.free] == 200)
        #expect(breakdown.segments.reduce(0) { $0 + $1.bytes } == 1_000)
    }

    @Test func breakdownKeepsPurgeableAndFreeWithinTotal() {
        let volume = VolumeSpace(total: 1_000, available: 300, availableForImportantUsage: 900)
        let breakdown = DiskBreakdown.make(volume: volume, scannedBytes: 0)
        let s = Self.segments(breakdown)
        #expect(s[.purgeable] == 300)
        #expect(s[.free] == 0)
        #expect(breakdown.segments.reduce(0) { $0 + $1.bytes } == 1_000)
    }

    // MARK: Targets

    @Test func scanRootFollowsTheTarget() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        let folder = URL(fileURLWithPath: "/Volumes/Work/Projects", isDirectory: true)
        #expect(DiskTarget.home.scanRoot(home: home, fileExists: { _ in false }) == home)
        #expect(DiskTarget.folder(folder).scanRoot(home: home, fileExists: { _ in false }) == folder)
        #expect(DiskTarget.startupDisk.scanRoot(home: home, fileExists: { $0 == "/System/Volumes/Data" }).path == "/System/Volumes/Data")
        #expect(DiskTarget.startupDisk.scanRoot(home: home, fileExists: { _ in false }).path == "/")
    }

    @Test func titlesNameHomeAndFolders() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        #expect(DiskTarget.home.title(home: home) == "Home Folder")
        #expect(DiskTarget.folder(URL(fileURLWithPath: "/Volumes/Work/Projects", isDirectory: true)).title(home: home) == "Projects")
    }
}
