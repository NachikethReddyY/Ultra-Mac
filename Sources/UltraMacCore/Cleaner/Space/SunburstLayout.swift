import CoreGraphics
import Foundation

/// Geometry for the Disk Analyzer's sunburst map. Angles are radians, 0 at 12 o'clock, clockwise.
public enum SunburstLayout {
    public struct Arc: Hashable, Sendable, Identifiable {
        public let id: String          // node id
        public let depth: Int          // 1 = children of the center
        public let start: Double       // radians, 0 at 12 o'clock, clockwise
        public let end: Double
        public let colorIndex: Int     // index of the depth-1 ancestor among the center's children
        public let isDirectory: Bool
        public let isAggregate: Bool

        public init(id: String, depth: Int, start: Double, end: Double, colorIndex: Int, isDirectory: Bool, isAggregate: Bool) {
            self.id = id
            self.depth = depth
            self.start = start
            self.end = end
            self.colorIndex = colorIndex
            self.isDirectory = isDirectory
            self.isAggregate = isAggregate
        }
    }

    /// Arcs for `root`'s descendants down to `maxDepth`; each child's span is proportional to its
    /// allocated bytes within the parent's span; arcs narrower than `minAngle` are dropped (with their subtree).
    public static func arcs(for root: SpaceNode, maxDepth: Int = 3, minAngle: Double = 0.006) -> [Arc] {
        var result: [Arc] = []
        let fullCircle = 2 * Double.pi

        func layout(_ parent: SpaceNode, depth: Int, start: Double, span: Double, ancestorColor: Int?) {
            guard depth <= maxDepth, parent.allocated > 0 else { return }
            var cursor = start
            for (index, child) in parent.children.enumerated() {
                let childSpan = span * Double(child.allocated) / Double(parent.allocated)
                let childStart = cursor
                cursor += childSpan
                guard childSpan >= minAngle else { continue }
                let color = ancestorColor ?? index
                result.append(Arc(id: child.id, depth: depth, start: childStart, end: childStart + childSpan,
                                  colorIndex: color, isDirectory: child.isDirectory, isAggregate: child.isAggregate))
                if child.isDirectory, !child.isPackage {
                    layout(child, depth: depth + 1, start: childStart, span: childSpan, ancestorColor: color)
                }
            }
        }

        layout(root, depth: 1, start: 0, span: fullCircle, ancestorColor: nil)
        return result
    }

    /// The arc under `point`, given the map center, hole radius and ring width. nil in the hole or outside.
    public static func hit(_ point: CGPoint, center: CGPoint, holeRadius: Double, ringWidth: Double, arcs: [Arc]) -> Arc? {
        guard ringWidth > 0, !isInHole(point, center: center, holeRadius: holeRadius) else { return nil }
        let dx = Double(point.x - center.x)
        let dy = Double(point.y - center.y)
        let distance = (dx * dx + dy * dy).squareRoot()
        let ring = Int((distance - holeRadius) / ringWidth) + 1
        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * Double.pi }
        return arcs.first { $0.depth == ring && angle >= $0.start && angle < $0.end }
    }

    public static func isInHole(_ point: CGPoint, center: CGPoint, holeRadius: Double) -> Bool {
        let dx = Double(point.x - center.x)
        let dy = Double(point.y - center.y)
        return (dx * dx + dy * dy).squareRoot() < holeRadius
    }
}
