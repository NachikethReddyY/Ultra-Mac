import SwiftUI

/// The disk map of one folder: a sunburst (three rings) or a squarified treemap, drawn in a `Canvas`.
/// A tap drills into a folder or toggles a file in the basket. This view never removes anything.
struct DiskMapCanvas: View {
    enum Mode: String, CaseIterable, Hashable { case sunburst, treemap }

    /// Sunburst geometry, shared by drawing and hit testing. Radii are fractions of the smaller side.
    struct Frame {
        let size: CGSize
        var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }
        var holeRadius: Double { 0.22 * Double(min(size.width, size.height)) }
        var ringWidth: Double { 0.26 * (Double(min(size.width, size.height)) / 2 - holeRadius) }
    }

    let current: SpaceNode
    let mode: Mode
    let focusID: String?
    let basket: Set<String>
    let isRemovable: (SpaceNode) -> Bool
    let onOpen: (SpaceNode) -> Void
    let onToggle: (SpaceNode) -> Void
    let onFocus: (SpaceNode) -> Void
    let onUp: () -> Void
    @Binding var hoveredID: String?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var pointer: CGPoint?

    /// The chain of nodes from `root`'s children down to the node with `id` (ids are paths); empty if none.
    static func chain(to id: String, in root: SpaceNode) -> [SpaceNode] {
        var result: [SpaceNode] = []
        var parent = root
        while parent.id != id {
            guard let next = parent.children.first(where: { $0.id == id || id.hasPrefix($0.id + "/") }) else { return [] }
            result.append(next)
            parent = next
        }
        return result
    }

    /// Folders open on click; packages and the "N smaller items" aggregate do not.
    static func canOpen(_ node: SpaceNode) -> Bool {
        node.isDirectory && !node.isPackage && !node.isAggregate
    }

    private var arcs: [SunburstLayout.Arc] { SunburstLayout.arcs(for: current, maxDepth: 3) }

    private func node(_ id: String) -> SpaceNode? { Self.chain(to: id, in: current).last }

    private func tiles(in size: CGSize) -> [(node: SpaceNode, rect: CGRect, index: Int)] {
        TreemapLayout.squarify(current.children.map { Double($0.allocated) }, in: CGRect(origin: .zero, size: size))
            .map { (current.children[$0.index], $0.rect.insetBy(dx: 0.5, dy: 0.5), $0.index) }
    }

    private func node(at point: CGPoint, in size: CGSize) -> SpaceNode? {
        switch mode {
        case .sunburst:
            let frame = Frame(size: size)
            guard let arc = SunburstLayout.hit(point, center: frame.center, holeRadius: frame.holeRadius,
                                               ringWidth: frame.ringWidth, arcs: arcs) else { return nil }
            return node(arc.id)
        case .treemap:
            return tiles(in: size).first { $0.rect.contains(point) }?.node
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Canvas { context, _ in
                    switch mode {
                    case .sunburst: drawSunburst(&context, size: size)
                    case .treemap: drawTreemap(&context, size: size)
                    }
                }
                if mode == .sunburst { centerLabel(Frame(size: size)) }
                hoverLabel(size)
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap(at: $0.location, size: size) })
            .onContinuousHover { phase in hover(phase, size: size) }
            .accessibilityChildren {
                ForEach(current.children) { node in
                    Color.clear
                        .accessibilityLabel("\(node.name), \(CleanerFormat.bytes(node.allocated))")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { activate(node) }
                        .accessibilityAction(named: "Add to Removal List") { if isRemovable(node) { onToggle(node) } }
                }
            }
            .overlay {
                if current.children.isEmpty {
                    Text(current.isRestricted ? "Needs Full Disk Access to read this folder." : "This folder is empty.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func tap(at point: CGPoint, size: CGSize) {
        let frame = Frame(size: size)
        if mode == .sunburst, SunburstLayout.isInHole(point, center: frame.center, holeRadius: frame.holeRadius) {
            onUp()
        } else if let node = node(at: point, in: size) {
            onFocus(node)
            activate(node)
        }
    }

    private func activate(_ node: SpaceNode) {
        if Self.canOpen(node) { onOpen(node) } else if isRemovable(node) { onToggle(node) }
    }

    private func hover(_ phase: HoverPhase, size: CGSize) {
        switch phase {
        case .active(let point):
            pointer = point
            let id = node(at: point, in: size)?.id
            if hoveredID != id { hoveredID = id }
        case .ended:
            pointer = nil
            hoveredID = nil
        }
    }

    // MARK: - Sunburst

    private func drawSunburst(_ context: inout GraphicsContext, size: CGSize) {
        let frame = Frame(size: size)
        for arc in arcs {
            guard let node = node(arc.id) else { continue }
            let base: Color = arc.isAggregate
                ? .gray.opacity(0.35)
                : DiskPalette.color(arc.colorIndex, depth: arc.depth, scheme: scheme).opacity(arc.isDirectory ? 1 : 0.6)
            paint(&context, Self.arcPath(arc, frame: frame), node, base)
        }
    }

    /// One closed path per arc, split into pieces of at most half a turn so that a full ring still draws.
    private static func arcPath(_ arc: SunburstLayout.Arc, frame: Frame) -> Path {
        let inner = frame.holeRadius + Double(arc.depth - 1) * frame.ringWidth
        let outer = inner + frame.ringWidth
        let span = arc.end - arc.start
        let count = max(1, Int((span / Double.pi).rounded(.up)))
        var path = Path()
        for piece in 0..<count {
            let start = arc.start + span * Double(piece) / Double(count) - .pi / 2
            let end = arc.start + span * Double(piece + 1) / Double(count) - .pi / 2
            var shape = Path()
            shape.addArc(center: frame.center, radius: CGFloat(outer), startAngle: .radians(start),
                         endAngle: .radians(end), clockwise: false)
            shape.addArc(center: frame.center, radius: CGFloat(inner), startAngle: .radians(end),
                         endAngle: .radians(start), clockwise: true)
            shape.closeSubpath()
            path.addPath(shape)
        }
        return path
    }

    private func centerLabel(_ frame: Frame) -> some View {
        VStack(spacing: 2) {
            Text(current.name).font(.headline).lineLimit(1).truncationMode(.middle)
            Text(CleanerFormat.bytes(current.allocated))
                .font(.title2.weight(.bold)).fontDesign(.rounded).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(width: frame.holeRadius * 1.7)
        .position(frame.center)
        .allowsHitTesting(false)
    }

    // MARK: - Treemap

    private func drawTreemap(_ context: inout GraphicsContext, size: CGSize) {
        for tile in tiles(in: size) {
            let shape = Path(roundedRect: tile.rect, cornerRadius: Look.Radius.row)
            let base: Color = tile.node.isAggregate
                ? .gray.opacity(0.35)
                : DiskPalette.color(tile.index, depth: 1, scheme: scheme).opacity(tile.node.isDirectory ? 0.85 : 0.55)
            paint(&context, shape, tile.node, base)
            guard tile.rect.width > 60 else { continue }
            var labelled = context
            labelled.clip(to: shape)
            labelled.draw(Text(tile.node.name).font(.caption.weight(.medium)),
                          at: CGPoint(x: tile.rect.minX + 6, y: tile.rect.minY + 5), anchor: .topLeading)
            if tile.rect.height > 36 {
                labelled.draw(Text(CleanerFormat.bytes(tile.node.allocated)).font(.caption2).foregroundStyle(.secondary),
                              at: CGPoint(x: tile.rect.minX + 6, y: tile.rect.minY + 21), anchor: .topLeading)
            }
        }
    }

    // MARK: - Shared painting

    /// Fill (brighter when hovered), hatching for items that cannot be removed, a separator, then the basket and focus outlines.
    private func paint(_ context: inout GraphicsContext, _ path: Path, _ node: SpaceNode, _ base: Color) {
        context.fill(path, with: .color(hoveredID == node.id ? base.mix(with: .white, by: 0.15) : base))
        if !node.isAggregate, !isRemovable(node) {
            var striped = context
            striped.clip(to: path)
            Self.stripe(&striped, in: path.boundingRect)
        }
        context.stroke(path, with: .color(Color(nsColor: .windowBackgroundColor)), lineWidth: 1)
        if basket.contains(node.id) {
            context.stroke(path, with: .color(.primary), lineWidth: contrast == .increased ? 3 : 2)
        }
        if focusID == node.id {
            context.stroke(path, with: .color(.accentColor), lineWidth: 2)
        }
    }

    /// Diagonal hatching, for protected items and the hidden part of the capacity bar.
    static func stripe(_ context: inout GraphicsContext, in rect: CGRect) {
        var lines = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            lines.move(to: CGPoint(x: x, y: rect.maxY))
            lines.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += 8
        }
        context.stroke(lines, with: .color(.primary.opacity(0.3)), lineWidth: 1)
    }

    @ViewBuilder
    private func hoverLabel(_ size: CGSize) -> some View {
        if let pointer, let id = hoveredID, let node = node(id) {
            Text("\(node.name), \(CleanerFormat.bytes(node.allocated))")
                .font(.caption.weight(.medium))
                .padding(.horizontal, Look.Space.small)
                .padding(.vertical, Look.Space.tight)
                .background(reduceTransparency ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                                               : AnyShapeStyle(.regularMaterial),
                            in: RoundedRectangle(cornerRadius: Look.Radius.row))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .offset(x: min(pointer.x + 12, max(0, size.width - 200)), y: pointer.y + 14)
                .allowsHitTesting(false)
        }
    }
}
