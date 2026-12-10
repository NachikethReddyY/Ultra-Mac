import CoreGraphics

/// Squarified treemap layout (Bruls, Huizing, van Wijk). Pure and deterministic.
public enum TreemapLayout {
    public struct Tile: Hashable, Sendable {
        public let index: Int
        public let rect: CGRect
    }

    /// Tiles for every index with size > 0, areas proportional to size, inside `rect`, no overlaps.
    public static func squarify(_ sizes: [Double], in rect: CGRect) -> [Tile] {
        let positive = sizes.enumerated()
            .filter { $0.element > 0 && $0.element.isFinite }
            .map { (index: $0.offset, size: $0.element) }
        guard !positive.isEmpty, rect.width > 0, rect.height > 0 else { return [] }

        let ordered = positive.sorted { lhs, rhs in
            lhs.size != rhs.size ? lhs.size > rhs.size : lhs.index < rhs.index
        }
        let total = ordered.reduce(0) { $0 + $1.size }
        let scale = Double(rect.width * rect.height) / total
        let items = ordered.map { (index: $0.index, area: $0.size * scale) }

        var tiles: [Tile] = []
        var free = rect
        var row: [(index: Int, area: Double)] = []
        var next = 0
        while next < items.count {
            let item = items[next]
            let side = Double(min(free.width, free.height))
            let candidate = row + [item]
            if row.isEmpty || worst(candidate.map(\.area), side: side) <= worst(row.map(\.area), side: side) {
                row = candidate
                next += 1
            } else {
                free = lay(row, in: free, into: &tiles)
                row = []
            }
        }
        if !row.isEmpty {
            _ = lay(row, in: free, into: &tiles)
        }
        return tiles
    }

    /// Worst aspect ratio of a row laid along a side of length `side`.
    private static func worst(_ areas: [Double], side: Double) -> Double {
        guard let largest = areas.max(), let smallest = areas.min(), smallest > 0 else { return .infinity }
        let sum = areas.reduce(0, +)
        let sumSquared = sum * sum
        let sideSquared = side * side
        return max(sideSquared * largest / sumSquared, sumSquared / (sideSquared * smallest))
    }

    /// Places one row along the shorter side of `free` and returns the rectangle left over.
    private static func lay(_ row: [(index: Int, area: Double)], in free: CGRect, into tiles: inout [Tile]) -> CGRect {
        let sum = row.reduce(0) { $0 + $1.area }
        if free.width <= free.height {
            let thickness = CGFloat(sum) / free.width
            var x = free.minX
            for item in row {
                let width = CGFloat(item.area) / thickness
                tiles.append(Tile(index: item.index, rect: CGRect(x: x, y: free.minY, width: width, height: thickness)))
                x += width
            }
            return CGRect(x: free.minX, y: free.minY + thickness, width: free.width, height: max(0, free.height - thickness))
        } else {
            let thickness = CGFloat(sum) / free.height
            var y = free.minY
            for item in row {
                let height = CGFloat(item.area) / thickness
                tiles.append(Tile(index: item.index, rect: CGRect(x: free.minX, y: y, width: thickness, height: height)))
                y += height
            }
            return CGRect(x: free.minX + thickness, y: free.minY, width: max(0, free.width - thickness), height: free.height)
        }
    }
}
